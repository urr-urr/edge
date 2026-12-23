// Fork: an alarm set, moved or switched off while the band is out of reach.
//
// It is then only in the app, until the next connect. The phone alarm used to
// go by what the band was last given: a new alarm rang nowhere, a moved one at
// its old time, and one switched off rang all the same.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/notify/notification_service.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/alarm_skip.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Records what would be set and cancelled with Android.
class _Phone implements NotificationService {
  final Map<int, DateTime> set = {};
  final List<int> cancelled = [];

  @override
  Future<bool> scheduleWakeBackup({
    int id = NotificationService.idWakeBackup,
    required DateTime at,
    required String title,
    required String body,
    required String stopLabel,
    bool allowPrompt = false,
  }) async {
    set[id] = at;
    return true;
  }

  @override
  Future<bool> cancel(int id) async {
    cancelled.add(id);
    set.remove(id);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String path;
  late AppState app;
  late _Phone phone;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'plus_phone_alarm_offline_test.db';
    path = p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName);
    await databaseFactory.deleteDatabase(path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    WakeBackup.forgetProcess();
    await (await LocalDb.instance).delete('alarms');
    phone = _Phone();
    app = AppState.forTesting()..wakeNotifications = phone;
  });
  tearDown(() => app.dispose());
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(path);
  });

  // Hours from now, so that no run sits on the alarm's own minute.
  AlarmItem daily(int hoursAhead) {
    final t = DateTime.now().add(Duration(hours: hoursAhead));
    return AlarmItem(
        id: 'daily', hour: t.hour, minute: t.minute, weekdaysMask: kAlarmEveryDayMask);
  }

  /// When the phone rings for [a]: on its next days, two minutes after it.
  List<DateTime> rings(AlarmItem a, {int after = 0}) => [
        for (var i = 0; i < WakeBackup.maxAhead; i++)
          nextAlarmHit([a], DateTime.now().add(Duration(days: after + i)))!
              .at
              .add(const Duration(minutes: 2)),
      ];

  /// What the app does after every change (its listener and slow timer).
  Future<void> settle() async {
    app.wakeSettingsChanged();
    await pumpEventQueue();
  }

  test('a new alarm: the phone rings for it', () async {
    final a = daily(3);
    expect(await app.saveAlarm(a), isFalse, reason: 'the band has not got it');
    expect(app.alarmEpoch, isNull);
    await settle();
    expect(phone.set.values, rings(a));
  });

  test('two alarms five minutes apart: the phone rings for both', () async {
    // Nothing runs on a sleeping phone between them, so both are set ahead.
    final first = daily(3);
    final t = DateTime(2026, 1, 1, first.hour, first.minute)
        .add(const Duration(minutes: 5));
    final second = AlarmItem(
        id: 'second', hour: t.hour, minute: t.minute, weekdaysMask: kAlarmEveryDayMask);
    await app.saveAlarm(first);
    await app.saveAlarm(second);
    await settle();
    expect(phone.set.values, containsAll([rings(first).first, rings(second).first]));
  });

  test('moved: the phone rings at the new time only', () async {
    // The band still holds the old time.
    app.device.alarmEpoch =
        nextAlarmHit([daily(8)], DateTime.now())!.at.millisecondsSinceEpoch ~/
            1000;
    await app.saveAlarm(daily(8));
    await settle();
    final earlier = daily(5);
    await app.saveAlarm(earlier);
    await settle();
    expect(phone.set.values.toSet(), rings(earlier).toSet());
  });

  test('switched off, or deleted: the phone keeps quiet', () async {
    final a = daily(3);
    app.device.alarmEpoch =
        nextAlarmHit([a], DateTime.now())!.at.millisecondsSinceEpoch ~/ 1000;
    await app.saveAlarm(a);
    await settle();
    expect(phone.set, isNotEmpty);
    await app.toggleAlarm('daily', false);
    await settle();
    expect(phone.set, isEmpty);

    await app.toggleAlarm('daily', true);
    await settle();
    expect(phone.set, isNotEmpty);
    await app.deleteAlarm('daily');
    await settle();
    expect(phone.set, isEmpty);
  });

  test('off and on again in one breath ends up on', () async {
    final a = daily(3);
    await app.saveAlarm(a);
    await settle();
    for (final on in [false, true, false, true]) {
      await app.toggleAlarm('daily', on);
      app.wakeSettingsChanged();
    }
    await pumpEventQueue();
    expect(phone.set.values.toSet(), rings(a).toSet());
  });

  test('up before an alarm that was then passed over: the next day counts',
      () async {
    final a = daily(3);
    await app.saveAlarm(a);
    final today =
        nextAlarmHit([a], DateTime.now())!.at.millisecondsSinceEpoch ~/ 1000;
    Prefs.setInt(AlarmSkip.kSkippedEpoch, today);
    await settle();
    expect(phone.set.values, rings(a, after: 1));
  });

  test('alarms not read yet: the phone alarm already set stays', () async {
    final epoch =
        DateTime.now().add(const Duration(hours: 3)).millisecondsSinceEpoch ~/
            1000;
    Prefs.setString('plus_wake_upcoming', '$epoch:2901:2');
    await settle();
    expect(phone.cancelled, isEmpty);
    expect(phone.set, isEmpty);
  });
}

// Fork: the phone alarm behind the band alarm, and the night window the
// medication buzz keeps to.
//
// After a smart-wake early buzz the user is up BEFORE the alarm's set time.
// The periodic re-arm used to put that alarm's phone alarm back, so it rang
// two minutes after the set time whenever the phone missed the band's own
// fallback buzz — with the user long out of bed.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/notify/notification_service.dart';
import 'package:openstrap_edge/notify/relay_night.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what would be scheduled and cancelled with the OS.
class _FakeNotify implements NotificationService {
  final Map<int, DateTime> scheduled = {};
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
    scheduled[id] = at;
    return true;
  }

  @override
  Future<bool> cancel(int id) async {
    cancelled.add(id);
    scheduled.remove(id);
    return true;
  }

  @override
  Future<Set<int>?> activeIds() async => scheduled.keys.toSet();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WakeGuard _guard(_FakeNotify n) => WakeGuard(
      buzz: () async => true,
      liveHr: () => null,
      onActiveChanged: (_) {},
      log: (_) {},
      notifications: n,
    );

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    await Prefs.reload();
    WakeBackup.forgetProcess();
  });

  group('which alarm gets a phone alarm ahead', () {
    const now = 1000000;
    int? want({
      bool enabled = true,
      int backup = 2,
      int? epoch = now + 1800,
      int awake = 0,
    }) =>
        wakeBackupWanted(
          enabled: enabled,
          backupMin: backup,
          alarmEpochSec: epoch,
          nowSec: now,
          awakeEpochSec: awake,
        );

    test('an armed alarm still to come', () {
      expect(want(), now + 1800);
    });
    test('none while off, without a phone alarm, or for a past alarm', () {
      expect(want(enabled: false), isNull);
      expect(want(backup: 0), isNull);
      expect(want(epoch: null), isNull);
      expect(want(epoch: now), isNull);
    });
    test('none for the alarm the user is already up for', () {
      expect(want(awake: now + 1800), isNull);
      expect(want(awake: now + 1800 - 86400), now + 1800);
    });
  });

  test('up after a smart-wake early buzz: that alarm rings no more', () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final alarm = now.add(const Duration(minutes: 25));
    final epoch = _sec(alarm);

    // Armed ahead while the alarm is set.
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled.values.single,
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
            .add(const Duration(minutes: 2)));
    final ahead = n.scheduled.keys.single;

    // Smart wake buzzes early: the guard starts, and the phone alarm moves to
    // two minutes after the real buzz.
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    expect(guard.active, isTrue);
    expect(n.cancelled, contains(ahead));
    expect(n.scheduled.keys, [NotificationService.idWakeBackup]);

    // Up: the pulse held (or Stop was pressed).
    await guard.stop('awake');
    expect(guard.active, isFalse);
    expect(n.scheduled, isEmpty);

    // The ten-minute re-arm runs while the set time is still ahead.
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled, isEmpty, reason: 'no phone alarm for an alarm the user is up for');

    // The band's own fallback buzz at the set time does not start it over —
    // also after a restart, when only the stored note is left.
    final restarted = _guard(n);
    await restarted.start(alarm, firedEpochSec: epoch);
    expect(restarted.active, isFalse);
    expect(n.scheduled, isEmpty);

    // Tomorrow's alarm is armed as usual.
    await WakeBackup.reconcile(epoch + 86400, notifications: n);
    expect(n.scheduled.length, 1);
  });

  test('a re-arm made while the guard ran goes when the phone alarm is stopped',
      () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 25)));
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    // The periodic re-arm, before anyone is awake: back ahead for the alarm.
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled.length, 2);

    // Stopped on the lock screen; the guard notices it is gone.
    await guard.stop('phone alarm dismissed', cancelPhone: false);
    expect(n.scheduled.keys, [NotificationService.idWakeBackup],
        reason: 'only the dismissed one is left to the OS');
  });

  test('the guard names the alarm it saw the user up for, not on giving up',
      () async {
    final n = _FakeNotify();
    final seen = <int>[];
    final guard = WakeGuard(
      buzz: () async => true,
      liveHr: () => null,
      onActiveChanged: (_) {},
      log: (_) {},
      onAwakeFor: seen.add,
      notifications: n,
    );
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 20)));
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('gave up', cancelPhone: false, awake: false);
    expect(seen, isEmpty);
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('awake — heart rate held');
    expect(seen, [epoch]);
  });

  test('giving up is not being awake: the alarm keeps its phone alarm',
      () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 25)));
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('gave up', cancelPhone: false, awake: false);
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled.length, 2);
  });

  group('one phone alarm due, the next one already set', () {
    const a = NotificationService.idWakeUpcomingA;
    const b = NotificationService.idWakeUpcomingB;

    // This morning's alarm time has come half a minute ago, its phone alarm is
    // about to ring, and the next alarm is half an hour away.
    Future<({_FakeNotify n, int due, int next})> morning() async {
      final n = _FakeNotify();
      final now = _sec(DateTime.now());
      final due = now - 30, next = now + 1800;
      SharedPreferences.setMockInitialValues(
          {'plus_wake_upcoming': '$due:$a:2'});
      await Prefs.reload();
      n.scheduled[a] = DateTime.fromMillisecondsSinceEpoch(due * 1000)
          .add(const Duration(minutes: 2));
      await WakeBackup.reconcile(next, notifications: n);
      expect(n.scheduled.keys, [a, b]);
      expect(n.cancelled, isEmpty);
      return (n: n, due: due, next: next);
    }

    test('the band reports its buzz: only the due one makes way', () async {
      final (:n, :due, :next) = await morning();
      final guard = _guard(n);
      await guard.start(DateTime.now(), firedEpochSec: due);
      expect(n.cancelled, [a]);
      expect(n.scheduled.keys, [b, NotificationService.idWakeBackup]);
      await guard.stop('awake');
      expect(n.scheduled.keys, [b], reason: 'the next alarm still rings');
    });

    test('a buzz without its alarm time takes the nearest one', () async {
      final (:n, :due, :next) = await morning();
      await WakeBackup.cancelUpcomingFor(null, DateTime.now(), n);
      expect(n.scheduled.keys, [b]);
    });

    test('seen awake without a report from the band', () async {
      final (:n, :due, :next) = await morning();
      await _guard(n).stop('stopped from the phone alarm');
      expect(n.scheduled.keys, [b]);
    });

    test('the next alarm moves: the one that may be ringing is left alone',
        () async {
      final (:n, :due, :next) = await morning();
      await WakeBackup.reconcile(next + 600, notifications: n);
      expect(n.cancelled, [b]);
      expect(n.scheduled.keys, [a, b]);
      expect(
          n.scheduled[b],
          DateTime.fromMillisecondsSinceEpoch((next + 600) * 1000)
              .add(const Duration(minutes: 2)));
    });

    test('no next alarm: the due one still rings, and can be called off',
        () async {
      final (:n, :due, :next) = await morning();
      await WakeBackup.reconcile(null, notifications: n);
      expect(n.scheduled.keys, [a]);
      await WakeBackup.cancelDueUpcoming(n);
      expect(n.scheduled, isEmpty);
    });
  });

  test('another delay applies to the alarm already set', () async {
    final n = _FakeNotify();
    final epoch = _sec(DateTime.now()) + 3600;
    await WakeBackup.reconcile(epoch, notifications: n);
    Prefs.setInt(WakeSettings.kBackupMin, 10);
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(
        n.scheduled.values.single,
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
            .add(const Duration(minutes: 10)));
    Prefs.setInt(WakeSettings.kBackupMin, 0);
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled, isEmpty);
  });

  test('after a restart the noted phone alarm is set once more', () async {
    final n = _FakeNotify();
    final epoch = _sec(DateTime.now()) + 3600;
    await WakeBackup.reconcile(epoch, notifications: n);
    // Force-stopped: Android drops the app's alarms, the note survives.
    n.scheduled.clear();
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled, isEmpty, reason: 'same process: nothing to do');
    WakeBackup.forgetProcess();
    await WakeBackup.reconcile(epoch, notifications: n);
    expect(n.scheduled.length, 1);
  });

  test('medication buzz: the night holds whatever the relay switch says',
      () async {
    SharedPreferences.setMockInitialValues({RelayNight.kEnabled: false});
    await Prefs.reload();
    final night = DateTime(2026, 12, 11, 2, 0);
    final day = DateTime(2026, 12, 11, 14, 0);
    // The relay's own night quiet is switched off …
    expect(RelayNight.quietNow(night), isFalse);
    // … but the night is still the night (23:00 until 09:00 without alarm).
    expect(RelayNight.nightNow(night), isTrue);
    expect(RelayNight.nightNow(day), isFalse);

    SharedPreferences.setMockInitialValues(const {});
    await Prefs.reload();
    expect(RelayNight.quietNow(night), isTrue);
    expect(RelayNight.nightNow(night), isTrue);
  });
}

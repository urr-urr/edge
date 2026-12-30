// Fork: after a smart-wake early buzz and the wake guard seeing the user up,
// the band's own alarm at the set time is passed over — and stays passed over
// through every later "arm the next occurrence" on connect and sync.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/alarm_skip.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/ui2/profile/alarm.dart';
import 'package:shared_preferences/shared_preferences.dart';

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

BleEngine _engine(List<Uint8List> writes) =>
    BleEngine(onRecord: (_, _) async {}, onState: (_) {})
      ..debugInstallFakeLink(
        onWrite: (f) async {
          writes.add(f);
          return true;
        },
        listening: true,
      );

void main() {
  // Every day at 07:00. 11.12.2026 is a Friday.
  const daily = [
    AlarmItem(id: 'a7', hour: 7, minute: 0, weekdaysMask: kAlarmEveryDayMask),
  ];
  final morning = DateTime(2026, 12, 11, 6, 40);
  final seven = DateTime(2026, 12, 11, 7, 0);

  group('the next alarm to arm', () {
    test('the skipped alarm is passed over, the next one is armed', () {
      final from = alarmArmFromSkipping(daily, morning, _sec(seven));
      expect(nextAlarmHit(daily, from)?.at, DateTime(2026, 12, 12, 7, 0));
    });

    test('nothing skipped, or a skip from another morning: as before', () {
      expect(alarmArmFromSkipping(daily, morning, null), morning);
      expect(alarmArmFromSkipping(daily, morning, 0), morning);
      expect(
          alarmArmFromSkipping(
              daily, morning, _sec(DateTime(2026, 12, 10, 7, 0))),
          morning);
      // Tomorrow, the skip from today no longer touches anything.
      final tomorrow = DateTime(2026, 12, 12, 6, 0);
      expect(alarmArmFromSkipping(daily, tomorrow, _sec(seven)), tomorrow);
    });

    test('a time changed since is armed as set', () {
      final changed = [
        for (final a in daily) a.copyWith(hour: 6, minute: 55),
      ];
      expect(alarmArmFromSkipping(changed, morning, _sec(seven)), morning);
    });

    test('weekdays only: Friday passed over arms Monday', () {
      const weekdays = [
        AlarmItem(
            id: 'w7', hour: 7, minute: 0, weekdaysMask: kAlarmWeekdaysMask),
      ];
      final from = alarmArmFromSkipping(weekdays, morning, _sec(seven));
      expect(nextAlarmHit(weekdays, from)?.at, DateTime(2026, 12, 14, 7, 0));
    });

    test('another alarm the same morning still rings', () {
      const two = [
        ...daily,
        AlarmItem(
            id: 'once', hour: 7, minute: 30, onceDate: '2026-12-11'),
      ];
      final from = alarmArmFromSkipping(two, morning, _sec(seven));
      expect(nextAlarmHit(two, from)?.at, DateTime(2026, 12, 11, 7, 30));
    });

    test('an alarm before the skipped one is armed first', () {
      const two = [
        ...daily,
        AlarmItem(
            id: 'early', hour: 6, minute: 50, weekdaysMask: kAlarmEveryDayMask),
      ];
      expect(alarmArmFromSkipping(two, morning, _sec(seven)), morning);
    });
  });

  group('what reaches the band', () {
    // The call both arming paths make (AppState and the headless sync).
    Future<AlarmArmResult> arm(
        List<AlarmItem> alarms, List<Uint8List> writes, int? skipped) {
      final from = alarmArmFromSkipping(alarms, morning, skipped);
      return armNextAlarm(
        engine: _engine(writes),
        alarms: alarms,
        currentArmedEpoch: _sec(seven),
        now: from,
        allowSkewGrace: from == morning,
      );
    }

    test('the skipped alarm is replaced by the next one', () async {
      final writes = <Uint8List>[];
      final r = await arm(daily, writes, _sec(seven));
      expect(writes, isNotEmpty);
      expect(r.epoch, _sec(DateTime(2026, 12, 12, 7, 0)));
      expect(r.failed, isFalse);
    });

    test('without a skip the armed alarm is left alone', () async {
      final writes = <Uint8List>[];
      final r = await arm(daily, writes, null);
      expect(writes, isEmpty);
      expect(r.epoch, isNull);
    });
  });

  group('when an alarm may be passed over', () {
    const now = 1000000, e = now + 1200;
    bool ok({
      bool enabled = true,
      int epoch = e,
      int? armed = e,
      int? early = e,
      int at = now,
    }) =>
        alarmSkipAllowed(
          enabled: enabled,
          epochSec: epoch,
          armedEpochSec: armed,
          earlyBuzzEpochSec: early,
          nowSec: at,
        );

    test('up after an early buzz, before the set time', () {
      expect(ok(), isTrue);
    });
    test('not when switched off', () {
      expect(ok(enabled: false), isFalse);
    });
    test('not without an early buzz for this very alarm', () {
      expect(ok(early: null), isFalse);
      expect(ok(early: e - 86400), isFalse);
    });
    test('not when the armed alarm changed meanwhile', () {
      expect(ok(armed: e + 86400), isFalse);
      expect(ok(armed: null), isFalse);
    });
    test('not at or right before the set time', () {
      expect(ok(at: e - 30), isFalse);
      expect(ok(at: e + 5), isFalse);
    });
  });

  // Upstream promises the band "still fires at the wake time", on the armed
  // alarm and in the editor.
  for (final (lang, once) in [
    ('en', 'If you are already up by then, it does not buzz again.'),
    ('de', 'Bist du dann schon wach, vibriert es nicht noch einmal.'),
  ]) {
    testWidgets('the alarm page says so where it promises more ($lang)',
        (t) async {
      Future<void> page(Map<String, Object> prefs,
          {AlarmArmState state = AlarmArmState.confirmed}) async {
        SharedPreferences.setMockInitialValues(prefs);
        await Prefs.reload();
        await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(lang),
          home: AlarmScreenView(
            connected: true,
            armedAt: seven,
            state: state,
            now: DateTime(2026, 12, 10, 21),
            alarms: [daily.single.copyWith(smartWindowMinutes: 30)],
          ),
        ));
        await t.pumpAndSettle();
      }

      await page({});
      expect(find.text(once), findsOneWidget);
      await page({}, state: AlarmArmState.unknown);
      expect(find.text(once), findsNothing, reason: 'nothing is promised');
      await page({AlarmSkip.kEnabled: false});
      expect(find.text(once), findsNothing);
      await page({WakeSettings.kEnabled: false});
      expect(find.text(once), findsNothing);
    });
  }
}

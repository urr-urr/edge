// Fork: after a smart-wake early buzz and the wake guard seeing the user up,
// the band's own alarm at the set time is passed over — and stays passed over
// through every later "arm the next occurrence" on connect and sync.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/alarm_skip.dart';

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

void main() {
  // Every day at 07:00. 11.12.2026 is a Friday.
  final daily = [
    for (var d = 0; d < 7; d++)
      AlarmScheduleEntry(weekday: d, hour: 7, minute: 0),
  ];
  final morning = DateTime(2026, 12, 11, 6, 40);
  final seven = DateTime(2026, 12, 11, 7, 0);

  group('the next alarm to arm', () {
    test('the skipped alarm is passed over, the next one is armed', () {
      final from = alarmArmFromSkipping(daily, morning, _sec(seven));
      expect(nextAlarmOccurrence(daily, from), DateTime(2026, 12, 12, 7, 0));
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
        for (final e in daily) e.copyWith(hour: 6, minute: 55),
      ];
      expect(alarmArmFromSkipping(changed, morning, _sec(seven)), morning);
    });

    test('weekdays only: Friday passed over arms Monday', () {
      final weekdays = [
        for (var d = 0; d < 7; d++)
          AlarmScheduleEntry(weekday: d, hour: 7, minute: 0, enabled: d < 5),
      ];
      final from = alarmArmFromSkipping(weekdays, morning, _sec(seven));
      expect(nextAlarmOccurrence(weekdays, from), DateTime(2026, 12, 14, 7, 0));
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
}

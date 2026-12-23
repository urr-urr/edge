// Tests for the fork's additions: check-in day, sync schedule, wake guard,
// night timeline, bedtime marks, Health Connect steps, wake-day steps.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/wake_day_steps.dart';
import 'package:openstrap_edge/health/health_connect_steps.dart';
import 'package:openstrap_edge/notify/relay_night.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/sync/bedtime_marks.dart';
import 'package:openstrap_edge/sync/sync_policy.dart';
import 'package:openstrap_edge/sync/sync_schedule.dart';
import 'package:openstrap_edge/ui2/screens/night_timeline.dart';
import 'package:shared_preferences/shared_preferences.dart';

int sec(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

void main() {
  group('checkInDayLabel', () {
    test('before 04:00 is still yesterday', () {
      expect(checkInDayLabel(DateTime(2026, 11, 30, 0, 20)), '2026-11-29');
      expect(checkInDayLabel(DateTime(2026, 11, 30, 3, 59)), '2026-11-29');
    });
    test('from 04:00 it is today', () {
      expect(checkInDayLabel(DateTime(2026, 11, 30, 4, 0)), '2026-11-30');
      expect(checkInDayLabel(DateTime(2026, 11, 30, 23, 59)), '2026-11-30');
    });
    test('across a month boundary', () {
      expect(checkInDayLabel(DateTime(2026, 12, 1, 1, 0)), '2026-11-30');
    });
  });

  group('night pause window', () {
    const from = 23 * 60, until = 6 * 60, lead = 90;
    final alarm = DateTime(2026, 12, 1, 6, 30);

    bool quiet(DateTime now,
            {DateTime? alarmAt, DateTime? bed, DateTime? morning}) =>
        nightPauseActive(
          now: now,
          fromMin: from,
          untilMin: until,
          leadMin: lead,
          nextAlarm: alarmAt,
          bedtime: bed,
          morningAt: morning,
        );

    test('quiet between the clock start and lead-before-alarm', () {
      expect(quiet(DateTime(2026, 11, 30, 22, 59), alarmAt: alarm), isFalse);
      expect(quiet(DateTime(2026, 11, 30, 23, 0), alarmAt: alarm), isTrue);
      expect(quiet(DateTime(2026, 12, 1, 3, 0), alarmAt: alarm), isTrue);
      expect(quiet(DateTime(2026, 12, 1, 4, 59), alarmAt: alarm), isTrue);
      // 06:30 - 90 min = 05:00: syncing again from here.
      expect(quiet(DateTime(2026, 12, 1, 5, 0), alarmAt: alarm), isFalse);
      expect(quiet(DateTime(2026, 12, 1, 14, 0), alarmAt: alarm), isFalse);
    });

    test('without an alarm the fixed morning time ends it', () {
      expect(quiet(DateTime(2026, 12, 1, 5, 59)), isTrue);
      expect(quiet(DateTime(2026, 12, 1, 6, 0)), isFalse);
    });

    test('an alarm far away is not tonight\'s', () {
      // Alarm two days out: the fallback time ends the pause.
      final far = DateTime(2026, 12, 3, 6, 30);
      expect(quiet(DateTime(2026, 12, 1, 5, 59), alarmAt: far), isTrue);
      expect(quiet(DateTime(2026, 12, 1, 6, 1), alarmAt: far), isFalse);
    });

    test('the bedtime tile brings the pause forward', () {
      final bed = DateTime(2026, 11, 30, 21, 45);
      expect(quiet(DateTime(2026, 11, 30, 22, 0), alarmAt: alarm, bed: bed),
          isTrue);
      expect(quiet(DateTime(2026, 11, 30, 21, 40), alarmAt: alarm, bed: bed),
          isFalse);
    });

    test('a tap far from bedtime is ignored', () {
      final nap = DateTime(2026, 11, 30, 14, 0);
      expect(quiet(DateTime(2026, 11, 30, 15, 0), alarmAt: alarm, bed: nap),
          isFalse);
    });

    test('up already: an alarm at noon does not bring it back', () {
      final noon = DateTime(2026, 12, 1, 12), eight = DateTime(2026, 12, 1, 8);
      expect(quiet(eight, alarmAt: noon, morning: alarm), isFalse);
      // The morning before says nothing about this night.
      expect(
          quiet(DateTime(2026, 12, 1, 3),
              alarmAt: alarm, morning: DateTime(2026, 11, 30, 6, 30)),
          isTrue);
    });

    test('the same with what the app has stored', () async {
      SharedPreferences.setMockInitialValues({SyncSchedule.kNightPause: true});
      await Prefs.reload();
      addTearDown(() async {
        SyncSchedule.nextAlarm = null;
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      final t = DateTime.now();
      DateTime at(int h) => DateTime(t.year, t.month, t.day - 2, h);
      SyncSchedule.nextAlarm = () => at(12);
      expect(SyncSchedule.quietNow(at(8)), isTrue, reason: 'nobody is up yet');
      expect(SyncSchedule.currentPause(at(8))?.end,
          at(12).subtract(const Duration(minutes: lead)));
      // The alarm at seven went off.
      RelayNight.noteMorning(at(7));
      expect(SyncSchedule.quietNow(at(8)), isFalse);
      expect(SyncSchedule.currentPause(at(8)), isNull);
      expect(SyncSchedule.quietNow(at(23)), isTrue, reason: 'the next night');
    });

    test('an alarm inside the lead means no pause, not a negative one', () {
      final early = DateTime(2026, 11, 30, 23, 30);
      expect(quiet(DateTime(2026, 11, 30, 23, 10), alarmAt: early), isFalse);
    });
  });

  group('the next pause, as the settings say it', () {
    tearDown(() => SyncSchedule.nextAlarm = SyncSchedule.alarmAfter = null);
    // Friday noon; by default the pause runs 23:00-06:00 and 90 min of lead.
    final friday = DateTime(2026, 12, 4, 12);

    test('tonight\'s alarm ends it', () {
      SyncSchedule.nextAlarm = () => DateTime(2026, 12, 5, 7);
      final n = SyncSchedule.nextPause(friday);
      expect(n.start, DateTime(2026, 12, 4, 23));
      expect(n.end, DateTime(2026, 12, 5, 5, 30));
      expect(n.byAlarm, isTrue);
    });
    test('Monday\'s alarm does not, on a Friday', () {
      SyncSchedule.nextAlarm = () => DateTime(2026, 12, 7, 7);
      final n = SyncSchedule.nextPause(friday);
      expect(n.end, DateTime(2026, 12, 5, 6));
      expect(n.byAlarm, isFalse);
    });
    test('one still due today does not hide tonight\'s', () {
      // The band holds the next one only; the rest is in the app.
      final set = [DateTime(2026, 12, 4, 14), DateTime(2026, 12, 5, 7)];
      SyncSchedule.nextAlarm = () => set.first;
      SyncSchedule.alarmAfter =
          (t) => set.where((a) => a.isAfter(t)).firstOrNull;
      final n = SyncSchedule.nextPause(friday);
      expect(n.end, DateTime(2026, 12, 5, 5, 30));
      expect(n.byAlarm, isTrue);
    });
    test('without an alarm, and after this one has begun', () {
      final n = SyncSchedule.nextPause(DateTime(2026, 12, 4, 23, 30));
      expect(n.start, DateTime(2026, 12, 5, 23));
      expect(n.end, DateTime(2026, 12, 6, 6));
      expect(n.byAlarm, isFalse);
    });
  });

  group('BackfillPolicy with the sync schedule', () {
    test('defaults behave exactly like upstream', () {
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.periodic, 900, 0, 0,
            quiet: false, intervalSec: 900, syncOnOpen: true),
        isTrue,
      );
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.strap, 91, 0, 0,
            quiet: false, intervalSec: 900, syncOnOpen: true),
        isTrue,
      );
    });

    test('a longer interval holds periodic and strap triggers', () {
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.periodic, 1800, 0, 0,
            quiet: false, intervalSec: 3600, syncOnOpen: true),
        isFalse,
      );
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.periodic, 3600, 0, 0,
            quiet: false, intervalSec: 3600, syncOnOpen: true),
        isTrue,
      );
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.strap, 600, 0, 0,
            quiet: false, intervalSec: 3600, syncOnOpen: true),
        isFalse,
      );
    });

    test('night pause holds everything automatic, never a manual sync', () {
      for (final t in [
        BackfillTrigger.periodic,
        BackfillTrigger.strap,
        BackfillTrigger.connect,
        BackfillTrigger.foreground,
      ]) {
        expect(
          BackfillPolicy.shouldRun(t, 99999, 0, 0,
              quiet: true, intervalSec: 900, syncOnOpen: true),
          isFalse,
          reason: '$t',
        );
      }
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.manual, 1, 0, 0,
            quiet: true, intervalSec: 900, syncOnOpen: true),
        isTrue,
      );
    });

    test('sync on open off refuses only the foreground trigger', () {
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.foreground, 99999, 0, 0,
            quiet: false, intervalSec: 900, syncOnOpen: false),
        isFalse,
      );
      expect(
        BackfillPolicy.shouldRun(BackfillTrigger.periodic, 99999, 0, 0,
            quiet: false, intervalSec: 900, syncOnOpen: false),
        isTrue,
      );
    });
  });

  group('wake guard decision', () {
    final t0 = DateTime(2026, 12, 1, 6, 30);
    WakeStep step(int secondsIn,
            {int? lastBuzzIn, int? aboveSinceIn, bool dismissed = false}) =>
        wakeGuardStep(
          now: t0.add(Duration(seconds: secondsIn)),
          startedAt: t0,
          lastBuzzAt:
              lastBuzzIn == null ? null : t0.add(Duration(seconds: lastBuzzIn)),
          aboveSince: aboveSinceIn == null
              ? null
              : t0.add(Duration(seconds: aboveSinceIn)),
          hold: const Duration(seconds: 15),
          rebuzz: const Duration(seconds: 35),
          maxRun: const Duration(minutes: 20),
          phoneAlarmDismissed: dismissed,
        );

    test('waits, then buzzes again', () {
      expect(step(10), WakeStep.wait);
      expect(step(35), WakeStep.buzz);
      expect(step(50, lastBuzzIn: 35), WakeStep.wait);
      expect(step(70, lastBuzzIn: 35), WakeStep.buzz);
    });

    test('awake only once the pulse is held long enough', () {
      expect(step(40, lastBuzzIn: 35, aboveSinceIn: 30), WakeStep.wait);
      expect(step(45, lastBuzzIn: 35, aboveSinceIn: 30), WakeStep.awake);
    });

    test('dismissing the phone alarm ends it', () {
      expect(step(130, dismissed: true), WakeStep.dismissed);
    });

    test('gives up after the maximum', () {
      expect(step(20 * 60, lastBuzzIn: 20 * 60 - 1), WakeStep.timeout);
    });
  });

  group('night timeline', () {
    final base = sec(DateTime(2026, 11, 30, 23, 0));
    ({int t, String? stage}) p(int min, String? st) =>
        (t: base + min * 60, stage: st);

    test('in bed, asleep, a long wake, asleep again, awake, up', () {
      final hyp = [
        p(0, 'wake'),
        p(20, 'light'),
        p(120, 'deep'),
        p(200, 'wake'), // 200..230 awake: 30 min
        p(230, 'light'),
        p(400, 'rem'),
        p(460, 'wake'),
        p(480, 'wake'), // end
      ];
      final ev = nightEvents(
        hypnogram: hyp,
        windowStart: base,
        windowEnd: base + 490 * 60,
        inBedMark: base - 10 * 60,
      );
      expect(ev.map((e) => e.kind).toList(), [
        NightEventKind.inBed,
        NightEventKind.asleep,
        NightEventKind.awake,
        NightEventKind.asleepAgain,
        NightEventKind.awake,
        NightEventKind.up,
      ]);
      expect(ev.first.marked, isTrue);
      expect(ev[1].ts, base + 20 * 60);
      expect(ev[2].ts, base + 200 * 60);
      expect(ev[3].gapSec, 30 * 60);
      expect(ev[4].ts, base + 460 * 60);
      expect(ev[5].ts, base + 490 * 60);
    });

    test('short wake-ups and unobserved gaps are not listed', () {
      final hyp = [
        p(0, 'light'),
        p(60, 'wake'), // 3 min only
        p(63, 'light'),
        p(100, null), // 20 min not observed
        p(120, 'deep'),
        p(300, 'wake'),
      ];
      final ev = nightEvents(
        hypnogram: hyp,
        windowStart: base,
        windowEnd: base + 300 * 60,
      );
      expect(ev.map((e) => e.kind).toList(), [
        NightEventKind.inBed,
        NightEventKind.asleep,
        NightEventKind.awake,
        NightEventKind.up,
      ]);
      expect(ev.first.marked, isFalse);
    });

    test('no sleep, no events', () {
      expect(
        nightEvents(
          hypnogram: [p(0, 'wake'), p(60, 'wake')],
          windowStart: base,
          windowEnd: base + 3600,
        ),
        isEmpty,
      );
    });
  });

  group('bedtime marks', () {
    final onset = DateTime(2026, 11, 30, 23, 30);
    final wake = DateTime(2026, 12, 1, 7, 0);
    test('the newest tap before falling asleep belongs to the night', () {
      final marks = [
        DateTime(2026, 11, 30, 22, 40),
        DateTime(2026, 11, 30, 22, 55),
        DateTime(2026, 12, 1, 3, 0), // back to bed after the bathroom
      ];
      expect(markForNight(marks, onset, wake), DateTime(2026, 11, 30, 22, 55));
    });
    test('a tap hours earlier is not this night\'s', () {
      expect(markForNight([DateTime(2026, 11, 30, 15, 0)], onset, wake),
          isNull);
    });
    test('latestMarkBefore respects its window', () {
      final now = DateTime(2026, 12, 1, 2, 0);
      expect(latestMarkBefore([DateTime(2026, 11, 30, 23, 0)], now),
          DateTime(2026, 11, 30, 23, 0));
      expect(latestMarkBefore([DateTime(2026, 11, 29, 23, 0)], now), isNull);
    });
  });

  group('Health Connect steps', () {
    final h = DateTime(2026, 11, 30, 10);
    final h1 = DateTime(2026, 11, 30, 11);
    test('prorates and takes the best single source', () {
      final records = [
        // Phone: 600 steps 09:30-10:30 -> 300 in the hour; 200 inside.
        (source: 'android', from: DateTime(2026, 11, 30, 9, 30),
            to: DateTime(2026, 11, 30, 10, 30), steps: 600.0),
        (source: 'android', from: DateTime(2026, 11, 30, 10, 40),
            to: DateTime(2026, 11, 30, 10, 50), steps: 200.0),
        // Another app counting the same walk: lower, must not be added.
        (source: 'other.app', from: h, to: h1, steps: 450.0),
        // Our own writes are never read back.
        (source: 'wtf.openstrap.openstrap_edge', from: h, to: h1,
            steps: 9999.0),
      ];
      expect(
        bestSourceSteps(records, h, h1,
            exclude: HealthConnectSteps.ownSources),
        500,
      );
    });
    test('no record is not a zero', () {
      expect(bestSourceSteps(const [], h, h1), isNull);
    });
  });

  group('wake-day steps', () {
    final mid = sec(DateTime(2026, 11, 30));
    int h(num hours) => mid + (hours * 3600).round();
    int? start(num now,
            {num? night, num? user, num? alarm, List<(int, int)>? active}) =>
        wakeDayStart(
          midnight: mid,
          now: h(now),
          nightEnd: night == null ? null : h(night),
          userWake: user == null ? null : h(user),
          alarm: alarm == null ? null : h(alarm),
          active: active ?? const [],
        );

    test('the analysed night starts the day', () {
      expect(start(9, night: 7), h(7));
      expect(start(9, night: -2), h(-2));
      // Not plausible as this day's wake-up.
      expect(start(9, night: -8), isNull);
      expect(start(21, night: 20), h(4));
    });
    test('midnight never does: until the wake-up the day has not started', () {
      expect(start(0.2), isNull);
      expect(start(0.75, active: [(h(-3), h(-2)), (h(0), h(0.75))]), isNull);
      // Still out at five.
      expect(
          start(5, active: [for (var i = -4; i < 5; i++) (h(i), h(i + 1))]),
          isNull);
    });
    test('what the user or the alarm says stands in for the analysis', () {
      expect(start(8, user: 7.2), h(7.2));
      expect(start(8, alarm: 6.5), h(6.5));
      expect(start(8, night: 7, user: 7.2, alarm: 6.5), h(7));
      // Yesterday evening's alarm is not this morning's.
      expect(start(8, alarm: -3), isNull);
    });
    test('else the long stretch without steps does', () {
      // Walk home 00-01, up at 08, desk from 09.
      final day = [(h(-2), h(-1)), (h(0), h(1)), (h(8), h(9))];
      expect(start(9, active: day), h(8));
      // A desk morning longer than the night is not the night.
      expect(
          start(16, active: [
            (h(0), h(1)), (h(6), h(7)), (h(14.5), h(15)), //
          ]),
          h(6));
      // A film before the walk home is not a night either.
      expect(start(1, active: [(h(-4), h(-3.5)), (h(0.5), h(1))]), isNull);
      // Nothing to go by at all, in the afternoon.
      expect(start(16), h(4));
    });
    test('a span goes to the side its midpoint is on', () {
      final wake = mid + 7 * 3600 + 20 * 60; // 07:20
      // 07:00-08:00: midpoint 07:30 -> the new day.
      expect(spanInWindow(mid + 7 * 3600, mid + 8 * 3600, wake, wake + 86400),
          isTrue);
      // 06:00-07:00: midpoint 06:30 -> not the new day.
      expect(spanInWindow(mid + 6 * 3600, mid + 7 * 3600, wake, wake + 86400),
          isFalse);
    });
    test('reads the wake from a stored window or the payload', () {
      expect(sleepOffsetSecOf('{"offset_ms": 1700000000000}', null),
          1700000000);
      expect(sleepOffsetSecOf(null, '{"sleep": {"wake_ts": 1700000123}}'),
          1700000123);
      expect(sleepOffsetSecOf(null, null), isNull);
    });
  });

  test('sync schedule defaults are upstream\'s', () {
    expect(SyncSchedule.intervalMin, SyncSchedule.defaultIntervalMin);
    expect(SyncSchedule.syncOnOpen, isTrue);
    expect(SyncSchedule.nightPause, isFalse);
    expect(SyncSchedule.quietNow(), isFalse);
  });
}

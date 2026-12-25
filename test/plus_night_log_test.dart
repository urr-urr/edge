// Fork: the user's own account of a night counts in its analysis.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derive_prepare.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/ui2/screens/night_edit.dart';
import 'package:openstrap_edge/ui2/screens/night_timeline.dart';

void main() {
  // A night of 100 seconds starting at t=1000: 10 s awake, 80 s light/deep,
  // 10 s awake.
  SleepSessionCandidate night() => SleepSessionCandidate(
        dayId: '2026-12-01',
        confidence: 0.8,
        flags: const [],
        sleepJson: const {
          'tst_sec': 80,
          'light_sec': 50,
          'deep_sec': 30,
          'rem_sec': 0,
          'nrem_sec': 80,
          'wake_sec': 20,
          'unobserved_sec': 0,
          'waso_sec': 0,
          'in_bed_sec': 100,
          'efficiency_pct': 80.0,
          'sustained_awakenings': 0,
          'awakening_min_sec': 5,
          'longest_sleep_run_sec': 80,
        },
        hypnoStages: [
          for (var i = 0; i < 100; i++)
            i < 10 || i >= 90 ? 'wake' : (i < 60 ? 'light' : 'deep'),
        ],
        sleepOnsetSec: 1000,
        sleepOffsetSec: 1100,
        sleepSource: 'manual',
      );

  group('applyUserWake', () {
    test('a user awakening becomes wake and the night is recounted', () {
      final c = applyUserWake(night(), [(1040, 1050)]);
      expect(c.sleepJson['tst_sec'], 70);
      expect(c.sleepJson['light_sec'], 40);
      expect(c.sleepJson['deep_sec'], 30);
      expect(c.sleepJson['wake_sec'], 30);
      expect(c.sleepJson['waso_sec'], 10);
      expect(c.sleepJson['sustained_awakenings'], 1);
      expect(c.sleepJson['longest_sleep_run_sec'], 40);
      expect(c.sleepJson['efficiency_pct'], closeTo(70.0, 1e-9));
      expect(c.sleepJson['user_wake_sec'], 10);
      expect(c.sleepJson['user_edited'], isTrue);
      expect(c.hypnoStages[45], 'wake');
      expect(c.hypnoStages[55], 'light');
    });

    test('spans outside the window are clipped, not wrapped', () {
      final c = applyUserWake(night(), [(900, 1012), (1095, 1300)]);
      expect(c.sleepJson['tst_sec'], 78);
      expect(c.hypnoStages.length, 100);
    });

    test('nothing to change leaves the candidate untouched', () {
      final n = night();
      expect(identical(applyUserWake(n, [(1000, 1010)]), n), isTrue);
      expect(identical(applyUserWake(n, const []), n), isTrue);
    });

    test('the band\'s wake is never turned into sleep', () {
      final c = applyUserWake(night(), [(1040, 1045)]);
      expect(c.hypnoStages.sublist(0, 10).every((s) => s == 'wake'), isTrue);
    });
  });

  group('NightRecord', () {
    test('forcedWake: latency, awakenings, lying in', () {
      const r = NightRecord(
        inBed: 100,
        asleep: 130,
        wakes: [(200, 260)],
        tileWakes: [(300, 320)],
        awake: 400,
        up: 450,
      );
      expect(r.forcedWake(), [(100, 130), (200, 260), (300, 320), (400, 450)]);
      // Once edited, the user's list is the whole truth.
      expect(
        NightRecord(
          inBed: 100,
          asleep: 130,
          wakes: const [(200, 260)],
          tileWakes: const [(300, 320)],
          awake: 400,
          up: 450,
          edited: true,
        ).forcedWake(),
        [(100, 130), (200, 260), (400, 450)],
      );
    });

    test('json round-trip', () {
      const r = NightRecord(inBed: 1, asleep: 2, wakes: [(3, 4)], edited: true);
      final back = NightRecord.fromJson(r.toJson());
      expect(back.inBed, 1);
      expect(back.asleep, 2);
      expect(back.wakes, [(3, 4)]);
      expect(back.edited, isTrue);
    });

    test('consistency check', () {
      expect(nightRecordProblem(const NightRecord(inBed: 10, asleep: 5)),
          NightProblem.order);
      expect(
          nightRecordProblem(
              const NightRecord(asleep: 10, awake: 100, wakes: [(50, 40)])),
          NightProblem.wakeEmpty);
      expect(
          nightRecordProblem(
              const NightRecord(asleep: 10, awake: 100, wakes: [(5, 40)])),
          NightProblem.wakeOutside);
      expect(
          nightRecordProblem(const NightRecord(
              inBed: 1, asleep: 10, awake: 100, up: 120, wakes: [(20, 40)])),
          isNull);
    });
  });

  test('tile marks pair into awakenings; an open one waits', () {
    expect(
      pairTileMarks([(100, true), (160, false), (300, true), (310, true),
          (400, false), (500, true)]),
      [(100, 160), (300, 400)],
    );
    expect(pairTileMarks([(500, true)], openEnd: 600), [(500, 600)]);
  });

  test('an awake the tile itself dropped as stale is not closed hours later',
      () {
    // 01:00 awake, never tapped back. The tile shows "not awake" again after
    // four hours, so the tap at 05:30 records a NEW awakening, closed 05:45.
    const h = 3600;
    expect(
      pairTileMarks([(1 * h, true), (5 * h + 1800, true),
          (5 * h + 2700, false)]),
      [(5 * h + 1800, 5 * h + 2700)],
    );
    // Same when the late tap is an "asleep again": the open one has no end.
    expect(pairTileMarks([(1 * h, true), (5 * h + 60, false)]), isEmpty);
    // Just under the tile's four hours it still closes.
    expect(
      pairTileMarks([(1 * h, true), (1 * h + kNightWakeTileStaleSec - 1, false)]),
      [(1 * h, 1 * h + kNightWakeTileStaleSec - 1)],
    );
  });

  test('night times anchor evenings to the day before', () {
    final bed = anchorNightTime('2026-12-01', 23, 15)!;
    final wake = anchorNightTime('2026-12-01', 6, 40)!;
    expect(DateTime.fromMillisecondsSinceEpoch(bed * 1000),
        DateTime(2026, 11, 30, 23, 15));
    expect(DateTime.fromMillisecondsSinceEpoch(wake * 1000),
        DateTime(2026, 12, 1, 6, 40));
    // Slept until the afternoon: the night still ends on its own day.
    final late = anchorNightTime('2026-12-01', 15, 30, end: true)!;
    expect(DateTime.fromMillisecondsSinceEpoch(late * 1000),
        DateTime(2026, 12, 1, 15, 30));
  });

  test('marks belong to the night ending that morning', () {
    expect(nightDayOf(DateTime(2026, 11, 30, 23, 30)), '2026-12-01');
    expect(nightDayOf(DateTime(2026, 12, 1, 3, 0)), '2026-12-01');
    expect(nightDayOf(DateTime(2026, 12, 1, 11, 0)), '2026-12-01');
  });

  test('the editor starts from the events on screen plus tile awakenings', () {
    final r = recordFromEvents(const [
      NightEvent(NightEventKind.inBed, 100, marked: true),
      NightEvent(NightEventKind.asleep, 130),
      NightEvent(NightEventKind.awake, 200),
      NightEvent(NightEventKind.asleepAgain, 260, gapSec: 60),
      NightEvent(NightEventKind.awake, 400),
      NightEvent(NightEventKind.up, 450),
    ], tileWakes: const [(210, 230), (300, 320)]);
    expect(r.inBed, 100);
    expect(r.asleep, 130);
    expect(r.awake, 400);
    expect(r.up, 450);
    // The tile span inside the band's awakening is not doubled.
    expect(r.wakes, [(200, 260), (300, 320)]);
    expect(recordEvents(r.copyWith(edited: true)).length, 8);
  });
}

// Fork: days tagged "sick" in the journal are left out of what compares the
// user's days, and a streak pauses on them.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/action_effects.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/sick_days.dart';
import 'package:openstrap_edge/ui2/streak/streak_loader.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _day(int i) => dayLabelOf(DateTime(2026, 9, 1 + i));

class _Starts extends LocalRepository {
  _Starts(this.days, this.sick);
  final List<DateTime> days;
  final Set<String>? sick;

  @override
  Future<List<({int startTs, int? minutes})>> workoutStartsForStreak() async =>
      [
        for (final d in days)
          (startTs: d.millisecondsSinceEpoch ~/ 1000, minutes: 40),
      ];

  @override
  Future<Set<String>> sickDays() async => sick ?? (throw StateError('no'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('which days', () {
    test('the journal tag, whatever else the entry says', () {
      expect(
        sickDaysIn([
          {'date': '2026-12-01', 'tags_json': '["meds","sick"]'},
          {'date': '2026-12-02', 'tags_json': '["homesick"]'},
          {'date': '2026-12-03', 'tags_json': '[]'},
          {'date': '2026-12-04', 'tags_json': null},
          {'date': '2026-12-05', 'tags_json': 'sick, but not a list'},
          {'date': '2026-12-06', 'tags_json': '{"sick":true}'},
          {'date': null, 'tags_json': '["sick"]'},
        ]),
        {'2026-12-01'},
      );
    });

    test('and the nights around them, each by the day it ends on', () {
      expect(sickNightsOf({'2026-12-30', '2026-12-31'}),
          {'2026-12-30', '2026-12-31', '2027-01-01'});
      // Over the change to summer time.
      expect(sickNightsOf({'2026-03-28'}), {'2026-03-28', '2026-03-29'});
    });
  });

  group('what leads to what', () {
    // Eighty days, trained on every other one. Training does nothing to the
    // HRV. In a flu of ten days nothing is trained and the HRV is far down.
    final rnd = math.Random(11);
    final flu = {for (var i = 40; i < 50; i++) _day(i)};
    final trained = <String>{}, not = <String>{};
    final hrv = <String, double>{}, mood = <String, double>{};
    for (var i = 0; i < 80; i++) {
      final sick = flu.contains(_day(i));
      (i.isEven && !sick ? trained : not).add(_day(i));
      final night = sick || flu.contains(_day(i - 1));
      hrv[_day(i)] = (night ? 24 : 55) + rnd.nextDouble() * 8;
      mood[_day(i)] = sick ? 1 : 3 + rnd.nextInt(2).toDouble();
    }
    final actions = [
      EffectAction(
        id: 'workout',
        kind: EffectActionKind.workout,
        label: 'workout',
        withDays: trained,
        withoutDays: not,
      ),
      EffectAction(
        id: 'tag:sick',
        kind: EffectActionKind.tag,
        label: 'sick',
        withDays: flu,
        withoutDays: {for (var i = 50; i < 80; i++) _day(i)},
      ),
    ];
    final outcomes = [
      EffectOutcome(id: 'rmssd', byDay: hrv, higherBetter: true, night: true),
      EffectOutcome(id: 'j:mood', byDay: mood, higherBetter: true),
    ];
    final now = DateTime.parse('${_day(79)} 12:00:00');
    ActionEffects of(ActionEffectsData d, String id) =>
        d.table(90, now: now).firstWhere((a) => a.action.id == id);
    final plain = ActionEffectsData(actions, outcomes);
    final well = ActionEffectsData(actions, outcomes, sickDays: flu);

    test('a flu does not make the training look good', () {
      // Counted in, every night of the flu is a night "without training".
      final fooled = of(plain, 'workout').outcomes[0].nextDay;
      expect(fooled.evidence, EffectEvidence.clear);
      expect(fooled.delta!, greaterThan(4));

      final workout = of(well, 'workout');
      final night = workout.outcomes[0].nextDay;
      expect(night.evidence, isNot(EffectEvidence.clear));
      expect(night.delta!.abs(), lessThan(2));
      // No day of the flu, nor the evening before it: its night was the first
      // sick one. The evening after the flu is back in.
      expect(workout.action.withoutDays.intersection(flu), isEmpty);
      expect(night.nWith + night.nWithout, 80 - 10 - 1 - 1 /* the last day */);
      expect(workout.outcomes[1].sameDay!.nWithout, not.length - flu.length);
    });

    test('the tag itself keeps them: they are what it is about', () {
      final sick = of(well, 'tag:sick');
      expect(sick.action.withDays, flu);
      expect(sick.outcomes[0].nextDay.nWith, 10);
      expect(sick.outcomes[0].nextDay.delta!, lessThan(-20));
      expect(sick.outcomes[1].sameDay!.meanWith, 1);
    });

    test('and the page can say how many, for the range on screen', () {
      expect(well.sickDaysLeftOut(90, now: now), 10);
      expect(well.sickDaysLeftOut(35, now: now), 5);
      expect(well.sickDaysLeftOut(30, now: now), 0);
      expect(plain.sickDaysLeftOut(90, now: now), 0);
    });
  });

  group('the activity streak', () {
    final now = DateTime(2026, 12, 22, 12);
    DateTime at(int back) => DateTime(2026, 12, 22 - back, 7);
    String day(int back) => dayLabelOf(at(back));

    test('waits out a week in bed', () async {
      // Trained up to eight days ago, ill for a week, trained yesterday.
      final days = [at(1), for (var i = 9; i < 14; i++) at(i)];
      final sick = {for (var i = 2; i < 9; i++) day(i)};
      final d = (await loadStreak(_Starts(days, sick), now: now))!;
      expect(d.days, 6);
      expect(d.best, 6);
      expect(d.pausedToday, isFalse);
      // The days it stands on are fewer by the sick ones.
      expect(d.offDays, 7);
      expect(d.windowDays + d.offDays, 25 * 7 + now.weekday);

      final without = (await loadStreak(_Starts(days, const {}), now: now))!;
      expect(without.days, 1);
      expect(without.offDays, 0);
    });

    test('a workout on a sick day counts', () async {
      final d = (await loadStreak(
          _Starts([at(1), at(2), at(3)], {day(2)}), now: now))!;
      expect(d.days, 3);
      expect(d.offDays, 0);
    });

    test('a sick day beside a missed one does not make two', () async {
      // Missed four days ago, ill three days ago: one miss, and it is kept.
      final d = (await loadStreak(
          _Starts([at(1), at(2), at(5), at(6)], {day(3)}), now: now))!;
      expect(d.days, 4);
      expect(d.keptDays, {day(4)});
    });

    test('ill today: nothing is open', () async {
      final d = (await loadStreak(
          _Starts([at(1), at(2)], {day(0)}), now: now))!;
      expect(d.days, 2);
      expect(d.pausedToday, isTrue);
      expect(d.doneToday, isFalse);
    });

    test('without the journal it is the plain streak, not none', () async {
      final d = await loadStreak(_Starts([at(1), at(2)], null), now: now);
      expect(d?.days, 2);
    });
  });

  group('with a store', () {
    late Directory dir;
    final repo = LocalRepositoryImpl(getProfileMap: () => const {});
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('plus_sick_');
      LocalDb.dbName = p.join(dir.path, 'plus_sick_days_test.db');
    });
    setUp(() async {
      final db = await LocalDb.instance;
      for (final t in ['journal', 'journal_metric', 'metric_series']) {
        await db.delete(t);
      }
    });
    tearDownAll(() async {
      await LocalDb.close();
      // Windows can still hold a just-closed SQLite file for a moment.
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('they are read from the journal, and saving one tells the screens',
        () async {
      await repo.postJournal('2026-12-01', ['sick', 'meds'], 'flu');
      await repo.postJournal('2026-12-02', ['homesick'], '');
      final seen = journalFieldsRevision.value;
      await repo.postJournal('2026-12-03', ['sick'], '');
      expect(journalFieldsRevision.value, greaterThan(seen));
      expect(await repo.sickDays(), {'2026-12-01', '2026-12-03'});
    });

    test('what you log is not compared on them, "sick" itself is', () async {
      // Walks every other day do nothing for the HRV. Ten sick days without a
      // walk are far down, and so is the night after the last of them.
      final rnd = math.Random(2);
      for (var i = 0; i < 70; i++) {
        final sick = i >= 30 && i < 40;
        await LocalDb.putMetricSeriesValue(_day(i), 'rmssd',
            (sick || i == 40 ? 24 : 55) + rnd.nextDouble() * 6);
        await LocalDb.putJournalMetrics(_day(i),
            {'walk': JournalMetricValue(i.isEven && !sick ? 1 : 0)});
        await LocalDb.putJournal(
            _day(i),
            sick
                ? '["sick"]'
                : i.isEven
                    ? '["social"]'
                    : '[]',
            '');
      }
      Future<(List<dynamic>, List<dynamic>, int)> read() async {
        final j = await repo.getJournalInsights(range: 'all');
        return (
          [
            for (final r in j['numeric_insights'] as List)
              if (r['field'] == 'walk') r,
          ],
          [for (final r in j['insights'] as List) r['tag']],
          j['sick_days_left_out'] as int,
        );
      }

      final (walk, tags, left) = await read();
      expect(walk, isEmpty, reason: 'the flu is not what the walk did');
      expect(tags, ['sick'], reason: 'and not what going out did');
      expect(left, 10);

      // The same days with the tag taken off: that is what they would claim.
      final db = await LocalDb.instance;
      await db.update('journal', {'tags_json': '[]'},
          where: "tags_json LIKE '%sick%'");
      final (fooled, others, none) = await read();
      expect(fooled, isNotEmpty);
      expect(others, contains('social'));
      expect(none, 0);
    });

    test('a sick day is not the weekday it fell on', () async {
      // Ill on ten Tuesdays of sixteen; 2026-09-01 is a Tuesday. The weekdays
      // are compared by their middle value, so it takes that many to move one.
      final rnd = math.Random(4);
      bool ill(int i) => i % 7 == 0 && i < 10 * 7;
      for (var i = 0; i < 16 * 7; i++) {
        await LocalDb.putMetricSeriesValue(_day(i), 'readiness',
            (ill(i) ? 8 : 66) + rnd.nextDouble() * 6);
      }
      final before = await repo.getWeekdayEffect();
      expect(before['present'], isTrue);
      expect(before['meaningful'], isTrue);
      expect(before['peak_weekday'], DateTime.tuesday);

      for (var i = 0; i < 16 * 7; i++) {
        if (ill(i)) await LocalDb.putJournal(_day(i), '["sick"]', '');
      }
      final after = await repo.getWeekdayEffect();
      expect(after['present'], isTrue);
      expect(after['meaningful'], isNot(isTrue));
    });
  });
}

// What leads to what: per action, the outcomes on days with vs without it,
// the same day and the day after, with an honest evidence label.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/action_effects.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/med_store.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/screens/action_effects.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _day(int i) => dayLabelOf(DateTime(2026, 9, 1 + i));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _loadGroup();

  group('statistics', () {
    test('Welch p matches the textbook value', () {
      // t = -2, df = 8 → two-sided p ≈ 0.0805.
      expect(welchP([1, 2, 3, 4, 5], [3, 4, 5, 6, 7]), closeTo(0.0805, 0.001));
      expect(studentTwoSidedP(2.228, 10), closeTo(0.05, 0.001));
      expect(studentTwoSidedP(0, 10), closeTo(1, 1e-9));
    });

    test('flat groups: equal is no difference, unequal is what the counts allow',
        () {
      expect(welchP([2, 2, 2], [2, 2, 2]), 1);
      // One of the 20 ways to deal six days out, on either side.
      expect(welchP([2, 2, 2], [3, 3, 3]), closeTo(0.1, 1e-6));
      expect(welchP(List.filled(8, 2), List.filled(8, 3)), lessThan(0.001));
    });

    test('Benjamini–Hochberg in input order, monotone', () {
      final q = benjaminiHochberg([0.01, 0.04, 0.03, 0.2]);
      expect(q[0], closeTo(0.04, 1e-9));
      expect(q[1], closeTo(0.0533, 1e-3));
      expect(q[2], closeTo(0.0533, 1e-3));
      expect(q[3], closeTo(0.2, 1e-9));
    });
  });

  group('building actions', () {
    test('a dose with enough zero days: with against without', () {
      final a = splitAction(
        id: 'dose:alcohol_units',
        kind: EffectActionKind.dose,
        label: 'alcohol_units',
        byDay: {for (var i = 0; i < 8; i++) _day(i): i.isEven ? 0 : 2},
      )!;
      expect(a.threshold, isNull);
      expect(a.withDays.length, 4);
      expect(a.withoutDays.length, 4);
    });

    test('otherwise: more than the median', () {
      final a = splitAction(
        id: 'steps',
        kind: EffectActionKind.steps,
        label: 'steps',
        byDay: {for (var i = 0; i < 8; i++) _day(i): 5000.0 + i * 1000},
      )!;
      expect(a.threshold, 8500);
      expect(a.withDays, {_day(4), _day(5), _day(6), _day(7)});
      expect(a.withoutDays, {_day(0), _day(1), _day(2), _day(3)});
    });

    test('a habit counts as "without" only on check-in days after its first',
        () {
      final a = presenceAction(
        id: 'habit:x',
        kind: EffectActionKind.habit,
        label: 'Meditation',
        done: {_day(3), _day(5)},
        tracked: {_day(0), _day(1), _day(3), _day(4), _day(5), _day(6)},
      )!;
      expect(a.withoutDays, {_day(4), _day(6)});
      expect(presenceAction(
          id: 'h', kind: EffectActionKind.habit, label: 'h',
          done: const {}, tracked: {_day(0)}), isNull);
    });
  });

  group('a long night', () {
    // Sixty nights around seven hours, every fourth over 8:30 h. Recovery is
    // better after a long one, the same morning; the next night knows nothing
    // of it.
    final rnd = math.Random(9);
    final asleep = <String, double>{}, recovery = <String, double>{};
    final mood = <String, double>{}, deep = <String, double>{};
    for (var i = 0; i < 60; i++) {
      final long = i % 4 == 0;
      asleep[_day(i)] = (long ? 520 : 400) + rnd.nextDouble() * 20;
      recovery[_day(i)] = (long ? 75 : 55) + rnd.nextDouble() * 8;
      deep[_day(i)] = (long ? 110 : 80) + rnd.nextDouble() * 10;
      mood[_day(i)] = 3 + rnd.nextInt(2).toDouble();
    }
    final outcomes = [
      EffectOutcome(id: 'readiness', byDay: recovery, higherBetter: true, night: true),
      EffectOutcome(id: 'tst_min', byDay: asleep, higherBetter: true, night: true, unit: 'min'),
      EffectOutcome(id: 'deep_min', byDay: deep, higherBetter: true, night: true, unit: 'min'),
      EffectOutcome(id: 'j:mood', byDay: mood, higherBetter: true, decimals: 1),
    ];
    final now = DateTime.parse('${_day(59)} 12:00:00');

    test('over the average and over 8:30 h, at it is not over it', () {
      final a = sleepActions({_day(0): 400, _day(1): 440, _day(2): 510, _day(3): 530});
      expect([for (final x in a) x.id], [kSleepOverAverageId, kSleepOverLongId]);
      expect(a[0].threshold, 470);
      expect(a[0].withDays, {_day(2), _day(3)});
      expect(a[1].threshold, 510);
      expect(a[1].withDays, {_day(3)});
      expect(a[1].withoutDays, {_day(0), _day(1), _day(2)});
      expect(sleepActions(const {}), isEmpty);
    });

    test('its own readings are compared, its own parts are not', () {
      final long = ActionEffectsData(const [], outcomes)
          .table(90, now: now)
          .firstWhere((a) => a.action.id == kSleepOverLongId);
      expect(long.action.withDays, hasLength(15));
      final of = {for (final o in long.outcomes) o.outcome.id: o};
      expect(of['readiness']!.sameDay!.evidence, EffectEvidence.clear);
      expect(of['readiness']!.sameDay!.delta!, greaterThan(15));
      expect(of['readiness']!.nextDay.nWith, 15);
      // A long night has more deep sleep because it is long.
      expect(of['tst_min']!.sameDay, isNull);
      expect(of['deep_min']!.sameDay, isNull);
      expect(of['deep_min']!.nextDay.nWith, 15);
      // The day woken into, and the one after it.
      expect(of['j:mood']!.sameDay, isNotNull);
    });

    test('the average is the range\'s own, without the sick nights', () {
      final data = ActionEffectsData(const [], outcomes,
          sickDays: {_day(56), _day(57)});
      double average(int days, {DateTime? at}) => data
          .table(days, now: at ?? now)
          .firstWhere((a) => a.action.id == kSleepOverAverageId)
          .action
          .threshold!;
      double mean(Iterable<int> nights) =>
          nights.map((i) => asleep[_day(i)]!).reduce((a, b) => a + b) /
          nights.length;
      // The 56th, 57th and 58th belong to the two days in bed.
      expect(average(10), closeTo(mean([50, 51, 52, 53, 54, 55, 59]), 1e-9));
      expect(average(90),
          closeTo(mean([for (var i = 0; i < 56; i++) i, 59]), 1e-9));
    });

    testWidgets('says so in both languages, with its own columns', (t) async {
      for (final (lang, average, long, columns, detail) in [
        ('en', 'Slept longer than your average', 'Slept longer than 8:30\u00A0h',
            ['SAME NIGHT', 'NEXT NIGHT', 'DAY AFTER', '2ND DAY'],
            'part of that very sleep'),
        ('de', 'Länger geschlafen als dein Schnitt',
            'Länger als 8:30\u00A0h geschlafen',
            ['SELBE NACHT', 'NACHT DANACH', 'TAG DANACH', '2. TAG'],
            'ein Teil genau dieses Schlafs'),
      ]) {
        t.view.physicalSize = const Size(390 * 3, 3200 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          home: ActionEffectsScreen(data: _FixedData(const [], outcomes, now)),
        ));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.textContaining(average), findsOneWidget);
        expect(find.text(long), findsOneWidget);
        for (final column in columns) {
          expect(find.text(column), findsNWidgets(2), reason: column);
        }
        // Deep sleep: only the night after, and why.
        await t.tap(find.text(lang == 'de' ? 'Tiefschlaf' : 'Deep sleep').first);
        await t.pumpAndSettle();
        expect(find.textContaining(detail), findsOneWidget);
      }
    });
  });

  group('the table', () {
    // Alcohol on random days; HRV is lower the NEXT day, not the same day.
    final rnd = math.Random(7);
    final alcohol = <String>{}, sober = <String>{};
    final hrv = <String, double>{};
    final noise = <String, double>{};
    final drank = [for (var i = 0; i < 60; i++) rnd.nextBool()];
    for (var i = 0; i < 60; i++) {
      (drank[i] ? alcohol : sober).add(_day(i));
    }
    for (var i = 0; i < 61; i++) {
      final drankBefore = i > 0 && drank[i - 1];
      hrv[_day(i)] = (drankBefore ? 40.0 : 55.0) + rnd.nextDouble() * 4;
      noise[_day(i)] = 50 + rnd.nextDouble() * 10;
    }
    final drink = EffectAction(
      id: 'tag:alcohol',
      kind: EffectActionKind.tag,
      label: 'alcohol',
      withDays: alcohol,
      withoutDays: sober,
    );
    final rare = EffectAction(
      id: 'tag:sauna',
      kind: EffectActionKind.tag,
      label: 'sauna',
      withDays: {_day(0), _day(10)},
      withoutDays: {for (var i = 1; i < 30; i++) _day(i)}..remove(_day(10)),
    );
    final outcomes = [
      EffectOutcome(id: 'rmssd', byDay: hrv, higherBetter: true, night: true, unit: 'ms', decimals: 1),
      EffectOutcome(id: 'j:mood', byDay: noise, higherBetter: true, decimals: 1),
    ];
    final table = computeActionEffects([drink, rare], outcomes);

    test('the night after shows it; the night before is not compared', () {
      final hrvCells = table[0].outcomes[0];
      expect(hrvCells.nextDay.evidence, EffectEvidence.clear);
      expect(hrvCells.nextDay.delta!, lessThan(-10));
      // A night outcome on the same day is the night BEFORE the action.
      expect(hrvCells.sameDay, isNull);
      expect(hrvCells.cells, hasLength(1));
    });

    test('a day outcome keeps both days', () {
      final mood = table[0].outcomes[1];
      expect(mood.sameDay, isNotNull);
      expect(mood.cells, hasLength(2));
    });

    test('noise is not a finding', () {
      final mood = table[0].outcomes[1];
      expect(mood.sameDay!.evidence, isNot(EffectEvidence.clear));
      expect(mood.nextDay.evidence, isNot(EffectEvidence.clear));
    });

    test('two days are too few to say anything', () {
      expect(table[1].outcomes[0].nextDay.evidence, EffectEvidence.tooFew);
      expect(table[1].outcomes[1].sameDay!.evidence, EffectEvidence.tooFew);
      expect(table[1].comparable, isFalse);
    });

    test('a range drops the days before it', () {
      final data = ActionEffectsData([drink], outcomes);
      final cut = data.table(10, now: DateTime.parse('${_day(59)} 12:00:00'));
      expect(cut.single.action.withDays,
          {for (var i = 50; i < 60; i++) if (drank[i]) _day(i)});
    });

    testWidgets('night values: next night only; day values: both days',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ActionEffectsScreen(
          data: _FixedData([drink, rare], outcomes, DateTime.parse('${_day(60)} 12:00:00')),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('What leads to what'), findsOneWidget);
      expect(find.text('Alcohol'), findsOneWidget);
      expect(find.text('NEXT NIGHT'), findsOneWidget);
      expect(find.text('SAME DAY'), findsOneWidget);
      expect(find.text('DAY AFTER'), findsOneWidget);
      expect(find.text('HRV'), findsOneWidget);
      expect(find.text('Mood'), findsOneWidget);
      // HRV sits under "next night" with ONE value, Mood under both days.
      final hrvY = t.getCenter(find.text('HRV')).dy;
      final moodY = t.getCenter(find.text('Mood')).dy;
      expect(t.getCenter(find.text('NEXT NIGHT')).dy, lessThan(hrvY));
      expect(t.getCenter(find.text('SAME DAY')).dy, greaterThan(hrvY));
      expect(t.getCenter(find.text('SAME DAY')).dy, lessThan(moodY));
      expect(find.textContaining('●'), findsWidgets);
      // Sauna has two days: listed under "too few", no card.
      expect(find.textContaining('Sauna · 2 days with'), findsOneWidget);
      await t.tap(find.text('HRV'));
      await t.pumpAndSettle();
      expect(find.text('Alcohol → HRV'), findsOneWidget);
      expect(find.textContaining('A clear difference'), findsOneWidget);
      expect(find.textContaining('The night that follows'), findsOneWidget);
    });
  });
}

void _loadGroup() {
  group('reading it from the store', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_plus_action_effects_test.db';
    });
    Future<void> wipe() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(
          p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    }

    setUp(wipe);
    tearDownAll(wipe);

    test('habits, medication, a dose, ratings and nights', () async {
      final now = DateTime.now();
      String d(int back) => dayLabelOf(DateTime(now.year, now.month, now.day - back));
      // Exactly what the Habits tab's "Add a habit" stores: a custom RATING
      // with a ceiling of one.
      await LocalDb.putJournalFieldDef(const JournalFieldSpec(
        key: 'meditation',
        label: 'Meditation',
        kind: JournalFieldKind.rating,
        unit: '',
        max: 1,
        step: 1,
        custom: true,
      ));
      final db = await LocalDb.instance;
      await MedDb.putDef(
          db,
          MedDef(
            key: 'custom_magnesium',
            label: 'Magnesium',
            createdAt: DateTime(now.year, now.month, now.day - 20)
                .millisecondsSinceEpoch,
          ));
      for (var i = 1; i <= 20; i++) {
        final meditated = i % 3 == 0;
        // Days 7 and 8 back: nothing entered at all.
        if (i != 7 && i != 8) {
          await LocalDb.putJournalMetrics(d(i), {
            'mood': JournalMetricValue(meditated ? 4 : 3),
            if (meditated) 'meditation': const JournalMetricValue(1),
            'caffeine_mg': JournalMetricValue(i.isEven ? 0 : 200),
          });
        }
        await LocalDb.putMetricSeriesValue(d(i), 'rmssd', 50.0 + i);
        if (i % 4 == 0) {
          await MedDb.mark(db,
              medKey: 'custom_magnesium', date: d(i), slotMin: 480, taken: true);
        }
      }

      final data = await ActionEffectsData.load(days: 30, now: now);
      final ids = {for (final a in data.actions) a.id};
      expect(ids, containsAll(['habit:meditation', 'dose:caffeine_mg', 'med:custom_magnesium']));
      final habit = data.actions.firstWhere((a) => a.id == 'habit:meditation');
      expect(habit.kind, EffectActionKind.habit);
      expect(habit.withDays.length, 6);
      // Every day from the first tick (18 back) to yesterday that is not
      // ticked, the two days with no entry at all included; never today.
      expect(habit.withoutDays.length, 12);
      expect(habit.withoutDays, containsAll([d(7), d(8)]));
      expect(habit.withoutDays, isNot(contains(d(0))));
      final med = data.actions.firstWhere((a) => a.id == 'med:custom_magnesium');
      expect(med.withDays.length, 5);
      expect(med.withoutDays, isNot(contains(d(4))));
      expect(med.withoutDays, isNot(contains(d(0))));
      expect(med.withoutDays.length, 15);
      final out = {for (final o in data.outcomes) o.id};
      expect(out, containsAll(['rmssd', 'j:mood']));
      // The habit is a thing done, not an outcome.
      expect(out, isNot(contains('j:meditation')));
      expect(out, isNot(contains('j:caffeine_mg')));
      // And it reaches the table with something to compare.
      final row = data
          .table(30, now: now)
          .firstWhere((a) => a.action.id == 'habit:meditation');
      expect(row.comparable, isTrue);
      // The whole table builds.
      expect(data.table(30, now: now), hasLength(data.actions.length));
    });
  });
}

/// Pins "now" so the fixture's dates stay inside the range.
class _FixedData extends ActionEffectsData {
  _FixedData(super.actions, super.outcomes, this.at);
  final DateTime at;
  @override
  List<ActionEffects> table(int days, {DateTime? now}) =>
      super.table(days, now: at);
}

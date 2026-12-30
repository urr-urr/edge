// Fork: a day full of steps had next to no active calories. The phone banks its
// steps by the hour, so spread over the hour no minute ever looked like
// walking, and a walk that does not lift the heart rate over the calorie gate
// added nothing. An hour's total is counted in minutes of walking now.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' show Calories;
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/compute/step_cadence.dart';
import 'package:openstrap_edge/compute/substrate.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _profile =
    Profile(ageYears: 30, weightKg: 75, heightCm: 178, sex: 'm', restingHrManual: 55);

// Mifflin-St Jeor: 10·75 + 6.25·178 − 5·30 + 5 kcal a day.
const _basalPerMin = 1717.5 / 1440;

/// What a minute at 100 steps costs beyond rest, by Moore 2021:
/// (1.811 + 0.02014·100 + 7.427e-4·100²) / 3.5 = 3.215 MET.
const _walkMinute = 2.2149 * _basalPerMin;

const _h = 1767225600; // a whole hour

List<int> _phone(int from, int to, int steps) => [from, to, steps, kPhoneTotal];

/// [hours] of heart rate from [_h]: 75 bpm, and 130 in the minutes [hard].
({List<int> keys, List<double> hr}) _awake(int hours, {Set<int> hard = const {}}) => (
      keys: [for (var i = 0; i < hours * 60; i++) _h ~/ 60 + i],
      hr: [for (var i = 0; i < hours * 60; i++) hard.contains(i) ? 130.0 : 75.0],
    );

List<double> _walk(List<List<int>> spans, ({List<int> keys, List<double> hr}) w,
        {bool Function(int)? asleep,
        List<double?>? cadence,
        List<(int, int)> elsewhere = const []}) =>
    phoneWalkSpm(spans,
        minuteKeys: w.keys,
        hrPerMin: w.hr,
        cadence: cadence,
        gateHr: 108,
        asleep: asleep ?? (_) => false,
        elsewhere: elsewhere);

void main() {
  group('an hour of steps', () {
    test('is a minute of walking for every hundred', () {
      expect(_walk([_phone(_h, _h + 3600, 1234)], _awake(1)),
          List.filled(12, 100.0));
      expect(_walk([_phone(_h, _h + 3600, 99)], _awake(1)), isEmpty);
      expect(_walk([_phone(_h, _h + 3600, 0)], _awake(1)), isEmpty);
    });

    test('that does not fit was walked faster', () {
      expect(_walk([_phone(_h, _h + 3600, 7200)], _awake(1)),
          List.filled(60, 120.0));
    });

    test('leaves the minutes the heart rate bills their own steps', () {
      // Ten hard minutes take 1,600 of the 3,000.
      final day = _awake(1, hard: {for (var i = 20; i < 30; i++) i});
      expect(_walk([_phone(_h, _h + 3600, 3000)], day), hasLength(14));
      expect(_walk([_phone(_h, _h + 3600, 1500)], day), isEmpty);
    });

    test('was not walked asleep', () {
      // Up at ten to: the 2,000 steps fall into ten minutes.
      bool asleep(int t) => t < _h + 3000;
      expect(_walk([_phone(_h, _h + 3600, 2000)], _awake(1), asleep: asleep),
          List.filled(10, 200.0));
    });

    test('does not use a minute the band has measured itself', () {
      final cadence = [for (var i = 0; i < 60; i++) i < 30 ? 110.0 : null];
      expect(
          _walk([_phone(_h, _h + 3600, 6000)], _awake(1), cadence: cadence),
          List.filled(30, 200.0));
    });

    test('nor one of a workout with its own calories', () {
      expect(
          _walk([_phone(_h, _h + 3600, 5200)], _awake(1),
              elsewhere: [(_h, _h + 1800)]),
          List.filled(4, 100.0));
    });

    test('counts without a heart rate too', () {
      const none = (keys: <int>[], hr: <double>[]);
      expect(_walk([_phone(_h, _h + 3600, 1200)], none), hasLength(12));
    });

    test('told twice does not give more minutes than it has', () {
      final hour = _phone(_h, _h + 3600, 4000);
      expect(_walk([hour, hour], _awake(1)), hasLength(60));
    });

    test('is no measured pace, and a measured one is no total', () {
      final day = _awake(1);
      final total = _phone(_h, _h + 3600, 7200);
      final band = [_h, _h + 600, 1100];
      expect(cadenceSpmForMinutes(day.keys, [total]), everyElement(isNull));
      expect(_walk([band], day), isEmpty);
      expect(cadenceSpmForMinutes(day.keys, [band, total]).whereType<double>(),
          hasLength(10));
    });

    test('takes the slowest pace that has a price', () {
      expect(Calories.metFromCadenceSpm(kPhoneWalkSpm), closeTo(3.2149, 1e-3));
      expect(Calories.metFromCadenceSpm(kPhoneWalkSpm - .1), isNull);
    });
  });

  group('the day', () {
    // Sixteen hours up, twenty minutes of them hard, no sleep in the data.
    const hours = 16;
    final hard = {for (var i = 300; i < 320; i++) i};
    final ts = [for (var t = _h; t < _h + hours * 3600; t += 10) t];
    final sub = _substrate(ts, [
      for (final t in ts) hard.contains((t - _h) ~/ 60) ? 130 : 75,
    ]);
    // 19,000 steps: 1,200 in fifteen hours and 1,000 in the hard one.
    final steps = [
      for (var i = 0; i < hours; i++)
        _phone(_h + i * 3600, _h + (i + 1) * 3600, i == 5 ? 1000 : 1200),
    ];

    ({double active, double total, Map block}) day(List<List<int>> spans,
        {List<Map<String, dynamic>> sessions = const [], Substrate? on}) {
      final bundle = <String, dynamic>{}, scalars = <String, dynamic>{};
      DerivationEngine.applyDayActivity(
        bundle: bundle,
        scalars: scalars,
        daySub: on ?? sub,
        profile: _profile,
        sleepOnsetSec: 0,
        sleepOffsetSec: 0,
        dayStartSec: _h,
        dayCalendarEndSec: _h + 86400,
        dataNowSec: _h + hours * 3600,
        stepSpans: spans,
        sessions: sessions,
      );
      return (
        active: scalars['calories'] as double,
        total: scalars['calories_total'] as double,
        block: bundle['calories_total'] as Map,
      );
    }

    test('counts its steps', () {
      final still = day(const []);
      final walked = day(steps);
      expect(still.active, inInclusiveRange(100, 260),
          reason: 'only the twenty hard minutes');
      // 180 minutes in the fifteen hours. The hard one has none left over.
      expect(walked.active - still.active, closeTo(180 * _walkMinute, .5));
      expect(walked.active - still.active, inInclusiveRange(450, 500));
      expect(walked.total - walked.active, closeTo(still.total - still.active, .01),
          reason: 'the basal rate the Health export takes from the pair');
      expect(walked.block['inputs_used'], contains('live_coverage_pedometer'));
    });

    test('spread over the hours they counted for nothing', () {
      final spread = [for (final s in steps) s.sublist(0, 3)];
      expect(day(spread).active, day(const []).active);
    });

    test('a workout without a heart rate is not paid for twice', () {
      // The band read nothing from hour 8 to 9, and a run is logged there.
      const from = _h + 8 * 3600, to = from + 3600;
      final kept = [for (final t in ts) if (t < from || t >= to) t];
      final gap = _substrate(kept, List.filled(kept.length, 75));
      final run = [_phone(from, to, 9000)];
      final session = {
        'status': 'done', 'start_ts': from, 'end_ts': to, 'calories': 600.0,
      };
      expect(day(run, on: gap, sessions: [session]).active, closeTo(600, .01));
      // Without the workout's own figure the steps are what there is.
      expect(day(run, on: gap).active, greaterThan(200));
    });

    test('reads the same before the whole day is worked out', () {
      final early = deriveDayBundle(DayBundleInput(
        date: '2026-01-01',
        dayTsSec: sub.tsSec,
        dayHr: sub.hr,
        stepSpans: steps,
        sleepTsSec: const [],
        sleepHr: const [],
        sleepRrTsMs: const [],
        sleepRrMs: const [],
        sleepSkinTemp: const [],
        sleepJson: const {},
        hypnoStages: const [],
        sleepOnsetSec: 0,
        sleepOffsetSec: 0,
        profile: _profile.toMap(),
        deviceFamily: 'gen4',
      ).toJson());
      expect((early['scalars'] as Map)['calories'],
          closeTo(day(steps).active, 1));
    });
  });

  test("the phone's rows in the database reach the day's calories", () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'plus_walk_energy_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    Future<void> drop() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    }

    await drop();
    addTearDown(drop);
    const dayId = '2025-06-16';
    final start = DateTime(2025, 6, 16, 7).millisecondsSinceEpoch ~/ 1000;
    final batch = (await LocalDb.instance).batch();
    for (var i = 0; i < 14 * 360; i++) {
      batch.insert('decoded_onehz', {
        'device_id': LocalDb.kPrimaryDeviceId,
        'ts_ms': (start + i * 10) * 1000,
        'rec_ts': start + i * 10,
        'counter': i,
        'hr': 75,
        'ax': i.isEven ? 0.0 : 0.3,
        'ay': 0.0,
        'az': 1.0,
        'device_family': 'gen4',
      });
    }
    await batch.commit(noResult: true);

    Future<Map> derive() async {
      await DerivationEngine().runDays(_profile, {dayId}, force: true);
      final row = await LocalDb.dayResult(dayId);
      return (jsonDecode(row!['payload_json'] as String) as Map)['scalars']
          as Map;
    }

    expect((await derive())['calories'], 0);
    await LocalDb.replacePhoneCoverageForDay(dayId, [
      for (var h = 0; h < 14; h++)
        (
          startTs: start + h * 3600,
          endTs: start + (h + 1) * 3600,
          steps: h == 0 ? 2100 : 1300
        ),
    ]);
    final walked = await derive();
    expect(walked['steps'], 19000);
    expect(walked['calories'], closeTo(190 * _walkMinute, 1));
  });

  for (final (lang, text) in [
    ('en', 'Walking that hardly raises your heart rate is counted from'),
    ('de', 'Gehen, das den Puls kaum hebt, zählt über die Schritte.'),
  ]) {
    testWidgets('the page behind the number says it ($lang)', (t) async {
      t.view.physicalSize = const Size(390 * 3, 4000 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      for (final key in ['calories', 'strain']) {
        await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          home: Investigate(key, data: const InvestigateData(day: '2026-12-30')),
        ));
        await t.pumpAndSettle();
        expect(find.textContaining(text),
            key == 'calories' ? findsOneWidget : findsNothing);
      }
    });
  }
}

Substrate _substrate(List<int> ts, List<int> hr) {
  final n = ts.length;
  return Substrate(
    tsSec: ts,
    hr: hr,
    rrTsMs: const [],
    rrMs: const [],
    ax: [for (var i = 0; i < n; i++) i.isEven ? 0.0 : 0.3],
    ay: List.filled(n, 0),
    az: List.filled(n, 1),
    spo2Red: List.filled(n, 0),
    spo2Ir: List.filled(n, 0),
    skinTemp: List.filled(n, 0),
    skinContact: List.filled(n, 0),
    deviceFamily: 'gen4',
  );
}

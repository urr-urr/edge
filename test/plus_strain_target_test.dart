// Fork: the day-strain chart shows the range the plan recommended for that
// day, behind the curve. Today's is the plan's own; a past day's is computed
// again from its own recovery and the load up to it, and has to come out as
// the plan had it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/crossday_pipeline.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The plan's own target over [days], the last of which is the day it is for.
Map<String, dynamic>? _plan(List<Map<String, dynamic>> days) => coachToday(
        buildCrossDayBundle([
      for (final d in days)
        {...d, if (identical(d, days.last)) 'is_today': true},
    ], const {'age': 34}, asOfDay: days.last['date'] as String))?['strain_target']
    as Map<String, dynamic>?;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Sixty days: every fourth a hard one, a week off in the middle, recovery
  // moving through all four bands.
  final start = DateTime(2026, 10, 1);
  final days = [
    for (var i = 0; i < 60; i++)
      if (i < 25 || i > 31)
        {
          'date': dayLabelOf(DateTime(start.year, start.month, start.day + i)),
          'trimp': i == 40 ? null : (i % 4 == 0 ? 260.0 : 70.0 + i % 7 * 5),
          'readiness': i % 9 == 8 ? null : 25.0 + (i * 13) % 70,
        },
  ];

  test('a past day comes out as the plan had it that day', () {
    final seen = <String>{};
    for (var i = 3; i < days.length; i++) {
      final upTo = days.sublist(0, i + 1);
      final day = upTo.last['date'] as String;
      final want = _plan(upTo);
      final got = strainTargetAsOf(
        day,
        readiness: upTo.last['readiness'] as double?,
        dates: [for (final d in upTo) d['date'] as String],
        trimps: [for (final d in upTo) d['trimp'] as double?],
      ).value;
      expect(got?.targetMin, want?['low'], reason: day);
      expect(got?.targetMax, want?['high'], reason: day);
      if (got != null) seen.add('${got.targetMin}-${got.targetMax}');
    }
    // Not one range sixty times: the comparison had something to get wrong.
    expect(seen.length, greaterThan(4));
  });

  group('from the store', () {
    late Directory dir;
    final repo = LocalRepositoryImpl(
        getProfileMap: () => const <String, dynamic>{'age': 34});

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      dir = await Directory.systemTemp.createTemp('plus_strain_');
      LocalDb.dbName = p.join(dir.path, 'plus_strain_target_test.db');
      for (final d in days) {
        final day = d['date'] as String;
        await LocalDb.putDayResult(
          dayId: day,
          algoVersion: kAlgoVersion,
          windowJson: '{}',
          payloadJson: jsonEncode({
            'date': day,
            if (day == days[50]['date']) 'imported': true,
          }),
        );
        for (final k in ['trimp', 'readiness']) {
          if (d[k] case final double v) {
            await LocalDb.putMetricSeriesValue(day, k, v);
          }
        }
      }
    });
    tearDownAll(() async {
      await LocalDb.close();
      // Windows can still hold a just-closed SQLite file for a moment.
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('a past day is read off its own recovery and the load up to it',
        () async {
      for (final i in [20, 33, 45, 52]) {
        final day = days[i]['date'] as String;
        final want = _plan(days.sublist(0, i + 1));
        final got = await repo.getStrainTarget(day);
        expect(got?['low'], want?['low'], reason: day);
        expect(got?['high'], want?['high'], reason: day);
        expect(got?.containsKey('estimated') ?? false, isFalse);
      }
    });

    test('no recovery, no range; an imported score makes none either',
        () async {
      final bare = days.firstWhere((d) => d['readiness'] == null);
      expect(await repo.getStrainTarget(bare['date'] as String), isNull);
      expect(days[50]['readiness'], isNotNull);
      expect(await repo.getStrainTarget(days[50]['date'] as String), isNull);
      expect(await repo.getStrainTarget('2026-01-01'), isNull);
    });

    test("today's is the plan's own number", () async {
      final today = todayLabel();
      await LocalDb.putBaseline(
        'crossday',
        jsonEncode({
          'algo_version': kAlgoVersion,
          'built_for_day': today,
          'built_at_epoch': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'strain_coach': {
            'value': {'target_min': 8, 'target_max': 12, 'band': 'maintain'},
            'confidence': .6,
          },
        }),
      );
      final got = await repo.getStrainTarget(today);
      expect(got?['low'], 8);
      expect(got?['high'], 12);
      // It is today's alone: another day still gets its own.
      final other = days[45]['date'] as String;
      expect((await repo.getStrainTarget(other))?['low'],
          _plan(days.sublist(0, 46))?['low']);
    });
  });

  group('on the chart', () {
    final curve = List<double?>.filled(1440, null);
    for (var m = 7 * 60; m < 20 * 60; m++) {
      curve[m] = (m - 7 * 60) / 60;
    }

    Future<void> pump(WidgetTester t, DayStrainData d,
        {String lang = 'en', double scale = 1}) async {
      t.view.physicalSize = Size(411 * 3, 1800 * 3 * scale);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: DayStrainDetail(key: UniqueKey(), data: d),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    DayStrainData data({({double low, double high})? target}) => DayStrainData(
        day: DateTime(2026, 12, 17), curve: curve, strain: 13, target: target);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
    });

    testWidgets('the band covers the range, on the axis of the curve',
        (t) async {
      await pump(t, data(target: (low: 9, high: 14)));
      expect(find.text('Recommended 9–14'), findsOneWidget);
      final frame = find.byType(ChartFrame).first;
      final plot = t.getRect(find.descendant(
          of: frame,
          matching: find.byWidgetPredicate(
              (w) => w is CustomPaint && w.painter is LineChart)));
      final band = t.getRect(find.descendant(
          of: find.descendant(of: frame, matching: find.byType(BandLayer)),
          matching: find.byType(DecoratedBox)));
      double y(double strain) => plot.bottom - strain / 21 * plot.height;
      expect(band.top, moreOrLessEquals(y(14), epsilon: .6));
      expect(band.bottom, moreOrLessEquals(y(9), epsilon: .6));
      expect(band.left, plot.left);
      expect(band.right, plot.right);
      // And it is said, not only drawn.
      final handle = t.ensureSemantics();
      expect(
          find.bySemanticsLabel(RegExp('Strain through the day.*'
              'Recommended 9–14')),
          findsOneWidget);
      handle.dispose();
    });

    testWidgets('no recommendation, no band', (t) async {
      await pump(t, data());
      expect(find.byType(BandLayer), findsNothing);
      expect(find.textContaining('Recommended'), findsNothing);
      expect(find.textContaining('Usual range'), findsNothing);
    });

    testWidgets('Vitals only hides it with the other scores', (t) async {
      SharedPreferences.setMockInitialValues({Prefs.vitalsOnly: true});
      await Prefs.reload();
      addTearDown(() async {
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      await pump(t, data(target: (low: 9, high: 14)));
      expect(find.byType(BandLayer), findsNothing);
    });

    testWidgets('in German, and at large text', (t) async {
      await pump(t, data(target: (low: 4, high: 8)),
          lang: 'de', scale: 2);
      expect(find.text('Empfohlen 4–8'), findsOneWidget);
    });

    test('the screen asks for the day its curve came from', () async {
      final repo = _Repo();
      final d = await DayStrainData.load(repo, forDay: '2026-12-18');
      // The curve is still yesterday's: so is the range.
      expect(repo.asked, ['2026-12-17']);
      expect(d.target, (low: 9.0, high: 14.0));
      // A target that cannot be read costs the band, not the screen.
      repo.fail = true;
      final bare = await DayStrainData.load(repo, forDay: '2026-12-18');
      expect(bare.target, isNull);
      expect(bare.strain, 12);
    });
  });
}

class _Repo extends LocalRepository {
  final asked = <String>[];
  bool fail = false;

  @override
  Future<List<String>> availableDays() async => const ['2026-12-18'];

  @override
  Future<Map<String, dynamic>> getDayStrain(String date) async => {
        'strain': 12,
        'curve': [
          {
            't': DateTime(2026, 12, 17, 9).millisecondsSinceEpoch ~/ 1000,
            'v': 3.0,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> getDayWear(String date) async => const {};

  @override
  Future<Map<String, dynamic>?> getStrainTarget(String day) async {
    asked.add(day);
    if (fail) throw StateError('locked');
    return {'low': 9, 'high': 14, 'value': 11.5};
  }
}

// Fork: the page that explains the stress number has to agree with the number.
// The borders it names, the formula and the worked example are held to the
// calculation here, and it is reached from the card that shows the number, with
// a reading or without one.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' show StressIndex, baevskyStressIndex;
import 'package:openstrap_edge/compute/onehz_pipeline.dart'
    show stressScoreFromSi;
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// One stretch of 256 beats: [share] % of them just over a second apart, the
/// rest shorter, the shortest [spread] seconds below the longest.
StressIndex _stretch(double share, double spread) {
  final common = (256 * share / 100).round(), rest = 256 - common;
  const longest = 1049.0;
  final shortest = longest - spread * 1000;
  return baevskyStressIndex([
    for (var i = 0; i < common; i++) 1000 + 49 * i / (common - 1),
    for (var i = 0; i < rest; i++)
      shortest + (999 - shortest) * i / (rest - 1),
  ]).value!;
}

class _Repo extends LocalRepository {
  _Repo(this.stress);
  final Map<String, dynamic> stress;

  @override
  Future<Map<String, dynamic>> getToday() async => {
        'status': const {'today_day': '2026-12-17'},
        'stress': stress,
      };
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getChart(String metric,
          {int? from, int? to, Set<String> signals = const {}}) async =>
      const {'points': []};
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(
          String date) async =>
      {};
  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => const [];
  @override
  Future<List<String>> availableDays() async => const [];
  @override
  Future<Map<String, dynamic>> getJournalInsights(
          {String range = '90d'}) async =>
      const {};
}

Future<void> _pump(WidgetTester t, Widget home, String language,
    {LocalRepository? repo}) async {
  t.view.physicalSize = const Size(390 * 3, 6000 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final app = AppState.forTesting();
  addTearDown(app.dispose);
  if (repo != null) app.repo = repo;
  final theme = ThemeController.seed(AppThemeChoice.light, Brightness.light);
  addTearDown(theme.dispose);
  await t.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<AppState>.value(value: app),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
    ],
    child: MaterialApp(
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      home: home,
    ),
  ));
  await _settle(t);
}

/// Lets the reads answer (they need real time) until [there] is on screen, and
/// the page come in.
Future<void> _settle(WidgetTester t, [Finder? there]) async {
  final sw = Stopwatch()..start();
  for (var i = 0; sw.elapsed < const Duration(seconds: 10); i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
    if (i > 12 && (there == null || there.evaluate().isNotEmpty)) break;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the formula and the example are the ones the number comes from', () {
    // Share ÷ (2 × most common interval × spread), as the page says it.
    for (final (share, spread) in [(40.0, .25), (30.0, .4), (80.0, .09)]) {
      final s = _stretch(share, spread);
      expect(s.si, closeTo(s.amoPct / (2 * s.modeS * s.mxdmnS), 1e-6));
      expect(s.mxdmnS, closeTo(spread, 1e-6));
    }
    // "About one second": the interval is counted in steps of 0.05 s.
    final example = _stretch(kStressExample.share, kStressExample.spread);
    expect(example.modeS, closeTo(kStressExample.common, .05));
    expect(example.si, closeTo(kStressExampleIndex, 3));
  });

  test('the levels change where the page says they do', () {
    // The share that puts a stretch with this spread at the index.
    void border(double index, double share, String below, String above) {
      final spread = share / (2 * 1.025 * index);
      expect(_stretch(share, spread * 1.03).level, below);
      expect(_stretch(share, spread * .97).level, above);
    }

    border(kStressBorders.normal, 40, 'low', 'normal');
    border(kStressBorders.elevated, 40, 'normal', 'elevated');
    border(kStressBorders.high, 80, 'elevated', 'high');
  });

  for (final (language, title, parts) in [
    ('en', 'What this number means', [
      'Up to about 48: low',
      'About 48 to 71: normal',
      'About 71 to 96: elevated',
      'Above 96: high',
      '40 ÷ (2 × 1 × 0.25) = 80.',
      'an index of 5 or less is 0, 80 is 58, 600 or more is 100',
      'adds about 14 points',
      'not a diagnosis',
    ]),
    ('de', 'Was die Zahl bedeutet', [
      'Bis etwa 48: niedrig',
      'Etwa 48 bis 71: normal',
      'Etwa 71 bis 96: erhöht',
      'Über 96: hoch',
      '40 ÷ (2 × 1 × 0,25) = 80.',
      'Index bis 5 ergibt 0, 80 ergibt 58, ab 600 sind es 100',
      'etwa 14 Punkte',
      'keine Diagnose',
    ]),
  ]) {
    testWidgets('$language: explained with a reading and without one',
        (t) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (final data in [
        const MetricData(),
        MetricData(series: [
          for (var i = 5; i >= 0; i--) (t: now - i * 86400, v: 50.0 + i),
        ]),
      ]) {
        await _pump(
            t, MetricDetail('stress', key: UniqueKey(), data: data), language);
        expect(find.text(title), findsOneWidget);
        for (final part in parts) {
          expect(find.textContaining(part), findsOneWidget, reason: part);
        }
      }
    });
  }

  test('the figures on the page are the scale', () {
    expect(stressScoreFromSi(kStressBorders.normal)!.round(), 48);
    expect(stressScoreFromSi(kStressBorders.elevated)!.round(), 71);
    expect(stressScoreFromSi(kStressBorders.high)!.round(), 96);
    expect(stressScoreFromSi(kStressExampleIndex)!.round(), 58);
  });

  testWidgets('only the stress page carries it', (t) async {
    await _pump(t, const MetricDetail('hrv', data: MetricData()), 'en');
    expect(find.byType(StressExplained), findsNothing);
  });

  for (final (name, stress, tap) in [
    (
      'the number',
      const {
        'value': 34,
        'score': 34,
        'level': 'low',
        'confidence': .7,
      },
      '34'
    ),
    ('the card without a number', const {'value': null},
        'What stress means here'),
  ]) {
    testWidgets('Health: $name leads to the explanation', (t) async {
      await _pump(
        t,
        const Scaffold(body: HealthScreen()),
        'en',
        repo: _Repo(stress),
      );
      await _settle(t, find.text(tap));
      expect(find.byType(StressExplained), findsNothing);
      await t.tap(find.text(tap));
      await _settle(t, find.byType(StressExplained));
      expect(find.byType(StressExplained), findsOneWidget);
    });
  }
}

// Fork: the moods logged, as a calendar. Which weeks a block holds, that the
// five colours can be told apart, and the page itself.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/journal_compose.dart';
import 'package:openstrap_edge/ui2/screens/mood_overview.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/bundled_fonts.dart';

/// A Wednesday.
const _today = '2026-12-16';
String _ago(int n) => dayLabelBefore(_today, n)!;

double _linear(double v) =>
    v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();

/// Linear RGB, as normal sight or as someone without red cones ("protan") or
/// green cones ("deutan") sees it (Machado, Oliveira, Fernandes 2009).
List<double> _seen(Color c, String sight) {
  final r = _linear(c.r), g = _linear(c.g), b = _linear(c.b);
  final m = switch (sight) {
    'protan' => [
        [.152286, 1.052583, -.204868],
        [.114503, .786281, .099216],
        [-.003882, -.048116, 1.051998],
      ],
    'deutan' => [
        [.367322, .860646, -.227968],
        [.280085, .672501, .047413],
        [-.011820, .042940, .968881],
      ],
    _ => [
        [1.0, 0.0, 0.0],
        [0.0, 1.0, 0.0],
        [0.0, 0.0, 1.0],
      ],
  };
  return [
    for (final row in m)
      (row[0] * r + row[1] * g + row[2] * b).clamp(0.0, 1.0),
  ];
}

List<double> _oklab(List<double> c) {
  double cbrt(double v) => math.pow(v, 1 / 3).toDouble();
  final l = cbrt(.4122214708 * c[0] + .5363325363 * c[1] + .0514459929 * c[2]);
  final m = cbrt(.2119034982 * c[0] + .6806995451 * c[1] + .1073969566 * c[2]);
  final s = cbrt(.0883024619 * c[0] + .2817188376 * c[1] + .6299787005 * c[2]);
  return [
    .2104542553 * l + .7936177850 * m - .0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + .4505937099 * s,
    .0259040371 * l + .7827717662 * m - .8086757660 * s,
  ];
}

/// How far apart two colours are to the given sight, in OKLab × 100.
double _apart(Color a, Color b, String sight) {
  final x = _oklab(_seen(a, sight)), y = _oklab(_seen(b, sight));
  return 100 *
      math.sqrt([for (var i = 0; i < 3; i++) (x[i] - y[i]) * (x[i] - y[i])]
          .reduce((a, b) => a + b));
}

class _Repo extends LocalRepository {
  _Repo(this.moods);
  Map<String, double>? moods;
  @override
  Future<Map<String, double>> journalFieldByDay(String field) async =>
      moods ?? (throw StateError('no'));
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String date) async =>
      const {};
  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => kJournalFields;
  @override
  Future<List<Map<String, dynamic>>> getJournal({String range = '30d'}) async =>
      const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the calendar', () {
    test('a block is 26 weeks, Monday to Sunday, the next one joins on', () {
      expect(mondayOf(_today), '2026-12-14');
      expect(mondayOf('2026-12-14'), '2026-12-14');
      expect(mondayOf('2026-12-20'), '2026-12-14');
      final now = heatMondays(_today), before = heatMondays(_today, 1);
      expect(now, hasLength(kHeatWeeks));
      expect(now.last, '2026-12-14');
      expect(now.first, '2026-06-22');
      expect(before.last, '2026-06-15');
      // Both changes of the clock are inside, and every label is a Monday.
      for (final m in [...now, ...before]) {
        expect(DateTime.parse(m).weekday, DateTime.monday, reason: m);
      }
    });
  });

  group('the colours', () {
    for (final dark in [false, true]) {
      test('are five to every eye, ${dark ? 'dark' : 'light'}', () {
        final p = P(dark);
        final colors = moodColors(p);
        for (var a = 0; a < 5; a++) {
          // Against the card they lie on.
          final x = colors[a].computeLuminance() + .05,
              y = p.card.computeLuminance() + .05;
          expect(math.max(x / y, y / x), greaterThan(1.8), reason: '${a + 1}');
          for (var b = a + 1; b < 5; b++) {
            final pair = '${a + 1} and ${b + 1}';
            expect(_apart(colors[a], colors[b], 'normal'), greaterThan(15),
                reason: pair);
            // A low mood beside a better one is told apart by its dot.
            if (moodSquare(p, a + 1).dot != moodSquare(p, b + 1).dot) continue;
            for (final sight in ['protan', 'deutan']) {
              expect(_apart(colors[a], colors[b], sight), greaterThan(8),
                  reason: '$pair, $sight');
            }
          }
        }
      });
    }

    test('only the two low moods carry the dot', () {
      expect([for (var m = 1; m <= 5; m++) moodSquare(const P(false), m).dot != null],
          [true, true, false, false, false]);
    });
  });

  group('the page', () {
    Future<void> open(WidgetTester t, Widget screen,
        {String lang = 'de', LocalRepository? repo}) async {
      t.view.physicalSize = const Size(390 * 3, 1600 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final app = AppState.forTesting()..repo = repo ?? _Repo(const {});
      addTearDown(app.dispose);
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          home: screen,
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    testWidgets('average, how often each came up, and the week', (t) async {
      await open(
          t,
          MoodOverview(today: _today, byDay: {
            _ago(0): 4, // Wednesday
            _ago(1): 2,
            _ago(2): 5, // Monday
            _ago(8): 4,
            _ago(9): 4,
          }));
      // Five moods in ten days: 19 / 5.
      expect(find.text('Ø 3,8 von 5', findRichText: true), findsOneWidget);
      expect(find.text('An 5 von 10 Tagen eingetragen'), findsOneWidget);
      expect(find.text('3×'), findsOneWidget); // the fours
      expect(find.text('1×'), findsNWidgets(2)); // the two and the five
      expect(find.text('0×'), findsNWidgets(2));
      expect(find.text('Woche ab 14. Dez. 2026: Schnitt 3,7, 3 Tage'),
          findsOneWidget);
      // Half a year holds it all: no range to pick.
      expect(find.byType(SubTabs), findsNothing);
      expect(find.byType(DayHeatMap), findsOneWidget);
      // Thursday is still to come.
      expect(find.bySemanticsLabel(RegExp('Mittwoch.*Stimmung 4 von 5')),
          findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Donnerstag')), findsNothing);
    });

    testWidgets('a tap on the calendar picks the week under it', (t) async {
      await open(
          t,
          MoodOverview(
              today: _today,
              byDay: {for (var i = 0; i < 120; i++) _ago(i): i < 60 ? 5 : 1}),
          lang: 'en');
      expect(find.textContaining('Week of Dec 14, 2026: average 5.0, 3 days'),
          findsOneWidget);
      final strip = find.byType(Scrubber);
      final box = t.getRect(strip);
      // The column of the Monday twelve weeks back.
      final pitch = box.width / (kHeatWeeks - .16);
      await t.tapAt(Offset(box.left + pitch * (25 - 12 + .4), box.center.dy));
      await t.pumpAndSettle();
      expect(find.textContaining('Week of Sep 21, 2026: average 1.0, 7 days'),
          findsOneWidget);
      // A week from before the first mood says so.
      await t.tapAt(Offset(box.left + pitch * .4, box.center.dy));
      await t.pumpAndSettle();
      expect(find.textContaining('Week of Jun 22, 2026: nothing logged'),
          findsOneWidget);
    });

    testWidgets('longer than half a year: a year, then everything', (t) async {
      final moods = {for (var i = 0; i < 800; i += 2) _ago(i): 3.0};
      await open(t, MoodOverview(today: _today, byDay: moods));
      expect(find.text('6 Monate'), findsOneWidget);
      expect(find.byType(DayHeatMap), findsOneWidget);
      await t.tap(find.text('1 Jahr'));
      await t.pumpAndSettle();
      expect(find.byType(DayHeatMap), findsNWidgets(2));
      await t.tap(find.text('Alles'));
      await t.pumpAndSettle();
      // 800 days are 115 weeks: five blocks.
      expect(find.byType(DayHeatMap), findsNWidgets(5));
      expect(find.text('An 400 von 799 Tagen eingetragen'), findsOneWidget);
    });

    testWidgets('a day opens its own journal', (t) async {
      await open(t, MoodOverview(today: _today, byDay: {_ago(1): 2}));
      await t.tap(find.bySemanticsLabel(RegExp('Dienstag.*Stimmung 2 von 5')));
      await t.pumpAndSettle();
      expect(t.widget<JournalCompose>(find.byType(JournalCompose)).date,
          _ago(1));
    });

    testWidgets('read from the journal; none yet, and a read that failed',
        (t) async {
      final repo = _Repo({todayLabel(): 4});
      await open(t, const MoodOverview(), repo: repo);
      expect(find.text('An 1 von 1 Tag eingetragen'), findsOneWidget);

      await open(t, const MoodOverview(), repo: _Repo(const {}));
      expect(find.text('Noch keine Stimmung eingetragen'), findsOneWidget);
      expect(find.byType(DayHeatMap), findsNothing);

      final broken = _Repo(null);
      await open(t, const MoodOverview(), repo: broken);
      expect(find.byType(StatusCard), findsOneWidget);
      expect(find.byType(DayHeatMap), findsNothing);
      broken.moods = {todayLabel(): 5};
      await t.tap(find.text(
          AppLocalizations.of(t.element(find.byType(MoodOverview)))!
              .homeTryAgain));
      await t.pumpAndSettle();
      expect(find.byType(DayHeatMap), findsOneWidget);
    });
  });
}

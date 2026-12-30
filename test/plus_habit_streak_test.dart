// Fork: a habit's streak. The activity streak's rule over the days the habit
// was due, on its card, beside its tick on Today, and as a page.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/habit_schedule.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/screens/day_check_in.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/streak/habit_streak.dart';
import 'package:openstrap_edge/ui2/streak/habit_streak_screen.dart';
import 'package:openstrap_edge/ui2/streak/streak_unlock_sheet.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/bundled_fonts.dart';

JournalFieldSpec _habit(
  String label, {
  int weekdays = kHabitEveryDay,
  List<RetiredSpan> retired = const [],
}) =>
    JournalFieldSpec(
      key: customJournalFieldKey(label),
      label: label,
      kind: JournalFieldKind.rating,
      unit: '',
      max: 1,
      step: 1,
      weekdays: weekdays,
      retired: retired,
      custom: true,
    );

/// 2026-12-20 is a Sunday.
const _sunday = '2026-12-20';
String _ago(int n) => dayLabelBefore(_sunday, n)!;

class _Broken extends LocalRepository {
  @override
  Future<Map<String, double>> journalFieldByDay(String field) =>
      Future.error(StateError('no'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HabitStreak streak(JournalFieldSpec h, Iterable<int> daysAgo,
          {Set<String> sick = const {}}) =>
      HabitStreak.of(h, {for (final n in daysAgo) _ago(n)},
          today: _sunday, sick: sick);

  group('the rule', () {
    final daily = _habit('Read');

    test('today still to come does not break it, and ticked it counts', () {
      expect(streak(daily, [1, 2, 3]).data.days, 3);
      expect(streak(daily, [1, 2, 3]).data.doneToday, isFalse);
      expect(streak(daily, [0, 1, 2, 3]).data.days, 4);
      expect(streak(daily, [0, 1, 2, 3]).data.doneToday, isTrue);
    });

    test('one miss in seven is kept, two in a row end it', () {
      final kept = streak(daily, [0, 1, 3, 4]).data;
      expect(kept.days, 4);
      expect(kept.keptDays, {_ago(2)});
      final over = streak(daily, [0, 1, 4, 5, 6]).data;
      expect(over.days, 2);
      expect(over.best, 3);
    });

    test('a day it is not due is not a miss, and done on one it counts', () {
      // Monday, Wednesday, Friday; today is a Sunday.
      final mwf = _habit('Lift', weekdays: habitMaskFromDays([1, 3, 5]));
      // Fri, Wed, Mon and the Friday before.
      final d = streak(mwf, [2, 4, 6, 9]).data;
      expect(d.days, 4);
      expect(d.keptDays, isEmpty);
      expect(d.pausedToday, isTrue);
      // Four due days since the first tick, all of them done.
      expect((d.activeDays, d.windowDays), (4, 4));
      // On the Saturday too.
      final more = streak(mwf, [1, 2, 4, 6, 9]).data;
      expect(more.days, 5);
      expect((more.activeDays, more.windowDays), (5, 5));
      // The Wednesday missed: one due day in seven.
      expect(streak(mwf, [2, 6, 9]).data.days, 3);
      // Wednesday and Friday missed.
      expect(streak(mwf, [6, 9, 11]).data.days, 0);
    });

    test('nor is a sick day or one it was retired on', () {
      final sick = {for (var i = 1; i < 6; i++) _ago(i)};
      expect(streak(daily, [0, 6, 7, 8]).data.days, 1);
      final d = streak(daily, [0, 6, 7, 8], sick: sick);
      expect(d.data.days, 4);
      expect((d.data.activeDays, d.data.windowDays), (4, 4));
      expect(d.off(_ago(3)), isTrue);
      expect(d.off(_ago(6)), isFalse);

      final rested = _habit('Sauna', retired: [(_ago(9), _ago(3))]);
      expect(streak(rested, [0, 1, 2, 3, 10, 11]).data.days, 6);
    });

    test('its window starts with its first day', () {
      expect(streak(daily, [0, 1, 2]).data.windowDays, 3);
      expect(streak(daily, [0, 400]).data.windowDays, 26 * 7);
      final none = streak(daily, const []);
      expect(none.data.hasAnySession, isFalse);
      expect(none.since, isNull);
    });

    test('a tick reaches a tier once', () {
      final six = streak(daily, [1, 2, 3, 4, 5, 6]);
      final seven = streak(daily, [0, 1, 2, 3, 4, 5, 6]);
      expect(habitTierReached(six, seven), 0);
      expect(habitTierReached(seven, seven), isNull);
      expect(habitTierReached(seven, six), isNull);
      // The streak before the tick was never read: no guess.
      expect(habitTierReached(null, seven), isNull);
    });

    test('a store that cannot be read is no streaks', () async {
      expect(await loadHabitStreaks(_Broken(), [daily], today: _sunday),
          isEmpty);
    });
  });

  group('with a store', () {
    late Directory dir;
    final now = DateTime.now();
    // The day a tick lands on now: before 04:00 that is yesterday.
    String back(int n) =>
        dayLabelBefore(logDayLabel(now, Prefs.logDayRollover), n)!;

    setUpAll(() async {
      await loadFonts();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      dir = await Directory.systemTemp.createTemp('plus_habit_streak_');
      LocalDb.dbName = p.join(dir.path, 'plus_habit_streak_test.db');
    });
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
      final db = await LocalDb.instance;
      for (final t in ['journal', 'journal_metric', 'journal_field_def']) {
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

    Future<void> tick(String key, Iterable<int> daysAgo) async {
      for (final n in daysAgo) {
        final day = await LocalDb.journalMetricsForDay(back(n));
        await LocalDb.putJournalMetrics(
            back(n), {...day, key: const JournalMetricValue(1)});
      }
    }

    test('every tick is read, whatever its age', () async {
      final h = _habit('Read');
      await LocalDb.putJournalFieldDef(h);
      await tick(h.key, [0, 1, 2, 500]);
      await LocalDb.putJournalMetrics(
          back(3), {h.key: const JournalMetricValue(0)});
      final repo = LocalRepositoryImpl(getProfileMap: () => const {});
      final s = await loadHabitStreaks(repo, [h, _habit('Never')],
          today: back(0));
      // The zero is a day it was not done.
      expect(s[h.key]!.done, {back(0), back(1), back(2), back(500)});
      expect(s[h.key]!.data.days, 3);
      expect(s['custom_never']!.data.hasAnySession, isFalse);
    });

    Future<void> settle(WidgetTester t) async {
      // By time, not pumpAndSettle: the award art keeps moving.
      for (var i = 0; i < 12; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> open(WidgetTester t, Widget screen,
        {String lang = 'en', double scale = 1}) async {
      t.view.physicalSize = Size(411 * 3, 2400 * 3 * scale);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      app.repo = LocalRepositoryImpl(getProfileMap: () => const {});
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: screen,
        ),
      ));
      await settle(t);
      expect(t.takeException(), isNull);
    }

    testWidgets('the card shows it and opens its page', (t) async {
      final h = _habit('Read');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(h);
        await LocalDb.putJournalFieldDef(_habit('Never'));
        await tick(h.key, [1, 2, 3]);
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab), lang: 'de');
      expect(find.text('3 Tage in Serie'), findsOneWidget);
      // One that was never ticked has none, not a zero.
      expect(find.textContaining('in Serie'), findsOneWidget);

      await t.tap(find.text('3 Tage in Serie'));
      await settle(t);
      expect(find.byType(HabitStreakScreen), findsOneWidget);
      expect(find.text('Heute noch offen'), findsOneWidget);
      expect(find.text('3 von 4 Tagen'), findsOneWidget);
      expect(find.byType(DayHeatMap), findsOneWidget);
      // The day it opens on is the app's; its name is the page's title.
      expect(find.text('Read'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('at large text it goes under the count', (t) async {
      final h = _habit('Zehn Minuten Meditation vor dem Schlafengehen');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(h);
        await tick(h.key, [for (var i = 0; i < 40; i++) i]);
      });
      for (final scale in [1.0, 2.0, 3.1]) {
        await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab),
            lang: 'de', scale: scale);
        final streak = find
            .ancestor(
                of: find.text('40 Tage in Serie'),
                matching: find.byType(Pressable))
            .first;
        expect(t.getSize(streak).height, greaterThanOrEqualTo(S.tap));
        final count = t.getRect(find.text('14 / 14', findRichText: true));
        expect(t.getRect(streak).top > count.center.dy, scale > 1,
            reason: '$scale');
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a run that is over shows the best one', (t) async {
      final h = _habit('Read');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(h);
        await tick(h.key, [5, 6, 7, 8]);
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
      expect(find.text('Best streak: 4'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a sick day is no missed one in the fortnight either',
        (t) async {
      final h = _habit('Read');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(h);
        await tick(h.key, [0, 1, 4, 5]);
        await LocalDb.putJournal(back(2), '["sick"]', '');
        await LocalDb.putJournal(back(3), '["sick"]', '');
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
      expect(find.textContaining(' / 12', findRichText: true), findsOneWidget);
      expect(find.text('4 day streak'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    // One test for all three: the repository's write queue is static, and a
    // tick set through the screen would wait in the clock of the test before.
    testWidgets('beside the tick; the seventh day is celebrated, an old one not',
        (t) async {
      final h = _habit('Read'), old = _habit('Walk');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(h);
        await LocalDb.putJournalFieldDef(old);
        await tick(h.key, [1, 2, 3, 4, 5, 6]);
        await tick(old.key, [31, 32, 33, 34, 35, 36]);
      });
      Widget card(DayCheckIn c) =>
          Scaffold(body: SingleChildScrollView(child: c));

      // A day of last month: its streak as it stood then, and no award for it.
      await open(t, card(DayCheckIn(day: back(30))));
      expect(find.text('6'), findsOneWidget);
      await t.tap(find.text('Walk'));
      await settle(t);
      expect(find.text('7'), findsOneWidget);
      expect(find.byType(StreakUnlockSheet), findsNothing);

      // Today. Before 04:00 the card opens on yesterday, the day meant here.
      await open(t, card(const DayCheckIn()));
      expect(find.text('6'), findsOneWidget);
      expect(find.byIcon(LucideIcons.flame), findsOneWidget);
      await t.tap(find.text('Read'));
      await settle(t);
      expect(find.byType(StreakUnlockSheet), findsOneWidget);
      // Named above the award, and there is nothing to share.
      expect(find.text('Read'), findsNWidgets(2));
      expect(find.text('Share'), findsNothing);

      // Taking the tick back and setting it again is not a second award.
      Navigator.of(t.element(find.byType(StreakUnlockSheet))).pop();
      await settle(t);
      expect(find.byType(StreakUnlockSheet), findsNothing);
      expect(find.text('7'), findsOneWidget);
      await t.tap(find.text('Read'));
      await settle(t);
      expect(find.text('6'), findsOneWidget);
      await t.tap(find.text('Read'));
      await settle(t);
      expect(find.text('7'), findsOneWidget);
      expect(find.byType(StreakUnlockSheet), findsNothing);

      // And ticked on the habit's own card.
      final swim = _habit('Swim');
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(swim);
        await tick(swim.key, [1, 2, 3, 4, 5, 6]);
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
      expect(find.text('6 day streak'), findsOneWidget);
      await t.tap(find.descendant(
          of: find
              .ancestor(of: find.text('Swim'), matching: find.byType(Surface))
              .first,
          matching: find.bySemanticsLabel('Swim, Mark done')));
      await settle(t);
      expect(find.byType(StreakUnlockSheet), findsOneWidget);
      expect(find.text('Swim'), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
    });
  });
}

// Fork: the check-in card on Today is on the day it is read on, not on the day
// it was built on. Home keeps it alive behind the other tabs, so a card opened
// at 01:00 (yesterday, by the 04:00 rollover) is the same card at 08:00.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/habit_schedule.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/screens/day_check_in.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _tue = '2026-12-22', _wed = '2026-12-23', _thu = '2026-12-24';
const _done = {'custom_reading': JournalMetricValue(1)};

class _Repo extends LocalRepositoryImpl {
  _Repo() : super(getProfileMap: () => const <String, dynamic>{'age': 34});
  bool broken = false, full = false;

  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String date) =>
      broken
          ? Future.error(StateError('database is locked'))
          : super.getJournalMetrics(date);

  /// The real one queues its writes on a static future, which stays with the
  /// fake clock of the first test that wrote: the next test would wait forever.
  @override
  Future<void> editJournalMetrics(String date,
      void Function(Map<String, JournalMetricValue> day) edit) async {
    if (full) throw StateError('database or disk is full');
    final day = {...await LocalDb.journalMetricsForDay(date)};
    edit(day);
    await LocalDb.putJournalMetrics(date, day);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late DateTime now;
  late _Repo repo;
  late AppState app;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    dir = await Directory.systemTemp.createTemp('plus_check_in_');
    LocalDb.dbName = p.join(dir.path, 'plus_check_in_day_test.db');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({Prefs.logDayRolloverMin: 4 * 60});
    await Prefs.reload();
    final db = await LocalDb.instance;
    for (final t in ['journal_metric', 'journal_field_def']) {
      await db.delete(t);
    }
    await LocalDb.putJournalFieldDef(const JournalFieldSpec(
      key: 'custom_reading',
      label: 'Reading',
      kind: JournalFieldKind.rating,
      unit: '',
      max: 1,
      step: 1,
      custom: true,
    ));
    await LocalDb.putJournalMetrics(_tue, _done);
    debugCheckInClock = () => now;
  });
  tearDown(() => debugCheckInClock = DateTime.now);
  tearDownAll(() async {
    await LocalDb.close();
    // Windows can still hold a just-closed SQLite file for a moment.
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  /// Frames, and real time for the real store, until [ok].
  Future<void> until(WidgetTester t, Future<bool> Function() ok) async {
    for (final sw = Stopwatch()..start();
        sw.elapsed < const Duration(seconds: 15);) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
      if (await ok()) return;
    }
  }

  /// A moment for a change that should not happen, then until nothing loads.
  Future<void> settle(WidgetTester t) async {
    var turns = 0;
    await until(
        t,
        () async =>
            ++turns >= 5 &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty);
    expect(t.takeException(), isNull);
  }

  /// Home around the card. Pumped again it is Home rebuilding, as it does on
  /// every return from the background; the card stays the same one.
  Future<void> host(WidgetTester t, Widget child) async {
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildTheme(Brightness.light),
        home: child,
      ),
    ));
    await settle(t);
  }

  Future<void> open(WidgetTester t, [Widget? screen]) async {
    t.view.physicalSize = const Size(411 * 3, 2000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = repo = _Repo();
    // ignore: prefer_const_constructors — a const card would not be rebuilt.
    await host(t, screen ?? Scaffold(body: DayCheckIn()));
  }

  // ignore: prefer_const_constructors — as above.
  Future<void> rebuild(WidgetTester t) => host(t, Scaffold(body: DayCheckIn()));

  /// Tuesday is ticked and Wednesday is not, so the tick names the day.
  Future<void> showsTicked(WidgetTester t, bool yes) async {
    final want = yes ? findsOneWidget : findsNothing;
    await until(t, () async =>
        find.byIcon(LucideIcons.check).evaluate().isNotEmpty == yes);
    await settle(t);
    expect(find.text('Reading'), findsOneWidget);
    expect(find.byIcon(LucideIcons.check), want);
  }

  Future<void> storedTicks(WidgetTester t, Set<String> want) async {
    Future<Set<String>> stored() async => {
          for (final e
              in (await t.runAsync(LocalDb.journalMetricsByDay))!.entries)
            if ((e.value['custom_reading']?.value ?? 0) >= 1) e.key,
        };
    await until(t, () async => (await stored()).containsAll(want));
    await settle(t);
    expect(await stored(), want);
  }

  testWidgets('opened at 01:00, it is on today once the day turns at 04:00',
      (t) async {
    now = DateTime(2026, 12, 23, 1);
    await open(t);
    await showsTicked(t, true); // Tuesday evening is still going on

    now = DateTime(2026, 12, 23, 4);
    await t.pump(const Duration(hours: 3));
    await showsTicked(t, false);

    await t.tap(find.text('Reading'));
    await showsTicked(t, true);
    await storedTicks(t, {_tue, _wed});
  });

  testWidgets('also when the phone slept through 04:00', (t) async {
    now = DateTime(2026, 12, 23, 1);
    await open(t);
    await showsTicked(t, true);

    now = DateTime(2026, 12, 23, 8); // no timer ran meanwhile
    await rebuild(t);
    await showsTicked(t, false);
  });

  testWidgets('a tap never lands on the day that has passed', (t) async {
    now = DateTime(2026, 12, 23, 1);
    await open(t);
    await showsTicked(t, true);

    now = DateTime(2026, 12, 23, 8); // and nothing has rebuilt the card
    await t.tap(find.text('Reading'));
    await storedTicks(t, {_tue}); // Tuesday keeps its tick
    expect(find.textContaining('The day changed'), findsOneWidget);
    await showsTicked(t, false);

    await t.tap(find.text('Reading'));
    await storedTicks(t, {_tue, _wed});
  });

  testWidgets('midnight does not move it: the evening is still going on',
      (t) async {
    now = DateTime(2026, 12, 22, 23, 50);
    await open(t);
    await showsTicked(t, true);

    now = DateTime(2026, 12, 23, 0, 10);
    await t.pump(const Duration(minutes: 20));
    await showsTicked(t, true);
    // The chips moved: "Today" is Wednesday now.
    await t.tap(find.text('Today'));
    await showsTicked(t, false);
    await t.tap(find.text('Yesterday'));
    await showsTicked(t, true);
  });

  testWidgets('a picked yesterday stays picked for the day, not for the next',
      (t) async {
    now = DateTime(2026, 12, 23, 10);
    await open(t);
    await showsTicked(t, false);
    await t.tap(find.text('Yesterday'));
    await showsTicked(t, true);

    now = DateTime(2026, 12, 23, 23);
    await rebuild(t);
    await showsTicked(t, true);

    // Past midnight Tuesday is on neither chip, and Wednesday is "Yesterday".
    now = DateTime(2026, 12, 24, 0, 30);
    await rebuild(t);
    await showsTicked(t, false);
    await t.tap(find.text('Reading'));
    await storedTicks(t, {_tue, _wed});

    now = DateTime(2026, 12, 24, 9);
    await rebuild(t);
    await showsTicked(t, false);
    await t.tap(find.text('Reading'));
    await storedTicks(t, {_tue, _wed, _thu});
  });

  testWidgets('a tap that could not be saved says so', (t) async {
    now = DateTime(2026, 12, 23, 10);
    await open(t);
    await showsTicked(t, false);
    repo.full = true;
    await t.tap(find.text('Reading'));
    await settle(t);
    expect(find.text('Could not save. Try again.'), findsOneWidget);
    await showsTicked(t, false);

    repo.full = false; // and the next tap is taken again
    await t.tap(find.text('Reading'));
    await showsTicked(t, true);
    await storedTicks(t, {_tue, _wed});
  });

  testWidgets('a habit for certain weekdays is asked for on those',
      (t) async {
    JournalFieldSpec on(String label, List<int> days) => JournalFieldSpec(
          key: customJournalFieldKey(label),
          label: label,
          kind: JournalFieldKind.rating,
          unit: '',
          max: 1,
          step: 1,
          weekdays: habitMaskFromDays(days),
          custom: true,
        );
    await t.runAsync(() async {
      await LocalDb.putJournalFieldDef(on('Swimming', [DateTime.wednesday]));
      await LocalDb.putJournalFieldDef(on('Sauna', [DateTime.tuesday]));
    });
    now = DateTime(2026, 12, 23, 10); // a Wednesday
    await open(t);
    expect(find.text('Swimming'), findsOneWidget);
    expect(find.text('Sauna'), findsNothing);

    // Done on a day off, ticked on the Habits tab's strip: it is there, and
    // the tick can be taken back.
    await t.runAsync(() => LocalDb.putJournalMetrics(
        _wed, {'custom_sauna': const JournalMetricValue(1)}));
    await until(t, () async => find.text('Sauna').evaluate().isNotEmpty);
    await settle(t);
    await t.tap(find.text('Sauna'));
    await until(t, () async => find.text('Sauna').evaluate().isEmpty);
    expect(find.text('Sauna'), findsNothing);

    await t.tap(find.text('Yesterday'));
    await settle(t);
    expect(find.text('Sauna'), findsOneWidget);
    expect(find.text('Swimming'), findsNothing);
    expect(find.text('Manage habits'), findsOneWidget);
  });

  testWidgets('no habit due that day is not "no habits yet"', (t) async {
    await t.runAsync(() async {
      await LocalDb.updateJournalFieldDef(JournalFieldSpec(
        key: 'custom_reading',
        label: 'Reading',
        kind: JournalFieldKind.rating,
        unit: '',
        max: 1,
        step: 1,
        weekdays: habitMaskFromDays([DateTime.monday]),
        custom: true,
      ));
    });
    now = DateTime(2026, 12, 23, 10);
    await open(t);
    expect(find.text('Reading'), findsNothing);
    expect(find.text('Manage habits'), findsOneWidget);
    expect(find.text('Add habits'), findsNothing);
  });

  testWidgets('a tick set on another screen shows up', (t) async {
    now = DateTime(2026, 12, 23, 10);
    await open(t);
    await showsTicked(t, false);
    await t.runAsync(() => LocalDb.putJournalMetrics(_wed, _done));
    await showsTicked(t, true);
    await t.runAsync(() => LocalDb.putJournalMetrics(_wed, const {}));
    await showsTicked(t, false);
  });

  testWidgets('and the other way round, on the Habits tab', (t) async {
    // This screen reads the real clock, so Tuesday could be its day.
    await t.runAsync(() => LocalDb.putJournalMetrics(_tue, const {}));
    await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
    await showsTicked(t, false);
    await t.runAsync(() => LocalDb.putJournalMetrics(
        logDayLabel(null, Prefs.logDayRollover), _done));
    await showsTicked(t, true);
  });

  testWidgets('a day that cannot be read is not shown as the other one',
      (t) async {
    now = DateTime(2026, 12, 23, 10);
    await open(t);
    repo.broken = true;
    await t.tap(find.text('Yesterday'));
    await settle(t);
    expect(find.text('Reading'), findsNothing);
    expect(find.text('This could not be read'), findsOneWidget);

    repo.broken = false;
    await t.tap(find.text('Try again'));
    await showsTicked(t, true);
  });
}

// Fork: retiring a habit. It stops being asked for, keeps its name and its
// days, counts in "What leads to what" only while it was asked for, and can be
// brought back.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/action_effects.dart';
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

JournalFieldSpec _habit(String label) => JournalFieldSpec(
      key: customJournalFieldKey(label),
      label: label,
      kind: JournalFieldKind.rating,
      unit: '',
      max: 1,
      step: 1,
      custom: true,
    );

Future<JournalFieldSpec> _stored(String label) async =>
    (await LocalDb.journalFieldDefs())
        .firstWhere((s) => s.key == customJournalFieldKey(label));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the stretches it was retired', () {
    test('retired, brought back, retired again', () {
      var s = retiredFrom(const [], '2026-12-18');
      expect(s, [('2026-12-18', null)]);
      // Retiring what is retired changes nothing.
      expect(retiredFrom(s, '2026-12-20'), s);
      s = broughtBackOn(s, '2027-02-01');
      expect(s, [('2026-12-18', '2027-02-01')]);
      expect(broughtBackOn(s, '2027-02-02'), s);
      s = retiredFrom(s, '2027-05-01');
      expect(s, [('2026-12-18', '2027-02-01'), ('2027-05-01', null)]);
      expect(retiredSpansOf(retiredSpansJson(s)), s);
    });

    test('undone the same day it never was; back and retired is one stretch',
        () {
      expect(broughtBackOn(retiredFrom(const [], '2026-12-18'), '2026-12-18'),
          isEmpty);
      final back =
          broughtBackOn(retiredFrom(const [], '2026-12-01'), '2026-12-18');
      expect(retiredFrom(back, '2026-12-18'), [('2026-12-01', null)]);
    });

    test('which days ask for it', () {
      const h = JournalFieldSpec(
        key: 'custom_x',
        label: 'X',
        kind: JournalFieldKind.rating,
        unit: '',
        max: 1,
        step: 1,
        custom: true,
        retired: [('2026-12-01', '2026-12-05'), ('2026-12-18', null)],
      );
      expect([
        for (final d in ['2026-11-30', '2026-12-01', '2026-12-04',
            '2026-12-05', '2026-12-17', '2026-12-18', '2027-01-01'])
          h.askedOn(d),
      ], [true, false, false, true, true, false, false]);
      expect(h.retiredOn, '2026-12-18');
      expect(_habit('Y').retiredOn, isNull);
      expect(_habit('Y').askedOn('2026-12-18'), isTrue);
    });

    test('unreadable is "never retired"', () {
      for (final bad in [null, '', 'x', '{}', '[1]', '[["2026-12-18"]]', 3]) {
        expect(retiredSpansOf(bad), isEmpty, reason: '$bad');
      }
      expect(retiredSpansJson(const []), isNull);
    });
  });

  group('with a store', () {
    late Directory dir;
    final now = DateTime.now();
    String back(int n) =>
        dayLabelOf(DateTime(now.year, now.month, now.day - n));

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      dir = await Directory.systemTemp.createTemp('plus_retire_');
      LocalDb.dbName = p.join(dir.path, 'plus_retire_habit_test.db');
    });
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
      final db = await LocalDb.instance;
      for (final t in ['journal_metric', 'journal_field_def', 'metric_series']) {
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

    test('keeps the habit, its name and its days', () async {
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      await LocalDb.putJournalMetrics(
          back(1), {'custom_meditation': const JournalMetricValue(1)});
      final changes = journalFieldsRevision.value;
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(0));
      expect(journalFieldsRevision.value, greaterThan(changes));

      final h = await _stored('Meditation');
      expect(h.label, 'Meditation');
      expect(h.retiredOn, back(0));
      expect(h.askedOn(back(1)), isTrue);
      expect(await LocalDb.journalFieldDoneDays(['custom_meditation', 'none']),
          {'custom_meditation': 1});

      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: false, day: back(0));
      expect((await _stored('Meditation')).retired, isEmpty);
      // A key that is not there is not an error.
      await LocalDb.setJournalFieldRetired('custom_gone',
          retired: true, day: back(0));
    });

    test('its reminder waits until it is back', () async {
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      await LocalDb.putJournalFieldDef(_habit('Reading'));
      Future<Map<String, String>> asked() async =>
          AppState.remindableHabits(await LocalDb.journalFieldDefs());
      expect((await asked()).keys, {'custom_meditation', 'custom_reading'});
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(0));
      expect(await asked(), {'custom_reading': 'Reading'});
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: false, day: back(0));
      expect((await asked()).keys, contains('custom_meditation'));
    });

    test('changing its weekdays keeps when it was retired', () async {
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(5));
      final h = _habit('Meditation');
      await LocalDb.updateJournalFieldDef(JournalFieldSpec(
        key: h.key,
        label: h.label,
        kind: h.kind,
        unit: h.unit,
        max: h.max,
        step: h.step,
        weekdays: habitMaskFromDays([1, 3]),
        custom: true,
      ));
      final now = await _stored('Meditation');
      expect(now.weekdays, habitMaskFromDays([1, 3]));
      expect(now.retiredOn, back(5));
    });

    test('days it was not asked for are not days without it', () async {
      // Ticked every third day from 30 to 12 back, retired 10 days ago.
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      for (var i = 12; i <= 30; i += 3) {
        await LocalDb.putJournalMetrics(
            back(i), {'custom_meditation': const JournalMetricValue(1)});
      }
      for (var i = 1; i <= 40; i++) {
        await LocalDb.putMetricSeriesValue(back(i), 'rmssd', 50.0 + i % 5);
      }
      Future<EffectAction> action() async =>
          (await ActionEffectsData.load(days: 60, now: now))
              .actions
              .firstWhere((a) => a.id == 'habit:custom_meditation');
      final before = await action();
      expect(before.withDays.length, 7);
      expect(before.withoutDays, contains(back(1)));
      expect(before.retired, isFalse);

      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(10));
      final after = await action();
      expect(after.withDays, before.withDays);
      expect(after.retired, isTrue);
      expect(after.withoutDays, contains(back(11)));
      for (var i = 1; i <= 10; i++) {
        expect(after.withoutDays, isNot(contains(back(i))), reason: '$i back');
      }

      // Brought back three days ago: the week in between stays out.
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: false, day: back(3));
      final again = await action();
      expect(again.retired, isFalse);
      expect(again.withoutDays, containsAll([back(11), back(3), back(1)]));
      expect(again.withoutDays, isNot(contains(back(10))));
      expect(again.withoutDays, isNot(contains(back(4))));
    });

    test('a range it was retired before does not list it', () async {
      await LocalDb.putJournalFieldDef(_habit('Sauna'));
      for (var i = 40; i <= 50; i++) {
        await LocalDb.putJournalMetrics(
            back(i), {'custom_sauna': const JournalMetricValue(1)});
      }
      await LocalDb.setJournalFieldRetired('custom_sauna',
          retired: true, day: back(39));
      final data = await ActionEffectsData.load(days: 60, now: now);
      List<String> ids(int days) =>
          [for (final a in data.table(days, now: now)) a.action.id];
      expect(ids(60), contains('habit:custom_sauna'));
      expect(ids(30), isNot(contains('habit:custom_sauna')));
    });

    test('a backup brings it along, and an older one does not undo it',
        () async {
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      await LocalDb.putJournalFieldDef(_habit('Sauna'));
      final db = await LocalDb.instance;
      Future<String> backup(String name) async {
        final path = p.join(dir.path, name).replaceAll("'", "''");
        await db.execute("VACUUM INTO '$path'");
        return p.join(dir.path, name);
      }

      final older = await backup('older.db');
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(0));
      final newer = await backup('newer.db');

      // Onto this install: what was retired since the backup stays retired.
      await LocalDb.importFromDbFile(older);
      expect((await _stored('Meditation')).retiredOn, back(0));

      // Onto one that has lost it: back with it, retired as it was.
      await db.delete('journal_field_def');
      await LocalDb.importFromDbFile(newer);
      expect((await _stored('Meditation')).retiredOn, back(0));
      expect((await _stored('Sauna')).retiredOn, isNull);
    });

    test('a database from before the column gets it on open', () async {
      await LocalDb.putJournalFieldDef(_habit('Meditation'));
      final db = await LocalDb.instance;
      await db.execute('ALTER TABLE journal_field_def DROP COLUMN retired_json');
      await LocalDb.close();
      await LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(0));
      expect((await _stored('Meditation')).retiredOn, back(0));
    });

    Future<void> settle(WidgetTester t) async {
      for (final sw = Stopwatch()..start();
          sw.elapsed < const Duration(seconds: 15);) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      await t.pump(const Duration(milliseconds: 400));
    }

    Future<void> open(WidgetTester t, Widget screen,
        {String lang = 'en', double scale = 1, double width = 411}) async {
      t.view.physicalSize = Size(width * 3, 2000 * 3 * scale);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      app.repo = LocalRepositoryImpl(
          getProfileMap: () => const <String, dynamic>{'age': 34});
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: screen,
        ),
      ));
      await settle(t);
      expect(t.takeException(), isNull);
    }

    testWidgets('the check-in stops asking today and still shows yesterday',
        (t) async {
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(_habit('Meditation'));
        await LocalDb.putJournalFieldDef(_habit('Reading'));
      });
      await open(t, const Scaffold(body: DayCheckIn()));
      expect(find.text('Meditation'), findsOneWidget);

      // Retired on another screen: this card is alive and follows.
      await t.runAsync(() => LocalDb.setJournalFieldRetired('custom_meditation',
          retired: true, day: back(0)));
      await settle(t);
      expect(find.text('Meditation'), findsNothing);
      expect(find.text('Reading'), findsOneWidget);

      await t.tap(find.text('Yesterday'));
      await settle(t);
      expect(find.text('Meditation'), findsOneWidget);
    });

    testWidgets('retire it on the Habits tab, then bring it back', (t) async {
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(_habit('Meditation'));
        await LocalDb.putJournalFieldDef(_habit('Reading'));
        for (final d in [1, 2, 5]) {
          await LocalDb.putJournalMetrics(
              back(d), {'custom_meditation': const JournalMetricValue(1)});
        }
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
      expect(find.text('Retired habits'), findsNothing);

      Finder control(String label) => find.byWidgetPredicate(
          (w) => w is Pressable && w.semanticLabel == label);
      await t.tap(control('Retire or remove Meditation'));
      await t.pumpAndSettle();
      expect(find.text('Done with “Meditation”?'), findsOneWidget);
      await t.tap(find.text('Retire'));
      await t.pumpAndSettle();
      await settle(t);

      expect(find.text('Retired habits'), findsOneWidget);
      expect(find.textContaining('3 days done · retired'), findsOneWidget);
      expect(control('Retire or remove Meditation'), findsNothing);
      expect(control('Retire or remove Reading'), findsOneWidget);
      expect(find.text('“Meditation” is retired.'), findsOneWidget);
      expect((await t.runAsync(() => _stored('Meditation')))!.retiredOn,
          isNotNull);

      await t.tap(control('Bring back Meditation'));
      await settle(t);
      expect(find.text('Retired habits'), findsNothing);
      expect(control('Retire or remove Meditation'), findsOneWidget);
      expect((await t.runAsync(() => _stored('Meditation')))!.retired, isEmpty);
    });

    testWidgets('adding a retired habit by name brings it back', (t) async {
      await t.runAsync(() async {
        await LocalDb.putJournalFieldDef(_habit('Meditation'));
        await LocalDb.setJournalFieldRetired('custom_meditation',
            retired: true, day: back(9));
      });
      await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab));
      await t.tap(find.text('Add a habit'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText).last, 'meditation');
      await t.tap(find.widgetWithText(TextButton, 'Add'));
      await t.pumpAndSettle();
      // Asked for its weekdays like a new one, and due on what was picked.
      for (final day in ['Sat', 'Sun']) {
        await t.tap(find.text(day));
      }
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      await settle(t);
      expect(find.textContaining('already track'), findsNothing);
      expect(find.text('“Meditation” is back.'), findsOneWidget);
      final h = (await t.runAsync(() => _stored('Meditation')))!;
      expect(h.retiredOn, isNull);
      expect(h.retired.single.$1, back(9));
      expect(h.weekdays, habitMaskFromDays([1, 2, 3, 4, 5]));
    });

    for (final (lang, scale, width) in const [
      ('de', 1.0, 411.0), ('de', 1.3, 360.0), ('en', 2.0, 360.0),
    ]) {
      testWidgets('lays out: $lang, ${scale}x, ${width}pt', (t) async {
        await t.runAsync(() async {
          await LocalDb.putJournalFieldDef(
              _habit('Kein Bildschirm in der letzten Stunde vor dem Schlafen'));
          await LocalDb.putJournalFieldDef(_habit('Spazieren nach dem Essen'));
          await LocalDb.setJournalFieldRetired(
              customJournalFieldKey('Spazieren nach dem Essen'),
              retired: true,
              day: back(3));
        });
        await open(t, const WellnessScreen(tab: WellnessScreen.habitsTab),
            lang: lang, scale: scale, width: width);
        expect(find.text(lang == 'de' ? 'Beendete Habits' : 'Retired habits'),
            findsOneWidget);
        await t.tap(find.byWidgetPredicate((w) =>
            w is Pressable &&
            (w.semanticLabel ?? '').contains(lang == 'de'
                ? 'beenden oder entfernen'
                : 'Retire or remove')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text(lang == 'de' ? 'Beenden' : 'Retire'), findsOneWidget);
      });
    }
  });
}

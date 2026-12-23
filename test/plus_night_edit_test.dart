// Fork: the night editor and its card. What the user takes back is gone, saving
// does not wait for the analysis, and a night only ever shows its own entry.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/night_queue.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/screens/night_edit.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _day = '2026-12-17', _dayBefore = '2026-12-16';

int _at(int h, [int m = 0, int d = 17]) =>
    DateTime(2026, 12, d, h, m).millisecondsSinceEpoch ~/ 1000;

/// Up at five, or so it seemed when it was saved.
final _early = NightRecord(
  inBed: _at(23, 0, 16),
  asleep: _at(23, 20, 16),
  awake: _at(5),
  up: _at(5, 10),
  edited: true,
);

/// Saves for real; the analysis behind it ends when the test says so.
class _App extends AppState {
  _App() : super.forTesting();
  final analysed = Completer<bool>();
  late final _queue =
      NightQueue(analyse: (_) => analysed.future, log: (_) {});
  @override
  NightQueue get nights => _queue;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _App app;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    dir = await Directory.systemTemp.createTemp('plus_night_edit_');
    LocalDb.dbName = p.join(dir.path, 'plus_night_edit_test.db');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    final db = await LocalDb.instance;
    await db.delete(NightLog.table);
    await db.delete('sleep_override');
    app = _App();
  });
  tearDown(() => app.dispose());
  tearDownAll(() async {
    await LocalDb.close();
    // Windows can still hold a just-closed SQLite file for a moment.
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> show(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(411 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildTheme(Brightness.light),
        home: screen,
      ),
    ));
  }

  Future<void> until(WidgetTester t, bool Function() ok) async {
    for (final sw = Stopwatch()..start();
        sw.elapsed < const Duration(seconds: 15) && !ok();) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(ok(), isTrue);
    expect(t.takeException(), isNull);
  }

  group('saving a night', () {
    /// Open the editor on [was], empty the rows named, save, and hand back
    /// what was stored: the entry and the window the night now goes by.
    Future<(NightRecord, (int, int)?)> save(WidgetTester t, NightRecord was,
        {required bool hasRecord,
        (int, int)? window,
        List<int> clear = const []}) async {
      if (window case (final from, final to)) {
        await t.runAsync(() => LocalDb.putSleepOverride(
            dayId: _day, onsetTs: from, offsetTs: to, source: 'manual'));
      }
      await show(t,
          NightEditScreen(day: _day, initial: was, hasRecord: hasRecord));
      await t.pump();
      // In bed, fell asleep, awake for good, up. From the end, because an
      // emptied row loses its button.
      for (final row in clear.reversed) {
        await t.tap(find.byTooltip('Clear').at(row));
        await t.pump();
      }
      await t.tap(find.text('Save and re-analyse'));
      await until(t, () => app.nights.working(_day));
      return (await t.runAsync(() async {
        final w = await LocalDb.getSleepOverride(_day);
        return (
          (await NightLog.forDay(_day))!,
          w == null ? null : (w['onset_ts'] as int, w['offset_ts'] as int),
        );
      }))!;
    }

    final ends = (_early.inBed!, _early.up!);

    testWidgets('with both ends sets its window', (t) async {
      final (entry, window) = await save(t, _early, hasRecord: false);
      expect(entry.saidAwake, _early.awake);
      expect(window, ends);
    });

    testWidgets('without an end leaves the window to the band', (t) async {
      final (entry, window) =
          await save(t, _early, hasRecord: false, clear: [2, 3]);
      expect(entry.asleep, _early.asleep);
      expect(window, isNull);
    });

    testWidgets('after taking an end back drops the window set with it',
        (t) async {
      final (entry, window) = await save(t, _early,
          hasRecord: true, window: ends, clear: [2, 3]);
      expect(entry.saidAwake, isNull);
      expect(window, isNull,
          reason: 'or the night still ends at the time that was taken back');
    });

    testWidgets('keeps a window the entry never set', (t) async {
      // Set on the card above, after an entry with no end was saved.
      final onCard = (_at(22, 0, 16), _at(8));
      final (_, window) = await save(
          t, NightRecord(inBed: _early.inBed, edited: true),
          hasRecord: true, window: onCard);
      expect(window, onCard);
    });
  });

  group('behind the editor', () {
    final working = find.textContaining('re-analysed in the background');
    final failed = find.textContaining('could not be re-analysed');

    /// The card with an entry, changed and saved. [reads] counts how often the
    /// sleep screen was told to read the night again.
    Future<List<int>> saveOnCard(WidgetTester t) async {
      final reads = <int>[];
      await t.runAsync(() => NightLog.save(_day, _early));
      await show(
          t,
          Scaffold(
              body: NightTimelineCard(const {},
                  day: _day, onChanged: () async => reads.add(1))));
      await until(t, () => find.text('Change').evaluate().isNotEmpty);
      await t.tap(find.text('Change'));
      await until(
          t, () => find.text('Save and re-analyse').evaluate().isNotEmpty);
      await t.tap(find.text('Save and re-analyse'));
      // The spinner that never ended: this used to wait for the analysis.
      await until(t, () => find.byType(NightEditScreen).evaluate().isEmpty);
      return reads;
    }

    testWidgets('the night is analysed with the editor closed', (t) async {
      final reads = await saveOnCard(t);
      expect(working, findsOneWidget);
      expect(reads, isEmpty);

      app.analysed.complete(true);
      await until(t, () => working.evaluate().isEmpty);
      expect(reads, hasLength(1));
      expect(failed, findsNothing);
    });

    testWidgets('a night that could not be analysed says so', (t) async {
      await saveOnCard(t);
      app.analysed.complete(false);
      await until(t, () => failed.evaluate().isNotEmpty);
      expect(working, findsNothing);
      await t.tap(find.text('Try again'));
      await t.pump();
      expect(working, findsOneWidget);
      await until(t, () => failed.evaluate().isNotEmpty);
    });
  });

  testWidgets('stepping to another night does not show this one\'s entry',
      (t) async {
    await t.runAsync(() => NightLog.save(_day, _early));
    Future<void> card(String day) => show(
        t, Scaffold(body: NightTimelineCard(const {}, day: day)));
    final mine = find.textContaining('Entered by you');

    await card(_day);
    await until(t, () => mine.evaluate().isNotEmpty);
    await card(_dayBefore); // the first frame, before anything was read
    expect(mine, findsNothing);
    await card(_day);
    await until(t, () => mine.evaluate().isNotEmpty);
  });
}

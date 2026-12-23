// Fork: the night editor and its card. What the user takes back is gone, and a
// night only ever shows its own entry.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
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

/// What the editor asks of the night's window, in order.
class _App extends AppState {
  _App() : super.forTesting();
  final asked = <String>[];

  @override
  Future<bool> setSleepOverride(String date, DateTime onset, DateTime offset,
      {String source = 'manual', bool requireSubstrate = true}) async {
    asked.add('set');
    return true;
  }

  @override
  Future<void> clearSleepOverride(String date) async => asked.add('clear');

  @override
  Future<void> reanalyzeNight(String day) async => asked.add('again');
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
    await (await LocalDb.instance).delete(NightLog.table);
  });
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
    /// what was stored.
    Future<NightRecord> save(WidgetTester t, NightRecord was,
        {required bool hasRecord, List<int> clear = const []}) async {
      app = _App();
      addTearDown(app.dispose);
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
      await until(t, () => app.asked.isNotEmpty);
      return (await t.runAsync(() => NightLog.forDay(_day)))!;
    }

    testWidgets('with both ends sets its window', (t) async {
      await save(t, _early, hasRecord: false);
      expect(app.asked, ['set']);
    });

    testWidgets('without an end leaves the window to the band', (t) async {
      await save(t, _early, hasRecord: false, clear: [2, 3]);
      expect(app.asked, ['again']);
    });

    testWidgets('after taking an end back drops the window set with it',
        (t) async {
      final now = await save(t, _early, hasRecord: true, clear: [2, 3]);
      expect(now.saidAwake, isNull);
      expect(app.asked, ['clear'],
          reason: 'or the night still ends at the time that was taken back');
    });

    testWidgets('keeps a window the entry never set', (t) async {
      // Set on the card above, after an entry with no end was saved.
      await save(
          t, NightRecord(inBed: _early.inBed, edited: true), hasRecord: true);
      expect(app.asked, ['again']);
    });
  });

  testWidgets('stepping to another night does not show this one\'s entry',
      (t) async {
    app = _App();
    addTearDown(app.dispose);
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

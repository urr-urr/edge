// Fork: "Not a nap" works while another analysis is running. Every button on
// the Naps screen, and the cards under "Detected activities", used to stay
// locked until the day's review was through, up to 90 s after each tap.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  // Two days back, so both are over whatever time the suite runs.
  int at(int h) =>
      DateTime(now.year, now.month, now.day - 2, h).millisecondsSinceEpoch ~/
      1000;
  final day = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(at(10) * 1000));
  Map<String, dynamic> nap(int h) => {
        'start': at(h),
        'end': at(h) + 1800,
        'duration_min': 24,
        'in_bed_min': 30,
        'confidence': .84,
      };
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    LocalDb.dbName = 'plus_naps_test.db';
  });
  Future<void> drop() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
    await drop();
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {'activated_at': 1});
    await LocalDb.putDayResult(
      dayId: day,
      algoVersion: kAlgoVersion,
      windowJson: '{}',
      finalized: true,
      payloadJson: jsonEncode({
        'scalars': {'nap_min': 0},
        'naps': {'value': [], 'count': 0},
      }),
    );
  });
  tearDown(() => DerivationEngine.debugRunning = false);
  tearDownAll(drop);

  Future<List<ActivitySuggestion>> found() => ActivityStore(db)
      .reconcile(ActivityKind.nap, [nap(10), nap(15)]);

  // Ahead of the widget test: the exporter's lock is one static future, and
  // one completed inside a widget test's zone never answers outside it.
  test('a card under "Detected activities" is answered at once', () async {
    final repo = LocalRepositoryImpl(
      getProfileMap: () => const {},
      // The review, behind an analysis that is still running.
      onActivitiesChanged: () => Completer<void>().future,
    );
    final [first, second] = await found();
    const soon = Duration(seconds: 10);
    await repo.discardActivity(first).timeout(soon);
    await repo
        .confirmActivity(second, startTs: second.startTs, endTs: second.endTs)
        .timeout(soon);
    expect(await ActivityStore(db).pending(), isEmpty);
  });

  test('sleep need and debt follow once the other analysis is through',
      () async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await LocalDb.putNapEdit(
        dayId: day, startTs: at(10), endTs: at(10) + 1800, source: 'rejected');
    Future<int> queued() async =>
        (await db.query('activity_review_days')).length;
    DerivationEngine.debugRunning = true;
    unawaited(app.refreshActivityReviews()); // what a tap leaves behind
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await queued(), 1);
    DerivationEngine.debugRunning = false;
    for (final sw = Stopwatch()..start();
        sw.elapsed < const Duration(seconds: 30) && await queued() > 0;) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await queued(), 0);
  });

  testWidgets('one tap each takes two logged naps back', (t) async {
    await t.runAsync(() async {
      for (final s in await found()) {
        await ActivityStore(db)
            .confirm(s, startTs: s.startTs, endTs: s.endTs, auto: true);
      }
      await LocalDb.finishActivityReviews(
          await LocalDb.applyPendingActivityReviews());
    });
    final app = AppState.forTesting()
      ..repo = LocalRepositoryImpl(getProfileMap: () => const {});
    t.view.physicalSize = const Size(411 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
          theme: buildTheme(Brightness.light), home: NapsScreen(day: day)),
    ));
    Future<void> until(bool Function() ok) async {
      for (final sw = Stopwatch()..start();
          sw.elapsed < const Duration(seconds: 20) && !ok();) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(ok(), isTrue);
      expect(t.takeException(), isNull);
    }

    final notANap = find.text('Not a nap'), putBack = find.text('Put it back');
    bool shows(int naps, int removed) =>
        notANap.evaluate().length == naps &&
        putBack.evaluate().length == removed &&
        find.text('Working…').evaluate().isEmpty;
    Future<Map<String, dynamic>> stored() async => jsonDecode((await t.runAsync(
            () => LocalDb.dayResult(day)))!['payload_json'] as String)
        as Map<String, dynamic>;

    await until(() => shows(2, 0));
    // The placeholder fades away first; what is under it cannot be tapped yet.
    await t.pump(const Duration(milliseconds: 600));
    DerivationEngine.debugRunning = true; // the pass after the morning sync
    await t.tap(notANap.first);
    await until(() => shows(1, 1));
    expect((await stored())['scalars']['nap_min'], 24);
    await t.tap(notANap);
    await until(() => shows(0, 2));
    expect((await stored())['scalars']['nap_min'], 0);
    expect(find.text('No naps on this day'), findsOneWidget);
    expect(find.text('That has not been applied'), findsNothing);

    // A nap found again is the one already turned down.
    expect(await t.runAsync(found), isEmpty);

    await t.tap(putBack.first);
    await until(() => shows(1, 1));
    await t.pumpWidget(const SizedBox());
    app.dispose(); // in here: a review that waits holds a timer
  });
}

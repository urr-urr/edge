// Steps count from waking up to waking up on every surface, never from
// midnight: Today's tile, the breakdown, the trend.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/data/wake_day_steps.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/screens/day_steps.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart'
    show HomeData, wakeDayStepsOr;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Three past days, so nothing here depends on the time the test runs at.
  const d1 = '2026-11-10', d2 = '2026-11-11', d3 = '2026-11-12';
  int at(String day, num hour) =>
      localDayStartSec(day)! + (hour * 3600).round();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_plus_wake_day_steps_test.db';
  });

  Future<void> wipe() async {
    await LocalDb.close();
    final dir = await getDatabasesPath();
    for (final s in ['', '-wal', '-shm']) {
      try {
        await databaseFactory.deleteDatabase(p.join(dir, '${LocalDb.dbName}$s'));
      } catch (_) {}
    }
  }

  Future<void> night(String day, num? wakeHour, {int? steps}) =>
      LocalDb.putDayResult(
        dayId: day,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'date': day,
          if (steps != null) 'steps': {'value': steps, 'source': 'phone'},
        }),
        windowJson: wakeHour == null
            ? '{}'
            : jsonEncode({
                'onset_ms': at(day, 0.5) * 1000,
                'offset_ms': at(day, wakeHour) * 1000,
              }),
        finalized: true,
      );

  Future<void> walk(String day, Map<int, int> byHour) =>
      LocalDb.replacePhoneCoverageForDay(day, [
        for (final e in byHour.entries)
          (
            startTs: at(day, e.key),
            endTs: at(day, e.key + 1),
            steps: e.value,
          ),
      ]);

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    await Prefs.reload();
    await wipe();
    // Up at 07:20 and 08:10. The walk home on d2 00:00-01:00 is d1's evening.
    await night(d1, 7 + 1 / 3, steps: 5000);
    await night(d2, 8 + 1 / 6, steps: 4000);
    await night(d3, 7, steps: 100);
    await walk(d1, {7: 1000, 12: 3000, 23: 1000});
    await walk(d2, {0: 1500, 8: 500, 18: 2000});
    await walk(d3, {9: 100});
  });
  tearDownAll(wipe);

  final repo = LocalRepositoryImpl(getProfileMap: () => null);

  test('the walk after midnight is in the evening before', () async {
    final r = (await WakeDaySteps.read(d1))!;
    expect(r.steps.total, 6500);
    expect(r.from, at(d1, 7 + 1 / 3));
    expect(r.to, at(d2, 8 + 1 / 6));
    expect(r.open, isFalse);
    expect((await WakeDaySteps.read(d2))!.steps.total, 2500);
  });

  test("Home's tile, the breakdown and the trend say the same", () async {
    final (m, since) = await wakeDayStepsOr(
        repo, d1, Metric.parse({'value': 5000, 'tier': 'HIGH', 'confidence': 1}));
    expect(m.value, 6500);
    expect(since, isNull, reason: 'that day is over');

    final b = await repo.getDaySteps(d1);
    expect(b['total'], 6500);
    expect(b['from_ts'], at(d1, 7 + 1 / 3));
    expect((b['spans'] as List).length, 4);

    final chart = await WakeDaySteps.recut(
        {d1: 5000.0, d2: 3999.0, d3: 100.0, '2026-11-01': 7000.0});
    expect(chart[d1], 6500);
    expect(chart[d2], 2500);
    // No spans behind it, or a counter that beat them: left alone.
    expect(chart['2026-11-01'], 7000.0);
    expect((await WakeDaySteps.recut({d1: 9000.0}))[d1], 9000.0);
  });

  test('between midnight and the wake-up, today is the day still running',
      () async {
    // 00:40 on d2: its night is not stored yet.
    final now = DateTime.fromMillisecondsSinceEpoch(at(d2, 2 / 3) * 1000);
    await (await LocalDb.instance)
        .delete('day_result', where: 'day_id = ?', whereArgs: [d2]);
    await walk(d2, {0: 1500});
    final r = (await WakeDaySteps.read(d2, now: now))!;
    expect(r.day, d1);
    expect(r.steps.total, 6500);
    expect(r.open, isTrue);
    expect((await WakeDaySteps.read(d1, now: now))!.steps.total, 6500);
  });

  test('entering the wake-up starts the day before the analysis', () async {
    final now = DateTime.fromMillisecondsSinceEpoch(at(d2, 8.75) * 1000);
    await (await LocalDb.instance)
        .delete('day_result', where: 'day_id = ?', whereArgs: [d2]);
    await NightLog.save(d2, NightRecord(awake: at(d2, 8), edited: true));
    final r = (await WakeDaySteps.read(d2, now: now))!;
    expect(r.day, d2);
    expect(r.from, at(d2, 8));
    expect(r.steps.total, 500);
  });

  test('a day with no steps since waking is zero, not the calendar count',
      () async {
    await walk(d2, {0: 1500});
    final now = DateTime.fromMillisecondsSinceEpoch(at(d2, 8.5) * 1000);
    expect((await WakeDaySteps.read(d2, now: now))!.steps.total, 0);
  });

  test('switched off, everything is the calendar day again', () async {
    SharedPreferences.setMockInitialValues({WakeDaySteps.kEnabled: false});
    await Prefs.reload();
    final b = await repo.getDaySteps(d2);
    expect(b['total'], 4000);
    expect(b.containsKey('from_ts'), isFalse);
    expect(await WakeDaySteps.read(d1), isNull);
  });

  test('the chart runs from the wake-up past midnight, in order', () {
    final axis = wakeAxis(at(d1, 7 + 1 / 3), at(d2, 8 + 1 / 6));
    expect(axis.start, at(d1, 7));
    expect(axis.hours, 26);
    DayStepSpan s(String day, int hour, int steps) => DayStepSpan(
        startTs: at(day, hour),
        endTs: at(day, hour + 1),
        steps: steps,
        fromBand: false);
    final (_, phone) =
        hourlySteps([s(d1, 7, 10), s(d1, 23, 20), s(d2, 0, 30)], axis: axis);
    expect(phone.length, 26);
    expect(phone[0], closeTo(10, .01));
    expect(phone[16], closeTo(20, .01));
    expect(phone[17], closeTo(30, .01));
  });

  testWidgets('the breakdown names the window', (t) async {
    for (final scale in [1.0, 2.0]) {
      t.view.physicalSize = Size(390 * 3, 2400 * 3 * scale);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: DayStepsDetail(
            key: ValueKey(scale),
            data: DayStepsData(
              day: d1,
              total: 6500,
              phone: 6500,
              fromTs: at(d1, 7 + 1 / 3),
              toTs: at(d2, 8 + 1 / 6),
              spans: [
                DayStepSpan(
                    startTs: at(d1, 8),
                    endTs: at(d1, 9),
                    steps: 6500,
                    fromBand: false),
              ],
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('From waking up to waking up'),
          findsOneWidget);
    }
  });

  test('HomeData keeps the wake-up through a copy', () {
    expect(
        const HomeData(stepsSince: 5).copyOrIllness('green', null, null)
            .stepsSince,
        5);
  });
}

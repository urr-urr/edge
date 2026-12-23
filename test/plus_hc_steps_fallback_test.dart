// Fork: Health Connect fills ONLY the hours the phone counter never saw.

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/health/health_connect_steps.dart';
import 'package:openstrap_edge/health/phone_pedometer.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_plus_hc_fallback_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });
  tearDownAll(() => LocalDb.close());
  setUp(() async {
    final db = await LocalDb.instance;
    await db.delete('live_coverage');
  });

  DateTime yesterday() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - 1);
  }

  test('uncovered morning hours come from the fallback, counted ones do not',
      () async {
    final asked = <int>[];
    final ped = PhonePedometer(
      // The counter started at 12:00: before that, NOT_COVERED.
      stepReader: (from, to) async =>
          from.hour < 12 ? PhonePedometer.intervalNotCovered : 100,
      fallbackReader: (from, to) async {
        asked.add(from.hour);
        // Health Connect knows the walk at 08:00 and nothing else.
        return from.hour == 8 ? 700 : null;
      },
    );
    final day = yesterday();
    final total = await ped.syncDay(day);
    // Asked only for the uncovered hours.
    expect(asked.every((h) => h < 12), isTrue);
    expect(asked.length, 12);
    // 12 counted hours x 100 + the one Health Connect hour.
    final counted = (await LocalDb.phoneCoverageForDay(dayLabelOf(day)))
        .fold<int>(0, (s, w) => s + w.steps);
    expect(total, counted);
    expect(counted, greaterThanOrEqualTo(11 * 100 + 700));
  });

  test('a day the counter never saw is still unknown without a fallback',
      () async {
    final ped = PhonePedometer(
      stepReader: (from, to) async => PhonePedometer.intervalNotCovered,
    );
    expect(await ped.syncDay(yesterday()), isNull);
  });

  test('a fallback with no records keeps the day unknown, not zero', () async {
    final ped = PhonePedometer(
      stepReader: (from, to) async => PhonePedometer.intervalNotCovered,
      fallbackReader: (from, to) async => null,
    );
    expect(await ped.syncDay(yesterday()), isNull);
    expect(await LocalDb.phoneCoverageForDay(dayLabelOf(yesterday())), isEmpty);
  });

  // ── an hour that is still running ──

  final day = DateTime(2026, 12, 1);

  /// The phone's counter knows 00:00-10:00 (and says 0), not the hour from 10.
  Future<int?> syncAt(DateTime now, {int? hc, int? counter}) => withClock(
        Clock.fixed(now),
        () => PhonePedometer(
          stepReader: (from, to) async => from.hour == 10
              ? counter ?? PhonePedometer.intervalNotCovered
              : 0,
          fallbackReader: (from, to) async => from.hour == 10 ? hc : null,
        ).syncDay(day),
      );

  test('an hour read halfway is read again until it is whole', () async {
    expect(await syncAt(DateTime(2026, 12, 1, 10, 20), hc: 200), 200);
    expect(await syncAt(DateTime(2026, 12, 1, 10, 50), hc: 900), 900);
    expect(await syncAt(DateTime(2026, 12, 1, 12), hc: 950), 950);
    final hour = (await LocalDb.phoneCoverageForDay(dayLabelOf(day)))
        .where((w) => w.steps > 0)
        .single;
    expect(hour.endTs - hour.startTs, 3600);
  });

  test('what the counter had before a reboot is neither lowered nor added to',
      () async {
    await syncAt(DateTime(2026, 12, 1, 10, 12), counter: 400);
    // The reboot takes the hour from the counter; its part stays.
    expect(await syncAt(DateTime(2026, 12, 1, 10, 30), hc: 350), 400);
    expect(await syncAt(DateTime(2026, 12, 1, 10, 40)), 400);
    expect(await syncAt(DateTime(2026, 12, 1, 12), hc: 900), 900);
  });

  // ── whose steps they are ──

  /// A step record exactly as the plugin's Android half sends it: the package
  /// is in `source_name`, `source_id` is always empty (HealthPlugin.kt).
  HealthDataPoint rec(String app, int fromHour, int toHour, int count) =>
      HealthDataPoint.fromHealthDataPoint(HealthDataType.STEPS, {
        'uuid': '$app-$fromHour',
        'value': count,
        'date_from': DateTime(2026, 12, 1, fromHour).millisecondsSinceEpoch,
        'date_to': DateTime(2026, 12, 1, toHour).millisecondsSinceEpoch,
        'source_id': '',
        'source_name': app,
        'recording_method': 2,
      });
  int? othersIn(List<HealthDataPoint> points, int hour) => bestSourceSteps(
      stepRecords(points),
      DateTime(2026, 12, 1, hour),
      DateTime(2026, 12, 1, hour + 1),
      exclude: HealthConnectSteps.ownSources);

  test('two apps that counted the same walk are not added up', () {
    expect(
        othersIn([
          rec('com.google.android.apps.fitness', 8, 9, 700),
          rec('com.sec.android.app.shealth', 8, 9, 650),
        ], 8),
        700);
  });

  test('our own steps are never read back', () {
    final own = [
      rec('wtf.openstrap.openstrap_edge', 8, 9, 5000),
      rec('wtf.openstrap.openstrap_edge.plus', 8, 9, 5000),
    ];
    expect(othersIn(own, 8), isNull);
    expect(
        othersIn([...own, rec('com.google.android.apps.fitness', 8, 9, 700)], 8),
        700);
  });

  test('what rounding leaves of the hour before is not a zero', () {
    final walk = (
      source: 'com.google.android.apps.fitness',
      from: DateTime(2026, 12, 1, 7, 50),
      to: DateTime(2026, 12, 1, 8, 0, 1),
      steps: 120.0,
    );
    expect(
        bestSourceSteps(
            [walk], DateTime(2026, 12, 1, 8), DateTime(2026, 12, 1, 9)),
        isNull);
  });

  test('hours filled with every app added up are put right, others stay',
      () async {
    int sec(int h) => DateTime(2026, 12, 1, h).millisecondsSinceEpoch ~/ 1000;
    await LocalDb.replacePhoneCoverageForDay(dayLabelOf(day), [
      (startTs: sec(8), endTs: sec(9), steps: 1350), // 700 + 650
      (startTs: sec(9), endTs: sec(10), steps: 800), // the phone's counter
      (startTs: sec(10), endTs: sec(11), steps: 500), // only our own
      (startTs: sec(11), endTs: sec(12), steps: 300), // one other app
    ]);
    Future<int> repair() => HealthConnectSteps.repairSummedHours(
          now: DateTime(2026, 12, 23, 12),
          readDay: (d) async => dayLabelOf(d) != dayLabelOf(day)
              ? const []
              : [
                  rec('com.google.android.apps.fitness', 8, 9, 700),
                  rec('com.sec.android.app.shealth', 8, 9, 650),
                  rec('com.google.android.apps.fitness', 9, 10, 700),
                  rec('com.sec.android.app.shealth', 9, 10, 650),
                  rec('wtf.openstrap.openstrap_edge', 10, 11, 500),
                  rec('com.google.android.apps.fitness', 11, 12, 300),
                ],
        );
    expect(await repair(), 2);
    final after = await LocalDb.phoneCoverageForDay(dayLabelOf(day));
    expect({for (final w in after) w.startTs: w.steps},
        {sec(8): 700, sec(9): 800, sec(11): 300});
    expect(await repair(), 0, reason: 'nothing left to put right');
  });
}

// Fork: Health Connect fills ONLY the hours the phone counter never saw.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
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
}

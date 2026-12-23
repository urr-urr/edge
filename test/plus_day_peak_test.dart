// Fork: "Highest heart rate" in the breakdown of the day (and the range on
// Health) is the "Peak HR" of Strain, not the best minute's average.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _day = '2026-12-10';
int _at(int h, int m, [int s = 0]) =>
    DateTime(2026, 12, 10, h, m, s).millisecondsSinceEpoch ~/ 1000;

void main() {
  final repo = LocalRepositoryImpl(getProfileMap: () => const {});
  late Database db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'plus_day_peak_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    db = await LocalDb.instance;
  });
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });

  Future<void> store({Map<String, num>? stats}) => db.insert(
        'day_result',
        {
          'day_id': _day,
          'algo_version': kAlgoVersion,
          'payload_json': jsonEncode({
            'date': _day,
            'hr_stats': ?stats,
            'series': {
              'hr_curve': [
                {'t': _at(4, 12), 'v': 47}, // the calmest minute
                {'t': _at(12, 0), 'v': 140}, // the sprint below, averaged
                {'t': _at(18, 51), 'v': 163}, // the best minute
              ],
            },
          }),
          'window_json': '{}',
          'computed_at': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<void> seconds(int from, List<int> hr) async {
    for (var i = 0; i < hr.length; i++) {
      await db.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': (from + i) * 1000,
        'rec_ts': from + i,
        'counter': from + i,
        'hr': hr[i],
        'device_family': 'gen4',
      });
    }
  }

  Future<(num, int)> high(String key) async {
    final e = ((await repo.getDayTimeline(_day))['highs'] as Map)[key] as Map;
    return (e['v'] as num, e['t'] as int);
  }

  test('both screens name the same peak, at the second it was reached',
      () async {
    await store(stats: {'max': 171, 'min': 44, 'avg': 70});
    await seconds(_at(9, 0), [90, 214, 215, 213, 91]); // the optics, not a heart
    await seconds(_at(12, 0, 20), [150, 169, 171, 172, 171, 168, 150]);
    await seconds(_at(18, 51), [162, 163, 164, 163, 162]);
    await seconds(_at(4, 40), [46, 44, 44, 43, 45, 47]);

    final strain = (await repo.getDayStrain(_day))['hr'] as Map;
    expect(await high('peak_hr'), (strain['max'], _at(12, 0, 23)));
    expect(await high('low_hr'), (strain['min'], _at(4, 40, 2)));
    expect((await repo.getDayHeart(_day))['max_hr'], strain['max']);
  });

  test('once the seconds are gone the value stays, at the best minute',
      () async {
    await db.delete('decoded_onehz');
    expect(await high('peak_hr'), (171, _at(18, 51)));
    expect(await high('low_hr'), (44, _at(4, 12)));
  });

  test('a day without its own figures keeps the curve\'s', () async {
    await store();
    expect(await high('peak_hr'), (163, _at(18, 51)));
    expect(await high('low_hr'), (47, _at(4, 12)));
  });
}

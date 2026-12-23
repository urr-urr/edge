// Fork: a night is read from its start. A day's curves run from midnight to
// midnight, so the signals of a night that began at 22:52 used to start at
// 00:00, an hour to the right of the time under them. The part before midnight
// comes from the day before (evening_before.dart).

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final int _midnight = DateTime(2026, 12, 15).millisecondsSinceEpoch ~/ 1000;
final int _bed = _midnight - 4060; // 22:52:20, inside a five-minute bin
final int _up = _midnight + 6 * 3600 + 2400;

/// The sensor's own count, warming by one a minute, straight across midnight.
int _count(int t) => 30000 + ((t - _midnight) / 60).floor();
double _mean(int bin) => _count(bin) + 2; // over five minutes of [_count]

/// One value every [step] seconds, the first [step] after [from] like a rolling
/// window that has to fill.
List<Map<String, num>> _line(int from, int to, int step, num Function(int) v) =>
    [for (var t = from + step; t < to; t += step) {'t': t, 'v': v(t)}];

/// Both ends included; [zero] is that day's median.
List<Map<String, num>> _temp(int from, int to, double zero) => [
      for (var t = from - from % 300; t < to; t += 300)
        {'t': t, 'v': double.parse((_mean(t) - zero).toStringAsFixed(1))},
    ];

Future<void> _day(String day, int from, int to,
    {required double zero, bool night = false, List<Object>? hrv}) {
  final window = {
    'onset_ms': _bed * 1000,
    'offset_ms': _up * 1000,
    'spt_sec': _up - _bed,
  };
  return LocalDb.putDayResult(
    dayId: day,
    algoVersion: kAlgoVersion,
    windowJson: jsonEncode(night ? window : {}),
    payloadJson: jsonEncode({
      'date': day,
      if (night)
        'sleep': {
          'window': {'value': window},
          'accounting': {
            'value': {'tst_sec': _up - _bed, 'efficiency_pct': 95.0},
            'confidence': .6,
          },
        },
      'series': {
        'hr_curve': _line(from - 60, to, 60, (t) => 50 + t ~/ 600 % 7),
        'hrv_day': hrv ?? _line(from, to, 61, (t) => 40 + t ~/ 600 % 9),
        // As on a real band: the day before ends 264 s short of midnight and
        // the next one begins 339 s after it, a column of the chart apart.
        'resp_day': _line(
            from + (night ? 38 : 50), to, 301, (t) => 13 + t ~/ 900 % 3),
        'skin_temp_day': _temp(from, to, zero),
      },
    }),
  );
}

void main() {
  final repo = LocalRepositoryImpl(getProfileMap: () => const {});
  late Database db;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    LocalDb.dbName = 'plus_night_evening_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    db = await LocalDb.instance;
    // Each day measured from its own median, 640 counts apart.
    await _day('2026-12-14', _midnight - 86400, _midnight, zero: 29280.4);
    await _day('2026-12-15', _midnight, _midnight + 9 * 3600,
        zero: 29920.4, night: true);
    final batch = db.batch();
    for (var t = _bed - 600; t < _midnight + 3 * 3600; t += 10) {
      batch.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': t * 1000,
        'rec_ts': t,
        'counter': t,
        'hr': 50,
        'skin_temp_cand': _count(t),
        'device_family': 'gen4',
      });
    }
    await batch.commit(noResult: true);
  });
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });

  List<(int, num)> lane(Map<String, dynamic> timeline, String key) => [
        for (final e in timeline[key] as List)
          ((e['t'] as num).toInt(), e['v'] as num),
      ];
  const lanes = ['hr', 'hrv', 'resp', 'skin_temp'];

  test('every signal reaches back to the start of the night, once', () async {
    final d = await SleepData.load(repo, want: '2026-12-15');
    final own = await repo.getDayTimeline('2026-12-15');
    for (final key in lanes) {
      final all = lane(d.timeline, key), day = lane(own, key);
      expect(day.first.$1, greaterThanOrEqualTo(_midnight), reason: key);
      expect(all.first.$1, inInclusiveRange(_bed, _bed + 301), reason: key);
      for (var i = 1; i < all.length; i++) {
        expect(all[i].$1, greaterThan(all[i - 1].$1), reason: key);
      }
      // The day's own part is what it was.
      expect(all.sublist(all.length - day.length), day, reason: key);
    }
    // One scale for the temperature: it warms on across midnight, where the
    // two days' stored values are 640 apart.
    for (final (t, v) in lane(d.timeline, 'skin_temp')) {
      final bin = math.max(t - t % 300, _bed - _bed % 300);
      expect(v, closeTo(_mean(bin) - 29920.4, .11), reason: '$t');
    }
  });

  test('a night that began after midnight stays as it was', () async {
    final own = await repo.getDayTimeline('2026-12-15');
    for (final from in [null, _midnight, _midnight + 1200]) {
      expect(await repo.getNightTimeline('2026-12-15', from: from), own);
    }
    // No day before it: nothing to add, and nothing breaks.
    final first = await repo.getDayTimeline('2026-12-14');
    final asked = await repo.getNightTimeline('2026-12-14',
        from: _midnight - 86400 - 3600);
    for (final key in lanes) {
      expect(asked[key], first[key]);
    }
  });

  test('an evening value the day line would refuse is refused here too',
      () async {
    await _day('2026-12-14', _midnight - 86400, _midnight, zero: 29280.4, hrv: [
      {'t': _bed + 100, 'v': 44},
      {'t': _bed + 200, 'v': 480}, // missed beats
      {'t': _bed + 300, 'v': 46},
    ]);
    final t = await repo.getNightTimeline('2026-12-15', from: _bed);
    expect(lane(t, 'hrv').where((e) => e.$1 < _midnight),
        [(_bed + 100, 44), (_bed + 300, 46)]);
    await _day('2026-12-14', _midnight - 86400, _midnight, zero: 29280.4);
  });

  // What the chart draws: a value in the first column under the start time,
  // and one line over midnight.
  Future<List<List<double?>>> drawn(
      WidgetTester t, Map<String, dynamic> timeline, SleepData d) async {
    t.view.physicalSize = const Size(411 * 3, 4000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: SleepDetail(
          key: UniqueKey(),
          data: SleepData(day: d.day, night: d.night, timeline: timeline)),
    ));
    await t.pump(const Duration(seconds: 1));
    final chart = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is NightStack);
    return (t.widget<CustomPaint>(chart).painter! as NightStack).series;
  }

  testWidgets('the lines start under the start time and cross midnight',
      (t) async {
    final d = (await t.runAsync(() => SleepData.load(repo, want: '2026-12-15')))!;
    final series = await drawn(t, d.timeline, d);
    expect(series, hasLength(4));
    for (final (i, line) in series.indexed) {
      expect(line.indexWhere((v) => v != null), lessThanOrEqualTo(1),
          reason: lanes[i]);
      expect(line.skip(1).take(line.length - 2), everyElement(isNotNull),
          reason: lanes[i]);
    }

    // Twenty minutes without the band there stay a gap.
    final off = {
      ...d.timeline,
      'resp': [
        for (final e in d.timeline['resp'] as List)
          if (((e['t'] as num) - _midnight).abs() > 600) e,
      ],
    };
    final resp = (await drawn(t, off, d))[2];
    expect(resp.skip(2).take(resp.length - 4), contains(isNull));
  });

  test('once the seconds are gone the temperature starts at midnight',
      () async {
    await db.delete('decoded_onehz');
    final t = await repo.getNightTimeline('2026-12-15', from: _bed);
    expect(lane(t, 'skin_temp').first.$1, _midnight);
    expect(lane(t, 'hr').first.$1, lessThan(_bed + 61));
  });
}

// Smart wake waits for the sleep need: no early buzz in the window until
// tonight's sleep reached the learned need (the bug: woken in the first minute
// of the window, far short of the need).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/smart_wake_need.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sleptSoFarSec', () {
    const onset = 1800000000;
    test('the analysed night as it stands when it reaches now', () {
      const n = NightSoFar(
          onsetSec: onset, offsetSec: onset + 6 * 3600, tstSec: 5 * 3600);
      expect(sleptSoFarSec(n, onset + 6 * 3600), 5 * 3600);
    });
    test('the minutes since its end count at its efficiency', () {
      // 6 h window, 5 h asleep; one more hour at 5/6.
      const n = NightSoFar(
          onsetSec: onset, offsetSec: onset + 6 * 3600, tstSec: 5 * 3600);
      expect(sleptSoFarSec(n, onset + 7 * 3600), 5 * 3600 + 3000);
    });
    test('a stored night too old to say anything about now: unknown', () {
      const n = NightSoFar(
          onsetSec: onset, offsetSec: onset + 3600, tstSec: 3000);
      expect(sleptSoFarSec(n, onset + 3600 + kSmartWakeMaxGapSec + 1), isNull);
      // Yesterday's night is not tonight's.
      const old = NightSoFar(
          onsetSec: onset, offsetSec: onset + 8 * 3600, tstSec: 7 * 3600);
      expect(sleptSoFarSec(old, onset + 19 * 3600), isNull);
    });
    test('nothing stored, or an empty window: unknown', () {
      expect(sleptSoFarSec(null, onset), isNull);
      expect(
          sleptSoFarSec(
              const NightSoFar(onsetSec: onset, offsetSec: onset, tstSec: 0),
              onset),
          isNull);
    });
  });

  group('sleepNeedGate', () {
    test('short of the need: no early buzz', () {
      final g = sleepNeedGate(needMin: 480, sleptSec: 6 * 3600);
      expect(g, SmartWakeNeedGate.notMet);
      expect(smartWakeNeedAllows(g), isFalse);
    });
    test('the need reached: light sleep may wake', () {
      final g = sleepNeedGate(needMin: 480, sleptSec: 8 * 3600);
      expect(g, SmartWakeNeedGate.met);
      expect(smartWakeNeedAllows(g), isTrue);
    });
    test('an unknown night is never assumed long enough', () {
      final g = sleepNeedGate(needMin: 480, sleptSec: null);
      expect(g, SmartWakeNeedGate.sleepUnknown);
      expect(smartWakeNeedAllows(g), isFalse);
    });
    test('no learned need: smart wake as before', () {
      final g = sleepNeedGate(needMin: null, sleptSec: 3 * 3600);
      expect(g, SmartWakeNeedGate.needUnknown);
      expect(smartWakeNeedAllows(g), isTrue);
    });
  });

  group('reading tonight from the store', () {
    late String today;
    late DateTime now;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_plus_smart_wake_need_test.db';
      SharedPreferences.setMockInitialValues(const {});
      await Prefs.reload();
    });

    Future<void> wipe() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(
          p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    }

    Future<void> night({required int sleptH, int windowH = 0}) async {
      final edge = now.millisecondsSinceEpoch ~/ 1000;
      final onset = edge - (windowH == 0 ? sleptH + 1 : windowH) * 3600;
      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'sleep': {
            'window': {
              'value': {'onset_ms': onset * 1000, 'offset_ms': edge * 1000},
            },
            'accounting': {
              'value': {'tst_sec': sleptH * 3600},
            },
          },
        }),
        windowJson:
            jsonEncode({'onset_ms': onset * 1000, 'offset_ms': edge * 1000}),
      );
    }

    setUp(() async {
      await wipe();
      now = DateTime.now();
      today = todayLabel(now);
    });
    tearDownAll(wipe);

    test('6 h asleep, 8 h needed: the window stays quiet', () async {
      await LocalDb.putMetricSeriesValue(today, 'sleep_need_min', 480);
      await night(sleptH: 6);
      final r = await SmartWakeNeedReader()
          .check(windowEnd: now.add(const Duration(minutes: 20)), now: now);
      expect(r.gate, SmartWakeNeedGate.notMet);
      expect(r.sleptSec, 6 * 3600);
      expect(r.allows, isFalse);
      expect(SmartWakeNeed.last.value?.gate, SmartWakeNeedGate.notMet);
    });

    test('8 h asleep, 7:30 needed: may wake early', () async {
      await LocalDb.putMetricSeriesValue(today, 'sleep_need_min', 450);
      await night(sleptH: 8);
      final r = await SmartWakeNeedReader()
          .check(windowEnd: now.add(const Duration(minutes: 20)), now: now);
      expect(r.gate, SmartWakeNeedGate.met);
      expect(r.allows, isTrue);
    });

    test('the need built yesterday evening counts for this night', () async {
      await LocalDb.putMetricSeriesValue(
          dayLabelBefore(today, 1)!, 'sleep_need_min', 480);
      await night(sleptH: 5);
      final r = await SmartWakeNeedReader()
          .check(windowEnd: now.add(const Duration(minutes: 20)), now: now);
      expect(r.needMin, 480);
      expect(r.gate, SmartWakeNeedGate.notMet);
    });

    test('a need but no analysed night: no early buzz', () async {
      await LocalDb.putMetricSeriesValue(today, 'sleep_need_min', 480);
      final r = await SmartWakeNeedReader()
          .check(windowEnd: now.add(const Duration(minutes: 20)), now: now);
      expect(r.gate, SmartWakeNeedGate.sleepUnknown);
      expect(r.allows, isFalse);
    });

    test('no need learned: as before', () async {
      await night(sleptH: 4);
      final r = await SmartWakeNeedReader()
          .check(windowEnd: now.add(const Duration(minutes: 20)), now: now);
      expect(r.gate, SmartWakeNeedGate.needUnknown);
      expect(r.allows, isTrue);
    });

    test('the switch is on unless turned off', () async {
      expect(SmartWakeNeed.enabled, isTrue);
      Prefs.setBool(SmartWakeNeed.kEnabled, false);
      expect(SmartWakeNeed.enabled, isFalse);
      Prefs.setBool(SmartWakeNeed.kEnabled, true);
    });
  });

  test('a window_json without the payload block still gives the window', () {
    final n = nightSoFarOf({
      'payload_json': jsonEncode({
        'sleep': {
          'accounting': {
            'value': {'tst_sec': 3600},
          },
        },
      }),
      'window_json': jsonEncode({'onset_ms': 1000000, 'offset_ms': 5000000}),
    });
    expect(n?.onsetSec, 1000);
    expect(n?.offsetSec, 5000);
    expect(n?.tstSec, 3600);
    expect(nightSoFarOf({'skipped': 1, 'payload_json': '{}'}), isNull);
  });
}

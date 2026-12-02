// "I am awake" / "I got up" ends the night: Home must not go on saying
// "Sleeping…" until the band has recorded another hour.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/models/payloads.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('recoveryStateOf with the user\'s wake', () {
    const wake = 1800000000;
    test('the record reaches it: final at once', () {
      expect(
          recoveryStateOf(
              wakeSec: wake, dataEdgeSec: wake, userWakeSec: wake),
          RecoveryState.finalReady);
      // Lying in: the window runs to "got up", the sleep was over before.
      expect(
          recoveryStateOf(
              wakeSec: wake + 1200, dataEdgeSec: wake + 60, userWakeSec: wake),
          RecoveryState.finalReady);
    });
    test('the record stops short of it: finishing up, never "sleeping"', () {
      expect(
          recoveryStateOf(
              wakeSec: wake, dataEdgeSec: wake - 1800, userWakeSec: wake),
          RecoveryState.provisional);
    });
    test('unsaid, nothing changes', () {
      expect(recoveryStateOf(wakeSec: wake, dataEdgeSec: wake),
          RecoveryState.nightInProgress);
    });
    test('no window stays no claim', () {
      expect(
          recoveryStateOf(wakeSec: null, dataEdgeSec: wake, userWakeSec: wake),
          isNull);
    });
  });

  group('on Home', () {
    late String today;
    late int wake, onset;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_plus_user_wake_test.db';
    });

    Future<void> wipe() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(
          p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    }

    setUp(() async {
      await wipe();
      today = todayLabel();
      // Woke 20 minutes ago; the band's record ends right there.
      wake = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 20 * 60;
      onset = wake - 8 * 3600;
      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'scalars': {'readiness': 64},
          'data_edge_sec': wake,
          'sleep': {
            'window': {
              'value': {'onset_ms': onset * 1000, 'offset_ms': wake * 1000},
            },
            'accounting': {
              'value': {'tst_sec': 7 * 3600},
            },
          },
        }),
        windowJson:
            jsonEncode({'onset_ms': onset * 1000, 'offset_ms': wake * 1000}),
      );
    });
    tearDownAll(wipe);

    Future<Map<String, dynamic>> head() async {
      await LocalDb.refreshComputeFreshness();
      return todayHeadlineOf(
          await LocalRepositoryImpl(getProfileMap: () => {}).getToday());
    }

    test('unsaid: still sleeping', () async {
      expect((await head())['recovery_state'], 'night_in_progress');
    });

    test('"woke up for good" alone gives the recovery', () async {
      await NightLog.save(today, NightRecord(awake: wake, edited: true));
      final h = await head();
      expect(h['recovery_state'], 'final');
      expect(h['recovery'], 64);
    });

    test('"got up" alone gives the recovery', () async {
      await NightLog.save(today, NightRecord(up: wake, edited: true));
      expect((await head())['recovery_state'], 'final');
    });

    test('so does a window typed in on the Sleep screen', () async {
      await LocalDb.putSleepOverride(
          dayId: today, onsetTs: onset, offsetTs: wake, source: 'manual');
      expect((await head())['recovery_state'], 'final');
    });

    test('a later wake than the record: finishing up, with the number so far',
        () async {
      await NightLog.save(today, NightRecord(up: wake + 900, edited: true));
      final h = await head();
      expect(h['recovery_state'], 'provisional');
      expect(h['recovery'], 64);
    });

    test('only an awakening in the night: still sleeping', () async {
      await NightLog.save(today,
          NightRecord(wakes: [(wake - 3600, wake - 3000)], edited: true));
      expect((await head())['recovery_state'], 'night_in_progress');
      // Live tile taps are not an entry either.
      await NightLog.save(
          today, NightRecord(tileWakes: [(wake - 3600, wake - 3000)]));
      expect((await head())['recovery_state'], 'night_in_progress');
    });

    test('a confirmed auto window is the band\'s wake, not the user\'s',
        () async {
      await LocalDb.putSleepOverride(
          dayId: today, onsetTs: onset, offsetTs: wake, source: 'confirmed');
      expect((await head())['recovery_state'], 'night_in_progress');
    });
  });
}

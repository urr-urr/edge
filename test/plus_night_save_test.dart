// Fork: saving a night in the editor. The entry is on disk at once; the night
// is analysed behind it, also when another analysis is running or the app is
// closed in between.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/night_queue.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/synthetic_day.dart';

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

NightRecord _entry(DateTime bed, DateTime up) => NightRecord(
      inBed: _sec(bed),
      asleep: _sec(bed) + 900,
      awake: _sec(up) - 600,
      up: _sec(up),
      edited: true,
    );

Future<void> _until(bool Function() ok) async {
  for (final sw = Stopwatch()..start();
      sw.elapsed < const Duration(seconds: 90) && !ok();) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'plus_night_save_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });
  tearDownAll(() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  group('the queue', () {
    NightQueue queue(Future<bool> Function(String) analyse) {
      final q = NightQueue(analyse: analyse, log: (_) {});
      addTearDown(q.dispose);
      return q;
    }

    test('does the night saved last first, one at a time', () async {
      final done = <String>[];
      var open = 0;
      final q = queue((day) async {
        expect(++open, 1);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        open--;
        done.add(day);
        return true;
      });
      q
        ..add('a')
        ..add('b')
        ..add('c');
      expect(q.working('b'), isTrue);
      await _until(() => !q.working('b'));
      expect(done, ['a', 'c', 'b'], reason: 'a had already begun');
    });

    test('a night saved again while it is analysed is done again', () async {
      final seen = <int>[];
      var saved = 1;
      late final NightQueue q;
      q = queue((day) async {
        final read = saved;
        if (seen.isEmpty) {
          saved = 2;
          q.add(day);
        }
        await Future<void>.delayed(Duration.zero);
        seen.add(read);
        return true;
      });
      q.add('a');
      await _until(() => !q.working('a'));
      expect(seen, [1, 2]);
    });

    test('says when it failed, and tries again when asked', () async {
      var ok = false;
      final q = queue((_) async => ok ? true : throw StateError('locked'));
      q.add('a');
      await _until(() => q.failed('a'));
      expect(q.working('a'), isFalse);
      ok = true;
      q.add('a');
      expect(q.failed('a'), isFalse);
      await _until(() => !q.working('a'));
      expect(q.failed('a'), isFalse);
      expect(Prefs.getString(NightQueue.kPending, '?'), isEmpty);
    });

    test('what a closed app left undone is done at the next start', () async {
      // Never finishes, as when the process is killed in the middle.
      queue((_) async => throw StateError('locked')).add('a');
      queue((_) => Future<bool>.delayed(const Duration(days: 1))).add('b');
      Prefs.setString(NightQueue.kPending, 'a,b');
      final done = <String>[];
      final q = queue((day) async {
        done.add(day);
        return true;
      })
        ..resume();
      await _until(() => !q.working('a') && !q.working('b'));
      expect(done, unorderedEquals(['a', 'b']));
      expect(Prefs.getString(NightQueue.kPending, '?'), isEmpty);
    });
  });

  group('on a real night', () {
    final now = DateTime.now();
    // Before last night's, so all of it is on the phone whatever the hour.
    final night = DateTime(now.year, now.month, now.day - 1);
    final day = dayLabelOf(night);
    final before = dayLabelOf(DateTime(now.year, now.month, now.day - 2));
    final bed = DateTime(night.year, night.month, night.day - 1, 23, 40);
    final up = DateTime(night.year, night.month, night.day, 6, 20);

    Future<(int?, int?)> window(String day) async {
      final w = DerivationEngine.storedWindowSpan(
          (await LocalDb.dayResult(day))?['window_json']);
      return (w?.startSec, w?.endSec);
    }

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      var committed = 0;
      for (final back in [2, 1]) {
        final d = SyntheticDay(DateTime(now.year, now.month, now.day - back));
        for (final (raws, samples) in d.primaryBatches()) {
          final keep = [
            for (var j = 0; j < raws.length; j++)
              if (raws[j].recTs! > committed && raws[j].recTs! < _sec(now)) j,
          ];
          if (keep.isEmpty) continue;
          await LocalDb.commitSyncBatch(
              [for (final j in keep) raws[j]], [for (final j in keep) samples[j]],
              deviceFamily: 'gen4');
          committed = raws[keep.last].recTs!;
        }
      }
      await DerivationEngine().run(_profile, heavy: true);
    });

    test('the entry is stored at once and the night follows', () async {
      final app = AppState.forTesting()..user = _profile.toMap();
      addTearDown(app.dispose);
      final (wasFrom, wasTo) = await window(day);
      expect(wasFrom, isNotNull, reason: 'the night was never analysed');
      final other = (await LocalDb.dayResult(before))!['computed_at'];
      DerivationEngine.debugRunning = true; // the pass after the morning sync
      addTearDown(() => DerivationEngine.debugRunning = false);

      final sw = Stopwatch()..start();
      expect(await app.saveNight(day, _entry(bed, up)), isTrue);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
          reason: 'the editor closes on this, not on the analysis');
      expect((await NightLog.forDay(day))?.up, _sec(up));
      expect((await LocalDb.getSleepOverride(day))?['onset_ts'], _sec(bed));
      expect(app.nights.working(day), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(app.nights.working(day), isTrue);
      expect(await window(day), (wasFrom, wasTo));

      DerivationEngine.debugRunning = false;
      await _until(() => !app.nights.working(day));
      expect(app.nights.failed(day), isFalse);
      final (from, to) = await window(day);
      expect(from, closeTo(_sec(bed), 120));
      expect(to, closeTo(_sec(up), 120));
      expect((await LocalDb.dayResult(before))!['computed_at'], other,
          reason: 'a night not touched is not analysed along');
    });

    test('taking the entry back gives the night to the band again', () async {
      final app = AppState.forTesting()..user = _profile.toMap();
      addTearDown(app.dispose);
      final (typed, _) = await window(day);
      expect(typed, closeTo(_sec(bed), 120));
      expect(await app.saveNight(day, NightRecord.empty, dropWindow: true),
          isTrue);
      expect(await NightLog.forDay(day), isNull);
      expect(await LocalDb.getSleepOverride(day), isNull);
      await _until(() => !app.nights.working(day));
      final (from, _) = await window(day);
      expect(from, isNot(closeTo(_sec(bed), 120)));
    });

    test('a settled night is analysed again too', () async {
      final app = AppState.forTesting()..user = _profile.toMap();
      addTearDown(app.dispose);
      await (await LocalDb.instance).update('day_result', {'finalized': 1},
          where: 'day_id = ?', whereArgs: [day]);
      await app.saveNight(day, _entry(bed, up));
      await _until(() => !app.nights.working(day));
      final (from, _) = await window(day);
      expect(from, closeTo(_sec(bed), 120));
    });
  });

  test('a night whose recording is gone says so and keeps the entry', () async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    const old = '2026-01-10';
    await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor,
        '${_sec(DateTime(2026, 2))}');
    expect(
        await app.saveNight(
            old, _entry(DateTime(2026, 1, 9, 23), DateTime(2026, 1, 10, 7))),
        isFalse);
    expect(await NightLog.forDay(old), isNotNull);
    expect(await LocalDb.getSleepOverride(old), isNull);
    expect(app.nights.working(old), isFalse);
  });
}

const _profile = Profile(ageYears: 32, weightKg: 72, heightCm: 176, sex: 'm');

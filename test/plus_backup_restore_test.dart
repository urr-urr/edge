// Fork: what Edge+ adds to the app survives a phone change — the nights the
// user entered (a table of its own) and the band-timer routines with their
// Quick Settings tiles (a native store, so not in the database at all).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/auto_backup.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/state/band_timers.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup/backup_support.dart';
import 'support/synthetic_day.dart';

const _day = '2026-12-17';

const _night = NightRecord(
  inBed: 1797459000,
  asleep: 1797460200,
  wakes: [(1797470000, 1797471200)],
  awake: 1797487200,
  up: 1797488100,
  edited: true,
);

NightRecord _asleepAt(int ts) => NightRecord(asleep: ts, edited: true);

/// Change the backup at [path] the way a version before this one, or another
/// app, would have written it.
Future<void> _inBackup(
    String path, Future<void> Function(Database db) body) async {
  final db = await databaseFactoryFfi.openDatabase(path,
      options: OpenDatabaseOptions(singleInstance: false));
  try {
    await body(db);
  } finally {
    await db.close();
  }
}

/// One phone's native timer store: BandTimers.kt as far as a backup meets it.
class _Phone {
  final routines = <Map<Object?, Object?>>[];
  final tiles = <String, String>{};
  final runs = <Map<Object?, Object?>>[];

  /// Routine ids this phone refuses to store.
  final refuses = <String>{};

  void add(String id, String name, List<int> steps, String strength,
      {int? tile}) {
    routines.add(
        {'id': id, 'name': name, 'steps': steps, 'strength': strength});
    if (tile != null) tiles['$tile'] = id;
  }

  Future<Object?> _handle(MethodCall call) async {
    final a = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'state':
        return {
          'routines': routines,
          'runs': runs,
          'tiles': tiles,
          'canAddTile': true,
          'canPin': true,
        };
      case 'saveRoutine':
        if (refuses.contains(a['id'])) {
          throw PlatformException(code: 'band_timer');
        }
        final i = routines.indexWhere((r) => r['id'] == a['id']);
        i < 0 ? routines.add(a) : routines[i] = a;
        return true;
      case 'assignTile':
        // One routine, one tile: moving it frees its old slot.
        tiles.removeWhere((_, id) => id == a['routine']);
        tiles['${a['slot']}'] = a['routine'] as String;
        return null;
    }
    throw MissingPluginException(call.method);
  }

  /// From here on the app runs on this phone.
  Future<void> use() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('openstrap/band_timer'), _handle);
    await BandTimers.refresh();
  }
}

void main() {
  late BackupEnv env;
  setUpAll(() async => env = await BackupEnv.create('plus_backup_test.db'));
  tearDownAll(() async => env.dispose());
  setUp(() async => env.wipe());

  group('nights the user entered', () {
    Future<void> put(String day, NightRecord r, int updatedAt) async {
      await NightLog.save(day, r);
      await (await LocalDb.instance).update(
          NightLog.table, {'updated_at': updatedAt},
          where: 'day_id = ?', whereArgs: [day]);
    }

    test('are back on a new phone, and open screens hear of it', () async {
      await NightLog.save(_day, _night);
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      final seen = NightLog.revision.value;
      final counts = await LocalDb.importFromDbFile(backup);
      expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
      expect(counts[NightLog.table], 1);
      expect(NightLog.revision.value, greaterThan(seen));
    });

    test('are in the backups older versions wrote', () async {
      final backup = await LocalDb.exportCopy();
      // Spelled out, not built from today's code: this is what those files
      // hold, whatever the table looks like by now.
      await _inBackup(backup, (db) async {
        await db.execute('DROP TABLE IF EXISTS plus_night_log');
        await db.execute('CREATE TABLE plus_night_log (day_id TEXT PRIMARY KEY, '
            'json TEXT NOT NULL, updated_at INTEGER NOT NULL)');
        await db.insert('plus_night_log', {
          'day_id': _day,
          'json': '{"in_bed":1797459000,"asleep":1797460200,'
              '"awake":1797487200,"up":1797488100,'
              '"wakes":[[1797470000,1797471200]],"tile_wakes":[],'
              '"edited":true}',
          'updated_at': 1797490000000,
        });
      });

      await env.wipe();
      await LocalDb.importFromDbFile(backup);
      expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
    });

    test('newer entry wins, night by night, on a phone already in use',
        () async {
      await put('2026-12-10', _asleepAt(11), 1000);
      await put('2026-12-11', _asleepAt(21), 3000);
      await put('2026-12-12', _asleepAt(31), 1000);
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      await put('2026-12-10', _asleepAt(12), 2000); // corrected since
      await put('2026-12-11', _asleepAt(22), 2000); // older than the backup's
      await put('2026-12-13', _asleepAt(42), 2000); // only here
      await LocalDb.importFromDbFile(backup);
      expect(
          await NightLog.asleepOn(
              ['2026-12-10', '2026-12-11', '2026-12-12', '2026-12-13']),
          {'2026-12-10': 12, '2026-12-11': 21, '2026-12-12': 31,
            '2026-12-13': 42});

      // Once more changes nothing.
      await LocalDb.importFromDbFile(backup);
      expect(await NightLog.asleepOn(['2026-12-10', '2026-12-11']),
          {'2026-12-10': 12, '2026-12-11': 21});
    });

    test('stay when the backup is the official app\'s, without the table',
        () async {
      final backup = await LocalDb.exportCopy();
      await _inBackup(
          backup, (db) => db.execute('DROP TABLE IF EXISTS plus_night_log'));
      await NightLog.save(_day, _night);
      await LocalDb.importFromDbFile(backup);
      expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
    });

    group('and taps on the "Awake in the night" tile', () {
      // "Delete everything" does not reach the tile's own store, so the next
      // start writes its old taps into the emptied table again.
      Future<void> replayTaps() async {
        await absorbTileMarks([
          (DateTime(2026, 12, 17, 3), true),
          (DateTime(2026, 12, 17, 3, 20), false),
        ]);
        expect((await NightLog.forDay(_day))?.edited, isFalse);
      }

      test('replayed after a reset never beat an entry from the backup',
          () async {
        await setPrefs({'theme_choice': 'dark'});
        await NightLog.save(_day, _night);
        final backup = await LocalDb.exportCopy();

        await env.wipe();
        await setPrefs({'theme_choice': 'light'});
        await replayTaps();
        await LocalDb.importFromDbFile(backup);
        expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
        // Nor do they make it a phone in use, whose settings would stay.
        expect((await allPrefs())['theme_choice'], 'dark');
      });

      test('stamped as an entry by an older version do not either', () async {
        await NightLog.save(_day, _night);
        final backup = await LocalDb.exportCopy();

        await env.wipe();
        await replayTaps();
        await (await LocalDb.instance).update(NightLog.table, {
          'updated_at': DateTime.now().millisecondsSinceEpoch + 60000,
        });
        await LocalDb.close(); // the update to this version
        await LocalDb.importFromDbFile(backup);
        expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
      });

      test('in a backup never beat an entry on the phone', () async {
        await replayTaps();
        final backup = await LocalDb.exportCopy();

        await env.wipe();
        await put(_day, _night, 1000);
        await LocalDb.importFromDbFile(backup);
        expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
      });

      test('stamped as an entry in an older version\'s backup do not either',
          () async {
        await replayTaps();
        final backup = await LocalDb.exportCopy();
        await _inBackup(
            backup,
            (db) => db.update('plus_night_log', {
                  'updated_at': DateTime.now().millisecondsSinceEpoch + 60000,
                }));

        await env.wipe();
        await NightLog.save(_day, _night);
        await LocalDb.importFromDbFile(backup);
        expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
      });
    });

    test('are kept, and announced, when a later part of the restore fails',
        () async {
      await NightLog.save(_day, _night);
      await env.seedData();
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      final seen = NightLog.revision.value;
      LocalDb.debugBeforePageCommit = (txn) async {
        // The nights are in by the time the second-by-second rows arrive.
        if ((await txn.query(NightLog.table)).isNotEmpty) {
          throw StateError('storage full');
        }
      };
      addTearDown(() => LocalDb.debugBeforePageCommit = null);
      await expectLater(LocalDb.importFromDbFile(backup), throwsStateError);
      expect((await NightLog.forDay(_day))?.toJson(), _night.toJson());
      expect(NightLog.revision.value, greaterThan(seen));
    });

    test('still count when the new phone works the night out again', () async {
      final truth = SyntheticDay(DateTime(2026, 10, 4));
      const day = '2026-10-04';
      int at(DateTime t, [int minutes = 0]) =>
          SyntheticDay.sec(t) + minutes * 60;
      for (final (raws, samples) in truth.primaryBatches()) {
        await LocalDb.commitSyncBatch(raws, samples);
      }
      Future<num> asleepMin() async {
        expect(
            await DerivationEngine().runDays(
                const Profile(ageYears: 32, weightKg: 72, heightCm: 176, sex: 'm'),
                {day},
                force: true),
            1);
        final b = jsonDecode((await LocalDb.dayResult(day))!['payload_json']
            as String) as Map;
        return (b['scalars'] as Map)['tst_min'] as num;
      }

      // The night as the editor saves it: the window, and an hour awake at 3.
      final onset = at(truth.inBed), offset = at(truth.sleepOffset, 10);
      await LocalDb.putSleepOverride(
          dayId: day, onsetTs: onset, offsetTs: offset, source: 'manual');
      final measured = await asleepMin();
      final three = at(DateTime(2026, 10, 4, 3));
      await NightLog.save(
          day,
          NightRecord(
            inBed: onset,
            asleep: at(truth.sleepOnset),
            wakes: [(three, three + 3600)],
            awake: at(truth.sleepOffset),
            up: offset,
            edited: true,
          ));
      final entered = await asleepMin();
      expect(entered, lessThan(measured - 30));
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      await LocalDb.importFromDbFile(backup);
      expect(await asleepMin(), entered);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('survive the rebuild of a database that will not open', () async {
      await NightLog.save(_day, _night);
      await LocalDb.close();
      // An upgrade step that throws, as in startup_and_rebuild_recovery_test:
      // the old file is put aside and its rows are read back into a new one.
      final raw = await databaseFactory
          .openDatabase(p.join(env.dbDir, LocalDb.dbName));
      await raw.execute('CREATE TABLE _raw_old (hex TEXT)');
      await raw.execute('PRAGMA user_version = 2');
      await raw.close();

      LocalDb.lastRebuild = null;
      final back = await NightLog.forDay(_day);
      final rebuild = LocalDb.lastRebuild;
      addTearDown(() async {
        LocalDb.lastRebuild = null;
        if (rebuild != null) {
          await databaseFactory.deleteDatabase(rebuild.quarantinePath);
        }
      });
      expect(rebuild, isNotNull, reason: 'the planted fault must trip it');
      expect(back?.toJson(), _night.toJson());
      expect(rebuild!.salvaged[NightLog.table], 1);
    });
  });

  group('band-timer routines', () {
    late _Phone old;

    setUp(() async {
      BandTimers.debugSupported = true;
      old = _Phone()
        ..add('tea', 'Tea', [300, 660], 'double', tile: 2)
        ..add('set', 'Intervals', [45, 90, 135], 'alarm')
        ..add('nap', 'Nap', [1200], 'short', tile: 1);
      await old.use();
    });
    tearDown(() {
      BandTimers.debugSupported = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('openstrap/band_timer'), null);
    });

    test('are back on a new phone, in order and on their tiles', () async {
      old.runs.add({
        'id': 'r1', 'routine': 'tea', 'name': 'Tea', 'strength': 'double',
        'started': 1, 'total': 2, 'at': [2],
      });
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      final phone = _Phone();
      await phone.use();
      expect(BandTimers.routines, isEmpty);
      final seen = BandTimers.revision.value;
      final result = await LocalDb.importFromDbFile(backup);

      expect(phone.routines, old.routines);
      expect(phone.tiles, {'2': 'tea', '1': 'nap'});
      expect(phone.runs, isEmpty, reason: 'a running timer stays behind');
      expect(result.keysWritten, hasLength(3));
      expect(result.refusedPrefs, isEmpty);
      // The screens read them without a restart.
      expect([for (final r in BandTimers.routines) r.name],
          ['Tea', 'Intervals', 'Nap']);
      expect(BandTimers.slotOf('tea'), 2);
      expect(BandTimers.revision.value, greaterThan(seen));
    });

    test('travel in the automatic backup too', () async {
      final backup = await runBackup(now: DateTime(2026, 12, 18));
      expect(backup.succeeded, isTrue, reason: backup.error);

      await env.wipe();
      final phone = _Phone();
      await phone.use();
      await LocalDb.importFromDbFile(backup.path!);
      expect(phone.routines, old.routines);
      expect(phone.tiles, old.tiles);
    });

    test('never replace what a phone in use has', () async {
      final backup = await LocalDb.exportCopy();

      await env.wipe();
      await env.seedData();
      final phone = _Phone()
        ..add('tea', 'Green tea', [180], 'short') // edited, off its tile
        ..add('egg', 'Egg', [390], 'alarm', tile: 1);
      await phone.use();
      final result = await LocalDb.importFromDbFile(backup);

      expect([
        for (final r in BandTimers.routines) '${r.name}: ${stepsLabel(r.steps)}',
      ], [
        'Green tea: 3 min',
        'Egg: 6:30 min',
        'Intervals: 0:45 · 1:30 · 2:15 min',
        'Nap: 20 min',
      ]);
      // Tile 1 is taken and keeps its routine; tile 2 was free.
      expect(phone.tiles, {'1': 'egg', '2': 'tea'});
      expect(result.keysWritten, hasLength(2));

      // Once more changes nothing.
      final routines = [...phone.routines];
      await LocalDb.importFromDbFile(backup);
      expect(phone.routines, routines);
      expect(phone.tiles, {'1': 'egg', '2': 'tea'});
    });

    test('a damaged one costs that one, and the report says so', () async {
      await setPrefs({'theme_choice': 'dark'});
      final backup = await LocalDb.exportCopy();
      await _inBackup(backup, (db) async {
        await db.update('backup_band_routines', {'steps': 'oops'},
            where: 'id = ?', whereArgs: ['tea']);
        await db.update('backup_band_routines', {'tile': 9},
            where: 'id = ?', whereArgs: ['nap']);
      });

      await env.wipe();
      final phone = _Phone()..refuses.add('set');
      await phone.use();
      final result = await LocalDb.importFromDbFile(backup);
      expect([for (final r in phone.routines) r['id']], ['nap']);
      expect(phone.tiles, isEmpty, reason: 'there is no tile 9');
      expect(result.refusedPrefs, hasLength(2));
      // Everything after them is restored all the same.
      expect((await allPrefs())['theme_choice'], 'dark');
    });

    test('are left out of support exports, and of a backup without any',
        () async {
      final support = await LocalDb.exportCopy(includePrefs: false);
      expect(await tablesOf(support), isNot(contains('backup_band_routines')));

      await _Phone().use();
      final empty = await LocalDb.exportCopy();
      expect(await tablesOf(empty), isNot(contains('backup_band_routines')));
      // Such a file — every older backup is one — takes nothing away.
      await old.use();
      final result = await LocalDb.importFromDbFile(empty);
      expect(old.routines, hasLength(3));
      expect(result.refusedPrefs, isEmpty);
    });
  });
}

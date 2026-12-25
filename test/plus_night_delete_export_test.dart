// Fork: a night the user entered belongs to its day, so deleting or exporting
// that day takes it along.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  late Directory tmp;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = Directory.systemTemp.createTempSync('plus_night_delete');
    PathProviderPlatform.instance = _Paths(tmp.path);
    await databaseFactory.setDatabasesPath(tmp.path);
    LocalDb.dbName = 'plus_night_delete.db';
  });

  tearDown(() async {
    await LocalDb.close();
    tmp.deleteSync(recursive: true);
  });

  test('a day takes its entered night along: deleted, and exported', () async {
    const gone = '2026-03-10', kept = '2026-03-11';
    await NightLog.save(gone, const NightRecord(asleep: 100, edited: true));
    await NightLog.save(kept, const NightRecord(asleep: 200, edited: true));

    final file = await LocalDb.exportDaysDb({gone});
    final out = await openDatabase(file, singleInstance: false);
    expect([for (final r in await out.query(NightLog.table)) r['day_id']],
        [gone]);
    await out.close();

    final before = NightLog.revision.value;
    expect(await LocalDb.deleteDays({gone}), greaterThan(0));
    expect(await NightLog.forDay(gone), isNull);
    expect((await NightLog.forDay(kept))?.asleep, 200);
    expect(NightLog.revision.value, greaterThan(before));
  });
}

// Fork: a restore reads a private rollback-journal copy of the picked file.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('a WAL-mode export becomes a rollback-mode copy with the same rows',
      () async {
    final dir = await Directory.systemTemp.createTemp('plus_rollback_');
    try {
      final src = p.join(dir.path, 'export.db');
      final db = await databaseFactory.openDatabase(src);
      await db.rawQuery('PRAGMA journal_mode=WAL');
      await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, blob BLOB)');
      await db.insert('t', {'id': 1, 'blob': Uint8List(300000)});
      await db.close();

      final work = await Directory(p.join(dir.path, 'work')).create();
      final copy = await LocalDb.rollbackJournalCopy(src, work);
      expect(copy, isNotNull);
      expect(p.isWithin(work.path, copy!), isTrue);

      final ro = await databaseFactory.openDatabase(copy,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      final mode = await ro.rawQuery('PRAGMA journal_mode');
      expect('${mode.first.values.first}'.toLowerCase(), 'delete');
      final n = await ro.rawQuery('SELECT length(blob) AS n FROM t');
      expect(n.first['n'], 300000);
      await ro.close();
      // The picked file itself is never touched.
      expect(File(src).existsSync(), isTrue);
    } finally {
      // Windows can still hold a just-closed SQLite file for a moment.
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('an unreadable source falls back to the original path', () async {
    final dir = await Directory.systemTemp.createTemp('plus_rollback_');
    try {
      final copy = await LocalDb.rollbackJournalCopy(
          p.join(dir.path, 'missing.db'), dir);
      expect(copy, isNull);
    } finally {
      // Windows can still hold a just-closed SQLite file for a moment.
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });
}

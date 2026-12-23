// Band-timer routines in a backup (Edge+).
//
// The routines, and the Quick Settings tile each one sits on, are kept by the
// native side alone (BandTimers.kt), because tiles and shortcuts start them
// with no Dart running. So neither the database nor the settings a backup
// copies hold them. They get a table of their own in the export file, one row
// per routine in the order the app lists them; like the other `backup_*`
// tables it never exists in the live database.
//
// Running timers stay out: their moments are over by the time anyone restores
// the file.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../state/band_timers.dart';

const String _table = 'backup_band_routines';

/// Writes this phone's routines into the export [copy]; without any, nothing.
Future<void> writeBandRoutines(DatabaseExecutor copy) async {
  await BandTimers.refresh();
  if (BandTimers.routines.isEmpty) return;
  await copy.execute('CREATE TABLE $_table (id TEXT NOT NULL, '
      'name TEXT NOT NULL, steps TEXT NOT NULL, strength TEXT NOT NULL, '
      'tile INTEGER)');
  for (final r in BandTimers.routines) {
    await copy.insert(_table, {
      'id': r.id,
      'name': r.name,
      'steps': jsonEncode(r.steps),
      'strength': r.strength.wire,
      'tile': BandTimers.slotOf(r.id),
    });
  }
}

/// Puts the routines of the backup [src] back. What this phone has stays as it
/// is, like any setting on a phone in use: a routine that is here is not
/// touched, and only a free tile is filled.
///
/// Never throws, so a bad row costs that routine and nothing else. Reports
/// into [written] and [refused], which the import report counts.
Future<void> restoreBandRoutines(
  Database src, {
  required Set<String> written,
  required List<String> refused,
}) async {
  if (!BandTimers.supported) return;
  final List<Map<String, Object?>> rows;
  try {
    rows = await src.query(_table, orderBy: 'rowid');
  } on DatabaseException catch (e) {
    // No table: an older backup, or a phone that had no routines.
    if (!e.isNoSuchTableError()) refused.add(_table);
    return;
  }
  await BandTimers.refresh();
  for (final row in rows) {
    final key = '$_table:${row['id']}';
    try {
      final r = BandRoutine.fromMap(
          {...row, 'steps': jsonDecode(row['steps'] as String)});
      if (r == null || r.steps.isEmpty) {
        throw const FormatException('not a routine');
      }
      if (BandTimers.routine(r.id) == null) {
        await BandTimers.saveRoutine(r);
        if (BandTimers.routine(r.id) == null) throw StateError('not saved');
        written.add(key);
      }
      final slot = row['tile'];
      if (slot is int &&
          slot >= 1 &&
          slot <= BandTimers.slots &&
          BandTimers.tiles[slot] == null &&
          BandTimers.slotOf(r.id) == null) {
        await BandTimers.assignTile(slot, r.id);
      }
    } catch (e) {
      debugPrint('[timer] $key not restored: $e');
      refused.add(key);
    }
  }
}

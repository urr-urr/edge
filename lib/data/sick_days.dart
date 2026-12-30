// Sick days (fork addition).
//
// A day is a sick day when its journal entry carries the built-in tag "sick"
// ("krank"). Nobody trains, sleeps or ticks a habit as usual while ill, and the
// night's numbers are the illness's, not the habit's. So whatever COMPARES the
// user's days, or asks whether they kept something up, leaves those days out:
//
//   * "What leads to what" (action_effects.dart), its sleep average included
//   * "What you log, against your numbers" and the weekday comparison
//   * the activity streak and the habit streaks, which pause on a sick day
//
// What DESCRIBES a day keeps them: trends, reports, sleep debt, training load
// and the recovery baseline still see every night that was measured.

import 'dart:convert';

import 'day_label.dart';
import 'db.dart';

/// The built-in journal tag for a day the user was ill.
const String kSickTag = 'sick';

/// The tags in a journal row's `tags_json`. Anything unreadable is no tags.
List<String> journalTagsOf(Object? tagsJson) {
  if (tagsJson is! String || tagsJson.isEmpty) return const [];
  try {
    final v = jsonDecode(tagsJson);
    return [
      if (v is List)
        for (final t in v)
          if (t is String && t.trim().isNotEmpty) t.trim(),
    ];
  } catch (_) {
    return const [];
  }
}

/// The sick days among journal [rows] (`date`, `tags_json`).
Set<String> sickDaysIn(Iterable<Map<String, Object?>> rows) => {
      for (final r in rows)
        if (r['date'] case final String d
            when journalTagsOf(r['tags_json']).contains(kSickTag))
          d,
    };

/// The nights around [sickDays], each by the day it ends on: the one before a
/// sick day, which the illness was already in, and the one after it.
Set<String> sickNightsOf(Set<String> sickDays) => {
      for (final d in sickDays) ...[d, ?dayLabelBefore(d, -1)],
    };

/// Every sick day in the journal.
Future<Set<String>> loadSickDays() => LocalDb.withReadExecutor(
      (db) async => sickDaysIn(await db.query(
        'journal',
        columns: ['date', 'tags_json'],
        where: 'tags_json LIKE ?',
        whereArgs: ['%$kSickTag%'],
      )),
    );

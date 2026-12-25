// The user's own account of a night (fork addition): when they went to bed,
// fell asleep, woke in the night and fell asleep again, woke for good and got
// up — entered afterwards in the night timeline's editor, or live from the
// "Awake in the night" Quick Settings tile.
//
// It COUNTS. A wrist band misses most night-time awakenings, and the person
// who lay awake at 03:00 knows it did. So when a night has a record:
//
//   * its in-bed / got-up times are the night's window (written through the
//     existing sleep_override, which restages the night inside it);
//   * every stretch the user says they were awake — falling asleep, each
//     awakening, lying in after the last wake-up — is forced to WAKE in the
//     night's per-second stage list, and the sleep figures are recounted
//     from that list ([applyUserWake]). The band's own wake is never turned
//     into sleep: the user does not notice a short awakening, the band might.
//
// One row per night, keyed by the day the night ENDS on (the day_result's
// day). Stored in its own table, which every backup carries and a restore
// merges night by night, the newer entry winning.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../compute/derive_prepare.dart' show SleepSessionCandidate;
import '../sync/bedtime_marks.dart';
import 'day_label.dart';
import 'db.dart';

/// A wake stretch in epoch seconds, `[from, to)`.
typedef WakeSpan = (int from, int to);

class NightRecord {
  /// Epoch seconds, each optional.
  final int? inBed, asleep, awake, up;

  /// Awakenings the user entered or confirmed in the editor.
  final List<WakeSpan> wakes;

  /// Awakenings tapped live on the tile and not yet edited.
  final List<WakeSpan> tileWakes;

  /// True once the user saved the night in the editor: [wakes] is then the
  /// whole truth and [tileWakes] is no longer added.
  final bool edited;

  const NightRecord({
    this.inBed,
    this.asleep,
    this.awake,
    this.up,
    this.wakes = const [],
    this.tileWakes = const [],
    this.edited = false,
  });

  static const empty = NightRecord();

  bool get isEmpty =>
      inBed == null &&
      asleep == null &&
      awake == null &&
      up == null &&
      wakes.isEmpty &&
      tileWakes.isEmpty;

  /// When the user says the sleep was over, whichever of the two they gave.
  int? get saidAwake => awake ?? up;

  /// When the user says they fell asleep, from a night they saved themselves.
  /// "In bed" is not it, and a record that only holds tile taps says nothing
  /// about it.
  int? get saidAsleep => edited ? asleep : null;

  /// The end of the night's window: got up, or at least awake for good.
  int? get nightEnd => up ?? awake;

  /// Every stretch this record says was awake, for a night windowed
  /// `[windowStart, windowEnd)`: falling asleep, each awakening, lying in.
  List<WakeSpan> forcedWake() {
    final out = <WakeSpan>[];
    if (inBed != null && asleep != null && asleep! > inBed!) {
      out.add((inBed!, asleep!));
    }
    out.addAll(edited ? wakes : [...wakes, ...tileWakes]);
    if (awake != null && up != null && up! > awake!) out.add((awake!, up!));
    return [for (final w in out) if (w.$2 > w.$1) w];
  }

  NightRecord copyWith({
    int? inBed,
    int? asleep,
    int? awake,
    int? up,
    List<WakeSpan>? wakes,
    List<WakeSpan>? tileWakes,
    bool? edited,
    bool clearInBed = false,
    bool clearAsleep = false,
    bool clearAwake = false,
    bool clearUp = false,
  }) =>
      NightRecord(
        inBed: clearInBed ? null : (inBed ?? this.inBed),
        asleep: clearAsleep ? null : (asleep ?? this.asleep),
        awake: clearAwake ? null : (awake ?? this.awake),
        up: clearUp ? null : (up ?? this.up),
        wakes: wakes ?? this.wakes,
        tileWakes: tileWakes ?? this.tileWakes,
        edited: edited ?? this.edited,
      );

  Map<String, Object?> toJson() => {
        'in_bed': inBed,
        'asleep': asleep,
        'awake': awake,
        'up': up,
        'wakes': [for (final w in wakes) [w.$1, w.$2]],
        'tile_wakes': [for (final w in tileWakes) [w.$1, w.$2]],
        'edited': edited,
      };

  static NightRecord fromJson(Map<String, Object?> m) {
    int? i(Object? v) => v is num ? v.toInt() : null;
    List<WakeSpan> spans(Object? v) => [
          if (v is List)
            for (final e in v)
              if (e is List && e.length == 2 && e[0] is num && e[1] is num)
                ((e[0] as num).toInt(), (e[1] as num).toInt()),
        ];
    return NightRecord(
      inBed: i(m['in_bed']),
      asleep: i(m['asleep']),
      awake: i(m['awake']),
      up: i(m['up']),
      wakes: spans(m['wakes']),
      tileWakes: spans(m['tile_wakes']),
      edited: m['edited'] == true,
    );
  }
}

/// When the user says they woke for good from the night ending on [day], in
/// epoch seconds, or null when they have not said: the editor's "woke up for
/// good" (else "got up"), else the end of a sleep window they typed in. A
/// confirmed auto window is not it — its end is the band's guess, and while a
/// sync is still running that is only where the sync has got to.
Future<int?> userWakeFor(String day) async {
  final rec = await NightLog.forDay(day);
  final said = rec == null || !rec.edited ? null : rec.saidAwake;
  if (said != null) return said;
  try {
    final ov = await LocalDb.getSleepOverride(day);
    if (ov == null || ov['source'] != 'manual') return null;
    // The editor owns the window of a night it has a record for, so a record
    // with the wake left open outranks a window an earlier save wrote.
    if (rec != null && rec.edited) return null;
    return (ov['offset_ts'] as num?)?.toInt();
  } catch (e) {
    debugPrint('[night_log] wake of $day: $e');
    return null;
  }
}

/// The day a night-time instant belongs to: the night ending on that
/// morning. 18:00 belongs to tomorrow's night, 03:00 to today's.
String nightDayOf(DateTime t) => dayLabelOf(t.add(const Duration(hours: 12)));

/// Run by [LocalDb] on every open, not on first use: a restore on a new phone
/// and the rebuild of a damaged database only fill tables that are there.
///
/// `updated_at` is when the user saved the night, and 0 for a night that only
/// holds tile taps: a restore keeps the newer entry, and taps are none. The
/// tile also keeps its taps through "Delete everything" and the next start
/// writes them back here, so stamped with that moment they would beat every
/// night in the backup imported afterwards.
Future<void> createNightLogTable(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE IF NOT EXISTS ${NightLog.table} ('
      'day_id TEXT PRIMARY KEY, json TEXT NOT NULL, '
      'updated_at INTEGER NOT NULL)');
  try {
    // Versions up to plus.15 stamped taps like an entry.
    await db.execute('UPDATE ${NightLog.table} SET updated_at = 0 '
        "WHERE updated_at <> 0 AND json LIKE '%\"edited\":false%'");
  } catch (e) {
    // Not worth a failed open, which would set the database aside.
    debugPrint('[night_log] taps not restamped: $e');
  }
}

class NightLog {
  NightLog._();

  static const String table = 'plus_night_log';

  /// Whether a stored row holds tile taps and nothing the user entered: the
  /// rows [createNightLogTable] stamps 0. A backup from up to plus.15 still
  /// carries them stamped as an entry.
  static bool onlyTaps(Map<String, Object?> row) =>
      '${row['json']}'.contains('"edited":false');

  /// Bumped on every write, a restore's included, so screens re-read.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<NightRecord?> forDay(String day) async {
    try {
      final db = await LocalDb.instance;
      final rows = await db.query(table,
          columns: ['json'], where: 'day_id = ?', whereArgs: [day], limit: 1);
      if (rows.isEmpty) return null;
      final raw = rows.first['json'];
      if (raw is! String) return null;
      final m = jsonDecode(raw);
      return m is Map ? NightRecord.fromJson(m.cast<String, Object?>()) : null;
    } catch (e) {
      debugPrint('[night_log] read $day: $e');
      return null;
    }
  }

  /// The rows of [from] for [days]. The caller's window is weeks, not years,
  /// so one IN list holds it.
  static Future<List<Map<String, Object?>>> _rowsOn(
      String from, List<String> columns, Iterable<String> days) async {
    final ids = days.toSet().toList();
    if (ids.isEmpty) return const [];
    final db = await LocalDb.instance;
    return db.query(from,
        columns: ['day_id', ...columns],
        where: 'day_id IN (${List.filled(ids.length, '?').join(',')})',
        whereArgs: ids);
  }

  static Future<Map<String, NightRecord>> _recordsOn(
      Iterable<String> days) async {
    final out = <String, NightRecord>{};
    for (final r in await _rowsOn(table, ['json'], days)) {
      final raw = r['json'];
      final m = raw is String ? jsonDecode(raw) : null;
      if (m is! Map) continue;
      out[r['day_id'] as String] = NightRecord.fromJson(m.cast());
    }
    return out;
  }

  /// The "fell asleep" times the user entered for [days], epoch seconds by
  /// day. A night without one is simply missing from the answer.
  static Future<Map<String, int>> asleepOn(Iterable<String> days) async {
    try {
      return {
        for (final e in (await _recordsOn(days)).entries)
          e.key: ?e.value.saidAsleep,
      };
    } catch (e) {
      debugPrint('[night_log] asleep: $e');
      return const {};
    }
  }

  /// When the user went to BED on [nights] (their window's edges by day, epoch
  /// seconds): their own entry, else the window they typed in ("when you got
  /// into bed"), else the "Going to bed" tile. A night without any is missing.
  /// The start of the band's own window is no bedtime but its guess of when
  /// sleep began.
  static Future<Map<String, int>> bedOn(
      Map<String, ({int? from, int? to})> nights) async {
    DateTime at(int sec) => DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    final out = <String, int>{};
    for (final MapEntry(key: day, value: n) in nights.entries) {
      if (n.from == null || n.to == null) continue;
      final mark = BedtimeMarks.forNight(at(n.from!), at(n.to!));
      if (mark != null) out[day] = mark.millisecondsSinceEpoch ~/ 1000;
    }
    try {
      for (final r in await _rowsOn(
          'sleep_override', ['onset_ts', 'source'], nights.keys)) {
        if (r['source'] != 'manual') continue;
        out[r['day_id'] as String] = r['onset_ts'] as int;
      }
      // The editor writes the window too, from "fell asleep" when no bedtime
      // was given, so its entry outranks the window: also one without a time.
      for (final e in (await _recordsOn(nights.keys)).entries) {
        if (!e.value.edited) continue;
        out.remove(e.key);
        if (e.value.inBed case final int t) out[e.key] = t;
      }
    } catch (e) {
      debugPrint('[night_log] bedtimes: $e');
    }
    return out;
  }

  static Future<void> save(String day, NightRecord r) async {
    final db = await LocalDb.instance;
    if (r.isEmpty) {
      await db.delete(table, where: 'day_id = ?', whereArgs: [day]);
    } else {
      await db.rawInsert(
        'INSERT OR REPLACE INTO $table (day_id, json, updated_at) '
        'VALUES (?, ?, ?)',
        [
          day,
          jsonEncode(r.toJson()),
          r.edited ? DateTime.now().millisecondsSinceEpoch : 0,
        ],
      );
    }
    revision.value++;
  }

  static Future<void> delete(String day) => save(day, NightRecord.empty);
}

/// How long an "awake" on the "Awake in the night" tile stays open. The tile
/// itself (NightWakeTileService.STALE_MS) treats an older one as over — you
/// fell asleep or got up and never tapped back — and records the next tap as
/// a NEW awakening.
const int kNightWakeTileStaleSec = 4 * 3600;

/// Pair live tile marks into wake spans: each "awake" opens a span, the next
/// "asleep again" closes it. An "awake" left open for [kNightWakeTileStaleSec]
/// is dropped, as the tile drops it: its end is unknown, and closing it with a
/// later awakening's "asleep again" would count the hours slept in between as
/// awake. An open span at the end runs to [openEnd] when given (the night's
/// end), else it is left out.
List<WakeSpan> pairTileMarks(List<(int ts, bool awake)> marks, {int? openEnd}) {
  final sorted = [...marks]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <WakeSpan>[];
  int? open;
  for (final m in sorted) {
    if (open != null && m.$1 - open >= kNightWakeTileStaleSec) open = null;
    if (m.$2) {
      open ??= m.$1;
    } else if (open != null) {
      if (m.$1 > open) out.add((open, m.$1));
      open = null;
    }
  }
  if (open != null && openEnd != null && openEnd > open) out.add((open, openEnd));
  return out;
}

const Set<String> _sleepLabels = {'light', 'deep', 'rem', 'nrem'};

/// The first moment of a stored hypnogram (`{t, stage}` points, oldest first)
/// that is sleep, in epoch seconds: when the night was measured as fallen
/// asleep. Not the window's start — once the user sets the window that is when
/// they went to BED. Null without a stage that is sleep.
int? firstAsleepTs(Object? points) {
  if (points is! List) return null;
  for (final e in points) {
    if (e is Map && e['t'] is num && _sleepLabels.contains(e['stage'])) {
      return (e['t'] as num).round();
    }
  }
  return null;
}

/// Force every second of [spans] inside the candidate's window to wake and
/// recount the sleep figures from the stage list. Returns [c] unchanged when
/// nothing changed (no spans, no staged night, or every second was already
/// awake).
SleepSessionCandidate applyUserWake(
    SleepSessionCandidate c, List<WakeSpan> spans) {
  final st = c.hypnoStages;
  if (spans.isEmpty || st.isEmpty || !c.present) return c;
  final onset = c.sleepOnsetSec;
  final labels = List<String>.from(st);
  var forced = 0, changed = 0;
  for (final (a, b) in spans) {
    final from = (a - onset).clamp(0, labels.length);
    final to = (b - onset).clamp(0, labels.length);
    for (var i = from; i < to; i++) {
      if (labels[i] != 'wake') {
        if (_sleepLabels.contains(labels[i])) forced++;
        labels[i] = 'wake';
        changed++;
      }
    }
  }
  if (changed == 0) return c;
  // Recounted even when only unobserved seconds turned to wake: the
  // unobserved and wake totals moved.
  return _withStages(c, labels, recount: true, forced: forced);
}

SleepSessionCandidate _withStages(SleepSessionCandidate c, List<String> labels,
    {required bool recount, int forced = 0}) {
  final j = Map<String, dynamic>.from(c.sleepJson);
  if (recount) {
    var light = 0, deep = 0, rem = 0, nrem = 0, wake = 0, unobs = 0;
    int? first, last;
    for (var i = 0; i < labels.length; i++) {
      switch (labels[i]) {
        case 'light':
          light++;
        case 'deep':
          deep++;
        case 'rem':
          rem++;
        case 'nrem':
          nrem++;
        case 'wake':
          wake++;
        default:
          unobs++;
      }
      if (_sleepLabels.contains(labels[i])) {
        first ??= i;
        last = i;
      }
    }
    final tst = light + deep + rem + nrem;
    final oldTst = (j['tst_sec'] as num?)?.toDouble();
    num? scale(Object? v) =>
        v is num && oldTst != null && oldTst > 0 ? v * tst / oldTst : v as num?;
    // Sustained awakenings and WASO only count wake BETWEEN the first and last
    // second of sleep, the same scope the stager uses.
    final minSec = (j['awakening_min_sec'] as num?)?.toInt() ?? 300;
    var waso = 0, awakenings = 0, longest = 0, run = 0, wakeRun = 0;
    if (first != null && last != null) {
      for (var i = first; i <= last; i++) {
        final s = labels[i];
        if (_sleepLabels.contains(s)) {
          run++;
          if (run > longest) longest = run;
          if (wakeRun >= minSec) awakenings++;
          wakeRun = 0;
        } else {
          run = 0;
          if (s == 'wake') {
            waso++;
            wakeRun++;
          }
        }
      }
    }
    List<int>? range(Object? r, int now, Object? before) {
      if (r is! List || r.length != 2 || r[0] is! num || r[1] is! num) {
        return null;
      }
      final b = (before as num?)?.toDouble();
      final f = b == null || b <= 0 ? 1.0 : now / b;
      return [
        ((r[0] as num) * f).round().clamp(0, tst),
        ((r[1] as num) * f).round().clamp(0, tst),
      ];
    }

    final oldLight = j['light_sec'], oldDeep = j['deep_sec'], oldRem = j['rem_sec'];
    j
      ..['tst_sec'] = tst
      ..['light_sec'] = light
      ..['deep_sec'] = deep
      ..['rem_sec'] = rem
      ..['nrem_sec'] = light + deep + nrem
      ..['wake_sec'] = wake
      ..['unobserved_sec'] = unobs
      ..['waso_sec'] = waso
      ..['sustained_awakenings'] = awakenings
      ..['longest_sleep_run_sec'] = longest
      ..['efficiency_pct'] = scale(j['efficiency_pct'])
      ..['light_range_sec'] = range(j['light_range_sec'], light, oldLight)
      ..['deep_range_sec'] = range(j['deep_range_sec'], deep, oldDeep)
      ..['rem_range_sec'] = range(j['rem_range_sec'], rem, oldRem)
      ..['user_wake_sec'] = forced;
  }
  j['user_edited'] = true;
  return SleepSessionCandidate(
    dayId: c.dayId,
    confidence: c.confidence,
    flags: c.flags,
    sleepJson: j,
    hypnoStages: labels,
    sleepOnsetSec: c.sleepOnsetSec,
    sleepOffsetSec: c.sleepOffsetSec,
    sleepSource: c.sleepSource,
    deviceNight: c.deviceNight,
    deviceId: c.deviceId,
  );
}

/// Fold the "Awake in the night" tile's marks into the night records: each
/// night's paired spans become its `tileWakes`. A night the user has edited
/// is left alone — the editor already showed those marks and its answer is
/// the record. Returns the nights that changed.
Future<Set<String>> absorbTileMarks(List<(DateTime, bool)> marks) async {
  final byNight = <String, List<(int, bool)>>{};
  for (final (t, awake) in marks) {
    byNight.putIfAbsent(nightDayOf(t), () => [])
        .add((t.millisecondsSinceEpoch ~/ 1000, awake));
  }
  final changed = <String>{};
  for (final e in byNight.entries) {
    final spans = pairTileMarks(e.value);
    final rec = await NightLog.forDay(e.key) ?? NightRecord.empty;
    if (rec.edited) continue;
    if (_sameSpans(rec.tileWakes, spans)) continue;
    await NightLog.save(e.key, rec.copyWith(tileWakes: spans));
    changed.add(e.key);
  }
  return changed;
}

bool _sameSpans(List<WakeSpan> a, List<WakeSpan> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A clock time entered for the night of [day]: evening times (from 15:00)
/// are the evening before, morning times the day itself. The [end] of the night
/// is always on the day itself, which is the day it ends on: also for someone
/// who sleeps until 15:30. Epoch seconds, or null for a malformed label.
int? anchorNightTime(String day, int hour, int minute, {bool end = false}) {
  final start = localDayStartSec(day);
  if (start == null) return null;
  final base = DateTime.fromMillisecondsSinceEpoch(start * 1000);
  final d = hour >= 15 && !end
      ? DateTime(base.year, base.month, base.day - 1, hour, minute)
      : DateTime(base.year, base.month, base.day, hour, minute);
  return d.millisecondsSinceEpoch ~/ 1000;
}

enum NightProblem { order, wakeEmpty, wakeOutside }

/// What is wrong with an entered night, or null when it is consistent.
NightProblem? nightRecordProblem(NightRecord r) {
  int? prev;
  for (final v in [r.inBed, r.asleep, r.awake, r.up]) {
    if (v == null) continue;
    if (prev != null && v < prev) return NightProblem.order;
    prev = v;
  }
  for (final (a, b) in r.wakes) {
    if (b <= a) return NightProblem.wakeEmpty;
    if ((r.asleep != null && a < r.asleep!) ||
        (r.awake != null && b > r.awake!)) {
      return NightProblem.wakeOutside;
    }
  }
  return null;
}

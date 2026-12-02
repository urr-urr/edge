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
// day). Stored in its own table, created on first use.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' show Database;

import '../compute/derive_prepare.dart' show SleepSessionCandidate;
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

class NightLog {
  NightLog._();

  static const String table = 'plus_night_log';
  /// The database the table is known to be in. Not a plain flag: a restore or
  /// "Delete everything" swaps the file under a running app, and the new one
  /// does not have the table.
  static Database? _ensuredIn;

  static Future<void> _ensure() async {
    final db = await LocalDb.instance;
    if (identical(_ensuredIn, db)) return;
    await db.execute('CREATE TABLE IF NOT EXISTS $table ('
        'day_id TEXT PRIMARY KEY, json TEXT NOT NULL, '
        'updated_at INTEGER NOT NULL)');
    _ensuredIn = db;
  }

  /// Bumped on every write so screens re-read.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<NightRecord?> forDay(String day) async {
    try {
      await _ensure();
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

  static Future<void> save(String day, NightRecord r) async {
    await _ensure();
    final db = await LocalDb.instance;
    if (r.isEmpty) {
      await db.delete(table, where: 'day_id = ?', whereArgs: [day]);
    } else {
      await db.rawInsert(
        'INSERT OR REPLACE INTO $table (day_id, json, updated_at) '
        'VALUES (?, ?, ?)',
        [day, jsonEncode(r.toJson()), DateTime.now().millisecondsSinceEpoch],
      );
    }
    revision.value++;
  }

  static Future<void> delete(String day) => save(day, NightRecord.empty);
}

/// Pair live tile marks into wake spans: each "awake" opens a span, the next
/// "asleep again" closes it. An open span at the end runs to [openEnd] when
/// given (the night's end), else it is left out.
List<WakeSpan> pairTileMarks(List<(int ts, bool awake)> marks, {int? openEnd}) {
  final sorted = [...marks]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <WakeSpan>[];
  int? open;
  for (final m in sorted) {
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
/// are the evening before, morning times the day itself. Epoch seconds, or
/// null for a malformed label.
int? anchorNightTime(String day, int hour, int minute) {
  final start = localDayStartSec(day);
  if (start == null) return null;
  final base = DateTime.fromMillisecondsSinceEpoch(start * 1000);
  final d = hour >= 15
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

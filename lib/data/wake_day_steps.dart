// Steps per WAKE day: from waking up to waking up the next morning, instead of
// midnight to midnight (fork addition).
//
// A walk home at 00:30 is part of the evening it belongs to, not of a day that
// has not started yet for the person walking. So day D's steps are the
// coverage spans in
//
//     [ start(D), start(D+1) )      start(X) = the wake-up that began day X
//
// and a day whose wake-up has not happened yet HAS NO START: at 00:30 the day
// before is still running, and "today" shows that one. Midnight is never a
// boundary, not even while the night is still to be analysed. What counts as
// the wake-up, best source first:
//
//   1. the end of the analysed night (once it is more than "where the sync
//      happened to stop");
//   2. the wake the user entered in the night log;
//   3. the band alarm going off;
//   4. the end of the long stepless stretch of the night, off the step counts
//      themselves;
//   5. in the afternoon, with none of these: 04:00.
//
// Because every day's end is the next day's start, the days PARTITION time: a
// step is counted on exactly one day.
//
// This is a READ-side view. The derive keeps its calendar days (energy is
// priced off the same spans and its stored rows must not depend on a night
// that may not exist yet); only the step figures shown follow the wake day. A
// day a whole-day counter won (gen5's on-chip counter, a wearable's own total)
// has no spans to re-cut and keeps its calendar count.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../notify/relay_night.dart';
import '../state/prefs.dart';
import 'day_label.dart';
import 'db.dart';
import 'live_coverage_policy.dart';
import 'night_log.dart' show userWakeFor;

const int _h = 3600;

/// The steps of one wake day.
class WakeStepsDay {
  const WakeStepsDay({
    required this.day,
    required this.from,
    required this.to,
    required this.open,
    required this.steps,
  });

  /// The wake day counted. The day BEFORE the one asked for while the asked-for
  /// day is today and has not started yet.
  final String day;

  /// Epoch seconds, `[from, to)`.
  final int from, to;

  /// Still running: [to] is now, not a wake-up.
  final bool open;

  final ResolvedDaySteps steps;
}

class WakeDaySteps {
  WakeDaySteps._();

  static const String kEnabled = 'plus_steps_wake_day';
  static bool get enabled => Prefs.getBool(kEnabled, true);

  /// How far back a chart is re-cut. Older points keep their calendar count.
  static const int _maxDays = 400;

  /// The wake day to show for [day], or null when the calendar count stands:
  /// the setting is off, nothing was counted in spans, or a whole-day counter
  /// won the day ([published] is above everything the spans hold).
  static Future<WakeStepsDay?> read(String day,
      {num? published, DateTime? now}) async {
    if (!enabled) return null;
    final t = now ?? DateTime.now();
    final prev = dayLabelBefore(day, 1), next = dayLabelBefore(day, -1);
    if (prev == null || next == null) return null;
    final f = await _Facts.load(prev, next, t);
    return f.day(day, published: published);
  }

  /// [stored] (day → calendar steps) with every day that can be re-cut, re-cut.
  static Future<Map<String, Object?>> recut(Map<String, Object?> stored,
      {DateTime? now}) async {
    if (!enabled) return stored;
    final t = now ?? DateTime.now();
    final today = todayLabel(t);
    final floor = dayLabelBefore(today, _maxDays)!;
    final days = [
      for (final d in stored.keys)
        if (d.compareTo(floor) >= 0 && d.compareTo(today) <= 0) d,
      if (!stored.containsKey(today)) today,
    ]..sort();
    final f = await _Facts.load(dayLabelBefore(days.first, 1) ?? days.first,
        dayLabelBefore(today, -1)!, t);
    final out = Map<String, Object?>.of(stored);
    for (final d in days) {
      final v = stored[d];
      final r = f.day(d, published: v is num ? v : null);
      if (r == null) continue;
      // A day with no point of its own gets one only for real steps.
      if (v == null && r.steps.total <= 0) continue;
      out[d] = r.steps.total.toDouble();
    }
    return out;
  }
}

/// Everything a run of days needs, read once.
class _Facts {
  _Facts._(this._now, this._today, this._spans, this._active, this._nightEnd,
      this._userWake, this._alarm);

  final int _now;
  final String _today;
  final List<CoverageSpan> _spans;
  final List<(int, int)> _active;
  final Map<String, int> _nightEnd, _userWake;
  final int? _alarm;

  static Future<_Facts> load(String first, String last, DateTime now) async {
    final lo = localDayStartSec(first) ?? 0;
    final hi = localDayEndSec(last) ?? lo;
    final today = todayLabel(now);
    // The two big reads only: what else is read here opens the database
    // itself, which must not happen inside a read lease.
    final (ends, spans) = await LocalDb.withReadExecutor((db) async => (
          await LocalDb.servedSleepOffsets(first, last, executor: db),
          await LocalDb.coverageSpansBetween(lo - 86400, hi + 86400,
              executor: db),
        ));
    spans.sort((a, b) => _mid2(a).compareTo(_mid2(b)));
    if (ends.containsKey(today) && await _nightInProgress(today)) {
      ends.remove(today);
    }
    final user = <String, int>{};
    for (final d in {today, dayLabelBefore(today, 1) ?? today}) {
      if (ends.containsKey(d)) continue;
      final w = await userWakeFor(d);
      if (w != null) user[d] = w;
    }
    final morning = RelayNight.morningAt;
    return _Facts._(
      now.millisecondsSinceEpoch ~/ 1000,
      today,
      spans,
      [
        for (final s in spans)
          if (s.steps >= kActiveSpanSteps) (s.startTs, s.endTs),
      ]..sort((a, b) => a.$1.compareTo(b.$1)),
      ends,
      user,
      morning == null ? null : morning.millisecondsSinceEpoch ~/ 1000,
    );
  }

  /// Whether today's stored night is only as long as the sync got. Its end is
  /// then not a wake-up.
  static Future<bool> _nightInProgress(String today) async {
    try {
      final raw = (await LocalDb.computeFreshness('today'))?['payload_json'];
      final m = raw is String ? jsonDecode(raw) : null;
      return m is Map &&
          m['today_day'] == today &&
          m['recovery_state'] == 'night_in_progress';
    } catch (_) {
      return false;
    }
  }

  int? start(String? day) {
    final mid = day == null ? null : localDayStartSec(day);
    if (mid == null) return null;
    return wakeDayStart(
      midnight: mid,
      now: _now,
      nightEnd: _nightEnd[day],
      userWake: _userWake[day],
      alarm: _alarm,
      active: _active,
    );
  }

  /// Twice a span's midpoint: what [_spans] is sorted by.
  static int _mid2(CoverageSpan s) => s.startTs + s.endTs;

  Iterable<CoverageSpan> _in(int from, int to) {
    // First span whose midpoint is not before [from]: a year of hours is
    // looked through for every one of its days.
    var lo = 0, hi = _spans.length;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (_mid2(_spans[m]) < from * 2) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    return _spans.skip(lo).takeWhile((s) => _mid2(s) < to * 2);
  }

  WakeStepsDay? day(String asked, {num? published}) {
    final mid = localDayStartSec(asked), midEnd = localDayEndSec(asked);
    if (mid == null || midEnd == null) return null;
    final calendar = resolveDaySteps(_in(mid, midEnd));
    if (published != null && published > calendar.total * 1.02 + 50) {
      return null;
    }
    var day = asked;
    var from = start(day);
    if (from == null) {
      if (asked != _today) return null;
      final prev = dayLabelBefore(asked, 1);
      from = start(prev);
      if (prev == null || from == null) return null;
      day = prev;
    }
    final end = start(dayLabelBefore(day, -1));
    final to = end ?? _now;
    if (to <= from) return null;
    final spans = _in(from, to).toList();
    // Counted, only not in this window: that is a zero. Nothing counted on
    // either side is no answer.
    if (spans.isEmpty && calendar.spans.isEmpty) return null;
    return WakeStepsDay(
      day: day,
      from: from,
      to: to,
      open: end == null,
      steps: resolveDaySteps(spans),
    );
  }
}

/// A span with fewer steps than this does not end a rest: the phone moved from
/// the bedside table, a walk to the bathroom.
const int kActiveSpanSteps = 50;

/// When the day whose calendar date begins at [midnight] starts, or null when
/// it has not started yet. All epoch seconds; [active] sorted by start.
@visibleForTesting
int? wakeDayStart({
  required int midnight,
  required int now,
  int? nightEnd,
  int? userWake,
  int? alarm,
  List<(int, int)> active = const [],
}) {
  int? within(int? t, int lo, int hi) =>
      t != null && t <= now && t >= midnight + lo && t < midnight + hi
          ? t
          : null;
  // Six hours before midnight to eighteen after: a night that ends before
  // midnight still belongs to the day it was assigned to, and a "wake-up" in
  // the evening is not one.
  return within(nightEnd, -6 * _h, 18 * _h) ??
      within(userWake, -6 * _h, 18 * _h) ??
      within(alarm, 2 * _h, 12 * _h) ??
      within(restEnd(active, midnight), 0, 18 * _h) ??
      (now >= midnight + 15 * _h ? midnight + 4 * _h : null);
}

/// The end of the longest stretch of at least three stepless hours that could
/// be this night's: begun between 20:00 and 07:00, over after 03:00.
@visibleForTesting
int? restEnd(List<(int, int)> active, int midnight) {
  final lo = midnight - 4 * _h;
  var cursor = lo, longest = 3 * _h - 1;
  int? end;
  for (final (a, b) in active) {
    if (b <= lo) continue;
    if (a >= midnight + 15 * _h) break;
    if (a - cursor > longest &&
        a >= midnight + 3 * _h &&
        cursor < midnight + 7 * _h) {
      longest = a - cursor;
      end = a;
    }
    cursor = math.max(cursor, b);
  }
  return end;
}

/// A coverage span belongs to the window its MIDPOINT falls in, so an hour
/// straddling a wake-up is counted once, whole, on one side.
bool spanInWindow(int startTs, int endTs, int from, int to) {
  final mid = startTs + (endTs - startTs) ~/ 2;
  return mid >= from && mid < to;
}

/// Read a stored SleepWindow (`window_json`) or the payload's `sleep` block
/// for its offset (wake) in epoch seconds.
int? sleepOffsetSecOf(Object? windowJson, Object? payloadJson) {
  Map<String, dynamic> decode(Object? raw) {
    if (raw is Map) return raw.cast<String, dynamic>();
    if (raw is String && raw.isNotEmpty) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) return v.cast<String, dynamic>();
      } catch (_) {}
    }
    return const {};
  }

  final win = decode(windowJson);
  final env = win['value'];
  final w = env is Map ? env.cast<String, dynamic>() : win;
  final ms = (w['offset_ms'] as num?)?.toInt();
  if (ms != null) return ms ~/ 1000;
  final sleep = decode(payloadJson)['sleep'];
  if (sleep is Map) {
    final wake = sleep['wake_ts'];
    if (wake is num) return wake.toInt();
    final offMs = sleep['offset_ms'];
    if (offMs is num) return offMs.toInt() ~/ 1000;
  }
  return null;
}

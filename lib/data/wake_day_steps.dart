// Steps per WAKE day: from waking up to waking up the next morning, instead of
// midnight to midnight (fork addition).
//
// A walk home at 00:30 is part of the evening it belongs to, not of a day that
// has not started yet for the person walking. So for display, day D's steps
// are the coverage spans in
//
//     [ start(D), start(D+1) )      start(X) = the wake-up that ended X's night
//                                             (local midnight while X's night
//                                             is not known yet)
//
// Because every day's end is the next day's start, the days PARTITION time:
// a step is counted on exactly one day whatever is known when, so nothing is
// lost and nothing counted twice while a night is still being analysed.
//
// This is a READ-side view. The derive keeps its calendar days (energy is
// priced off the same spans and its stored rows must not depend on a night
// that may not exist yet); only the step figure shown on Today and on the
// day's step breakdown follows the wake day. A strap-counter day (gen5's
// on-chip daily counter) has no spans to re-cut and keeps its calendar count.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/prefs.dart';
import 'day_label.dart';
import 'db.dart';
import 'live_coverage_policy.dart';

class WakeDaySteps {
  WakeDaySteps._();

  static const String kEnabled = 'plus_steps_wake_day';
  static bool get enabled => Prefs.getBool(kEnabled, true);

  /// Epoch seconds the wake day [day] starts at: the end of [day]'s night when
  /// it is stored and plausible, else local midnight.
  static Future<int?> startSec(String day) async {
    final mid = localDayStartSec(day);
    if (mid == null) return null;
    int? off;
    try {
      off = await LocalDb.servedSleepOffsetSec(day);
    } catch (_) {
      off = null;
    }
    return plausibleWakeStart(mid, off);
  }

  /// The wake-day window for [day], capped at [now].
  static Future<({int from, int to})?> window(String day,
      {DateTime? now}) async {
    final from = await startSec(day);
    final next = dayLabelBefore(day, -1);
    if (from == null || next == null) return null;
    final to = await startSec(next);
    if (to == null) return null;
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return (from: from, to: to < nowSec ? to : nowSec);
  }

  /// Resolved steps of the wake day [day], or null when no span falls in it.
  static Future<ResolvedDaySteps?> resolved(String day) async {
    final w = await window(day);
    if (w == null || w.to <= w.from) return null;
    final spans = await LocalDb.coverageSpansBetween(w.from, w.to);
    if (spans.isEmpty) return null;
    return resolveDaySteps(spans);
  }
}

/// [offsetSec] is accepted as the start of the wake day when it lies between
/// six hours before and eighteen hours after local midnight — a night that
/// ends before midnight still belongs to the day it was assigned to, and a
/// "wake-up" in the evening is not one.
@visibleForTesting
int plausibleWakeStart(int midnightSec, int? offsetSec) {
  if (offsetSec == null) return midnightSec;
  if (offsetSec < midnightSec - 6 * 3600) return midnightSec;
  if (offsetSec >= midnightSec + 18 * 3600) return midnightSec;
  return offsetSec;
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

// Steps from Health Connect, for the hours the phone's own counter did not see
// (fork addition).
//
// The phone step counter (PhoneStepCounter.kt) has no history: it only knows
// what happened while this app was listening. Everything before "Steps: On" —
// and every stretch lost to a reboot — is NOT_COVERED, and stays blank. On a
// phone where something else records steps into Health Connect (the system's
// own step tracking, or a pedometer app), those hours are not unknown at all.
//
// So, for an hour the counter answers NOT_COVERED and only then:
//   * read the StepsRecords Health Connect holds for that hour;
//   * drop the ones this app (and upstream Edge) wrote — never read our own
//     writes back as a measurement;
//   * per SOURCE, prorate each record by how much of it falls in the hour and
//     sum; then take the single best source. Two apps counting the same walk
//     must not be added together — the same rule the coverage ladder applies
//     to phone vs band.
//   * an hour with no record at all stays uncovered. A missing record is not a
//     measured zero.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

class HealthConnectSteps {
  HealthConnectSteps._();

  static final Health _health = Health();
  static bool _configured = false;

  /// Package names whose StepsRecords are this app's own (or upstream's).
  static const Set<String> ownSources = {
    'wtf.openstrap.openstrap_edge',
    'wtf.openstrap.openstrap_edge.plus',
  };

  static bool? _granted;
  static DateTime? _grantCheckedAt;

  /// Records cached per local day: one Health Connect query per day, not one
  /// per hour. Short-lived, so today's newest records are picked up.
  static final Map<String, ({DateTime at, List<HealthDataPoint> pts})> _cache =
      {};
  static const Duration _ttl = Duration(seconds: 90);

  static bool get _android {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _configure() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  /// Whether this app may read steps from Health Connect. Never prompts.
  static Future<bool> hasPermission() async {
    if (!_android) return false;
    final now = DateTime.now();
    if (_granted != null &&
        _grantCheckedAt != null &&
        now.difference(_grantCheckedAt!) < const Duration(minutes: 5)) {
      return _granted!;
    }
    try {
      await _configure();
      final ok = await _health.hasPermissions(
            [HealthDataType.STEPS],
            permissions: [HealthDataAccess.READ],
          ) ??
          false;
      _granted = ok;
      _grantCheckedAt = now;
      return ok;
    } catch (e) {
      debugPrint('[hc_steps] permission check: $e');
      return false;
    }
  }

  /// Ask for read access to steps (user gesture only).
  static Future<bool> requestPermission() async {
    if (!_android) return false;
    try {
      await _configure();
      final ok = await _health.requestAuthorization(
        [HealthDataType.STEPS],
        permissions: [HealthDataAccess.READ],
      );
      _granted = ok;
      _grantCheckedAt = DateTime.now();
      return ok;
    } catch (e) {
      debugPrint('[hc_steps] permission request: $e');
      return false;
    }
  }

  static Future<List<HealthDataPoint>> _dayRecords(DateTime dayStart) async {
    final key = '${dayStart.year}-${dayStart.month}-${dayStart.day}';
    final hit = _cache[key];
    final now = DateTime.now();
    if (hit != null && now.difference(hit.at) < _ttl) return hit.pts;
    final end = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
    final pts = await _health.getHealthDataFromTypes(
      types: [HealthDataType.STEPS],
      startTime: dayStart,
      endTime: end,
    );
    _cache[key] = (at: now, pts: pts);
    if (_cache.length > 40) _cache.remove(_cache.keys.first);
    return pts;
  }

  /// Steps another app recorded in `[from, to)`, or null when there is no
  /// record (or no access). Fits [StepIntervalReader]'s fallback slot.
  static Future<int?> stepsIn(DateTime from, DateTime to) async {
    if (!_android || !to.isAfter(from)) return null;
    if (!await hasPermission()) return null;
    try {
      final dayStart = DateTime(from.year, from.month, from.day);
      final pts = await _dayRecords(dayStart);
      return bestSourceSteps(
        [
          for (final p in pts)
            if (p.value is NumericHealthValue)
              (
                source: p.sourceId,
                from: p.dateFrom,
                to: p.dateTo,
                steps: (p.value as NumericHealthValue).numericValue.toDouble(),
              ),
        ],
        from,
        to,
        exclude: ownSources,
      );
    } catch (e) {
      debugPrint('[hc_steps] read: $e');
      return null;
    }
  }
}

/// The pure half of [HealthConnectSteps.stepsIn]: records → steps in
/// `[from, to)`, best single source, null when nothing overlaps.
@visibleForTesting
int? bestSourceSteps(
  List<({String source, DateTime from, DateTime to, double steps})> records,
  DateTime from,
  DateTime to, {
  Set<String> exclude = const {},
}) {
  final perSource = <String, double>{};
  for (final r in records) {
    if (exclude.contains(r.source)) continue;
    if (r.steps < 0) continue;
    final a = r.from.isAfter(from) ? r.from : from;
    final b = r.to.isBefore(to) ? r.to : to;
    final span = r.to.difference(r.from).inMilliseconds;
    double part;
    if (span <= 0) {
      // An instant: in the window or not.
      if (r.from.isBefore(from) || !r.from.isBefore(to)) continue;
      part = r.steps;
    } else {
      final overlap = b.difference(a).inMilliseconds;
      if (overlap <= 0) continue;
      part = r.steps * overlap / span;
    }
    perSource[r.source] = (perSource[r.source] ?? 0) + part;
  }
  if (perSource.isEmpty) return null;
  final best = perSource.values.reduce((x, y) => x > y ? x : y);
  return best.round();
}

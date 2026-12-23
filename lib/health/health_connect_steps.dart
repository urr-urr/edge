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
//     measured zero, and neither is the rounded-off end of the hour before.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

import '../data/day_label.dart';
import '../data/db.dart';

/// One step record: who wrote it, from when to when, how many.
typedef StepRecord = ({
  String source,
  DateTime from,
  DateTime to,
  double steps,
});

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
      return bestSourceSteps(stepRecords(await _dayRecords(dayStart)), from, to,
          exclude: ownSources);
    } catch (e) {
      debugPrint('[hc_steps] read: $e');
      return null;
    }
  }

  /// Put right the hours filled before 0.13.0-plus.17. The source was read off
  /// a field Health Connect leaves empty, so every app counted as one: their
  /// steps were added up, this app's own among them.
  ///
  /// Such an hour holds exactly that sum, and only an hour that does is
  /// touched — what the phone's own counter measured stays. Returns how many
  /// hours changed.
  static Future<int> repairSummedHours({
    int days = 60,
    DateTime? now,
    @visibleForTesting
    Future<List<HealthDataPoint>> Function(DateTime dayStart)? readDay,
  }) async {
    if (readDay == null && (!_android || !await hasPermission())) return 0;
    final read = readDay ?? _dayRecords;
    final t = now ?? DateTime.now();
    var changed = 0;
    for (var d = 0; d < days; d++) {
      final dayStart = DateTime(t.year, t.month, t.day - d);
      final day = dayLabelOf(dayStart);
      try {
        final banked = await LocalDb.phoneCoverageForDay(day);
        if (banked.isEmpty) continue;
        final records = stepRecords(await read(dayStart));
        final next = <({int startTs, int endTs, int steps})>[];
        var fixed = 0;
        for (final w in banked) {
          final from = DateTime.fromMillisecondsSinceEpoch(w.startTs * 1000);
          final to = DateTime.fromMillisecondsSinceEpoch(w.endTs * 1000);
          final right =
              bestSourceSteps(records, from, to, exclude: ownSources);
          if (w.steps == right || w.steps != _summed(records, from, to)) {
            next.add(w);
            continue;
          }
          fixed++;
          if (right != null) {
            next.add((startTs: w.startTs, endTs: w.endTs, steps: right));
          }
        }
        if (fixed > 0 && await LocalDb.replacePhoneCoverageForDay(day, next)) {
          changed += fixed;
        }
      } catch (e) {
        debugPrint('[hc_steps] repair $day: $e');
      }
    }
    return changed;
  }

  /// What an hour was filled with before [repairSummedHours]' version.
  static int? _summed(List<StepRecord> records, DateTime from, DateTime to) {
    final parts = _shares(records, from, to);
    return parts.isEmpty
        ? null
        : parts.fold<double>(0, (sum, x) => sum + x.steps).round();
  }
}

/// The plugin's points as records. The app is in `sourceName`: Health Connect
/// leaves `sourceId` empty (it is HealthKit that fills it), and read from there
/// every app is the same nameless one.
@visibleForTesting
List<StepRecord> stepRecords(List<HealthDataPoint> points) => [
      for (final p in points)
        if (p.value case final NumericHealthValue v)
          (
            source: p.sourceId.isEmpty ? p.sourceName : p.sourceId,
            from: p.dateFrom,
            to: p.dateTo,
            steps: v.numericValue.toDouble(),
          ),
    ];

/// The part of each record that falls in `[from, to)`, with its source.
Iterable<({String source, double steps})> _shares(
    List<StepRecord> records, DateTime from, DateTime to) sync* {
  for (final r in records) {
    if (r.steps < 0) continue;
    final span = r.to.difference(r.from).inMilliseconds;
    if (span <= 0) {
      // An instant: in the window or not.
      if (r.from.isBefore(from) || !r.from.isBefore(to)) continue;
      yield (source: r.source, steps: r.steps);
      continue;
    }
    final a = r.from.isAfter(from) ? r.from : from;
    final b = r.to.isBefore(to) ? r.to : to;
    final overlap = b.difference(a).inMilliseconds;
    if (overlap <= 0) continue;
    yield (source: r.source, steps: r.steps * overlap / span);
  }
}

/// The pure half of [HealthConnectSteps.stepsIn]: records → steps in
/// `[from, to)`, best single source, null when nothing overlaps.
///
/// Never 0: step apps record walking, not sitting still, so a 0 here is only
/// what rounding left of a record from the hour before. Stored, it would say
/// the phone saw no motion and take the band's steps off the whole hour.
@visibleForTesting
int? bestSourceSteps(
  List<StepRecord> records,
  DateTime from,
  DateTime to, {
  Set<String> exclude = const {},
}) {
  final perSource = <String, double>{};
  for (final x in _shares(records, from, to)) {
    if (exclude.contains(x.source)) continue;
    perSource[x.source] = (perSource[x.source] ?? 0) + x.steps;
  }
  if (perSource.isEmpty) return null;
  final best = perSource.values.reduce((x, y) => x > y ? x : y).round();
  return best > 0 ? best : null;
}

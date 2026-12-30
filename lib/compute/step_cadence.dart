// step_cadence.dart — the ONE windows→minutes cadence mapping.
//
// `Calories.dailyEnergy`'s walking term (analytics) prices a sub-flex-gate
// minute from its MEASURED cadence. The measurements live in `live_coverage`
// as resolved, credited step windows (see `resolveDaySteps` — overlap between
// band and phone already settled there, so summing here cannot double-count a
// step). This maps those windows onto the wake-minute series both energy call
// sites use — `DerivationEngine.wakeDayEnergy` and the pure pipeline's
// early-read mirror. ONE implementation, imported by both: two copies of this
// mapping is how the derived day and its early read would drift apart, the
// exact bug class the single `wakeDayEnergy` pass exists to prevent.
//
// Pure and isolate-safe: no I/O, no clock, plain lists in and out.

/// Steps credited to each minute of [minuteKeys] (epoch-seconds ~/ 60, the
/// wake-series bucket key), from [spans] of `[startSec, endSec, steps]`.
///
/// Each span's count is spread uniformly over its own duration, so a minute
/// reads the steps that landed IN IT: a span covering only half a minute
/// credits half its per-minute rate there, and a walk's boundary minute
/// under-bills rather than half a minute of walking pricing a full
/// MET-minute. Null for a minute no span touches — nobody measured it, which
/// is not the same claim as a measured zero.
List<double?> cadenceSpmForMinutes(
  List<int> minuteKeys,
  List<List<int>> spans,
) {
  if (minuteKeys.isEmpty) return const [];
  final steps = <int, double>{};
  for (final s in spans) {
    if (s.length < 3 || isPhoneTotal(s)) continue; // Fork: [phoneWalkSpm]
    final start = s[0], end = s[1], count = s[2];
    if (end <= start || count < 0) continue;
    final rate = count / (end - start); // steps per second, uniform
    for (var k = start ~/ 60; k * 60 < end; k++) {
      final lo = k * 60 < start ? start : k * 60;
      final hi = (k + 1) * 60 > end ? end : (k + 1) * 60;
      if (hi <= lo) continue;
      steps[k] = (steps[k] ?? 0.0) + rate * (hi - lo);
    }
  }
  return [for (final k in minuteKeys) steps[k]];
}

// ── Edge+ (fork): the phone's hourly totals ─────────────────────────────────
//
// The phone banks its steps by the HOUR (`phone_pedometer.dart`). Spread over
// the hour like a measured span, 1,200 steps are 20 a minute, `dailyEnergy`
// prices nothing below 100, and a day full of steps added no walking at all.
// Such a total says how much was walked, not when, so it is counted in minutes
// of walking instead of being spread.

/// The fourth element that marks a span as one of the phone's totals.
const int kPhoneTotal = 1;

bool isPhoneTotal(List<int> span) => span.length > 3 && span[3] == kPhoneTotal;

/// What a minute of walking is taken to be: the slowest pace
/// `Calories.metFromCadenceSpm` prices, so the least those steps can have cost.
const double kPhoneWalkSpm = 100;

/// Steps set aside for a minute that is billed another way. A brisk walk takes
/// 110 to 130, a run 150 to 180: rather too many than a walk paid for twice.
const double kBilledMinuteSteps = 160;

/// [hr] and its [cadence] with the minutes of [walk] added, as `dailyEnergy`
/// takes them: no heart rate, the pace they were walked at.
({List<double> hr, List<double?>? cadence}) withWalk(
        List<double> hr, List<double?>? cadence, List<double> walk) =>
    walk.isEmpty
        ? (hr: hr, cadence: cadence)
        : (
            hr: [...hr, for (final _ in walk) 0],
            cadence: [...cadence ?? List.filled(hr.length, null), ...walk],
          );

/// The pace of every minute of walking in the phone's totals among [spans],
/// beyond what is billed already. One entry is one minute.
///
/// Within a total, the minutes in [minuteKeys] whose heart rate reaches
/// [gateHr] are billed by it, and those in [elsewhere] (`(startSec, endSec)`)
/// by a workout's own figure: both keep [kBilledMinuteSteps] steps each. Every
/// [kPhoneWalkSpm] of the rest are one minute, up to the minutes that are left.
/// Where they do not fit, all of these are walked at the faster pace it takes.
/// A minute with a priced [cadence] of its own is not free either, but its
/// steps are no longer in the phone's total. Nobody walks while [asleep].
///
/// A free minute need not have a heart rate: steps stand on their own there,
/// as in `dailyEnergy`.
List<double> phoneWalkSpm(
  List<List<int>> spans, {
  required List<int> minuteKeys,
  required List<double> hrPerMin,
  required List<double?>? cadence,
  required double gateHr,
  required bool Function(int tsSec) asleep,
  List<(int, int)> elsewhere = const [],
}) {
  final byHr = <int>{}, byCadence = <int>{};
  for (var i = 0; i < minuteKeys.length; i++) {
    if (hrPerMin[i] >= gateHr) {
      byHr.add(minuteKeys[i]);
    } else if ((cadence?[i] ?? 0) >= kPhoneWalkSpm) {
      byCadence.add(minuteKeys[i]);
    }
  }
  final out = <double>[];
  final taken = <int>{}; // two totals over one hour share its minutes
  for (final s in spans) {
    if (!isPhoneTotal(s)) continue;
    final start = s[0], end = s[1];
    var left = s[2].toDouble();
    final free = <int>[];
    for (var k = (start + 59) ~/ 60; k * 60 < end; k++) {
      final t = k * 60;
      if (asleep(t) || byCadence.contains(k)) continue;
      if (byHr.contains(k) || elsewhere.any((w) => t >= w.$1 && t < w.$2)) {
        left -= kBilledMinuteSteps;
      } else if (!taken.contains(k)) {
        free.add(k);
      }
    }
    if (free.isEmpty || left < kPhoneWalkSpm) continue;
    final n = left ~/ kPhoneWalkSpm;
    if (n < free.length) {
      taken.addAll(free.take(n));
      out.addAll([for (var i = 0; i < n; i++) kPhoneWalkSpm]);
    } else {
      taken.addAll(free);
      out.addAll([for (final _ in free) left / free.length]);
    }
  }
  return out;
}

// Edge+ (fork): the breathing rate of a night with rough stretches.
//
// `rsaRespRate` (analytics) reads the rate from 5-minute windows and publishes
// their median only when at least half of them agree. A window full of misread
// beats still has a strongest peak, just at a random frequency. On a night with
// long rough stretches those windows outvote the clean ones, and the whole
// night stays empty however clear the rest of it is.
//
// [clearBreathing] is asked only then. It keeps the windows whose breathing
// peak stands clearly out of the window's own noise and reads the rate from
// those alone. A night without such windows stays empty: this never fills in a
// number, it only stops noise from hiding one.
//
// MEASURED before it went in, none of it on the user's own nights:
//   * one real night of 8.9 h with 45-60 % of it damaged on purpose in rough
//     blocks: withheld as a whole 12 of 12 times, read here every time, within
//     1.1 br/min of the undamaged night. With 85 % damaged it stays empty;
//   * 256 synthetic nights with a known rate (40-72 bpm, 9-27 br/min, up to
//     80 % of every hour damaged): 53 more nights carry a rate, none of them
//     off by more than 2 br/min;
//   * 130 nights with no breathing in them (beats shuffled, or only the slow
//     course of the heart rate plus noise): never more than 7 clear windows a
//     night, so none reaches [kClearMinWindows].

import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart';

/// How far a window's strongest peak has to stand above the background of its
/// own spectrum. The power of noise at one frequency scatters exponentially
/// around that background (Scargle 1982), so a multiple is a probability:
/// e^-12 for one frequency, and a 5-minute window has about 100 of them.
const double kClearPeak = 12;

/// Fewest usable clear windows a rate may rest on (they overlap by half, so
/// this is about half an hour of the night).
const int kClearMinWindows = 10;

/// Share of the clear windows that has to lie within [kClearTolBrpm] of their
/// median. Stricter than the half `rsaRespRate` asks of all windows.
const double kClearAgreement = 2 / 3;
const double kClearTolBrpm = 2.0;

/// Confidence ceiling: the rate speaks for the clear part of the night only.
const double kClearMaxConfidence = 0.6;

/// Clear windows at which the confidence stops being discounted for thin
/// evidence, as in `rsaRespRate` (about an hour).
const double _fullWeightWindows = 23;

/// One 5-minute window whose peak stands out.
typedef _Clear = ({
  /// Not at an edge of the band, where the true rate may lie outside it.
  bool inside,

  /// Past the limit where the peak could be a faster rate folded down by a slow
  /// heart (`rsaUnambiguousHz`).
  bool ambiguous,
  double hz,
  double power,
  double hrBpm,
});

/// The night's breathing rate from its clear windows, or null when they do not
/// carry one. [nn] and [nnTimesMs] are the cleaned beats of the night, as
/// `rsaRespRate` takes them.
Metric<RespEstimate>? clearBreathing(
  List<double> nn,
  List<double> nnTimesMs, {
  required double artifactFraction,
}) {
  if (nn.length != nnTimesMs.length ||
      nn.length < 30 ||
      nnTimesMs.any((t) => !t.isFinite) ||
      hasRegressingBeatTimes(nnTimesMs)) {
    return null;
  }
  final t = [for (final ms in nnTimesMs) ms / 1000.0];
  final clear = <_Clear>[];
  var total = 0;
  for (var i = 0;; i++) {
    final start = t.first + i * (rsaSegmentSec / 2);
    if (start + rsaSegmentSec > t.last + 1e-9) break;
    total++;
    final w = _window(t, nn, start);
    if (w != null) clear.add(w);
  }

  // Past the alias limit a peak counts only when the night's own heart-rate
  // drift shows that it does not follow the heart, as a fold would.
  final inside = [for (final w in clear) if (w.inside) w];
  final trusted = inside.any((w) => w.ambiguous) &&
      (rsaHrTrackingTest(
            [for (final w in inside) w.hrBpm],
            [for (final w in inside) w.hz * 60],
          )?.pass ??
          false);
  final usable = [for (final w in inside) if (!w.ambiguous || trusted) w];
  if (usable.length < kClearMinWindows) return null;

  final mid = median([for (final w in usable) w.hz * 60])!;
  var near = 0;
  var best = usable.first;
  for (final w in usable) {
    final off = (w.hz * 60 - mid).abs();
    if (off <= kClearTolBrpm) near++;
    if (off < (best.hz * 60 - mid).abs()) best = w;
  }
  // Every clear window votes, also the ones that cannot carry a rate: a clear
  // peak at the edge says the true rate may be outside the band.
  final agreement = near / clear.length;
  if (agreement < kClearAgreement) return null;

  // One source for the triple, as in rsaRespRate: the window nearest the
  // median gives rate, frequency and power together.
  return Metric<RespEstimate>(
    value: RespEstimate(best.hz * 60, best.hz, best.power, 'rsa',
        usableSubwindows: usable.length, subwindows: total),
    confidence: ((1 - artifactFraction) *
            agreement *
            (usable.length / _fullWeightWindows).clamp(0.0, 1.0))
        .clamp(0.2, kClearMaxConfidence),
    tier: Tier.high,
    inputs_used: const ['rr_cleaned', 'beat_times'],
    note: 'Breathing rate from the ${usable.length} of $total five-minute '
        'windows whose breathing peak stands clearly out of the noise; $near of '
        'them lie within ${kClearTolBrpm.round()} br/min of each other\'s '
        'median. The rest of the night was too rough to read it from.',
  );
}

/// The window from [start] when its strongest peak is clear, else null.
_Clear? _window(List<double> t, List<double> nn, double start) {
  final lo = _firstAt(t, start), hi = _firstAt(t, start + rsaSegmentSec);
  if (hi - lo < 30) return null;
  final wt = t.sublist(lo, hi), wn = nn.sublist(lo, hi);
  // Kept beats have to cover 80 % of the window, as in rsaRespRate.
  if (wn.fold<double>(0, (a, b) => a + b) / 1000 < rsaSegmentSec * 0.8) {
    return null;
  }
  final beat = median(wn)! / 1000;
  final top = rsaCeilingHz(beat), limit = rsaUnambiguousHz(beat);
  if (limit <= rsaLoHz) return null;
  final bins =
      math.max(64, ((top - rsaLoHz) * 4 * (wt.last - wt.first)).ceil());
  final ls = lombScargle(wt, wn, freqGrid(rsaLoHz, top, bins));
  final peak = ls?.peakFreq(rsaLoHz, top);
  if (ls == null || peak == null) return null;
  final power = ls.spectrum.firstWhere((p) => p.freqHz == peak).psd;
  final background = _background(ls, peak);
  if (background == null || power < kClearPeak * background) return null;
  return (
    inside: peak > rsaLoHz + 2 / rsaSegmentSec &&
        peak < top - (top - rsaLoHz) / (bins - 1),
    ambiguous: peak >= limit,
    hz: peak,
    power: power,
    hrBpm: 60 / beat,
  );
}

/// The mean noise power at [peak]: a straight line through the logarithm of the
/// spectrum over the logarithm of the frequency, without the peak itself. The
/// spectrum of a heart rate falls with frequency, and against a flat background
/// its low end would stand out on every night, breathing or not.
double? _background(LombScargle ls, double peak) {
  var n = 0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
  for (final p in ls.spectrum) {
    if (p.psd <= 0 || (p.freqHz - peak).abs() <= 0.03) continue;
    final x = math.log(p.freqHz), y = math.log(p.psd);
    n++;
    sx += x;
    sy += y;
    sxx += x * x;
    sxy += x * y;
  }
  final d = n * sxx - sx * sx;
  if (n < 10 || d <= 0) return null;
  final slope = (n * sxy - sx * sy) / d;
  // The mean logarithm of exponential scatter lies Euler's constant below the
  // logarithm of its mean.
  const euler = 0.5772156649015329;
  return math.exp((sy - slope * sx) / n + slope * math.log(peak) + euler);
}

/// First index whose value is at least [v]; [a] ascends.
int _firstAt(List<double> a, double v) {
  var lo = 0, hi = a.length;
  while (lo < hi) {
    final m = (lo + hi) >> 1;
    if (a[m] < v) {
      lo = m + 1;
    } else {
      hi = m;
    }
  }
  return lo;
}

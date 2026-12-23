// Fork: a night with long rough stretches keeps its breathing rate, read from
// the stretches that are clear, and a night that carries no breathing stays
// empty. The rates here are known because the nights are made; the shape of the
// damage (missed, doubled and shifted beats) is the one a loose band leaves.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart';
import 'package:openstrap_edge/compute/clear_breathing.dart';
import 'package:openstrap_edge/compute/onehz_pipeline.dart';

const _t0 = 1786700000;
const _hours = 6;

/// Beats of a night at about [hr] bpm that breathes at about [br] br/min (0:
/// not at all). [rough] is the share of every hour in which half the beats are
/// misread.
({List<double> rr, List<double> ts}) _night(double hr, double br,
    {double rough = 0, int seed = 1}) {
  final r = math.Random(seed);
  final phase0 = r.nextDouble() * 2 * math.pi;
  final rr = <double>[], ts = <double>[];
  var ms = 0.0, breath = phase0, before = 0.0;
  while (ms < _hours * 3600000) {
    final s = ms / 1000;
    // The rate itself drifts a little, as breathing does.
    final rate = br + .7 * math.sin(2 * math.pi * s / 5400 + phase0);
    breath += 2 * math.pi * rate / 60 * (s - before);
    before = s;
    final v = 60000 / (hr + 2 * math.sin(2 * math.pi * s / 9000 + phase0)) +
        (br == 0 ? 0 : 700 / br * math.sin(breath)) +
        25 * math.sin(2 * math.pi * .07 * s + phase0) +
        (r.nextDouble() - .5) * 20;
    ms += v;
    final bad = (ms / 60000) % 60 < 60 * rough && r.nextBool();
    final at = _t0 * 1000 + ms;
    if (!bad) {
      rr.add(v);
      ts.add(at);
      continue;
    }
    switch (r.nextInt(3)) {
      case 0: // missed: the next interval carries both
        rr.add(v * 2);
        ts.add(at);
        ms += v;
      case 1: // doubled
        final f = .25 + .5 * r.nextDouble();
        rr.addAll([v * f, v * (1 - f)]);
        ts.addAll([at - v * (1 - f), at]);
      default: // shifted
        rr.add(math.max(250, v + (r.nextBool() ? 1 : -1) * 260));
        ts.add(at);
    }
  }
  return (rr: rr, ts: ts);
}

Map<String, dynamic> _derive(({List<double> rr, List<double> ts}) n) {
  const sec = _hours * 3600;
  final ts = [for (var i = 0; i < sec; i++) _t0 + i];
  final hr = List<int>.filled(sec, 55);
  return deriveDayBundle(DayBundleInput(
    date: '2026-08-14',
    dayTsSec: ts,
    dayHr: hr,
    sleepTsSec: ts,
    sleepHr: hr,
    sleepRrMs: n.rr,
    sleepRrTsMs: n.ts,
    sleepSkinTemp: List<int>.filled(sec, 0),
    sleepJson: const <String, dynamic>{'tst_sec': sec, 'efficiency_pct': 92.0},
    hypnoStages: const [],
    sleepOnsetSec: _t0,
    sleepOffsetSec: _t0 + sec,
    profile: const {'age': 30, 'sex': 'm', 'weight_kg': 70, 'height_cm': 175},
    deviceFamily: 'gen4',
  ).toJson());
}

RrCorrectionResult _clean(({List<double> rr, List<double> ts}) n) =>
    correctRr(n.rr, rrTsMs: n.ts);

Metric<RespEstimate> _whole(RrCorrectionResult c) => rsaRespRate(
    c.nn, c.nnTimesMs,
    artifactFraction: 1 - c.cleanFraction);

Metric<RespEstimate>? _clear(RrCorrectionResult c) => clearBreathing(
    c.nn, c.nnTimesMs,
    artifactFraction: 1 - c.cleanFraction);

num? _rate(Map<String, dynamic> bundle) =>
    (bundle['scalars'] as Map)['resp_rate'] as num?;
Map _rsa(Map<String, dynamic> bundle) =>
    (bundle['respiration'] as Map)['rsa'] as Map;

void main() {
  test('a rough night takes its rate from the clear stretches', () {
    for (final (hr, br, seed) in [
      (58.0, 15.0, 1),
      (62.0, 13.0, 2),
      (55.0, 17.0, 3),
    ]) {
      final night = _night(hr, br, rough: .8, seed: seed);
      expect(_whole(_clean(night)).present, isFalse,
          reason: 'the night has to be one the estimator withholds');
      final bundle = _derive(night);
      expect(_rate(bundle), isNotNull, reason: '${_rsa(bundle)}');
      expect(_rate(bundle)!, closeTo(br, .7));
      expect(_rsa(bundle)['note'], contains('five-minute windows'));
      expect(_rsa(bundle)['confidence'] as num,
          lessThanOrEqualTo(kClearMaxConfidence));
    }
  });

  test('a clean night is read as before', () {
    final night = _night(58, 15);
    final whole = _whole(_clean(night));
    expect(whole.present, isTrue);
    final bundle = _derive(night);
    expect(_rate(bundle), closeTo(whole.value!.brpm!, 1e-4));
    expect(_rsa(bundle)['note'], isNot(contains('five-minute windows')));
  });

  test('a night without breathing in it stays empty', () {
    for (var seed = 0; seed < 6; seed++) {
      final night = _night(52.0 + 3 * seed, 0, seed: seed);
      expect(_clear(_clean(night)), isNull, reason: 'seed $seed');
    }
    // The beats of a good night in a random order: every interval is there,
    // the breathing is not.
    final good = _clean(_night(58, 15));
    for (var seed = 0; seed < 3; seed++) {
      final nn = [...good.nn]..shuffle(math.Random(seed));
      expect(clearBreathing(nn, good.nnTimesMs, artifactFraction: 0), isNull,
          reason: 'shuffled $seed');
    }
  });

  test('nothing is read from a night that is rough throughout', () {
    final bundle = _derive(_night(58, 15, rough: 1));
    expect(_rate(bundle), isNull);
    // The estimator's own reason stands.
    expect(_rsa(bundle)['note'], isNot(contains('five-minute windows')));
    expect('${_rsa(bundle)['note']}', isNotEmpty);
  });

  test('a slow heart does not turn fast breathing into slow breathing', () {
    // At 42 bpm the beats can carry rates up to 21 br/min. 27 br/min folds down
    // to about 15.
    for (final rough in [0.0, .5]) {
      final c = _clean(_night(42, 27, rough: rough, seed: 4));
      final read = _whole(c).value?.brpm ?? _clear(c)?.value?.brpm;
      expect(read, isNull, reason: 'rough $rough');
    }
  });

  test('broken or missing times are refused', () {
    final c = _clean(_night(58, 15));
    expect(clearBreathing(c.nn, [...c.nnTimesMs]..[500] = double.nan,
        artifactFraction: 0), isNull);
    expect(clearBreathing(c.nn, [...c.nnTimesMs]..[500] = 0,
        artifactFraction: 0), isNull);
    expect(clearBreathing(c.nn, c.nnTimesMs.sublist(1), artifactFraction: 0),
        isNull);
    expect(clearBreathing(const [], const [], artifactFraction: 0), isNull);
  });
}

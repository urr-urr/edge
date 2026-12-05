import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/state/band_timers.dart';

void main() {
  group('parseSteps', () {
    test('minutes from the start, any separator, sorted, no duplicates', () {
      expect(parseSteps('5, 11'), [300, 660]);
      expect(parseSteps('11 5'), [300, 660]);
      expect(parseSteps('5;11;5'), [300, 660]);
      expect(parseSteps(' 20 '), [1200]);
      expect(parseSteps('5 + 11'), [300, 660]);
      expect(parseSteps('5min, 11 min'), [300, 660]);
    });

    test('seconds after a colon, hours with two colons, decimals', () {
      expect(parseSteps('1:30'), [90]);
      expect(parseSteps('0:45, 2'), [45, 120]);
      expect(parseSteps('1:00:00'), [3600]);
      expect(parseSteps('2.5'), [150]);
    });

    test('anything that is not a time is refused as a whole', () {
      expect(parseSteps(''), isNull);
      expect(parseSteps('   '), isNull);
      expect(parseSteps('abc'), isNull);
      expect(parseSteps('5, x'), isNull);
      expect(parseSteps('0'), isNull);
      expect(parseSteps('-3'), isNull);
      expect(parseSteps('1:75'), isNull);
      expect(parseSteps('1:'), isNull);
      expect(parseSteps('1441'), isNull, reason: 'longer than a day');
    });
  });

  test('labels round-trip what was typed', () {
    expect(stepsLabel([300, 660]), '5 · 11 min');
    expect(stepsLabel([90]), '1:30 min');
    expect(stepsInput([45, 120]), '0:45, 2');
    expect(parseSteps(stepsInput([45, 120, 660])), [45, 120, 660]);
  });

  test('countdown', () {
    expect(countdownText(const Duration(minutes: 5)), '5:00');
    expect(countdownText(const Duration(seconds: 299, milliseconds: 10)), '5:00');
    expect(countdownText(const Duration(seconds: 59)), '0:59');
    expect(countdownText(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(countdownText(const Duration(seconds: -4)), '0:00');
  });

  test('strength names match the native side', () {
    expect(BuzzStrength.of('short'), BuzzStrength.short);
    expect(BuzzStrength.of('double'), BuzzStrength.twice);
    expect(BuzzStrength.of('alarm'), BuzzStrength.alarm);
    expect(BuzzStrength.of(null), BuzzStrength.short);
    expect(BuzzStrength.twice.wire, 'double');
  });

  test('a run reads from the channel map; an empty one is gone', () {
    final run = TimerRun.fromMap({
      'id': 'r1',
      'routine': 'abc',
      'name': 'Tee',
      'strength': 'alarm',
      'started': 1000,
      'total': 3,
      'at': [9000, 5000],
    })!;
    expect(run.routineId, 'abc');
    expect(run.strength, BuzzStrength.alarm);
    expect(run.next.millisecondsSinceEpoch, 5000);
    expect(run.end.millisecondsSinceEpoch, 9000);
    expect(run.total, 3);
    expect(TimerRun.fromMap({'id': 'x', 'routine': '', 'at': [1]})!.routineId,
        isNull, reason: 'a one-off timer has no routine');
    expect(TimerRun.fromMap({'id': 'x', 'at': []}), isNull);
  });

  test('a routine reads from the channel map', () {
    final r = BandRoutine.fromMap({
      'id': 'a',
      'name': 'Intervall',
      'steps': [660, 300, 0],
      'strength': 'double',
    })!;
    expect(r.steps, [300, 660]);
    expect(r.strength, BuzzStrength.twice);
    expect(BandRoutine.fromMap({'name': 'no id'}), isNull);
  });

  test('a queued buzz is sent only while it is fresh', () {
    final at = DateTime(2026, 12, 4, 14, 5);
    final b = PendingTimerBuzz(
        strength: BuzzStrength.short, atMs: at.millisecondsSinceEpoch);
    expect(b.isFresh(at), isTrue);
    expect(b.isFresh(at.add(const Duration(seconds: 119))), isTrue);
    expect(b.isFresh(at.add(const Duration(minutes: 3))), isFalse);
    expect(
        PendingTimerBuzz.fromChannel({'strength': 'alarm', 'atMs': 5})!.strength,
        BuzzStrength.alarm);
    expect(PendingTimerBuzz.fromChannel(null), isNull);
  });
}

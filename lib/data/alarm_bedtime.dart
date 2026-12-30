// The bedtime for the coming alarm (fork addition).
//
// The cross-day rollup counts the bedtime back from the usual wake-up time, the
// median of up to 90 nights. It is built in the background and knows nothing of
// the alarms: with one set an hour before the usual wake-up, the bedtime on
// Today came an hour too late for the sleep named beside it.
//
// So the alarm comes in where the plan is read: the same time in bed, ending
// with the alarm. Without one for the coming morning the usual time stays. The
// screens say which of the two it was ([wakeTargetOf]).

import '../sync/sync_schedule.dart';

/// Which alarm ends the coming night: not before this much of it has passed,
/// and not this long after the usual wake-up. One later than that is a
/// reminder during the day.
const _shortest = Duration(hours: 3), _latest = Duration(hours: 3);

/// When to be in bed and when to be up, as minutes of the day.
typedef NightPlan = ({int bedMin, int wakeMin, bool byAlarm});

/// The plan for the coming night, or for the one going on: the usual one from
/// [bedMin] to [wakeMin], moved to the alarm [alarmAfter] knows for its morning.
NightPlan planNight({
  required int bedMin,
  required int wakeMin,
  required DateTime now,
  required DateTime? Function(DateTime after) alarmAfter,
}) {
  final usual = (bedMin: bedMin, wakeMin: wakeMin, byAlarm: false);
  final inBed = Duration(minutes: (wakeMin - bedMin) % 1440);
  if (inBed == Duration.zero) return usual;
  // The next usual wake-up that still leaves half of the night.
  var wake = DateTime(now.year, now.month, now.day, 0, wakeMin);
  while (wake.isBefore(now.add(inBed ~/ 2))) {
    wake = DateTime(wake.year, wake.month, wake.day + 1, 0, wakeMin);
  }
  final from = wake.subtract(inBed).add(_shortest);
  final alarm = alarmAfter(from.isAfter(now) ? from : now);
  if (alarm == null || alarm.isAfter(wake.add(_latest))) return usual;
  int minute(DateTime t) => t.hour * 60 + t.minute;
  return (
    bedMin: minute(alarm.subtract(inBed)),
    wakeMin: minute(alarm),
    byAlarm: true,
  );
}

/// [planNight] with the alarms set in the app. Null without a usual time.
NightPlan? planTonight(num? bedMin, num? wakeMin, {DateTime? now}) =>
    bedMin == null || wakeMin == null
        ? null
        : planNight(
            bedMin: bedMin.round() % 1440,
            wakeMin: wakeMin.round() % 1440,
            now: now ?? DateTime.now(),
            alarmAfter: SyncSchedule.nextSetAlarm,
          );

/// The rollup [cd] with the coming alarm in its sleep plan. Unchanged, and the
/// same object, when no alarm ends the night. [cd] itself is never written to.
Map<String, dynamic> withNextAlarm(Map<String, dynamic> cd, {DateTime? now}) {
  final coach = cd['sleep_coach'];
  if (coach is! Map) return cd;
  num? minute(String of, String key) {
    final v = _value(coach[of])?[key];
    return v is num ? v : null;
  }

  final plan = planTonight(minute('bedtime', 'bedtime_min_of_day'),
      minute('wake', 'wake_min_of_day'),
      now: now);
  if (plan == null || !plan.byAlarm) return cd;
  Map<String, dynamic> put(String of, String key, int min) => {
        ...(coach[of] as Map).cast<String, dynamic>(),
        'value': {..._value(coach[of])!.cast<String, dynamic>(), key: min},
      };
  return {
    ...cd,
    'sleep_coach': {
      ...coach.cast<String, dynamic>(),
      'bedtime': put('bedtime', 'bedtime_min_of_day', plan.bedMin),
      'wake': put('wake', 'wake_min_of_day', plan.wakeMin),
      'wake_by_alarm': true,
    },
  };
}

/// What the bedtime of a `sleep_coach` was counted back from.
typedef WakeTarget = ({int min, bool byAlarm});

WakeTarget? wakeTargetOf(Object? coach) {
  if (coach is! Map) return null;
  final min = _value(coach['wake'])?['wake_min_of_day'];
  return min is! num
      ? null
      : (min: min.round() % 1440, byAlarm: coach['wake_by_alarm'] == true);
}

Map? _value(Object? env) =>
    env is Map && env['value'] is Map ? env['value'] as Map : null;

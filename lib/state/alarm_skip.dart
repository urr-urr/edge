// Smart wake: no second alarm once you are up (fork addition, asked for on
// 11.12.2026).
//
// Smart wake buzzes early inside its window (RUN_ALARM), and the band's own
// alarm stays armed for the set time as the safety net — upstream's design
// (AppState._checkSmartWake). Up to now that meant a second, full alarm buzz
// at the set time, also for someone who had been up for twenty minutes.
//
// With the wake guard (wake_guard.dart) the app knows when the user is up:
// pulse held at the threshold, Stop on the phone alarm, "I am awake". When
// that happens after an early buzz and BEFORE the set time, the band is
// re-armed with the NEXT occurrence of the schedule (it holds one alarm), so
// it stays still at the set time. The skipped occurrence is remembered: every
// connect and sync re-arms "the next occurrence", which would otherwise be
// this morning's again.
//
// The phone alarm for the skipped time is not armed either (WakeBackup notes
// the user awake for it). Off with the switch in the alarm screen; without a
// band connection the skip is applied on the next connect before the time.

import 'alarm_schedule.dart';
import 'prefs.dart';

class AlarmSkip {
  AlarmSkip._();

  /// The user's switch, on by default.
  static const String kEnabled = 'plus_smart_wake_skip';

  /// The alarm (epoch seconds) passed over, or unset. Read in the background
  /// isolate's re-arm too, so it lives in SharedPreferences under this key.
  static const String kSkippedEpoch = 'plus_alarm_skip_epoch';

  static bool get enabled => Prefs.getBool(kEnabled, true);

  /// The alarm last passed over, or null.
  static int? get skippedEpoch {
    final v = Prefs.getInt(kSkippedEpoch, 0);
    return v > 0 ? v : null;
  }

  /// The alarm passed over, while that is this morning's news.
  static DateTime? get recentlySkipped {
    final e = skippedEpoch;
    if (e == null) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(e * 1000);
    return DateTime.now().difference(at) > const Duration(hours: 16)
        ? null
        : at;
  }
}

/// Whether the band alarm armed for [epochSec] may be passed over now that
/// the user was seen awake: the switch is on, smart wake already buzzed early
/// for exactly this alarm ([earlyBuzzEpochSec]), it is still the armed one,
/// and its time is more than a minute away — a re-arm racing the band's own
/// fire would gain nothing.
bool alarmSkipAllowed({
  required bool enabled,
  required int epochSec,
  required int? armedEpochSec,
  required int? earlyBuzzEpochSec,
  required int nowSec,
}) =>
    enabled &&
    epochSec > nowSec + 60 &&
    armedEpochSec == epochSec &&
    earlyBuzzEpochSec == epochSec;

/// The instant to look for the next alarm from: [from], or just past
/// [skippedEpochSec] when that is exactly the occurrence [alarms] would arm
/// next. Only that one occurrence is passed over — a changed time for the day,
/// another alarm later the same morning, or any later day, arms as usual.
///
/// The caller must not hold on to the armed alarm when this moved [from]
/// (`allowSkewGrace: false` of [armNextAlarm]): the moment just past the
/// skipped time looks like a strap whose clock runs a little late.
DateTime alarmArmFromSkipping(
  List<AlarmItem> alarms,
  DateTime from,
  int? skippedEpochSec,
) {
  if (skippedEpochSec == null || skippedEpochSec <= 0) return from;
  final next = nextAlarmHit(alarms, from)?.at;
  if (next == null || next.millisecondsSinceEpoch ~/ 1000 != skippedEpochSec) {
    return from;
  }
  return DateTime.fromMillisecondsSinceEpoch(skippedEpochSec * 1000)
      .add(const Duration(seconds: 1));
}

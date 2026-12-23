// Band notifications stay quiet at night until the alarm (fork addition).
//
// The relay buzzes the wrist the moment a phone app notifies you, and at 03:00
// that is the one thing a sleep tracker must not do. So from the start of the
// night (the "Going to bed" tile, or the clock time the night sync pause also
// starts at) until the morning, nothing is relayed. The morning is whichever of
// these comes first:
//
//   * the band alarm fired (or smart wake's early buzz);
//   * the armed alarm's time has passed, even if the phone never heard it;
//   * you entered in the night log that you are awake or up;
//   * with no alarm armed, a clock time.
//
// A post held back here is not queued: it is on the phone when you look.

import 'package:flutter/foundation.dart';

import '../state/prefs.dart';
import '../sync/bedtime_marks.dart';
import '../sync/sync_schedule.dart';

class RelayNight {
  RelayNight._();

  static const String kEnabled = 'plus_relay_night_quiet';
  static const String kUntilMin = 'plus_relay_until_min';
  static const String _kMorningMs = 'plus_relay_morning_ms';

  static bool get enabled => Prefs.getBool(kEnabled, true);

  /// When the night starts; shared with the night sync pause on purpose, so
  /// "my night" is one setting.
  static int get fromMin => SyncSchedule.pauseFromMin;

  /// When it ends on a morning with no alarm.
  static int get untilMin => Prefs.getInt(kUntilMin, 9 * 60);

  static DateTime? get morningAt {
    final ms = Prefs.getInt(_kMorningMs, 0);
    return ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// The alarm fired, or the user said they are up, at [at]. Only ever moves
  /// forward: an old fire replayed from the band's flash changes nothing.
  static void noteMorning(DateTime at) {
    // A time still to come is not a morning that has happened. The slack is
    // for a band clock running slightly ahead of the phone's.
    if (at.isAfter(DateTime.now().add(const Duration(minutes: 5)))) return;
    final ms = at.millisecondsSinceEpoch;
    if (ms <= Prefs.getInt(_kMorningMs, 0)) return;
    Prefs.setInt(_kMorningMs, ms);
  }

  /// True while the relay must stay quiet.
  static bool quietNow([DateTime? now]) => enabled && nightNow(now);

  /// True from the start of the night until its morning — the window
  /// [quietNow] uses, whatever the relay's own switch says. A buzz that may go
  /// through Do Not Disturb by day (medication reminders, the user's choice of
  /// 11.12.2026) asks this: it must still never wake the person up.
  static bool nightNow([DateTime? now]) {
    final t = now ?? DateTime.now();
    DateTime? alarm;
    try {
      alarm = SyncSchedule.nextAlarm?.call();
    } catch (_) {
      alarm = null;
    }
    return relayNightQuiet(
      now: t,
      fromMin: fromMin,
      untilMin: untilMin,
      nextAlarm: alarm,
      bedtime: BedtimeMarks.latestBefore(t),
      morningAt: morningAt,
    );
  }
}

/// Pure decision. [morningAt] only counts when it lies in the current night:
/// yesterday's alarm does not open tonight.
@visibleForTesting
bool relayNightQuiet({
  required DateTime now,
  required int fromMin,
  required int untilMin,
  DateTime? nextAlarm,
  DateTime? bedtime,
  DateTime? morningAt,
}) {
  final w = nightPauseWindow(
    now: now,
    fromMin: fromMin,
    untilMin: untilMin,
    leadMin: 0, // until the alarm itself, not a lead before it
    nextAlarm: nextAlarm,
    bedtime: bedtime,
  );
  if (now.isBefore(w.start) || !now.isBefore(w.end)) return false;
  return morningAt == null || morningAt.isBefore(w.start);
}

// When the app is allowed to pull the band's backlog.
//
// Upstream syncs on a fixed rhythm: a 15-minute floor in the background, every
// 10 minutes plus on every resume in the foreground, all night long. Each
// offload wakes the radio and is followed by a derive, which is most of what
// the app costs in battery. The band keeps days of data in its own flash, so
// nothing is lost by asking less often — it only arrives later.
//
// Three user settings, all read synchronously by [BackfillPolicy]:
//   * an interval (15 min … 4 h) for the periodic offload;
//   * whether opening the app pulls straight away;
//   * a night pause: from a clock time (or from the "going to bed" tile,
//     whichever comes first) until a lead time before the next alarm, or a
//     fixed morning time when no alarm is set.
//
// A manual sync (pull to refresh, the Sync button) always runs.

import 'package:flutter/foundation.dart';

import '../state/prefs.dart';
import 'bedtime_marks.dart';

class SyncSchedule {
  SyncSchedule._();

  static const String kIntervalMin = 'plus_sync_interval_min';
  static const String kSyncOnOpen = 'plus_sync_on_open';
  static const String kNightPause = 'plus_sync_night_pause';
  static const String kPauseFromMin = 'plus_sync_pause_from_min';
  static const String kPauseLeadMin = 'plus_sync_pause_lead_min';
  static const String kPauseUntilMin = 'plus_sync_pause_until_min';

  /// Upstream's own periodic floor. Choosing it changes nothing.
  static const int defaultIntervalMin = 15;
  static const List<int> intervalChoices = [15, 30, 60, 120, 240];
  static const List<int> leadChoices = [30, 60, 90, 120];

  static int get intervalMin =>
      Prefs.getInt(kIntervalMin, defaultIntervalMin).clamp(15, 24 * 60);
  static int get intervalSec => intervalMin * 60;

  static bool get syncOnOpen => Prefs.getBool(kSyncOnOpen, true);
  static bool get nightPause => Prefs.getBool(kNightPause, false);
  static int get pauseFromMin => Prefs.getInt(kPauseFromMin, 23 * 60);
  static int get pauseLeadMin => Prefs.getInt(kPauseLeadMin, 90);
  static int get pauseUntilMin => Prefs.getInt(kPauseUntilMin, 6 * 60);

  /// The next armed alarm, supplied by AppState (null when none is armed).
  static DateTime? Function()? nextAlarm;

  /// True when the night pause holds right now.
  static bool quietNow([DateTime? now]) {
    if (!nightPause) return false;
    final t = now ?? DateTime.now();
    DateTime? alarm;
    try {
      alarm = nextAlarm?.call();
    } catch (_) {
      alarm = null;
    }
    return nightPauseActive(
      now: t,
      fromMin: pauseFromMin,
      untilMin: pauseUntilMin,
      leadMin: pauseLeadMin,
      nextAlarm: alarm,
      bedtime: BedtimeMarks.latestBefore(t),
    );
  }

  /// The pause window containing [now], or null. Exposed for the settings
  /// screen, which says until when it holds.
  static ({DateTime start, DateTime end})? currentPause([DateTime? now]) {
    if (!nightPause) return null;
    final t = now ?? DateTime.now();
    DateTime? alarm;
    try {
      alarm = nextAlarm?.call();
    } catch (_) {
      alarm = null;
    }
    final w = nightPauseWindow(
      now: t,
      fromMin: pauseFromMin,
      untilMin: pauseUntilMin,
      leadMin: pauseLeadMin,
      nextAlarm: alarm,
      bedtime: BedtimeMarks.latestBefore(t),
    );
    if (t.isBefore(w.start) || !t.isBefore(w.end)) return null;
    return w;
  }
}

DateTime _atMinute(DateTime day, int minuteOfDay) =>
    DateTime(day.year, day.month, day.day, minuteOfDay ~/ 60, minuteOfDay % 60);

/// The night-pause window that [now] would fall in, whether or not it does.
///
/// START: the most recent occurrence of [fromMin] at or before [now] — or an
/// earlier "going to bed" tap within the 6 hours before that, since telling
/// the phone you are going to bed is the better signal of the two.
///
/// END: [leadMin] before the next alarm when one is armed inside the 16 hours
/// after the start; otherwise the first [untilMin] after the start. A window
/// never ends before it starts — an alarm closer than the lead simply means no
/// pause that night.
///
/// The band-notification relay's quiet night uses it too, with no lead.
({DateTime start, DateTime end}) nightPauseWindow({
  required DateTime now,
  required int fromMin,
  required int untilMin,
  required int leadMin,
  DateTime? nextAlarm,
  DateTime? bedtime,
}) {
  var start = _atMinute(now, fromMin);
  if (start.isAfter(now)) {
    start = _atMinute(DateTime(now.year, now.month, now.day - 1), fromMin);
  }
  // A tap after the scheduled start belongs to the same night and changes
  // nothing; a tap up to six hours before it brings the pause forward. A tap
  // for the coming night (before its scheduled start, so after this window
  // would have ended) starts that night's window instead.
  if (bedtime != null && !bedtime.isAfter(now)) {
    final nextStart = _atMinute(
        DateTime(start.year, start.month, start.day + 1), fromMin);
    if (bedtime.isAfter(start) &&
        nextStart.difference(bedtime) <= const Duration(hours: 6)) {
      start = bedtime; // early night: tapped before tonight's clock time
    } else if (!bedtime.isAfter(start) &&
        start.difference(bedtime) <= const Duration(hours: 6)) {
      start = bedtime;
    }
  }
  DateTime end;
  if (nextAlarm != null &&
      nextAlarm.isAfter(start) &&
      nextAlarm.difference(start) <= const Duration(hours: 16)) {
    end = nextAlarm.subtract(Duration(minutes: leadMin));
  } else {
    end = _atMinute(start, untilMin);
    if (!end.isAfter(start)) {
      end = _atMinute(DateTime(start.year, start.month, start.day + 1), untilMin);
    }
  }
  if (end.isBefore(start)) end = start;
  return (start: start, end: end);
}

@visibleForTesting
bool nightPauseActive({
  required DateTime now,
  required int fromMin,
  required int untilMin,
  required int leadMin,
  DateTime? nextAlarm,
  DateTime? bedtime,
}) {
  final w = nightPauseWindow(
    now: now,
    fromMin: fromMin,
    untilMin: untilMin,
    leadMin: leadMin,
    nextAlarm: nextAlarm,
    bedtime: bedtime,
  );
  return !now.isBefore(w.start) && now.isBefore(w.end);
}

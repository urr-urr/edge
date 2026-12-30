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
//     fixed morning time when no alarm is set. Once an alarm went off, or you
//     said you are up, the night is over: another alarm at noon does not bring
//     the pause back.
//
// A manual sync (pull to refresh, the Sync button) always runs.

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

  /// Written by RelayNight.noteMorning.
  static const String kMorningMs = 'plus_relay_morning_ms';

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

  /// The first alarm set in the app after a given time, supplied by AppState.
  /// The band holds only the next one, which may still be due today.
  static DateTime? Function(DateTime after)? alarmAfter;

  static DateTime? _armed() {
    try {
      return nextAlarm?.call();
    } catch (_) {
      return null;
    }
  }

  /// [alarmAfter], or null where there is no app behind it.
  static DateTime? nextSetAlarm(DateTime t) {
    try {
      return alarmAfter?.call(t);
    } catch (_) {
      return null;
    }
  }

  /// When a night was last over: an alarm went off, or the user said they are
  /// up.
  static DateTime? get morningAt {
    final ms = Prefs.getInt(kMorningMs, 0);
    return ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// True when the night pause holds right now.
  static bool quietNow([DateTime? now]) {
    if (!nightPause) return false;
    final t = now ?? DateTime.now();
    return nightPauseActive(
      now: t,
      fromMin: pauseFromMin,
      untilMin: pauseUntilMin,
      leadMin: pauseLeadMin,
      nextAlarm: _armed(),
      bedtime: BedtimeMarks.latestBefore(t),
      morningAt: morningAt,
    );
  }

  /// The pause window containing [now], or null. Exposed for the settings
  /// screen, which says until when it holds.
  static ({DateTime start, DateTime end})? currentPause([DateTime? now]) {
    final t = now ?? DateTime.now();
    if (!quietNow(t)) return null;
    return nightPauseWindow(
      now: t,
      fromMin: pauseFromMin,
      untilMin: pauseUntilMin,
      leadMin: pauseLeadMin,
      nextAlarm: _armed(),
      bedtime: BedtimeMarks.latestBefore(t),
    );
  }

  /// The next pause still to begin, and whether an alarm is what ends it: the
  /// next one can be days away (a weekend), and then it does not.
  static ({DateTime start, DateTime end, bool byAlarm}) nextPause(
      [DateTime? now]) {
    final t = now ?? DateTime.now();
    var start = _atMinute(t, pauseFromMin);
    if (!start.isAfter(t)) {
      start = _atMinute(DateTime(t.year, t.month, t.day + 1), pauseFromMin);
    }
    final alarm = nextSetAlarm(start) ?? _armed();
    final w = nightPauseWindow(
      now: start,
      fromMin: pauseFromMin,
      untilMin: pauseUntilMin,
      leadMin: pauseLeadMin,
      nextAlarm: alarm,
    );
    return (
      start: w.start,
      end: w.end,
      byAlarm: alarm != null && _endsPause(alarm, w.start),
    );
  }
}

/// Whether [alarm] is the one for the night that starts at [start].
bool _endsPause(DateTime alarm, DateTime start) =>
    alarm.isAfter(start) &&
    alarm.difference(start) <= const Duration(hours: 16);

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
  if (nextAlarm != null && _endsPause(nextAlarm, start)) {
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

/// Whether [now] is in that window and the night not over yet: [morningAt]
/// counts when it lies in this night, yesterday's does not end tonight.
bool nightPauseActive({
  required DateTime now,
  required int fromMin,
  required int untilMin,
  required int leadMin,
  DateTime? nextAlarm,
  DateTime? bedtime,
  DateTime? morningAt,
}) {
  final w = nightPauseWindow(
    now: now,
    fromMin: fromMin,
    untilMin: untilMin,
    leadMin: leadMin,
    nextAlarm: nextAlarm,
    bedtime: bedtime,
  );
  if (now.isBefore(w.start) || !now.isBefore(w.end)) return false;
  return morningAt == null || morningAt.isBefore(w.start);
}

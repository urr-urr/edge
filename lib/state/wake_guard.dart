// The wake alarm, carried on past the band's own 30 seconds.
//
// The band alarm is armed on the strap's clock and fires on its own, which is
// what makes it reliable — and then it stops after half a minute whether or
// not you woke up. This adds two things on top of it:
//
//  1. WAKE GUARD. When the strap reports that its alarm fired, the app turns
//     the live heart-rate stream on and buzzes the band again every
//     [WakeSettings.rebuzzSec] seconds until it sees you awake: heart rate at
//     or above [WakeSettings.hrThreshold] for [WakeSettings.holdSec] seconds
//     in a row. Heart rate rather than movement because the band may be worn
//     on the upper arm, where turning over and getting up look much alike to
//     an accelerometer, while standing up and walking reliably lifts the
//     pulse. It gives up after [WakeSettings.maxMin] minutes either way.
//
//  2. PHONE ALARM. A real alarm on the phone (alarm sound in a loop, through
//     Do Not Disturb), registered with the OS alarm clock so it rings with no
//     Dart running. It is armed for [WakeSettings.backupMin] minutes after
//     each of the next alarms set in the APP, whether or not the band has
//     taken them yet; moved to that long after the ACTUAL fire when the band
//     fires early (smart wake), and cancelled the moment the guard sees you
//     awake. If the phone never hears from the band at all, it rings — the
//     safe failure. Only Stop ends it, on the notification or in the app
//     (wake_ringing.dart), never the app merely coming to the front.
//
// Nothing here writes a metric; the heart rate is read, compared and dropped.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../notify/notification_service.dart';
import 'prefs.dart';

class WakeSettings {
  WakeSettings._();

  static const String kEnabled = 'plus_wake_guard';
  static const String kHr = 'plus_wake_hr';
  static const String kHoldSec = 'plus_wake_hold_s';
  static const String kBackupMin = 'plus_wake_backup_min';
  static const String kRebuzzSec = 'plus_wake_rebuzz_s';
  static const String kMaxMin = 'plus_wake_max_min';

  static bool get enabled => Prefs.getBool(kEnabled, true);
  static int get hrThreshold => Prefs.getInt(kHr, 90).clamp(60, 160);
  static int get holdSec => Prefs.getInt(kHoldSec, 15).clamp(5, 120);

  /// 0 = no phone alarm.
  static int get backupMin => Prefs.getInt(kBackupMin, 2).clamp(0, 30);
  static int get rebuzzSec => Prefs.getInt(kRebuzzSec, 35).clamp(20, 120);
  static int get maxMin => Prefs.getInt(kMaxMin, 20).clamp(3, 60);

  static const List<int> hrChoices = [75, 80, 85, 90, 95, 100, 110];
  static const List<int> backupChoices = [0, 1, 2, 3, 5, 10];
}

/// What one guard tick decides.
enum WakeStep { wait, buzz, awake, dismissed, timeout }

/// The guard's decision, pure so it can be tested without a band or a clock.
///
/// [aboveSince] is when the heart rate last crossed the threshold upwards
/// (null while it is below or unknown); the caller keeps it. A missing reading
/// is not "awake": no beats means nothing to judge, so the band keeps buzzing
/// and the phone alarm stays armed.
@visibleForTesting
WakeStep wakeGuardStep({
  required DateTime now,
  required DateTime startedAt,
  required DateTime? lastBuzzAt,
  required DateTime? aboveSince,
  required Duration hold,
  required Duration rebuzz,
  required Duration maxRun,
  bool phoneAlarmDismissed = false,
}) {
  if (phoneAlarmDismissed) return WakeStep.dismissed;
  if (aboveSince != null && now.difference(aboveSince) >= hold) {
    return WakeStep.awake;
  }
  if (now.difference(startedAt) >= maxRun) return WakeStep.timeout;
  final last = lastBuzzAt ?? startedAt;
  if (now.difference(last) >= rebuzz) return WakeStep.buzz;
  return WakeStep.wait;
}

class WakeGuard {
  WakeGuard({
    required this.buzz,
    required this.liveHr,
    required this.onActiveChanged,
    required this.log,
    this.onAwakeFor,
    DateTime Function()? clock,
    NotificationService? notifications,
  })  : _now = clock ?? DateTime.now,
        _notify = notifications ?? NotificationService.instance;

  /// The user was seen awake (pulse, Stop, "I am awake") during or after the
  /// run for the alarm armed at this epoch (seconds). After a smart-wake
  /// early buzz that alarm is still ahead (see alarm_skip.dart).
  final void Function(int epochSec)? onAwakeFor;

  /// Fire the band's alarm haptics once. Returns whether it reached the band.
  final Future<bool> Function() buzz;

  /// The current live heart rate, or null when there is no fresh reading.
  final int? Function() liveHr;

  /// The guard started or stopped — the live HR stream owner changed.
  final void Function(bool active) onActiveChanged;
  final void Function(String) log;

  final DateTime Function() _now;
  final NotificationService _notify;

  static const Duration _tick = Duration(seconds: 3);

  Timer? _timer;
  DateTime? _startedAt;
  DateTime? _lastBuzzAt;
  DateTime? _aboveSince;
  DateTime? _phoneAlarmAt;
  bool _phoneAlarmSeen = false;
  bool _ticking = false;

  /// When the user was last seen awake (pulse, Stop, "I am awake").
  DateTime? _awakeAt;

  /// How long that answers for a fire that does not say which alarm it was.
  static const Duration _awakeHolds = Duration(minutes: 90);

  /// The armed alarm (epoch seconds) this run belongs to. After a smart-wake
  /// early buzz it is still ahead: once you are up, its phone alarm must not
  /// be armed again ([WakeBackup.noteAwakeFor]).
  int? _epoch;

  bool get active => _timer != null;

  /// Whether the user is up for the alarm that fired, so that it must not start
  /// all over: seen awake for this very one (smart wake buzzes early, and the
  /// band's own alarm still goes at the set time as its fallback; kept on disk,
  /// the app may have been restarted in between), or at all since its time (its
  /// phone alarm was stopped before the band got to report it).
  ///
  /// Up before its time says nothing: another alarm the same morning is there
  /// for falling asleep again after the last one.
  bool _upFor(int? epochSec, DateTime now) {
    if (WakeBackup.awakeFor(epochSec)) return true;
    final awake = _awakeAt;
    if (awake == null) return false;
    return epochSec == null
        ? now.difference(awake) < _awakeHolds
        : awake.millisecondsSinceEpoch ~/ 1000 >= epochSec;
  }

  /// The strap alarm fired at [firedAt]. Starts the guard and moves the phone
  /// alarm to [backupMin] after the real fire time. While the guard runs, the
  /// same alarm once more is ignored.
  Future<void> start(DateTime firedAt, {int? firedEpochSec}) async {
    if (!WakeSettings.enabled) return;
    final now = _now();
    if (active) {
      // Another alarm while the band still buzzes for the last one: it goes on
      // for this one, for its full time. Its phone alarm is set ahead already.
      if (firedEpochSec != null && firedEpochSec != _epoch) {
        _epoch = firedEpochSec;
        _startedAt = now;
      }
      return;
    }
    if (_upFor(firedEpochSec, now)) {
      // Drop its phone alarm too, and leave the band's buzz at that.
      await WakeBackup.cancelUpcomingFor(firedEpochSec, firedAt, _notify);
      log('[wake] fire ignored — already up for it');
      return;
    }
    _startedAt = now;
    _lastBuzzAt = firedAt.isAfter(now) ? now : firedAt;
    _aboveSince = null;
    _phoneAlarmSeen = false;
    _phoneAlarmAt = null;
    _epoch = firedEpochSec;
    _timer = Timer.periodic(_tick, (_) => unawaited(_onTick()));
    onActiveChanged(true);
    log('[wake] guard started (fired ${firedAt.toIso8601String()})');

    // Reported late, and its phone alarm has rung and been stopped meanwhile,
    // on the lock screen, where no Dart runs: the user is up for it.
    if (await WakeBackup.stoppedOnPhone(firedEpochSec, firedAt, now, _notify)) {
      if (active) await stop('its phone alarm was already stopped');
      return;
    }

    final backup = WakeSettings.backupMin;
    // The alarm the band just played is spent: its pre-armed phone alarm
    // goes, and the one that counts is measured from the real fire.
    await WakeBackup.cancelUpcomingFor(firedEpochSec, firedAt, _notify);
    if (backup > 0) {
      var at = firedAt.add(Duration(minutes: backup));
      if (!at.isAfter(now)) at = now.add(const Duration(seconds: 5));
      final ok = await _notify.scheduleWakeBackup(
        at: at,
        title: WakeBackup.title,
        body: WakeBackup.body,
        stopLabel: WakeBackup.stopLabel,
      );
      if (ok) _phoneAlarmAt = at;
      log('[wake] phone alarm ${ok ? 'armed' : 'NOT armed'} for $at');
    }
  }

  /// End the guard. [awake] also cancels the phone alarm.
  Future<void> stop(String why,
      {bool cancelPhone = true, bool awake = true}) async {
    final was = active;
    final epoch = _epoch;
    if (awake) {
      _awakeAt = _now();
      // Up for this alarm: the periodic re-arm must not put its phone alarm
      // back (after a smart-wake early buzz the alarm time is still ahead).
      WakeBackup.noteAwakeFor(epoch);
    }
    _timer?.cancel();
    _timer = null;
    _aboveSince = null;
    if (cancelPhone) {
      await _notify.cancel(NotificationService.idWakeBackup);
      // A pre-armed one for this same alarm, if the fire arrived without the
      // epoch to match it by.
      await WakeBackup.cancelDueUpcoming(_notify);
    }
    // One armed again for this alarm in the meantime, while its time is still
    // ahead, goes too — also when the phone alarm was stopped on its own.
    if (awake) await WakeBackup.cancelUpcomingOf(epoch, _notify);
    if (was) {
      onActiveChanged(false);
      log('[wake] guard stopped: $why');
    }
    if (awake && epoch != null) {
      try {
        onAwakeFor?.call(epoch);
      } catch (e) {
        log('[wake] awake hook failed: $e');
      }
    }
  }

  /// One look of the timer, for tests with a clock of their own.
  @visibleForTesting
  Future<void> debugTick() => _onTick();

  Future<void> _onTick() async {
    if (_ticking || !active) return;
    _ticking = true;
    try {
      final now = _now();
      final hr = liveHr();
      if (hr != null && hr >= WakeSettings.hrThreshold) {
        _aboveSince ??= now;
      } else {
        _aboveSince = null;
      }
      final dismissed = await _phoneAlarmDismissed(now);
      final step = wakeGuardStep(
        now: now,
        startedAt: _startedAt ?? now,
        lastBuzzAt: _lastBuzzAt,
        aboveSince: _aboveSince,
        hold: Duration(seconds: WakeSettings.holdSec),
        rebuzz: Duration(seconds: WakeSettings.rebuzzSec),
        maxRun: Duration(minutes: WakeSettings.maxMin),
        phoneAlarmDismissed: dismissed,
      );
      switch (step) {
        case WakeStep.wait:
          break;
        case WakeStep.buzz:
          _lastBuzzAt = now;
          final ok = await buzz();
          log('[wake] re-buzz ${ok ? 'sent' : 'FAILED'} (hr ${hr ?? '—'})');
        case WakeStep.awake:
          await stop('awake — heart rate ≥ ${WakeSettings.hrThreshold} for '
              '${WakeSettings.holdSec} s');
        case WakeStep.dismissed:
          await stop('phone alarm dismissed', cancelPhone: false);
        case WakeStep.timeout:
          // The phone alarm, if it is ringing, keeps ringing: giving up on the
          // band is not the same as deciding you are awake.
          await stop('gave up after ${WakeSettings.maxMin} min',
              cancelPhone: false, awake: false);
      }
    } catch (e) {
      log('[wake] tick failed: $e');
    } finally {
      _ticking = false;
    }
  }

  /// True once the phone alarm has rung and is no longer showing — stopped
  /// from the lock screen, where no Dart callback runs.
  Future<bool> _phoneAlarmDismissed(DateTime now) async {
    final at = _phoneAlarmAt;
    if (at == null || now.isBefore(at)) return false;
    final shown = await _notify.activeIds();
    if (shown == null) return false;
    final showing = shown.contains(NotificationService.idWakeBackup);
    if (showing) {
      _phoneAlarmSeen = true;
      return false;
    }
    // Only after it was seen ringing: right at its time it may not be
    // posted yet.
    return _phoneAlarmSeen;
  }
}

/// The phone alarms armed AHEAD of the band alarm, so they ring even when the
/// phone never hears the band fire.
///
/// They stand behind the next alarms set in the APP, not behind the one the
/// band was last given. An alarm saved, moved or switched off while the band is
/// out of reach is only in the app until the next connect; going by the band,
/// the phone kept silent for it as well, or rang at the old time.
///
/// [maxAhead] of them, not just the next one: on a sleeping phone nothing is
/// sure to run between two alarms a few minutes apart, so with the band out of
/// reach the second was only looked at once its time had passed.
class WakeBackup {
  WakeBackup._();

  /// How many of the next alarms have their phone alarm set.
  static const int maxAhead = 5;

  /// The phone alarms handed to the OS ([_Armed] as text, joined by ';'), one
  /// per id: those ahead, and those whose alarm time has come — about to ring,
  /// ringing, or stopped on the lock screen, where no Dart runs. Whoever sees
  /// the user up must still be able to call the latter off.
  static const String _kArmed = 'plus_wake_upcoming';

  /// The armed alarm (epoch seconds) the user was last seen awake for, 0 for
  /// none. Its phone alarm is not armed again.
  static const String _kAwakeEpoch = 'plus_wake_awake_epoch';

  static String title = 'Wake up';
  static String body = 'It is time. Stop the alarm here.';
  static String stopLabel = 'Stop';

  /// Localise the texts the OS will show with no Dart running.
  static void setTexts({required bool german}) {
    title = german ? 'Aufwachen' : 'Wake up';
    body = german
        ? 'Es ist Zeit. Hier den Wecker beenden.'
        : 'It is time. Stop the alarm here.';
    stopLabel = german ? 'Stopp' : 'Stop';
  }

  static _Armed? _parse(String raw) {
    final parts = raw.split(':').map(int.tryParse).toList();
    if (parts.length < 2 || parts.contains(null)) return null;
    // Up to plus.19 the delay was not noted: 0 has it set once more.
    return (
      epoch: parts[0]!,
      id: parts[1]!,
      delayMin: parts.length > 2 ? parts[2]! : 0,
    );
  }

  static List<_Armed> _armed() => [
        for (final raw in Prefs.getString(_kArmed, '').split(';'))
          ?_parse(raw),
      ];

  static void _save(Iterable<_Armed> all) => Prefs.setString(
      _kArmed, [for (final a in all) '${a.epoch}:${a.id}:${a.delayMin}'].join(';'));

  /// Drop the note of [a], then cancel it. In that order: a re-arm that lands
  /// while the cancel is in flight must not be wiped out after it.
  static Future<void> _callOff(_Armed a, NotificationService n) async {
    _save(_armed().where((x) => x != a));
    await n.cancel(a.id);
  }

  /// The noted phone alarms this process has set itself. The note alone is no
  /// proof: Android drops an app's alarms when it is force-stopped.
  static final Set<_Armed> _setHere = {};

  /// As after a restart of the app.
  @visibleForTesting
  static void forgetProcess() => _setHere.clear();

  static int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// An id neither noted nor [given] out in this pass (without storage there
  /// are no notes). If ever all are taken, that of the longest past: at most
  /// [maxAhead] of them are still ahead.
  static int _freeId(Set<int> given) {
    final armed = _armed()..sort((a, b) => a.epoch.compareTo(b.epoch));
    final taken = {...given, for (final a in armed) a.id};
    for (var i = 0; i < NotificationService.maxWakeAheadSlots; i++) {
      final id = NotificationService.idWakeAheadBase + i;
      if (!taken.contains(id)) return id;
    }
    return armed.first.id;
  }

  /// When the settings' test alarm rings: long enough to lock the phone.
  static DateTime testTime() =>
      DateTime.now().add(const Duration(seconds: 10));

  /// The band alarm for [epochSec] fired: drop its pre-armed phone alarm, which
  /// the guard replaces with one timed from the real fire. Without [epochSec]
  /// it is the alarm whose time [firedAt] is, give or take half a minute.
  ///
  /// Only that one goes, and none if it is gone already: it may be reported
  /// twice, and another alarm the same morning keeps its own. Alarms are set to
  /// the minute, so half a minute never reaches the next one.
  static Future<void> cancelUpcomingFor(
      int? epochSec, DateTime firedAt, NotificationService n) async {
    final at = epochSec ?? firedAt.millisecondsSinceEpoch ~/ 1000;
    for (final a in _armed()) {
      if ((a.epoch - at).abs() < 30) await _callOff(a, n);
    }
  }

  /// Whether the phone alarm set ahead for the band alarm at [epochSec] (or at
  /// [firedAt] without it) has rung and was stopped: its time is over, the OS
  /// no longer has it to come, and it is not showing. One the OS still has to
  /// come never rang (the app was force-stopped), and no answer from the OS is
  /// no sign of anyone being up.
  static Future<bool> stoppedOnPhone(int? epochSec, DateTime firedAt,
      DateTime now, NotificationService n) async {
    final at = epochSec ?? firedAt.millisecondsSinceEpoch ~/ 1000;
    final nowSec = now.millisecondsSinceEpoch ~/ 1000;
    for (final a in _armed()) {
      if ((a.epoch - at).abs() >= 30 || a.delayMin <= 0) continue;
      // A few seconds for the OS to post it.
      if (nowSec < a.epoch + a.delayMin * 60 + 10) continue;
      final shown = await n.activeIds(), pending = await n.pendingIds();
      if (shown == null || pending == null) return false;
      return !shown.contains(a.id) && !pending.contains(a.id);
    }
    return false;
  }

  /// Cancel the phone alarms whose band alarm time has passed — the guard
  /// decided the user is awake.
  static Future<void> cancelDueUpcoming(NotificationService n) async {
    final now = _nowSec();
    for (final a in _armed()) {
      if (a.epoch <= now) await _callOff(a, n);
    }
  }

  /// The user is up for the alarm armed at [epochSec]: [reconcile] leaves its
  /// phone alarm out from now on. Smart wake buzzes before that time, and the
  /// periodic re-arm used to put the phone alarm back, so it rang after all
  /// whenever the phone missed the band's own fallback buzz.
  static void noteAwakeFor(int? epochSec) {
    if (epochSec == null || epochSec <= 0) return;
    Prefs.setInt(_kAwakeEpoch, epochSec);
  }

  static int get _awakeEpoch => Prefs.getInt(_kAwakeEpoch, 0);

  /// Whether the user was already seen awake for the alarm at [epochSec].
  static bool awakeFor(int? epochSec) =>
      epochSec != null && epochSec > 0 && epochSec == _awakeEpoch;

  /// Cancel the phone alarm for [epochSec], if one is noted.
  static Future<void> cancelUpcomingOf(
      int? epochSec, NotificationService n) async {
    for (final a in _armed()) {
      if (a.epoch == epochSec) await _callOff(a, n);
    }
  }

  /// Make the phone alarms ahead match the next alarms [alarmEpochs] set in the
  /// app and the chosen delay. Idempotent; cheap when nothing changed. Calls
  /// must not overlap (AppState queues them): one that switches an alarm off
  /// while another is still arming it would find nothing to cancel.
  static Future<void> reconcile(
    List<int> alarmEpochs, {
    NotificationService? notifications,
    void Function(String)? log,
  }) async {
    final n = notifications ?? NotificationService.instance;
    final delay = WakeSettings.backupMin;
    final nowSec = _nowSec();
    final want = wakeBackupsWanted(
      enabled: WakeSettings.enabled,
      backupMin: delay,
      alarmEpochs: alarmEpochs,
      nowSec: nowSec,
      awakeEpochSec: _awakeEpoch,
    );
    for (final a in _armed()) {
      // One whose time has come is about to ring or ringing. It stays, until
      // the user stops it or the guard sees them up.
      if (a.epoch <= nowSec || want.contains(a.epoch)) continue;
      // Still ahead: it belongs to an alarm that moved or was cleared.
      await _callOff(a, n);
      log?.call('[wake] phone alarm for ${a.epoch} cancelled');
    }
    final given = <int>{};
    for (final epoch in want) {
      final have = _armed().where((a) => a.epoch == epoch).firstOrNull;
      if (have?.delayMin == delay && _setHere.contains(have)) continue;
      // The same alarm again (new delay, new process) replaces itself.
      final id = have?.id ?? _freeId(given);
      given.add(id);
      final a = (epoch: epoch, id: id, delayMin: delay);
      final at = DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
          .add(Duration(minutes: delay));
      final ok = await n.scheduleWakeBackup(
        id: id,
        at: at,
        title: title,
        body: body,
        stopLabel: stopLabel,
      );
      if (ok) {
        _save([..._armed().where((x) => x.id != id), a]);
        _setHere.add(a);
      }
      log?.call('[wake] phone alarm ${ok ? 'armed' : 'NOT armed'} for $at');
    }
  }
}

/// A phone alarm the OS holds: the alarm it stands behind (epoch seconds), the
/// notification id it was scheduled under, and how long after the alarm it
/// rings. Stored as "epoch:id:delayMin".
typedef _Armed = ({int epoch, int id, int delayMin});

/// The alarms (epoch seconds) whose phone alarm should be armed ahead: the
/// guard is on with a phone alarm, the alarm is still to come, and the user has
/// not already been seen awake for it — after a smart wake early buzz they are
/// up before its time, and it must not ring then.
@visibleForTesting
List<int> wakeBackupsWanted({
  required bool enabled,
  required int backupMin,
  required List<int> alarmEpochs,
  required int nowSec,
  int awakeEpochSec = 0,
}) =>
    [
      if (enabled && backupMin > 0)
        for (final e in alarmEpochs)
          if (e > nowSec && e != awakeEpochSec) e,
    ];

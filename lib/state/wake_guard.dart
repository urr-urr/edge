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
//     Dart running. It is armed for [WakeSettings.backupMin] minutes after the
//     alarm time while the band alarm is set, moved to that long after the
//     ACTUAL fire when the band fires early (smart wake), and cancelled the
//     moment the guard sees you awake. If the phone never hears from the band
//     at all, it rings — the safe failure.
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
    DateTime Function()? clock,
    NotificationService? notifications,
  })  : _now = clock ?? DateTime.now,
        _notify = notifications ?? NotificationService.instance;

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

  /// When the user was last seen awake (pulse, Stop, "I am awake"). A second
  /// fire the same morning — smart wake buzzes early and the band's own alarm
  /// still goes at the set time as its fallback — must not start it all over.
  DateTime? _awakeAt;
  static const Duration _awakeHolds = Duration(minutes: 90);

  bool get active => _timer != null;

  /// The strap alarm fired at [firedAt]. Starts the guard (a second call while
  /// running is ignored) and moves the phone alarm to [backupMin] after the
  /// real fire time.
  Future<void> start(DateTime firedAt, {int? firedEpochSec}) async {
    if (!WakeSettings.enabled) return;
    if (active) return;
    final now = _now();
    final awake = _awakeAt;
    if (awake != null && now.difference(awake) < _awakeHolds) {
      // Already up this morning: drop the pre-armed phone alarm for this
      // fire too, and leave the band's buzz at that.
      await WakeBackup.cancelUpcomingFor(firedEpochSec, firedAt, _notify);
      log('[wake] fire ignored — awake since $awake');
      return;
    }
    _startedAt = now;
    _lastBuzzAt = firedAt.isAfter(now) ? now : firedAt;
    _aboveSince = null;
    _phoneAlarmSeen = false;
    _phoneAlarmAt = null;
    _timer = Timer.periodic(_tick, (_) => unawaited(_onTick()));
    onActiveChanged(true);
    log('[wake] guard started (fired ${firedAt.toIso8601String()})');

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
    if (awake) _awakeAt = _now();
    _timer?.cancel();
    _timer = null;
    _aboveSince = null;
    if (cancelPhone) {
      await _notify.cancel(NotificationService.idWakeBackup);
      // A pre-armed one for this same alarm, if the fire arrived without the
      // epoch to match it by.
      await WakeBackup.cancelDueUpcoming(_notify);
    }
    if (was) {
      onActiveChanged(false);
      log('[wake] guard stopped: $why');
    }
  }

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

/// The phone alarm armed AHEAD of the band alarm, so it rings even when the
/// phone never hears the band fire.
///
/// One upcoming phone alarm at a time, on one of two alternating ids: arming
/// tomorrow's must never replace today's while it rings.
class WakeBackup {
  WakeBackup._();

  /// "epochSec:id" of the upcoming phone alarm, or empty.
  static const String _kUpcoming = 'plus_wake_upcoming';

  static String title = 'Wake up';
  static String body = 'Your band alarm went off. Stop the alarm here.';
  static String stopLabel = 'Stop';

  /// Localise the texts the OS will show with no Dart running.
  static void setTexts({required bool german}) {
    title = german ? 'Aufwachen' : 'Wake up';
    body = german
        ? 'Dein Band-Wecker hat ausgelöst. Hier den Wecker beenden.'
        : 'Your band alarm went off. Stop the alarm here.';
    stopLabel = german ? 'Stopp' : 'Stop';
  }

  static ({int epoch, int id})? _upcoming() {
    final raw = Prefs.getString(_kUpcoming, '');
    final parts = raw.split(':');
    if (parts.length != 2) return null;
    final e = int.tryParse(parts[0]);
    final id = int.tryParse(parts[1]);
    if (e == null || id == null) return null;
    return (epoch: e, id: id);
  }

  static void _setUpcoming(({int epoch, int id})? u) =>
      Prefs.setString(_kUpcoming, u == null ? '' : '${u.epoch}:${u.id}');

  static int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// The band alarm for [epochSec] fired (at [firedAt]): drop its pre-armed
  /// phone alarm, which the guard replaces with one timed from the real fire.
  /// Smart wake fires up to an hour early, so a missing or mismatched epoch is
  /// matched by time instead.
  static Future<void> cancelUpcomingFor(
      int? epochSec, DateTime firedAt, NotificationService n) async {
    final u = _upcoming();
    if (u == null) return;
    final firedSec = firedAt.millisecondsSinceEpoch ~/ 1000;
    final same = epochSec == u.epoch || (u.epoch - firedSec).abs() <= 2 * 3600;
    if (!same) return;
    await n.cancel(u.id);
    _setUpcoming(null);
  }

  /// Cancel the upcoming phone alarm when its band alarm time has passed —
  /// the guard decided the user is awake.
  static Future<void> cancelDueUpcoming(NotificationService n) async {
    final u = _upcoming();
    if (u == null || u.epoch > _nowSec()) return;
    await n.cancel(u.id);
    _setUpcoming(null);
  }

  /// Make the upcoming phone alarm match the armed band alarm [alarmEpochSec]
  /// (null = none). Idempotent; cheap when nothing changed.
  static Future<void> reconcile(
    int? alarmEpochSec, {
    NotificationService? notifications,
    void Function(String)? log,
  }) async {
    final n = notifications ?? NotificationService.instance;
    final backup = WakeSettings.backupMin;
    final nowSec = _nowSec();
    final want = WakeSettings.enabled &&
            backup > 0 &&
            alarmEpochSec != null &&
            alarmEpochSec > nowSec
        ? alarmEpochSec
        : null;
    final have = _upcoming();
    if (want == have?.epoch) return;
    if (have != null) {
      // One whose alarm time has passed is due or ringing: it stays, and the
      // user stops it. One still ahead belongs to an alarm that moved or was
      // cleared, and goes.
      if (have.epoch > nowSec) {
        await n.cancel(have.id);
        log?.call('[wake] upcoming phone alarm for ${have.epoch} cancelled');
      }
      _setUpcoming(null);
    }
    if (want == null) return;
    final id = have?.id == NotificationService.idWakeUpcomingA
        ? NotificationService.idWakeUpcomingB
        : NotificationService.idWakeUpcomingA;
    final at = DateTime.fromMillisecondsSinceEpoch(want * 1000)
        .add(Duration(minutes: backup));
    final ok = await n.scheduleWakeBackup(
      id: id,
      at: at,
      title: title,
      body: body,
      stopLabel: stopLabel,
    );
    if (ok) _setUpcoming((epoch: want, id: id));
    log?.call('[wake] phone alarm ${ok ? 'armed' : 'NOT armed'} for $at');
  }
}

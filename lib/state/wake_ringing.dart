// Whether the phone alarm is ringing, for the app's own Stop (fork addition).
//
// With the screen off Android opens the app by itself when the alarm rings, and
// the alarm's notification, with its Stop button, is then out of sight in the
// notification shade. So the app has to offer Stop where the user is looking
// (lib/ui2/wake_ringing.dart).
//
// The OS is asked, not the app's own notes: Stop on the lock screen runs no
// Dart, so only the OS knows that the alarm is over.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../notify/notification_service.dart';

class WakeRinging {
  WakeRinging({NotificationService? notifications, DateTime Function()? clock})
      : _notify = notifications ?? NotificationService.instance,
        _clock = clock ?? DateTime.now;

  final NotificationService _notify;
  final DateTime Function() _clock;

  /// The time to show while a phone alarm is ringing, to the minute. Null while
  /// none is.
  ValueListenable<DateTime?> get now => _now;
  final ValueNotifier<DateTime?> _now = ValueNotifier(null);

  /// How often the OS is asked again while it rings.
  static const Duration every = Duration(seconds: 1);

  Timer? _next;
  int _asked = 0;

  /// Ask the OS now, and again every second for as long as an alarm rings: one
  /// stopped on its notification, or by the guard seeing the user up, ends the
  /// app's own Stop too.
  Future<void> check() async {
    final ask = ++_asked;
    final shown = await _notify.activeIds();
    // Overtaken by a later look, or by [stopped], [pause].
    if (ask != _asked) return;
    // An OS that does not answer has not said that it stopped.
    final ringing = shown == null
        ? _now.value != null
        : shown.any(NotificationService.isWakeId);
    final t = _clock();
    _now.value = ringing
        ? DateTime(t.year, t.month, t.day, t.hour, t.minute)
        : null;
    _next?.cancel();
    _next = ringing ? Timer(every, check) : null;
  }

  /// Stop was pressed: gone from the app at once. If the alarm is still there a
  /// moment later, so is the offer to stop it.
  void stopped() {
    pause();
    _now.value = null;
    _next = Timer(every, check);
  }

  /// The app is out of sight: no need to ask. [check] picks it up again.
  void pause() {
    _asked++;
    _next?.cancel();
    _next = null;
  }

  void dispose() {
    pause();
    _now.dispose();
  }
}

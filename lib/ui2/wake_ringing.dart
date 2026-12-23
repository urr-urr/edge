// The app's own Stop while the phone alarm rings (fork addition). When and why:
// lib/state/wake_ringing.dart.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../notify/notification_service.dart';
import '../state/clock_format.dart' show formatClockOf;
import '../state/wake_ringing.dart';
import 'grammar.dart';
import 'plus_text.dart';
import 'theme.dart';

/// Puts [WakeRingingScreen] over [child] for as long as the phone alarm rings.
///
/// It belongs around everything, the app lock included: it shows nothing of the
/// user's data, and stopping an alarm must not wait for a fingerprint.
class WakeRingingScope extends StatefulWidget {
  const WakeRingingScope({
    super.key,
    required this.onStop,
    required this.child,
    this.watch,
  });

  /// Ends the ringing alarm (AppState.stopPhoneAlarm).
  final Future<void> Function() onStop;
  final Widget child;

  @visibleForTesting
  final WakeRinging? watch;

  @override
  State<WakeRingingScope> createState() => _WakeRingingScopeState();
}

class _WakeRingingScopeState extends State<WakeRingingScope>
    with WidgetsBindingObserver {
  late final WakeRinging _watch = widget.watch ?? WakeRinging();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.onWakeOpened = _look;
    _look();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (NotificationService.onWakeOpened == _look) {
      NotificationService.onWakeOpened = null;
    }
    _watch.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _look();
      // Still in view, under the notification shade: Stop may be pressed there.
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _watch.pause();
    }
  }

  void _look() => unawaited(_watch.check());

  void _stop() {
    _watch.stopped();
    unawaited(widget.onStop());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DateTime?>(
        valueListenable: _watch.now,
        // Kept in its place either way, so the screens below stay as they are.
        child: widget.child,
        builder: (c, now, child) => Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(excluding: now != null, child: child!),
            if (now != null)
              BlockSemantics(child: WakeRingingScreen(now: now, onStop: _stop)),
          ],
        ),
      );
}

/// The ringing alarm, full screen: the time and one large Stop.
class WakeRingingScreen extends StatelessWidget {
  const WakeRingingScreen({super.key, required this.now, required this.onStop});
  final DateTime now;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final what = tr(c, 'It is time to wake up', 'Es ist Zeit aufzuwachen');
    final stop = tr(c, 'Stop', 'Stopp');
    return Semantics(
      // A page of its own for a screen reader, read out when it appears.
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: what,
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(S.x5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Large text scrolls in here, so that Stop is always in view.
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          Icon(LucideIcons.alarmClock,
                              size: 48, color: p.on(C.orange)),
                          const SizedBox(height: S.x4),
                          Text(formatClockOf(now),
                              style: F.n48.copyWith(color: p.ink),
                              textAlign: TextAlign.center),
                          const SizedBox(height: S.x3),
                          Text(what,
                              style: F.head.copyWith(color: p.ink2),
                              textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: S.x4),
                // Larger than a BigButton: the hand is still half asleep.
                Pressable(
                  onTap: onStop,
                  semanticLabel: stop,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 120),
                    width: double.infinity,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(S.x4),
                    decoration: BoxDecoration(
                      color: p.fill(C.green),
                      borderRadius: R.rLg,
                      boxShadow: p.el(2),
                    ),
                    child: ExcludeSemantics(
                      child: Text(stop,
                          style: F.t1.copyWith(color: p.inkOnFill),
                          textAlign: TextAlign.center),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Fork: nights entered in the editor whose analysis is still to come.
//
// Saving a night used to keep the editor on its spinner until the analysis was
// through: first any pass already running (the one after the morning sync takes
// minutes on a phone), then a forced one over every open day and every night
// ever corrected. Now the entry is on disk before the editor closes, and the
// night is analysed from here while the app stays usable. The night's card says
// so and re-reads the figures when they are there.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'prefs.dart';

class NightQueue extends ChangeNotifier {
  NightQueue({required this.analyse, required this.log});

  /// Analyse the night ending on a day again. False when that did not work.
  final Future<bool> Function(String day) analyse;
  final void Function(String line) log;

  /// The days still to do, comma-separated. A night already settled is reached
  /// by no other pass, so an app closed in the middle has to find it here.
  static const String kPending = 'plus_nights_pending';

  final List<String> _waiting = [];
  final Set<String> _failed = {};
  final Map<String, int> _saves = {};
  bool _running = false, _closed = false;

  /// Whether the night of [day] is saved and not analysed yet.
  bool working(String? day) => _waiting.contains(day);

  /// Whether the last analysis of [day] failed. The entry itself is stored.
  bool failed(String? day) => _failed.contains(day);

  /// Queue [day], ahead of what waits: the night just saved is the one being
  /// looked at.
  void add(String day) {
    _waiting
      ..remove(day)
      ..add(day);
    _failed.remove(day);
    _saves[day] = (_saves[day] ?? 0) + 1;
    _changed();
    unawaited(_run());
  }

  /// Take up what an earlier run of the app left undone, failures included.
  void resume() {
    final left = [
      for (final d in Prefs.getString(kPending, '').split(','))
        if (d.isNotEmpty && !_waiting.contains(d)) d,
    ];
    if (left.isEmpty) return;
    _waiting.insertAll(0, left);
    _failed.removeAll(left);
    _changed();
    unawaited(_run());
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (_waiting.isNotEmpty && !_closed) {
        final day = _waiting.last, save = _saves[day];
        var ok = false;
        try {
          ok = await analyse(day);
        } catch (e) {
          log('[night] $day not analysed: $e');
        }
        // Saved again meanwhile: that pass may have read the entry before.
        if (_saves[day] != save) continue;
        _waiting.remove(day);
        if (!ok) _failed.add(day);
        _changed();
      }
    } finally {
      _running = false;
    }
  }

  void _changed() {
    if (_closed) return;
    Prefs.setString(kPending, [..._failed, ..._waiting].join(','));
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

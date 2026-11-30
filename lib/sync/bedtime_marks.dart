// In-bed marks from the "Going to bed" Quick Settings tile.
//
// The tile (android/.../BedtimeTileService.kt) writes the mark natively, so it
// is recorded even when no Dart is running; this class reads them back and
// keeps the newest one in memory for the synchronous night-pause check in
// [SyncSchedule]. Android only — elsewhere the list is simply empty.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class BedtimeMarks {
  BedtimeMarks._();

  static const MethodChannel _ch = MethodChannel('openstrap/bedtime');

  /// Every stored mark, oldest first. Refreshed by [refresh] and by the tile's
  /// nudge when the engine is alive.
  static List<DateTime> _marks = const [];
  static List<DateTime> get marks => _marks;

  /// Bumped whenever the marks change, so a screen showing the night can
  /// re-read without polling.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static bool _wired = false;

  /// Listen for the tile's nudge. Idempotent.
  static void wire() {
    if (_wired || !_supported) return;
    _wired = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'marked') await refresh();
      return null;
    });
    unawaited(refresh());
  }

  static bool get _supported {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static Future<List<DateTime>> refresh() async {
    if (!_supported) return _marks;
    try {
      final raw = await _ch.invokeListMethod<Object?>('marks');
      final next = <DateTime>[
        for (final v in raw ?? const <Object?>[])
          if (v is num) DateTime.fromMillisecondsSinceEpoch(v.toInt()),
      ]..sort();
      _marks = List.unmodifiable(next);
      revision.value++;
    } catch (e) {
      debugPrint('[bedtime] read failed: $e');
    }
    return _marks;
  }

  /// Record a mark from inside the app (the "I'm going to bed" button).
  static Future<void> add(DateTime at) async {
    if (!_supported) return;
    try {
      await _ch.invokeMethod<bool>('add', {'atMs': at.millisecondsSinceEpoch});
    } catch (e) {
      debugPrint('[bedtime] add failed: $e');
    }
    await refresh();
  }

  static Future<void> remove(DateTime at) async {
    if (!_supported) return;
    try {
      await _ch.invokeMethod<bool>(
        'remove',
        {'atMs': at.millisecondsSinceEpoch},
      );
    } catch (e) {
      debugPrint('[bedtime] remove failed: $e');
    }
    await refresh();
  }

  /// The newest mark at or before [at], if it is no older than [within].
  static DateTime? latestBefore(DateTime at, {Duration within = const Duration(hours: 14)}) =>
      latestMarkBefore(_marks, at, within: within);

  /// The in-bed mark that belongs to a night running from [onset] to [wake]:
  /// the newest mark no later than the wake and no more than [lead] before the
  /// onset. Null when the tile was not used that night.
  static DateTime? forNight(DateTime onset, DateTime wake,
          {Duration lead = const Duration(hours: 4)}) =>
      markForNight(_marks, onset, wake, lead: lead);
}

/// Pure helpers, testable without a channel.
@visibleForTesting
DateTime? latestMarkBefore(List<DateTime> marks, DateTime at,
    {Duration within = const Duration(hours: 14)}) {
  DateTime? best;
  for (final m in marks) {
    if (m.isAfter(at)) continue;
    if (at.difference(m) > within) continue;
    if (best == null || m.isAfter(best)) best = m;
  }
  return best;
}

/// Candidates run from [lead] before the onset to [grace] after it: the band
/// can see you still a little before you remember to tap. A tap deep in the
/// night (back to bed after getting up) is not the night's bedtime, so it is
/// outside the window; of the rest, the newest wins — a second tap is a
/// correction of the first.
@visibleForTesting
DateTime? markForNight(List<DateTime> marks, DateTime onset, DateTime wake,
    {Duration lead = const Duration(hours: 4),
    Duration grace = const Duration(minutes: 30)}) {
  final earliest = onset.subtract(lead);
  var latest = onset.add(grace);
  if (latest.isAfter(wake)) latest = wake;
  DateTime? best;
  for (final m in marks) {
    if (m.isBefore(earliest) || m.isAfter(latest)) continue;
    if (best == null || m.isAfter(best)) best = m;
  }
  return best;
}

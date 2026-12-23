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
  @visibleForTesting
  static set debugMarks(List<DateTime> v) => _marks = v;

  /// Bumped whenever the marks change, so a screen showing the night can
  /// re-read without polling.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// The "Awake in the night" tile's marks: (when, awake?) oldest first.
  static List<(DateTime, bool)> _nightMarks = const [];
  static List<(DateTime, bool)> get nightMarks => _nightMarks;

  /// Called after the night marks were (re)read. [live] is true for the
  /// tile's own nudge (a tap just now), false for a read at start-up.
  static Future<void> Function({required bool live})? onNightMarks;

  static bool _wired = false;

  /// Listen for the tile's nudge. Idempotent.
  static void wire() {
    if (_wired || !_supported) return;
    _wired = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'marked') await refresh();
      if (call.method == 'nightMarked') {
        await refresh();
        await onNightMarks?.call(live: true);
      }
      return null;
    });
    unawaited(() async {
      await refresh();
      await onNightMarks?.call(live: false);
    }());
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
      final rawNight = await _ch.invokeListMethod<Object?>('nightMarks');
      final night = <(DateTime, bool)>[];
      final flat = rawNight ?? const <Object?>[];
      for (var i = 0; i + 1 < flat.length; i += 2) {
        final ms = flat[i], kind = flat[i + 1];
        if (ms is num && kind is num) {
          night.add((DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
              kind.toInt() == 1));
        }
      }
      night.sort((a, b) => a.$1.compareTo(b.$1));
      _nightMarks = List.unmodifiable(night);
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

  /// The app's own "I am going to bed": in bed a minute from now, as the tile
  /// has it. Returns the moment marked.
  static Future<DateTime> goingToBed() async {
    final at = DateTime.now().add(const Duration(minutes: 1));
    await add(at);
    return at;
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

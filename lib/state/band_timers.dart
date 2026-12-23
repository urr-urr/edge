// Band timers and routines (Edge+) — the Dart half.
//
// "Buzz in 20 minutes" is a TIMER; "buzz in 5 and in 11 minutes" is a
// ROUTINE: a name, moments counted from its start, and how hard the band
// buzzes at each. A started routine or timer is a RUN.
//
// The native side (android/.../BandTimers.kt) owns all of it — routines, runs,
// the three Quick Settings tile slots and the exact AlarmManager alarm —
// because the tiles and home-screen shortcuts start routines with no Dart
// running. This file reads that state for the screens, sends edits, and hands
// a due buzz to AppState, which delivers it over the live band link. Backups
// carry the routines and their tiles through data/band_timers_backup.dart.
//
// The user's rules: a timer buzzes through Do Not Disturb (they set it on
// purpose, like an alarm); with no band connected within [PendingTimerBuzz
// .maxAge] the moment passes silently, nothing on the phone.

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How hard the band buzzes at a routine's moment.
enum BuzzStrength {
  /// One short pulse, like a relayed notification.
  short('short'),

  /// The double pulse (haptic pattern 2).
  twice('double'),

  /// The band's own alarm buzz — the longest and strongest.
  alarm('alarm');

  const BuzzStrength(this.wire);
  final String wire;

  static BuzzStrength of(Object? raw) => switch (raw) {
        'double' => BuzzStrength.twice,
        'alarm' => BuzzStrength.alarm,
        _ => BuzzStrength.short,
      };
}

/// A saved routine. [steps] are seconds from its start, ascending.
@immutable
class BandRoutine {
  const BandRoutine({
    required this.id,
    required this.name,
    required this.steps,
    required this.strength,
  });

  final String id;
  final String name;
  final List<int> steps;
  final BuzzStrength strength;

  static BandRoutine? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final steps = <int>[
      for (final s in (raw['steps'] as List?) ?? const [])
        if (s is num && s > 0) s.toInt(),
    ]..sort();
    return BandRoutine(
      id: id,
      name: (raw['name'] as String?) ?? '',
      steps: List.unmodifiable(steps),
      strength: BuzzStrength.of(raw['strength']),
    );
  }

  BandRoutine copyWith({String? name, List<int>? steps, BuzzStrength? strength}) =>
      BandRoutine(
        id: id,
        name: name ?? this.name,
        steps: steps ?? this.steps,
        strength: strength ?? this.strength,
      );
}

/// A routine or timer that is running: the moments still to come.
@immutable
class TimerRun {
  const TimerRun({
    required this.id,
    required this.routineId,
    required this.name,
    required this.strength,
    required this.started,
    required this.total,
    required this.remaining,
  });

  final String id;

  /// Null for a one-off timer.
  final String? routineId;
  final String name;
  final BuzzStrength strength;
  final DateTime started;
  final int total;

  /// Never empty: a run with nothing left is gone.
  final List<DateTime> remaining;

  DateTime get next => remaining.first;
  DateTime get end => remaining.last;

  /// The next moment has passed, and the native side has had time to take it
  /// off the list: worth reading the state again.
  bool isOverdue(DateTime now) =>
      now.isAfter(next.add(const Duration(seconds: 3)));

  static TimerRun? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final at = <DateTime>[
      for (final v in (raw['at'] as List?) ?? const [])
        if (v is num) DateTime.fromMillisecondsSinceEpoch(v.toInt()),
    ]..sort();
    if (at.isEmpty) return null;
    final routine = raw['routine'];
    final started = raw['started'];
    final total = raw['total'];
    return TimerRun(
      id: (raw['id'] as String?) ?? '',
      routineId: routine is String && routine.isNotEmpty ? routine : null,
      name: (raw['name'] as String?) ?? '',
      strength: BuzzStrength.of(raw['strength']),
      started: started is num
          ? DateTime.fromMillisecondsSinceEpoch(started.toInt())
          : at.first,
      total: total is num ? total.toInt() : at.length,
      remaining: List.unmodifiable(at),
    );
  }
}

/// The clock times a run started at [from] buzzes at.
List<DateTime> momentsOf(List<int> steps, DateTime from) =>
    [for (final s in steps) from.add(Duration(seconds: s))];

/// How often a running countdown is redrawn.
const Duration kCountdownTick = Duration(seconds: 1);

/// The longest a routine may run: a day.
const int kMaxStepSec = 24 * 3600;

/// Parse what the user typed for a routine's moments, in minutes from the
/// start: "5, 11", "5 11", "1:30; 4", "2.5". Seconds go after a colon.
/// Returns the seconds, ascending and without duplicates, or null when any
/// part is not a time or nothing is there.
List<int>? parseSteps(String input) {
  final parts = input
      .toLowerCase()
      // "5 min", "11 Minuten", "5'" — the unit is always minutes.
      .replaceAll(RegExp(r"min(uten|utes|ute)?\.?|'"), ' ')
      .trim()
      .split(RegExp(r'[,;\s+]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  final out = <int>{};
  for (final p in parts) {
    final s = _parseOne(p);
    if (s == null || s <= 0 || s > kMaxStepSec) return null;
    out.add(s);
  }
  return out.toList()..sort();
}

int? _parseOne(String p) {
  if (p.isEmpty) return null;
  if (p.contains(':')) {
    final bits = p.split(':');
    if (bits.length > 3 || bits.any((b) => b.isEmpty)) return null;
    final n = bits.map(int.tryParse).toList();
    if (n.any((v) => v == null || v < 0)) return null;
    if (bits.length == 2) {
      if (n[1]! >= 60) return null;
      return n[0]! * 60 + n[1]!;
    }
    if (n[1]! >= 60 || n[2]! >= 60) return null;
    return n[0]! * 3600 + n[1]! * 60 + n[2]!;
  }
  final m = double.tryParse(p);
  if (m == null || m.isNaN || m.isInfinite) return null;
  return (m * 60).round();
}

/// One moment as typed: "5", "1:30".
String stepText(int sec) =>
    sec % 60 == 0 ? '${sec ~/ 60}' : '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

/// The moments for an input field: "5, 11".
String stepsInput(List<int> steps) => steps.map(stepText).join(', ');

/// The moments as a label: "5 · 11 min". Same text the tile shows.
String stepsLabel(List<int> steps) => '${steps.map(stepText).join(' · ')} min';

/// A countdown: "4:59", "1:02:03".
String countdownText(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final s = (d.inMilliseconds / 1000).ceil();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// A buzz the native alarm queued for the band.
@immutable
class PendingTimerBuzz {
  const PendingTimerBuzz({required this.strength, required this.atMs});

  final BuzzStrength strength;

  /// Wall-clock ms of the moment it belongs to.
  final int atMs;

  /// How long a queued buzz stays worth sending (BandTimers.STALE_MS).
  static const Duration maxAge = Duration(minutes: 2);

  bool isFresh(DateTime now) =>
      (now.millisecondsSinceEpoch - atMs).abs() <= maxAge.inMilliseconds;

  static PendingTimerBuzz? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final at = raw['atMs'];
    if (at is! num) return null;
    return PendingTimerBuzz(
        strength: BuzzStrength.of(raw['strength']), atMs: at.toInt());
  }
}

class BandTimers {
  BandTimers._();

  static const MethodChannel _ch = MethodChannel('openstrap/band_timer');

  /// Quick Settings tile slots (BandTimers.SLOTS natively).
  static const int slots = 3;

  static List<BandRoutine> _routines = const [];
  static List<TimerRun> _runs = const [];
  static Map<int, String> _tiles = const {};
  static bool _canAddTile = false;
  static bool _canPin = false;

  static List<BandRoutine> get routines => _routines;
  static List<TimerRun> get runs => _runs;

  /// Slot → routine id.
  static Map<int, String> get tiles => _tiles;

  /// Android 13+: the app can ask the system to add a tile.
  static bool get canAddTile => _canAddTile;

  /// The launcher accepts pinned shortcuts.
  static bool get canPin => _canPin;

  /// Bumped whenever the state above was re-read.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void> Function()? _onFire;
  static bool _wired = false;

  /// Tests run on the PC; this stands in for the phone.
  @visibleForTesting
  static bool debugSupported = false;

  static bool get supported {
    if (debugSupported) return true;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  /// Listen for the native side; [onFire] delivers a due buzz. Idempotent.
  static void wire({required Future<void> Function() onFire}) {
    _onFire = onFire;
    if (_wired || !supported) return;
    _wired = true;
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'fire':
          unawaited(refresh());
          await _onFire?.call();
        case 'changed':
          await refresh();
      }
      return null;
    });
    unawaited(() async {
      // Re-arm after an app update (alarms of the old install are gone) and
      // drop moments that passed while nothing ran.
      try {
        await _ch.invokeMethod<void>('restore');
      } catch (_) {}
      await refresh();
    }());
  }

  static Future<void> refresh() async {
    if (!supported) return;
    try {
      final raw = await _ch.invokeMapMethod<String, Object?>('state');
      if (raw == null) return;
      _routines = List.unmodifiable([
        for (final r in (raw['routines'] as List?) ?? const [])
          ?BandRoutine.fromMap(r),
      ]);
      final runs = [
        for (final r in (raw['runs'] as List?) ?? const [])
          ?TimerRun.fromMap(r),
      ]..sort((a, b) => a.next.compareTo(b.next));
      _runs = List.unmodifiable(runs);
      final tiles = <int, String>{};
      final t = raw['tiles'];
      if (t is Map) {
        t.forEach((k, v) {
          final slot = int.tryParse('$k');
          if (slot != null && v is String && v.isNotEmpty) tiles[slot] = v;
        });
      }
      _tiles = Map.unmodifiable(tiles);
      _canAddTile = raw['canAddTile'] == true;
      _canPin = raw['canPin'] == true;
      revision.value++;
    } catch (e) {
      debugPrint('[timer] state not read: $e');
    }
  }

  static final Random _rnd = Random();

  static String newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${_rnd.nextInt(1 << 20).toRadixString(36)}';

  static BandRoutine? routine(String id) {
    for (final r in _routines) {
      if (r.id == id) return r;
    }
    return null;
  }

  static TimerRun? runOf(String routineId) {
    for (final r in _runs) {
      if (r.routineId == routineId) return r;
    }
    return null;
  }

  /// The tile slot a routine sits on, if any.
  static int? slotOf(String routineId) {
    for (final e in _tiles.entries) {
      if (e.value == routineId) return e.key;
    }
    return null;
  }

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('[timer] $method failed: $e');
      return null;
    }
  }

  static Future<void> saveRoutine(BandRoutine r) async {
    await _call<bool>('saveRoutine', {
      'id': r.id,
      'name': r.name,
      'steps': r.steps,
      'strength': r.strength.wire,
    });
    await refresh();
  }

  static Future<void> deleteRoutine(String id) async {
    await _call<void>('deleteRoutine', {'id': id});
    await refresh();
  }

  static Future<bool> startRoutine(String id) async {
    final ok = await _call<bool>('startRoutine', {'id': id}) ?? false;
    await refresh();
    return ok;
  }

  /// A one-off timer or routine that is not saved.
  static Future<bool> start({
    required String name,
    required List<int> steps,
    required BuzzStrength strength,
  }) async {
    final ok = await _call<bool>('start', {
          'name': name,
          'steps': steps,
          'strength': strength.wire,
        }) ??
        false;
    await refresh();
    return ok;
  }

  static Future<void> stop(String runId) async {
    await _call<void>('stop', {'id': runId});
    await refresh();
  }

  /// Put [routineId] on tile [slot] (null clears the slot).
  static Future<void> assignTile(int slot, String? routineId) async {
    await _call<void>('assignTile', {'slot': slot, 'routine': routineId});
    await refresh();
  }

  /// Ask the system to add tile [slot] to Quick Settings (Android 13+).
  /// 2 added, 1 already there, 0 declined, anything else not possible.
  static Future<int> requestAddTile(int slot, String label) async =>
      await _call<int>('requestAddTile', {'slot': slot, 'label': label}) ?? -100;

  /// Ask the launcher to put a shortcut for [routineId] on the home screen.
  static Future<bool> pinShortcut(String routineId) async =>
      await _call<bool>('pinShortcut', {'id': routineId}) ?? false;

  static Future<PendingTimerBuzz?> peekPending() async =>
      PendingTimerBuzz.fromChannel(await _call<Object?>('peekPending'));

  static Future<void> clearPending(int atMs) =>
      _call<void>('clearPending', {'atMs': atMs});

  /// Delivery is over (sent, dropped or deferred): let the CPU sleep again.
  static Future<void> handled() => _call<void>('handled');
}

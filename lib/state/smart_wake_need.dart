// Smart wake waits for the sleep need (fork addition).
//
// Upstream decides the early buzz on one question only: does the last three
// minutes look like light sleep (heart rate a few bpm above the night's
// 10th-percentile floor, little movement)? In the morning that is true on
// nearly every tick — late-night light and REM sleep sit above the floor
// almost all the time — so the band buzzed on the first tick of the window,
// also after a night far too short.
//
// Now an early buzz also needs tonight's sleep to have reached the learned
// sleep need (the same figure the Sleep screen shows). Until then nothing
// happens early and the band's own alarm at the wake time is the wake-up,
// exactly as with smart wake off. When there is no learned need yet, smart
// wake behaves as before (light sleep alone).
//
// "Slept so far" is the analysed night as far as it goes (today's day_result,
// which the derivation keeps up to date while the night runs), plus the
// minutes after its end at that night's own efficiency. When that cannot be
// read, nothing early happens — an unknown night is never assumed long enough.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/day_label.dart';
import '../data/db.dart';
import 'prefs.dart';

class SmartWakeNeed {
  SmartWakeNeed._();

  static const String kEnabled = 'plus_smart_wake_need';

  /// On by default: the old behaviour is what the user reported as broken.
  static bool get enabled => Prefs.getBool(kEnabled, true);

  /// The most recent decision of the live check, for the settings screen.
  static final ValueNotifier<SmartWakeNeedCheck?> last =
      ValueNotifier<SmartWakeNeedCheck?>(null);
}

/// The analysed part of tonight, in epoch seconds.
@immutable
class NightSoFar {
  const NightSoFar({
    required this.onsetSec,
    required this.offsetSec,
    required this.tstSec,
  });

  final int onsetSec, offsetSec, tstSec;
}

/// The longest stretch after the analysed night that is extrapolated. Further
/// than this the stored night is too old to say anything about now.
const int kSmartWakeMaxGapSec = 3 * 3600;

/// How long tonight has been slept by [nowSec], in seconds, or null when the
/// stored night cannot tell.
///
/// The minutes between the end of the analysed night and now count at that
/// night's own efficiency (asleep ÷ in the window): the derivation runs at
/// most every ~45 min in the background, and the person is still in bed.
int? sleptSoFarSec(NightSoFar? n, int nowSec) {
  if (n == null) return null;
  final span = n.offsetSec - n.onsetSec;
  if (span <= 0 || n.tstSec <= 0) return null;
  // A night that started more than 18 h ago is not tonight's.
  if (nowSec - n.onsetSec > 18 * 3600) return null;
  final gap = nowSec - n.offsetSec;
  if (gap > kSmartWakeMaxGapSec) return null;
  if (gap <= 0) return n.tstSec;
  final eff = (n.tstSec / span).clamp(0.0, 1.0);
  return n.tstSec + (gap * eff).round();
}

enum SmartWakeNeedGate {
  /// No learned sleep need: upstream behaviour, light sleep alone decides.
  needUnknown,

  /// A need is known but tonight's sleep cannot be read: no early buzz.
  sleepUnknown,

  /// Not slept enough yet: no early buzz.
  notMet,

  /// Slept at least the need: light sleep may wake early.
  met,
}

SmartWakeNeedGate sleepNeedGate({double? needMin, int? sleptSec}) {
  if (needMin == null || needMin <= 0) return SmartWakeNeedGate.needUnknown;
  if (sleptSec == null) return SmartWakeNeedGate.sleepUnknown;
  return sleptSec >= needMin * 60
      ? SmartWakeNeedGate.met
      : SmartWakeNeedGate.notMet;
}

/// Whether the gate lets the light-sleep check buzz early.
bool smartWakeNeedAllows(SmartWakeNeedGate g) =>
    g == SmartWakeNeedGate.met || g == SmartWakeNeedGate.needUnknown;

@immutable
class SmartWakeNeedCheck {
  const SmartWakeNeedCheck({
    required this.at,
    required this.gate,
    this.needMin,
    this.sleptSec,
  });

  final DateTime at;
  final SmartWakeNeedGate gate;
  final double? needMin;
  final int? sleptSec;

  bool get allows => smartWakeNeedAllows(gate);

  /// Still about the last night, not an older one.
  bool get isRecent =>
      DateTime.now().difference(at) <= const Duration(hours: 12);

  @override
  String toString() => 'gate=${gate.name} need=${needMin?.round()}min '
      'slept=${sleptSec == null ? null : sleptSec! ~/ 60}min';
}

/// The stored night ending on [day] (today's while it runs), or null.
NightSoFar? nightSoFarOf(Map<String, dynamic>? row) {
  if (row == null) return null;
  if ((row['skipped'] as num?)?.toInt() == 1) return null;
  Map<String, dynamic>? decode(Object? raw) {
    if (raw is Map) return raw.cast<String, dynamic>();
    if (raw is String && raw.isNotEmpty) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) return v.cast<String, dynamic>();
      } catch (_) {}
    }
    return null;
  }

  Map<String, dynamic>? sub(Map<String, dynamic>? m, List<String> path) {
    var cur = m;
    for (final p in path) {
      final next = cur?[p];
      cur = next is Map ? next.cast<String, dynamic>() : null;
      if (cur == null) return null;
    }
    return cur;
  }

  final b = decode(row['payload_json']);
  final win = sub(b, ['sleep', 'window', 'value']) ??
      () {
        final w = decode(row['window_json']);
        final v = w?['value'];
        return v is Map ? v.cast<String, dynamic>() : w;
      }();
  final onMs = (win?['onset_ms'] as num?)?.toInt();
  final offMs = (win?['offset_ms'] as num?)?.toInt();
  final tst = (sub(b, ['sleep', 'accounting', 'value'])?['tst_sec'] as num?)
      ?.toInt();
  if (onMs == null || offMs == null || tst == null) return null;
  return NightSoFar(
    onsetSec: onMs ~/ 1000,
    offsetSec: offMs ~/ 1000,
    tstSec: tst,
  );
}

/// The learned sleep need for the night ending on [day], in minutes: the
/// crossday pass stores it per day it was built on; the newest within the
/// three days up to [day] is the one the Sleep screen shows for that night.
Future<double?> sleepNeedMinFor(String day) async {
  for (var back = 0; back <= 3; back++) {
    final d = dayLabelBefore(day, back);
    if (d == null) break;
    final v = await LocalDb.metricValueOn(d, 'sleep_need_min');
    if (v != null && v > 0) return v;
  }
  return null;
}

/// Reads the gate for the live check, with a short cache: the check runs on
/// every 30 s keep-alive tick, and the night's bundle is not small.
class SmartWakeNeedReader {
  SmartWakeNeedReader({this.maxAge = const Duration(minutes: 3)});

  final Duration maxAge;
  String? _day;
  DateTime? _readAt;
  NightSoFar? _night;
  double? _need;

  void reset() {
    _day = null;
    _readAt = null;
    _night = null;
    _need = null;
  }

  Future<SmartWakeNeedCheck> check({
    required DateTime windowEnd,
    required DateTime now,
  }) async {
    final day = dayLabelOf(windowEnd);
    if (_day != day ||
        _readAt == null ||
        now.difference(_readAt!) > maxAge ||
        now.isBefore(_readAt!)) {
      _need = await sleepNeedMinFor(day);
      _night = _need == null ? null : nightSoFarOf(await LocalDb.dayResult(day));
      _day = day;
      _readAt = now;
    }
    final slept = sleptSoFarSec(_night, now.millisecondsSinceEpoch ~/ 1000);
    final res = SmartWakeNeedCheck(
      at: now,
      gate: sleepNeedGate(needMin: _need, sleptSec: slept),
      needMin: _need,
      sleptSec: slept,
    );
    SmartWakeNeed.last.value = res;
    return res;
  }
}

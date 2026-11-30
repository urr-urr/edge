// The night as a sequence of events: in bed → asleep → awake → asleep again →
// … → awake → up. Fork addition.
//
// Everything here is read off what the night already carries: the window
// (`onset_ts` / `wake_ts`), the staged hypnogram, and — when the "going to
// bed" tile was used that night — the in-bed mark. Nothing is estimated: a
// wake-up shorter than [kMinWakeBoutSec] is not listed, because the stager
// cannot see the short ones reliably and the screen says so elsewhere.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../sync/bedtime_marks.dart';
import '../plus_text.dart';
import '../ui2.dart';
import 'home_screen.dart' show clockOfTs, hm;

/// Wake stretches shorter than this inside the night are not listed. Five
/// minutes, the same floor the night's own wake-up count uses.
const int kMinWakeBoutSec = 5 * 60;

enum NightEventKind { inBed, asleep, awake, asleepAgain, up }

class NightEvent {
  final NightEventKind kind;

  /// Epoch seconds.
  final int ts;

  /// For [NightEventKind.inBed]: whether the time came from the tile (true)
  /// or is the start of the band's window (false).
  final bool marked;

  /// For an [asleepAgain]: how long the wake stretch before it lasted.
  final int? gapSec;

  const NightEvent(this.kind, this.ts, {this.marked = false, this.gapSec});

  @override
  String toString() => '$kind@$ts${gapSec == null ? '' : '(+$gapSec)'}';
}

/// The events of one night. [hypnogram] is the night's boundary list
/// (`{t, stage}`), [windowStart]/[windowEnd] the night's `onset_ts` /
/// `wake_ts`, [inBedMark] the tile's mark for that night if any.
///
/// Empty when there is no staged sleep to anchor it.
List<NightEvent> nightEvents({
  required List<({int t, String? stage})> hypnogram,
  required int? windowStart,
  required int? windowEnd,
  int? inBedMark,
  int minWakeBoutSec = kMinWakeBoutSec,
}) {
  if (hypnogram.length < 2) return const [];
  // Segments [t_i, t_{i+1}) with the stage of point i.
  final segs = <({int a, int b, bool asleep, bool known})>[];
  for (var i = 0; i + 1 < hypnogram.length; i++) {
    final a = hypnogram[i].t, b = hypnogram[i + 1].t;
    if (b <= a) continue;
    final st = hypnogram[i].stage;
    final known = st != null;
    final asleep = st == 'light' || st == 'nrem' || st == 'deep' || st == 'rem';
    segs.add((a: a, b: b, asleep: asleep, known: known));
  }
  final sleepSegs = [for (final s in segs) if (s.asleep) s];
  if (sleepSegs.isEmpty) return const [];

  final firstSleep = sleepSegs.first.a;
  final lastSleepEnd = sleepSegs.last.b;

  final out = <NightEvent>[];
  // In bed: the tile's mark when there is one and it is not after falling
  // asleep; otherwise the start of the band's window.
  final bed = (inBedMark != null && inBedMark <= firstSleep)
      ? inBedMark
      : (windowStart != null && windowStart <= firstSleep ? windowStart : null);
  if (bed != null) {
    out.add(NightEvent(NightEventKind.inBed, bed,
        marked: bed == inBedMark));
  }
  out.add(NightEvent(NightEventKind.asleep, firstSleep));

  // Wake stretches between sleep: walk the sleep segments and look at the
  // gaps between consecutive ones. A gap made only of unobserved time is not
  // a wake-up — the band was not watching — so a gap counts only when it
  // contains observed wake.
  for (var i = 0; i + 1 < sleepSegs.length; i++) {
    final end = sleepSegs[i].b;
    final next = sleepSegs[i + 1].a;
    final gap = next - end;
    if (gap < minWakeBoutSec) continue;
    final observedWake = segs.any(
        (s) => s.known && !s.asleep && s.a < next && s.b > end);
    if (!observedWake) continue;
    out.add(NightEvent(NightEventKind.awake, end));
    out.add(NightEvent(NightEventKind.asleepAgain, next, gapSec: gap));
  }

  out.add(NightEvent(NightEventKind.awake, lastSleepEnd));
  final up = windowEnd != null && windowEnd >= lastSleepEnd ? windowEnd : null;
  if (up != null) out.add(NightEvent(NightEventKind.up, up));
  return out;
}

/// Parse the night's stored hypnogram into the shape [nightEvents] takes.
List<({int t, String? stage})> hypnogramPoints(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final e in raw)
      if (e is Map && e['t'] is num)
        (
          t: (e['t'] as num).round(),
          stage: switch (e['stage']?.toString()) {
            'wake' || 'awake' => 'wake',
            'rem' => 'rem',
            'deep' => 'deep',
            'light' || 'nrem' => 'light',
            _ => null,
          },
        ),
  ];
}

/// The card on the Sleep screen.
class NightTimelineCard extends StatelessWidget {
  final Map<String, dynamic> night;
  const NightTimelineCard(this.night, {super.key});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final t0 = (night['onset_ts'] as num?)?.round();
    final t1 = (night['wake_ts'] as num?)?.round();
    final mark = (t0 != null && t1 != null)
        ? BedtimeMarks.forNight(
            DateTime.fromMillisecondsSinceEpoch(t0 * 1000),
            DateTime.fromMillisecondsSinceEpoch(t1 * 1000),
          )
        : null;
    final events = nightEvents(
      hypnogram: hypnogramPoints(night['hypnogram']),
      windowStart: t0,
      windowEnd: t1,
      inBedMark: mark == null ? null : mark.millisecondsSinceEpoch ~/ 1000,
    );
    if (events.isEmpty) return const SizedBox.shrink();

    String title(NightEvent e) => switch (e.kind) {
          NightEventKind.inBed => e.marked
              ? tr(c, 'In bed', 'Im Bett')
              : tr(c, 'In bed (from the band)', 'Im Bett (laut Band)'),
          NightEventKind.asleep => tr(c, 'Fell asleep', 'Eingeschlafen'),
          NightEventKind.awake => tr(c, 'Woke up', 'Wach geworden'),
          NightEventKind.asleepAgain =>
            tr(c, 'Fell asleep again', 'Wieder eingeschlafen'),
          NightEventKind.up => tr(c, 'Got up', 'Aufgestanden'),
        };
    IconData icon(NightEventKind k) => switch (k) {
          NightEventKind.inBed => LucideIcons.bedDouble,
          NightEventKind.asleep => LucideIcons.moon,
          NightEventKind.awake => LucideIcons.eye,
          NightEventKind.asleepAgain => LucideIcons.moonStar,
          NightEventKind.up => LucideIcons.sunrise,
        };
    String? note(int i) {
      final e = events[i];
      if (e.kind == NightEventKind.asleep && i > 0) {
        final d = e.ts - events[i - 1].ts;
        if (d >= 60) return tr(c, 'after ${hm(d / 60)}', 'nach ${hm(d / 60)}');
      }
      if (e.kind == NightEventKind.asleepAgain && e.gapSec != null) {
        return tr(c, 'awake ${hm(e.gapSec! / 60)}', '${hm(e.gapSec! / 60)} wach');
      }
      if (e.kind == NightEventKind.up && i > 0) {
        final d = e.ts - events[i - 1].ts;
        if (d >= 60) {
          return tr(c, '${hm(d / 60)} in bed awake', '${hm(d / 60)} wach im Bett');
        }
      }
      return null;
    }

    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < events.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: S.x2),
              // Time first, like a timeline, and in a Wrap: at large text
              // sizes the title drops under the time instead of overflowing.
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(icon(events[i].kind), size: 16, color: p.ink3),
                  ),
                  const SizedBox(width: S.x3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: S.x2,
                          children: [
                            Text(
                              clockOfTs(events[i].ts),
                              style: F.body.copyWith(
                                color: p.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              title(events[i]),
                              style: F.body.copyWith(color: p.ink),
                            ),
                          ],
                        ),
                        if (note(i) case final n?)
                          Text(n, style: F.cap.copyWith(color: p.ink3)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (mark == null) ...[
            const SizedBox(height: S.x2),
            Text(
              tr(
                c,
                'Tip: the "Going to bed" Quick Settings tile records when you '
                    'actually went to bed.',
                'Tipp: Die Schnelleinstellungs-Kachel „Ich gehe schlafen“ '
                    'hält fest, wann du wirklich ins Bett gegangen bist.',
              ),
              style: F.over.copyWith(color: p.ink3, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

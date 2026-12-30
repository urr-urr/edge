// habit_streak_screen.dart (fork): a habit's streak on screen.
//
// Three pieces: the mark that stands on the habit's card and beside its tick on
// Today, the page behind it (the activity streak's own page with the habit's
// days under the rows), and the award sheet when a tick reaches a tier.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../data/day_label.dart';
import '../../l10n/app_localizations.dart';
import '../../state/app_state.dart';
import '../../state/prefs.dart';
import '../day_heatmap.dart';
import '../grammar.dart';
import '../plus_text.dart';
import '../screens/metric_detail.dart' show detailScaffold;
import '../theme.dart';
import 'award_hero.dart';
import 'award_tier.dart';
import 'habit_streak.dart';
import 'streak_logic.dart';
import 'streak_sheet.dart';
import 'streak_strings.dart';
import 'streak_unlock_sheet.dart';

/// Grey while today's tick is still to come, lit once it is there or nothing is
/// asked today.
bool _lit(StreakData d) => d.days > 0 && (d.doneToday || d.pausedToday);

/// The flame, or from the first tier on the award held. Still, not looping: a
/// list has one per habit.
Widget _mark(BuildContext c, StreakData d, double size) {
  final p = P.of(c);
  return d.tier >= 0
      ? Opacity(
          opacity: _lit(d) ? 1 : .55,
          child: AwardHero(
              tier: AwardTier.values[d.tier],
              size: size,
              mode: AwardMode.frozen),
        )
      : Icon(LucideIcons.flame,
          size: size, color: _lit(d) ? p.on(C.orange) : p.ink3);
}

/// The streak in a tick row: the mark and the number, nothing at zero.
Widget? habitStreakBadge(BuildContext c, HabitStreak? s) {
  final d = s?.data;
  if (d == null || d.days == 0) return null;
  final p = P.of(c);
  return Semantics(
    label: streakDaysText(AppLocalizations.of(c), d.days),
    child: ExcludeSemantics(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _mark(c, d, 18),
        const SizedBox(width: S.x1),
        Text('${d.days}',
            style: F.cap.copyWith(
                color: _lit(d) ? p.ink : p.ink3, fontWeight: FontWeight.w600)),
      ]),
    ),
  );
}

/// The streak on the habit's card, and the way to its page. A run that is over
/// shows the best one instead of a zero. Null before the first tick.
Widget? habitStreakButton(BuildContext c, HabitStreak? s) {
  final d = s?.data;
  if (s == null || d == null || !d.hasAnySession) return null;
  final p = P.of(c);
  final l = AppLocalizations.of(c);
  final running = d.days > 0;
  final text = running
      ? streakDaysText(l, d.days)
      : tr(c, 'Best streak: ${d.best}', 'Beste Serie: ${d.best}');
  return Pressable(
    semanticLabel: '${s.habit.label}: $text',
    onTap: () => Navigator.of(c).push(
      MaterialPageRoute<void>(builder: (_) => HabitStreakScreen(s)),
    ),
    child: ExcludeSemantics(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _mark(c, d, 20),
        const SizedBox(width: S.x1),
        Flexible(
          child: Text(text,
              style: F.cap.copyWith(
                  color: _lit(d) ? p.ink : p.ink3,
                  fontWeight: running ? FontWeight.w600 : FontWeight.w400)),
        ),
        Icon(LucideIcons.chevronRight, size: 16, color: p.ink3),
      ]),
    ),
  );
}

/// A habit's streak as a page.
class HabitStreakScreen extends StatefulWidget {
  const HabitStreakScreen(this.streak, {super.key});
  final HabitStreak streak;

  @override
  State<HabitStreakScreen> createState() => _HabitStreakScreenState();
}

class _HabitStreakScreenState extends State<HabitStreakScreen> {
  late HabitStreak _streak = widget.streak;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onRestart: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// A page left open overnight must not still say "Done today".
  Future<void> _refresh() async {
    final AppState app;
    try {
      app = context.read<AppState>();
    } catch (_) {
      return; // no app state above (a test): keep what it was given
    }
    final repo = app.repo;
    if (repo == null) return;
    final now = await loadHabitStreaks(repo, [_streak.habit],
        today: logDayLabel(null, Prefs.logDayRollover));
    final s = now[_streak.habit.key];
    if (mounted && s != null) setState(() => _streak = s);
  }

  @override
  Widget build(BuildContext c) {
    final s = _streak, d = s.data;
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final cap = F.cap.copyWith(color: p.ink3, height: 1.45);
    return detailScaffold(c, s.habit.label, [
      StreakSheetBody(
        d,
        header: false,
        status: !d.doneToday && d.pausedToday && !s.sick.contains(d.today)
            ? tr(c, 'Not due today', 'Heute nicht dran')
            : null,
        activeLabel:
            tr(c, 'Done, last 26 weeks', 'Geschafft, letzte 26 Wochen'),
        below: [
          Padding(
            padding: const EdgeInsets.only(top: S.x5, bottom: S.x2),
            child: Text(l?.streakHeat ?? 'Last 26 weeks',
                style: F.head.copyWith(color: p.ink)),
          ),
          DayHeatMap(
            today: d.today,
            label: tr(
                c,
                'Done, last 26 weeks: ${d.activeDays} of ${d.windowDays} days',
                'Geschafft, letzte 26 Wochen: ${d.activeDays} von '
                    '${d.windowDays} Tagen'),
            squareOf: (day) => _square(p, s, day),
          ),
          const SizedBox(height: S.x3),
          Wrap(spacing: S.x4, runSpacing: S.x2, children: [
            _key(c, HeatSquare(fill: p.on(C.orange)),
                tr(c, 'done', 'geschafft')),
            _key(c, HeatSquare(fill: p.track), tr(c, 'missed', 'ausgelassen')),
            _key(
                c,
                HeatSquare(fill: p.track, edge: p.on(C.orange)),
                tr(c, 'missed, streak kept', 'ausgelassen, Serie hält')),
            _key(c, HeatSquare(dot: p.ink3),
                tr(c, 'not due or sick', 'nicht dran oder krank')),
          ]),
          const SizedBox(height: S.x3),
          Text(
            tr(
              c,
              'One missed day in seven does not end the streak, two in a row '
                  'do. Days it is not due and sick days (journal tag “sick”) '
                  'neither count nor break it.',
              'Ein ausgelassener Tag von sieben beendet die Serie nicht, zwei '
                  'hintereinander schon. Tage, an denen es nicht dran ist, und '
                  'Krank-Tage (Journal-Stichwort „krank“) zählen nicht und '
                  'brechen sie nicht ab.',
            ),
            style: cap,
          ),
        ],
      ),
    ]);
  }

  /// Days before the first tick are an empty calendar: there was no habit to
  /// miss yet.
  static HeatSquare? _square(P p, HabitStreak s, String day) {
    final d = s.data;
    if (day.compareTo(d.today) > 0) return null;
    if (s.done.contains(day)) return HeatSquare(fill: p.on(C.orange));
    final since = s.since;
    if (since == null || day.compareTo(since) < 0) {
      return HeatSquare(edge: p.line);
    }
    if (s.off(day)) return HeatSquare(dot: p.ink3);
    if (d.keptDays.contains(day)) {
      return HeatSquare(fill: p.track, edge: p.on(C.orange));
    }
    // Today, not ticked yet, is open and not missed.
    if (day == d.today) return HeatSquare(edge: p.ink3);
    return HeatSquare(fill: p.track);
  }

  Widget _key(BuildContext c, HeatSquare s, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          heatSwatch(s),
          const SizedBox(width: S.x2),
          Flexible(
            child: Text(text, style: F.cap.copyWith(color: P.of(c).ink2)),
          ),
        ],
      );
}

/// Tiers already celebrated since the app started: taking a tick back and
/// setting it again is not a second award.
final Set<(String, int)> _celebrated = {};

/// The award sheet, when a tick took the habit's streak up a tier.
void celebrateHabitTier(
    BuildContext context, HabitStreak? before, HabitStreak? after) {
  final reached = habitTierReached(before, after);
  if (after == null || reached == null || !context.mounted) return;
  if (!_celebrated.add((after.habit.key, reached))) return;
  final d = after.data;
  unawaited(showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: sheetMotion(context),
    backgroundColor: P.of(context).card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(R.xxl)),
    ),
    builder: (s) => SafeArea(
      top: false,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(S.x5, S.x5, S.x5, 0),
          child: Text(after.habit.label,
              textAlign: TextAlign.center,
              style: F.head.copyWith(color: P.of(s).ink)),
        ),
        Flexible(
          child: StreakUnlockSheet(
            tier: AwardTier.values[reached],
            days: d.days,
            next: d.next,
            levels: [
              for (var k = 13; k >= 0; k--)
                heatLevelOf(d.minutes[dayLabelBefore(d.today, k)] ?? 0),
            ],
            onDone: () => Navigator.of(s).pop(),
          ),
        ),
      ]),
    ),
  ));
}

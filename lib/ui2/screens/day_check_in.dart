// The day's check-in on Today: mood, habits and the journal, for any day.
//
// Before this, all three lived behind Health → Wellness and were welded to
// `todayLabel()`: a habit could only be ticked on the day itself, so the
// moment the clock passed midnight yesterday's ticks were out of reach. Here
// the day is a parameter. Home passes the day it is showing; on "today" the
// card offers yesterday next to it (and starts there before 04:00, when the
// evening you are still living in is, on the calendar, already yesterday —
// the time is Settings' "Day rolls over at", 04:00 unless changed).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../data/day_label.dart';
import '../../data/journal_fields.dart';
import '../../l10n/app_localizations.dart';
import '../../state/app_state.dart';
import '../../state/prefs.dart';
import '../streak/habit_streak.dart';
import '../streak/habit_streak_screen.dart';
import '../ui2.dart';
import 'home_screen.dart' show go, prettyDay;
import 'journal_compose.dart';
import 'mood_overview.dart';
import 'wellness_screen.dart';

/// The wall clock the card goes by; tests move it.
@visibleForTesting
DateTime Function() debugCheckInClock = DateTime.now;

class DayCheckIn extends StatefulWidget {
  /// The day Home is showing, or null for today. A past day is edited as that
  /// day; today gets the yesterday/today switch.
  final String? day;

  const DayCheckIn({super.key, this.day});

  @override
  State<DayCheckIn> createState() => _DayCheckInState();
}

class _DayCheckInState extends State<DayCheckIn> with RevisionReload {
  /// The day whose ticks are on screen. [_dayNow] is the day they should be
  /// of; build moves the card there when the two part.
  late String _target = _dayNow();

  /// The chip the user tapped, and the check-in day it was tapped on.
  ({String day, String on})? _picked;

  bool _loading = true;

  /// [_target] could not be read, so none of its ticks are known. A failed
  /// refresh is not that: what is on screen stays.
  bool _failed = false;
  bool _writing = false;
  Map<String, JournalMetricValue> _values = const {};
  List<JournalFieldSpec> _habits = const [];

  /// The habits' streaks as of the day on screen.
  Map<String, HabitStreak> _streaks = const {};

  /// Whether there is any habit to manage: on a day none is due, [_habits] is
  /// empty and there still is.
  bool _hasHabits = false;

  /// The day a check-in made now is about: before the rollover hour that is
  /// yesterday.
  String get _checkInDay =>
      widget.day ?? checkInDayLabel(debugCheckInClock(), Prefs.logDayRollover);

  bool get _onToday =>
      widget.day == null || widget.day == todayLabel(debugCheckInClock());

  /// The day this card is about right now. Read on every use, never kept: Home
  /// holds the card alive, so one opened at 01:00 on yesterday is still there
  /// at 08:00, when yesterday is no longer the default. A picked chip counts
  /// until the check-in day turns, or until midnight took it off both chips.
  String _dayNow() {
    final on = _checkInDay;
    final p = _picked;
    if (!_onToday || p == null || p.on != on) return on;
    final today = todayLabel(debugCheckInClock());
    return p.day == today || p.day == dayLabelBefore(today, 1) ? p.day : on;
  }

  @override
  void initState() {
    super.initState();
    journalFieldsRevision.addListener(reload);
    unawaited(_load());
  }

  @override
  void dispose() {
    _turn?.cancel();
    journalFieldsRevision.removeListener(reload);
    super.dispose();
  }

  /// A habit or a tick changed on another screen, or a restore brought the
  /// whole journal.
  @override
  void reload() {
    if (mounted) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DayCheckIn old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) _picked = null;
  }

  Timer? _turn;
  int _turnFor = -1;

  /// Rebuild when the next of the two turns has passed: midnight, which moves
  /// the chips, and the rollover, which moves the day.
  void _armTurn(int rolloverMin) {
    _turn?.cancel();
    final now = debugCheckInClock();
    DateTime next(int min) {
      final at = DateTime(now.year, now.month, now.day, 0, min);
      return at.isAfter(now)
          ? at
          : DateTime(now.year, now.month, now.day + 1, 0, min);
    }

    final midnight = next(0), rollover = next(rolloverMin);
    final at = midnight.isBefore(rollover) ? midnight : rollover;
    _turn = Timer(at.difference(now), () {
      _turnFor = -1; // build arms the one after
      if (mounted) setState(() {});
    });
  }

  /// Put the ticks of [day] on screen.
  void _show(String day) {
    if (day == _target) return;
    setState(() {
      _target = day;
      _loading = true;
      _failed = false;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    final repo = context.read<AppState>().repo;
    if (repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final t = beginRead(#checkIn);
    final day = _target;
    try {
      final values = await repo.getJournalMetrics(day);
      final specs = await repo.getJournalFields();
      final streaks = await loadHabitStreaks(
          repo, specs.where((s) => s.custom && s.max == 1),
          today: day);
      if (!stillNewest(#checkIn, t)) return;
      setState(() {
        _values = {...values};
        _streaks = streaks;
        // A habit is a custom field with a ceiling of one — the same rule the
        // Wellness screen uses. A retired one is gone from the day it was
        // retired on; the days before still show it, so yesterday's tick can
        // be filled in.
        final asked = [
          for (final s in specs)
            if (s.custom && s.max == 1 && s.askedOn(day)) s,
        ];
        _hasHabits = asked.isNotEmpty;
        // One set to Mon/Wed/Fri is not asked for on a Tuesday. Ticked all the
        // same (the strip on the Habits tab allows it), it stays, so the tick
        // can be taken back here too.
        final date = DateTime.tryParse(day);
        _habits = [
          for (final s in asked)
            if (date == null ||
                s.scheduledOn(date) ||
                (values[s.key]?.value ?? 0) >= 1)
              s,
        ];
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (stillNewest(#checkIn, t)) {
        setState(() {
          _failed = _failed || _loading;
          _loading = false;
        });
      }
    }
  }

  Future<void> _set(String key, double? v) async {
    final app = context.read<AppState>();
    final repo = app.repo;
    if (repo == null || _writing) return;
    final day = _dayNow();
    if (day != _target) {
      // What was tapped is a tick of a day this card has left. Toggling it
      // would take back yesterday's, not set today's.
      _show(day);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context)?.wellnessDayChanged ??
              'The day changed while this was open. Reloaded; apply your '
                  'edit again.')));
      return;
    }
    setState(() => _writing = true);
    final streak = _streaks[key];
    try {
      // Read-modify-write of the whole day goes through the serialised editor
      // — a separate get + post would erase a field written in between.
      await repo.editJournalMetrics(day, (next) {
        if (v == null) {
          next.remove(key);
        } else {
          next[key] = JournalMetricValue(v);
        }
      });
      unawaited(app.refreshAiReminders());
      await _load();
      // Not on a past day of Home's: a run that ended months ago is no news.
      if (v != null && mounted && _onToday) {
        celebrateHabitTier(context, streak, _streaks[key]);
      }
    } catch (_) {
      // Fork: said like a missed habit tick. A tap that did nothing, without a
      // word, reads as saved.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context)?.wellnessCouldNotSave ??
              'Could not save. Try again.')));
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  void _pick(String day) {
    _picked = (day: day, on: _checkInDay);
    _show(day);
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    // Rebuilds when the rollover setting moves.
    final rollover = c.select<AppState, int>((_) => Prefs.logDayRollover);
    if (rollover != _turnFor) {
      _turnFor = rollover;
      _armTurn(rollover);
    }
    final today = todayLabel(debugCheckInClock());
    final yesterday = dayLabelBefore(today, 1) ?? today;
    final day = _dayNow();
    if (day != _target) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show(_dayNow());
      });
    }

    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_onToday)
            _DaySwitch(
              left: tr(c, 'Yesterday', 'Gestern'),
              right: tr(c, 'Today', 'Heute'),
              rightSelected: day == today,
              onLeft: () => _pick(yesterday),
              onRight: () => _pick(today),
            )
          else
            Text(
              prettyDay(day, l),
              style: F.cap.copyWith(color: p.ink3),
            ),
          const SizedBox(height: S.x3),
          if (_loading || day != _target)
            const Padding(
              padding: EdgeInsets.all(S.x4),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_failed) ...[
            Text(
              l?.wellnessLoadFailedTitle ?? 'This could not be read',
              style: F.body.copyWith(color: p.ink),
            ),
            const SizedBox(height: S.x3),
            _LinkButton(
              icon: LucideIcons.refreshCw,
              label: l?.homeTryAgain ?? 'Try again',
              onTap: () {
                setState(() => _loading = true);
                unawaited(_load());
              },
            ),
          ] else ...[
            MoodPicker(
              value: _values['mood']?.value.round(),
              onChanged: (v) => _set('mood', v?.toDouble()),
              onOverview: () => go(c, const MoodOverview()),
            ),
            if (_habits.isNotEmpty) ...[
              const SizedBox(height: S.x3),
              Divider(color: p.line, height: 1),
              for (final h in _habits)
                _HabitRow(
                  label: h.label,
                  on: (_values[h.key]?.value ?? 0) >= 1,
                  streak: habitStreakBadge(c, _streaks[h.key]),
                  onTap: _writing
                      ? null
                      : () => _set(
                            h.key,
                            (_values[h.key]?.value ?? 0) >= 1 ? null : 1,
                          ),
                ),
            ],
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: _LinkButton(
                    icon: LucideIcons.notebookPen,
                    label: tr(c, 'Journal', 'Journal'),
                    onTap: () async {
                      await Navigator.of(c).push(
                        MaterialPageRoute<void>(
                          builder: (_) => JournalCompose(date: _target),
                        ),
                      );
                      if (mounted) await _load();
                    },
                  ),
                ),
                const SizedBox(width: S.x2),
                Expanded(
                  child: _LinkButton(
                    icon: LucideIcons.listChecks,
                    label: _hasHabits
                        ? tr(c, 'Manage habits', 'Habits verwalten')
                        : tr(c, 'Add habits', 'Habits anlegen'),
                    onTap: () async {
                      await Navigator.of(c).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const WellnessScreen(
                              tab: WellnessScreen.habitsTab),
                        ),
                      );
                      if (mounted) await _load();
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DaySwitch extends StatelessWidget {
  const _DaySwitch({
    required this.left,
    required this.right,
    required this.rightSelected,
    required this.onLeft,
    required this.onRight,
  });

  final String left, right;
  final bool rightSelected;
  final VoidCallback onLeft, onRight;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    Widget seg(String t, bool on, VoidCallback tap) => Expanded(
          child: Semantics(
            selected: on,
            inMutuallyExclusiveGroup: true,
            child: Pressable(
              semanticLabel: t,
              onTap: tap,
              child: AnimatedContainer(
                duration: motion(c, Motion.fast),
                // The whole half: Pressable sizes itself to its child.
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: S.x2),
                decoration: BoxDecoration(
                  color: on ? p.fill(C.domMind) : Colors.transparent,
                  borderRadius: R.rSm,
                ),
                child: Text(
                  t,
                  textAlign: TextAlign.center,
                  style: F.cap.copyWith(
                    color: on ? p.inkOnFill : p.ink2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: p.card2, borderRadius: R.rMd),
      child: Row(children: [
        seg(left, !rightSelected, onLeft),
        seg(right, rightSelected, onRight),
      ]),
    );
  }
}

class _HabitRow extends StatelessWidget {
  const _HabitRow(
      {required this.label, required this.on, this.onTap, this.streak});

  final String label;
  final bool on;
  final VoidCallback? onTap;

  /// Its streak, before the tick.
  final Widget? streak;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Semantics(
      checked: on,
      child: Pressable(
        semanticLabel: label,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: S.x3),
          child: Row(children: [
            Expanded(
              child: Text(label, style: F.body.copyWith(color: p.ink)),
            ),
            if (streak case final s?) ...[
              const SizedBox(width: S.x2),
              s,
              const SizedBox(width: S.x3),
            ],
            AnimatedContainer(
              duration: motion(c, Motion.fast),
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? p.fill(C.green) : p.card2,
                border: on ? null : Border.all(color: p.line, width: 1.6),
              ),
              child: on
                  ? Icon(LucideIcons.check, size: 15, color: p.inkOnFill)
                  : const SizedBox.shrink(),
            ),
          ]),
        ),
      ),
    );
  }
}

class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Pressable(
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: S.x3, vertical: S.x3),
        decoration: BoxDecoration(color: p.card2, borderRadius: R.rSm),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 16, color: p.ink2),
          const SizedBox(width: S.x2),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: F.cap.copyWith(color: p.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      ),
    );
  }
}

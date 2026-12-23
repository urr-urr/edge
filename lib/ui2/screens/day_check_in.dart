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
import '../../state/app_state.dart';
import '../../state/prefs.dart';
import '../plus_text.dart';
import '../ui2.dart';
import 'home_screen.dart' show prettyDay;
import 'journal_compose.dart';
import 'wellness_screen.dart';

class DayCheckIn extends StatefulWidget {
  /// The day Home is showing, or null for today. A past day is edited as that
  /// day; today gets the yesterday/today switch.
  final String? day;

  const DayCheckIn({super.key, this.day});

  @override
  State<DayCheckIn> createState() => _DayCheckInState();
}

class _DayCheckInState extends State<DayCheckIn> {
  /// The label being edited. Recomputed whenever Home's day changes.
  late String _target = _initialTarget();

  bool _loading = true;
  bool _writing = false;
  Map<String, JournalMetricValue> _values = const {};
  List<JournalFieldSpec> _habits = const [];

  /// Home's "today" is a moving target: null means whatever today is when the
  /// card is built, and before the rollover hour that is the check-in day of
  /// yesterday.
  String _initialTarget() =>
      widget.day ?? checkInDayLabel(null, Prefs.logDayRollover);

  bool get _onToday => widget.day == null || widget.day == todayLabel();

  @override
  void initState() {
    super.initState();
    journalFieldsRevision.addListener(_onFieldsChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    journalFieldsRevision.removeListener(_onFieldsChanged);
    super.dispose();
  }

  /// A habit was added, retired or removed on another screen.
  void _onFieldsChanged() {
    if (mounted) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DayCheckIn old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) {
      _target = _initialTarget();
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final repo = context.read<AppState>().repo;
    if (repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final day = _target;
    try {
      final values = await repo.getJournalMetrics(day);
      final specs = await repo.getJournalFields();
      if (!mounted || day != _target) return;
      setState(() {
        _values = {...values};
        // A habit is a custom field with a ceiling of one — the same rule the
        // Wellness screen uses, so both list exactly the same habits. A
        // retired one is gone from the day it was retired on; the days before
        // still show it, so yesterday's tick can be filled in.
        _habits = [
          for (final s in specs)
            if (s.custom && s.max == 1 && s.askedOn(day)) s,
        ];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _set(String key, double? v) async {
    final app = context.read<AppState>();
    final repo = app.repo;
    if (repo == null || _writing) return;
    final day = _target;
    setState(() => _writing = true);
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
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  void _pick(String day) {
    if (day == _target) return;
    setState(() {
      _target = day;
      _loading = true;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final today = todayLabel();
    final yesterday = dayLabelBefore(today, 1) ?? today;

    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_onToday)
            _DaySwitch(
              left: tr(c, 'Yesterday', 'Gestern'),
              right: tr(c, 'Today', 'Heute'),
              rightSelected: _target == today,
              onLeft: () => _pick(yesterday),
              onRight: () => _pick(today),
            )
          else
            Text(
              prettyDay(_target),
              style: F.cap.copyWith(color: p.ink3),
            ),
          const SizedBox(height: S.x3),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(S.x4),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            MoodPicker(
              value: _values['mood']?.value.round(),
              onChanged: (v) => _set('mood', v?.toDouble()),
            ),
            if (_habits.isNotEmpty) ...[
              const SizedBox(height: S.x3),
              Divider(color: p.line, height: 1),
              for (final h in _habits)
                _HabitRow(
                  label: h.label,
                  on: (_values[h.key]?.value ?? 0) >= 1,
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
                    label: _habits.isEmpty
                        ? tr(c, 'Add habits', 'Habits anlegen')
                        : tr(c, 'Manage habits', 'Habits verwalten'),
                    onTap: () async {
                      await Navigator.of(c).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const WellnessScreen(initialTab: 2),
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
          child: Pressable(
            semanticLabel: t,
            onTap: tap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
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
  const _HabitRow({required this.label, required this.on, this.onTap});

  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Pressable(
      semanticLabel: label,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: S.x3),
        child: Row(children: [
          Expanded(
            child: Text(label, style: F.body.copyWith(color: p.ink)),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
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

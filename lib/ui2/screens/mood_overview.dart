// The mood you logged, as a calendar (fork addition).
//
// One question: when was I well and when was I not? Every day is a square in
// the colour of its mood, half a year to a block, so a bad spell shows as a
// patch and a weekday that is always low as a row. Above it the average, below
// it how often each mood came up, and the week under the finger large enough to
// read and to open.
//
// The colours run from red over grey to green, but red against green is the
// one pair a colour-blind reader loses. So a low mood (1 or 2) also carries a
// dot, and the week below shows the faces themselves.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../data/day_label.dart';
import '../../data/local_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/date_text.dart';
import '../ui2.dart';
import 'action_effects.dart' show fmtNum;
import 'detail_load.dart';
import 'home_screen.dart' show weekdayShortName;
import 'journal_compose.dart';
import 'metric_detail.dart' show detailScaffold;

/// Moods 1 to 5 as squares on a card, checked against each other for normal and
/// colour-blind sight and against the card, in both themes.
List<Color> moodColors(P p) {
  Color over(Color color, double alpha) =>
      Color.alphaBlend(color.withValues(alpha: alpha), p.card);
  return [
    p.on(C.red),
    over(C.orange, p.dark ? .60 : .90),
    over(p.ink3, p.dark ? .40 : .70),
    over(C.green, p.dark ? .60 : .95),
    p.on(C.green),
  ];
}

/// The square of [mood], with the dot a low one carries.
HeatSquare moodSquare(P p, int mood) => HeatSquare(
    fill: moodColors(p)[mood - 1], dot: mood <= 2 ? p.card : null);

class MoodOverview extends StatefulWidget {
  const MoodOverview({super.key, this.byDay, this.today});

  /// Test seam: the moods by day instead of the stored ones, and the day it is.
  final Map<String, double>? byDay;
  final String? today;

  @override
  State<MoodOverview> createState() => _MoodOverviewState();
}

class _MoodOverviewState
    extends DetailState<MoodOverview, Map<String, double>> {
  _MoodOverviewState() : super('mood-overview');

  /// 0 half a year, 1 a year, 2 everything.
  int _range = 0;

  /// The Monday of the week that is picked; null is this week.
  String? _week;

  String get _today => widget.today ?? todayLabel();

  @override
  Map<String, double>? get handed => widget.byDay;

  @override
  Future<Map<String, double>> read(LocalRepository repo) =>
      repo.journalFieldByDay('mood');

  @override
  Map<String, double> shape(Map<String, double>? last) => const {};

  @override
  Widget detail(BuildContext c, Map<String, double>? value) {
    final l = AppLocalizations.of(c);
    final title = tr(c, 'Mood', 'Stimmung');
    if (Shown.failed(c, model.key)) {
      return detailScaffold(c, title, [
        StatusCard(
          l?.wellnessLoadFailedTitle ?? 'This could not be read',
          l?.wellnessLoadFailedBody ??
              'Reading your stored data failed. Nothing was deleted, this is '
                  'a read that went wrong, not missing data.',
          fix: l?.homeTryAgain ?? 'Try again',
          icon: LucideIcons.databaseZap,
          onFix: () => load(LoadCause.retry),
        ),
      ]);
    }
    return detailScaffold(c, title, [
      detailBody(c, (stored) => _overview(c, stored)),
    ]);
  }

  List<Widget> _overview(BuildContext c, Map<String, double> stored) {
    final p = P.of(c);
    final today = _today;
    final moods = <String, int>{
      for (final e in stored.entries)
        if (e.key.compareTo(today) <= 0) e.key: e.value.round().clamp(1, 5),
    };
    if (moods.isEmpty && !Shown.placeholder(c, model.key)) {
      return [
        const SizedBox(height: S.x2),
        StatusCard(
          tr(c, 'No mood logged yet', 'Noch keine Stimmung eingetragen'),
          tr(c, 'Tap a face in the check-in on Today, and it turns up here.',
              'Tippe im Check-in auf „Heute“ ein Gesicht an, dann erscheint es hier.'),
          icon: LucideIcons.smile,
        ),
      ];
    }
    final first = moods.isEmpty
        ? today
        : moods.keys.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    // Blocks of half a year back to the first mood.
    final blocks = calendarDaysBetween(DateTime.parse(mondayOf(first)),
                DateTime.parse(mondayOf(today))) ~/
            7 ~/
            kHeatWeeks +
        1;
    final ranges = [
      tr(c, '6 months', '6 Monate'),
      if (blocks > 1) tr(c, '1 year', '1 Jahr'),
      if (blocks > 2) tr(c, 'All', 'Alles'),
    ];
    final range = _range.clamp(0, ranges.length - 1);
    final shown = range == 2 ? blocks : range + 1;
    final from = heatMondays(today, shown - 1).first;
    final thisWeek = mondayOf(today);
    final week =
        _week != null && _week!.compareTo(from) >= 0 ? _week! : thisWeek;

    final inRange = [
      for (final e in moods.entries)
        if (e.key.compareTo(from) >= 0) e.value,
    ];
    final start = first.compareTo(from) > 0 ? first : from;
    final days =
        calendarDaysBetween(DateTime.parse(start), DateTime.parse(today)) + 1;

    return [
      const SizedBox(height: S.x2),
      if (ranges.length > 1) ...[
        SubTabs(ranges, range, (i) => setState(() => _range = i),
            color: C.domMind),
        const SizedBox(height: S.x4),
      ],
      _Average(inRange, days),
      const SizedBox(height: S.x4),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var back = shown - 1; back >= 0; back--) ...[
              DayHeatMap(
                today: today,
                back: back,
                squareOf: (day) => day.compareTo(today) > 0
                    ? null
                    : moods[day] == null
                        ? HeatSquare(edge: p.line)
                        : moodSquare(p, moods[day]!),
                label: tr(c, 'Mood by day, pick a week',
                    'Stimmung pro Tag, Woche wählen'),
                week: week,
                onWeek: (m) => setState(() => _week = m),
                describeWeek: (m) => _weekText(c, m, moods),
              ),
              SizedBox(height: back > 0 ? S.x4 : S.x3),
            ],
            _Moods(inRange),
          ],
        ),
      ),
      const SizedBox(height: S.x5),
      _weekCard(c, week, moods, today),
      const SizedBox(height: S.x3),
      Text(
        tr(
          c,
          'Tap the calendar or drag across it to pick a week. A day opens its '
              'journal, to fill in a mood later or to change it. An outlined '
              'square is a day without one.',
          'Tippe auf den Kalender oder wische darüber, um eine Woche zu wählen. '
              'Ein Tag öffnet sein Journal, um eine Stimmung nachzutragen oder '
              'zu ändern. Ein umrandetes Kästchen ist ein Tag ohne Eintrag.',
        ),
        style: F.cap.copyWith(color: p.ink3, height: 1.45),
      ),
    ];
  }

  /// "15 Dec 2026: average 3.6, 5 days", for the card's heading and for a
  /// screen reader going through the weeks.
  String _weekText(BuildContext c, String monday, Map<String, int> moods) {
    final l = AppLocalizations.of(c);
    final have = [
      for (var i = 0; i < 7; i++) ?moods[dayLabelBefore(monday, -i)],
    ];
    final of = tr(c, 'Week of ${displayDay(monday, l)}',
        'Woche ab ${displayDay(monday, l)}');
    if (have.isEmpty) {
      return '$of: ${tr(c, 'nothing logged', 'nichts eingetragen')}';
    }
    final n = have.length;
    return '$of: ${tr(c, 'average', 'Schnitt')} ${_avg(c, have)}, '
        '$n ${n == 1 ? tr(c, 'day', 'Tag') : tr(c, 'days', 'Tage')}';
  }

  Widget _weekCard(BuildContext c, String monday, Map<String, int> moods,
      String today) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_weekText(c, monday, moods),
            style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: S.x2),
        Surface(
          // Seven across: the card gives up its side padding so that each stays
          // a full tap target on a narrow phone.
          pad: const EdgeInsets.symmetric(horizontal: S.x1, vertical: S.x3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: _DayTile(
                    day: dayLabelBefore(monday, -i) ?? monday,
                    weekday: weekdayShortName(i + 1, l),
                    mood: moods[dayLabelBefore(monday, -i)],
                    today: today,
                    onOpen: _open,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _open(String day) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => JournalCompose(date: day)),
    );
    if (mounted && widget.byDay == null) {
      unawaited(load(LoadCause.background));
    }
  }
}

String _avg(BuildContext c, List<int> moods) =>
    fmtNum(c, moods.reduce((a, b) => a + b) / moods.length, 1);

/// The average as a number and its face, and how much of the time it stands on.
class _Average extends StatelessWidget {
  const _Average(this.moods, this.days);
  final List<int> moods;

  /// Days of the range since the first mood.
  final int days;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final n = moods.length;
    final mood = moods.isEmpty
        ? null
        : (moods.reduce((a, b) => a + b) / n).round();
    return Row(children: [
      _face(p, mood, S.tap),
      const SizedBox(width: S.x3),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(TextSpan(
              text: moods.isEmpty ? '' : 'Ø ${_avg(c, moods)}',
              style: F.n24.copyWith(color: p.ink),
              children: [
                TextSpan(
                    text: tr(c, ' of 5', ' von 5'),
                    style: F.cap.copyWith(color: p.ink3)),
              ],
            )),
            Text(
              tr(c, 'Logged on $n of $days ${days == 1 ? 'day' : 'days'}',
                  'An $n von $days ${days == 1 ? 'Tag' : 'Tagen'} eingetragen'),
              style: F.cap.copyWith(color: p.ink3),
            ),
          ],
        ),
      ),
    ]);
  }
}

/// A mood as its face on its colour, or an empty outline.
Widget _face(P p, int? mood, double size) {
  final fill = mood == null ? null : moodColors(p)[mood - 1];
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: R.rSm,
      border: fill == null ? Border.all(color: p.line, width: 1.5) : null,
    ),
    child: mood == null
        ? null
        : Icon(MoodPicker.faceOf(mood),
            size: size * .55,
            // Whichever ink the colour under it leaves readable.
            color: fill!.computeLuminance() > .25 ? C.n900 : C.white),
  );
}

/// How often each mood came up, under the square it has in the calendar.
class _Moods extends StatelessWidget {
  const _Moods(this.moods);
  final List<int> moods;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Row(children: [
      for (var m = 1; m <= 5; m++)
        Expanded(
          child: Builder(builder: (c) {
            final n = moods.where((v) => v == m).length;
            return Semantics(
              label: tr(c, 'Mood $m of 5: $n ${n == 1 ? 'day' : 'days'}',
                  'Stimmung $m von 5: $n ${n == 1 ? 'Tag' : 'Tage'}'),
              child: ExcludeSemantics(
                child: Column(children: [
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    heatSwatch(moodSquare(p, m)),
                    const SizedBox(width: S.x1),
                    Icon(MoodPicker.faceOf(m), size: 18, color: p.ink2),
                  ]),
                  const SizedBox(height: 2),
                  Text('$n×', style: F.cap.copyWith(color: p.ink2)),
                ]),
              ),
            );
          }),
        ),
    ]);
  }
}

/// One day of the picked week. Tapping it opens the day's journal; a day still
/// ahead has none.
class _DayTile extends StatelessWidget {
  const _DayTile({
    required this.day,
    required this.weekday,
    required this.mood,
    required this.today,
    required this.onOpen,
  });

  final String day, weekday, today;
  final int? mood;
  final void Function(String day) onOpen;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final ahead = day.compareTo(today) > 0;
    final ink = F.over.copyWith(
        color: day == today ? p.ink : p.ink3,
        fontWeight: day == today ? FontWeight.w700 : FontWeight.w400,
        letterSpacing: 0);
    Widget fit(String t) =>
        FittedBox(fit: BoxFit.scaleDown, child: Text(t, style: ink));
    final tile = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: S.x1),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        fit(weekday),
        const SizedBox(height: S.x1),
        _face(p, mood, 32),
        const SizedBox(height: S.x1),
        fit('${DateTime.parse(day).day}'),
      ]),
    );
    if (ahead) return ExcludeSemantics(child: Opacity(opacity: .4, child: tile));
    final date = displayDay(day, l, weekday: true);
    return Pressable(
      semanticLabel: mood == null
          ? tr(c, '$date: no mood', '$date: keine Stimmung')
          : tr(c, '$date: mood $mood of 5', '$date: Stimmung $mood von 5'),
      onTap: () => onOpen(day),
      child: ExcludeSemantics(child: tile),
    );
  }
}

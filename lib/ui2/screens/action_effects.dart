// "What leads to what" (fork addition): per thing you do, and per long night,
// how your numbers differed on the same day and on the day after. The analysis
// lives in lib/data/action_effects.dart.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../data/action_effects.dart';
import '../ui2.dart';
import 'metric_detail.dart' show detailScaffold;

class ActionEffectsScreen extends StatefulWidget {
  const ActionEffectsScreen({super.key, this.data});

  /// Test seam: skips the database.
  final ActionEffectsData? data;

  @override
  State<ActionEffectsScreen> createState() => _ActionEffectsScreenState();
}

class _ActionEffectsScreenState extends State<ActionEffectsScreen> {
  static const _ranges = [90, 180, 365];
  int _range = 1;
  ActionEffectsData? _data;
  List<ActionEffects> _table = const [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.data != null) {
      _data = widget.data;
      _table = _data!.table(_ranges[_range]);
      _loading = false;
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final d = await ActionEffectsData.load(days: _ranges.last);
      if (!mounted) return;
      setState(() {
        _data = d;
        _table = d.table(_ranges[_range]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _pickRange(int i) {
    if (i == _range || _data == null) return;
    setState(() {
      _range = i;
      _table = _data!.table(_ranges[i]);
    });
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final title = tr(c, 'What leads to what', 'Was bewirkt was?');
    if (_loading) {
      return detailScaffold(c, title, const [
        SizedBox(height: S.x8),
        Center(child: CircularProgressIndicator()),
      ]);
    }
    final shown = [
      for (final a in _table)
        if (a.comparable) a,
    ]..sort(_byStrength);
    final few = [
      for (final a in _table)
        if (!a.comparable) a,
    ];
    return detailScaffold(c, title, [
      const SizedBox(height: S.x2),
      SubTabs(
        [
          tr(c, '90 days', '90 Tage'),
          tr(c, '180 days', '180 Tage'),
          tr(c, '1 year', '1 Jahr'),
        ],
        _range,
        _pickRange,
        color: C.domMind,
      ),
      const SizedBox(height: S.x3),
      Text(
        tr(
          c,
          'For each thing you do: how your numbers were on days with it '
              'compared with days without it — the night after it, and your '
              'day on the same day and the day after.',
          'Für jede Handlung: wie deine Werte an Tagen mit ihr im Vergleich '
              'zu Tagen ohne waren – in der Nacht danach, und tagsüber am '
              'selben Tag und am Tag danach.',
        ),
        style: F.cap.copyWith(color: p.ink2, height: 1.45),
      ),
      if (_data?.sickDaysLeftOut(_ranges[_range]) case final n? when n > 0) ...[
        const SizedBox(height: S.x2),
        sickDaysNote(c, n),
      ],
      if (_error != null) ...[
        const SizedBox(height: S.x3),
        StatusCard(
          tr(c, 'Could not read your data', 'Daten konnten nicht gelesen werden'),
          '$_error',
          icon: LucideIcons.triangleAlert,
        ),
      ] else if (shown.isEmpty) ...[
        const SizedBox(height: S.x3),
        StatusCard(
          tr(c, 'Not enough days yet', 'Noch zu wenige Tage'),
          tr(
            c,
            'Each comparison needs at least $kEffectMinDays days with and '
                '$kEffectMinDays days without the thing, with a measured value. '
                'Tick habits and medication in the check-in, and keep wearing '
                'the band at night.',
            'Jeder Vergleich braucht mindestens $kEffectMinDays Tage mit und '
                '$kEffectMinDays Tage ohne die Handlung, jeweils mit gemessenem '
                'Wert. Hake Habits und Medikamente im Check-in ab und trage das '
                'Band nachts.',
          ),
          icon: LucideIcons.scatterChart,
        ),
      ] else
        for (final a in shown) ...[
          const SizedBox(height: S.x4),
          _ActionCard(a),
        ],
      if (few.isNotEmpty)
        Section(
          tr(c, 'Too few days so far', 'Bisher zu wenige Tage'),
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in few)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: S.x1),
                    child: Text(
                      '${actionTitle(c, a.action)} · ${_counts(c, a.action)}',
                      style: F.cap.copyWith(color: p.ink2),
                    ),
                  ),
              ],
            ),
          ),
        ),
      const SizedBox(height: S.x5),
      _Legend(),
    ]);
  }

  static int _byStrength(ActionEffects a, ActionEffects b) {
    final c = b.count(EffectEvidence.clear).compareTo(a.count(EffectEvidence.clear));
    if (c != 0) return c;
    final h = b.count(EffectEvidence.hint).compareTo(a.count(EffectEvidence.hint));
    if (h != 0) return h;
    return b.action.withDays.length.compareTo(a.action.withDays.length);
  }
}

/// A long night, whose own readings are "the same day".
bool _isSleep(EffectAction a) => a.kind == EffectActionKind.sleep;

/// What the two columns stand for: the action's own day (or night), and the
/// one after it.
(String, String) _columns(BuildContext c, EffectAction a, EffectOutcome o) {
  if (o.night) {
    return (
      tr(c, 'SAME NIGHT', 'SELBE NACHT'),
      tr(c, 'NEXT NIGHT', 'NACHT DANACH'),
    );
  }
  return _isSleep(a)
      ? (tr(c, 'DAY AFTER', 'TAG DANACH'), tr(c, '2ND DAY', '2. TAG'))
      : (tr(c, 'SAME DAY', 'SELBER TAG'), tr(c, 'DAY AFTER', 'TAG DANACH'));
}

String _counts(BuildContext c, EffectAction a) {
  final w = a.withDays.length, wo = a.withoutDays.length;
  final days = _isSleep(a)
      ? (w == 1 ? tr(c, 'night', 'Nacht') : tr(c, 'nights', 'Nächte'))
      : (w == 1 ? tr(c, 'day', 'Tag') : tr(c, 'days', 'Tage'));
  final n = a.threshold != null
      ? tr(c, '$w $days above · $wo below', '$w $days darüber · $wo darunter')
      : tr(c, '$w $days with · $wo without', '$w $days mit · $wo ohne');
  return a.retired ? '$n · ${tr(c, 'retired', 'beendet')}' : n;
}

class _ActionCard extends StatelessWidget {
  const _ActionCard(this.effects);
  final ActionEffects effects;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final a = effects.action;
    bool shown(OutcomeEffect o) =>
        o.cells.any((c) => c.evidence != EffectEvidence.tooFew);
    final nights = [
      for (final o in effects.outcomes)
        if (o.outcome.night && shown(o)) o,
    ];
    final days = [
      for (final o in effects.outcomes)
        if (!o.outcome.night && shown(o)) o,
    ];
    final head = F.over.copyWith(color: p.ink3);
    Widget header(String left, List<String> cols) => Padding(
          padding: const EdgeInsets.only(top: S.x3, bottom: S.x1),
          child: Row(
            children: [
              Expanded(flex: 5, child: Text(left, style: head)),
              if (cols.length == 1) const Expanded(flex: 4, child: SizedBox()),
              for (final t in cols)
                Expanded(
                  flex: 4,
                  child: Text(t, style: head, textAlign: TextAlign.right),
                ),
            ],
          ),
        );
    Widget row(OutcomeEffect o) => Pressable(
          semanticLabel: outcomeLabel(c, o.outcome),
          onTap: () => _details(c, a, o),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    outcomeLabel(c, o.outcome),
                    style: F.cap.copyWith(color: p.ink),
                  ),
                ),
                if (o.sameDay case final same?)
                  Expanded(flex: 4, child: _Cell(o.outcome, same))
                else
                  const Expanded(flex: 4, child: SizedBox()),
                Expanded(flex: 4, child: _Cell(o.outcome, o.nextDay)),
              ],
            ),
          ),
        );
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_kindIcon(a.kind), size: 18, color: p.on(C.domMind)),
              const SizedBox(width: S.x2),
              Expanded(
                child: Text(
                  actionTitle(c, a),
                  style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(_counts(c, a), style: F.cap.copyWith(color: p.ink3)),
          if (nights.isNotEmpty) ...[
            header(tr(c, 'NIGHT', 'NACHT'), [
              if (nights.any((o) => o.sameDay != null))
                _columns(c, a, nights.first.outcome).$1,
              _columns(c, a, nights.first.outcome).$2,
            ]),
            for (final o in nights) row(o),
          ],
          if (days.isNotEmpty) ...[
            header(tr(c, 'DAY', 'TAG'), [
              _columns(c, a, days.first.outcome).$1,
              _columns(c, a, days.first.outcome).$2,
            ]),
            for (final o in days) row(o),
          ],
        ],
      ),
    );
  }

  void _details(BuildContext c, EffectAction a, OutcomeEffect o) {
    final p = P.of(c);
    Widget block(String title, EffectCell cell) {
      final u = o.outcome.unit;
      String v(double? x) =>
          x == null ? '–' : '${fmtNum(c, x, o.outcome.decimals)}${u.isEmpty ? '' : ' $u'}';
      final withWord = _isSleep(a)
          ? tr(c, 'Nights above', 'Nächte darüber')
          : a.threshold != null
              ? tr(c, 'Days above', 'Tage darüber')
              : tr(c, 'Days with', 'Tage mit');
      final withoutWord = _isSleep(a)
          ? tr(c, 'Nights below', 'Nächte darunter')
          : a.threshold != null
              ? tr(c, 'Days below', 'Tage darunter')
              : tr(c, 'Days without', 'Tage ohne');
      return Padding(
        padding: const EdgeInsets.only(top: S.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: F.over.copyWith(color: p.ink3)),
            const SizedBox(height: 2),
            Text('$withWord: Ø ${v(cell.meanWith)}  (${cell.nWith})',
                style: F.cap.copyWith(color: p.ink)),
            Text('$withoutWord: Ø ${v(cell.meanWithout)}  (${cell.nWithout})',
                style: F.cap.copyWith(color: p.ink)),
            const SizedBox(height: 2),
            Text(_verdict(c, o.outcome, cell),
                style: F.cap.copyWith(color: p.ink2, height: 1.4)),
          ],
        ),
      );
    }

    unawaited(showModalBottomSheet<void>(
      context: c,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(S.x4, 0, S.x4, S.x5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${actionTitle(ctx, a)} → ${outcomeLabel(ctx, o.outcome)}',
                  style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w700)),
              if (o.sameDay case final same?)
                block(_columns(ctx, a, o.outcome).$1, same),
              block(_columns(ctx, a, o.outcome).$2, o.nextDay),
              if (o.sameDay == null) ...[
                const SizedBox(height: S.x3),
                Text(
                  _isSleep(a)
                      ? tr(
                          ctx,
                          'The night after the long one. The long night itself '
                              'is not compared: this value is part of that very '
                              'sleep.',
                          'Die Nacht nach der langen. Die lange Nacht selbst wird '
                              'nicht verglichen: Dieser Wert ist ein Teil genau '
                              'dieses Schlafs.',
                        )
                      : tr(
                          ctx,
                          'The night that follows the day of the action. The night '
                              'before it is not compared: the action cannot have '
                              'changed it.',
                          'Die Nacht, die auf den Tag der Handlung folgt. Die Nacht '
                              'davor wird nicht verglichen: Die Handlung kann sie nicht '
                              'beeinflusst haben.',
                        ),
                  style: F.cap.copyWith(color: p.ink3, height: 1.4),
                ),
              ],
            ],
          ),
        ),
      ),
    ));
  }

  String _verdict(BuildContext c, EffectOutcome o, EffectCell cell) {
    switch (cell.evidence) {
      case EffectEvidence.tooFew:
        return tr(c, 'Fewer than $kEffectMinDays days on one side — no comparison.',
            'Weniger als $kEffectMinDays Tage auf einer Seite – kein Vergleich.');
      case EffectEvidence.none:
        return tr(c, 'No clear difference.', 'Kein klarer Unterschied.');
      case EffectEvidence.hint:
        return tr(
            c,
            'A tendency (p = ${fmtNum(c, cell.p!, 2)}) — with this many comparisons '
                'it can be chance.',
            'Eine Tendenz (p = ${fmtNum(c, cell.p!, 2)}) – bei so vielen Vergleichen '
                'kann das Zufall sein.');
      case EffectEvidence.clear:
        return tr(
            c,
            'A clear difference (q = ${fmtNum(c, cell.q!, 2)}, corrected for all '
                'comparisons on this screen).',
            'Ein deutlicher Unterschied (q = ${fmtNum(c, cell.q!, 2)}, korrigiert '
                'für alle Vergleiche auf diesem Bildschirm).');
    }
  }
}

/// "3 sick days left out": said on the page, because the day counts are lower
/// for it.
Widget sickDaysNote(BuildContext c, int days) {
  final p = P.of(c);
  final one = days == 1;
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(LucideIcons.thermometer, size: 14, color: p.ink3),
      ),
      const SizedBox(width: S.x1),
      Expanded(
        child: Text(
          tr(
            c,
            '$days sick ${one ? 'day' : 'days'} left out (journal tag '
                '“sick”), with the nights around ${one ? 'it' : 'them'}.',
            '$days ${one ? 'Krank-Tag' : 'Krank-Tage'} herausgerechnet '
                '(Journal-Stichwort „krank“), samt den Nächten davor und danach.',
          ),
          style: F.cap.copyWith(color: p.ink3, height: 1.4),
        ),
      ),
    ],
  );
}

class _Cell extends StatelessWidget {
  const _Cell(this.outcome, this.cell);
  final EffectOutcome outcome;
  final EffectCell cell;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final delta = cell.delta;
    if (cell.evidence == EffectEvidence.tooFew || delta == null) {
      return Text('–',
          textAlign: TextAlign.right, style: F.cap.copyWith(color: p.ink3));
    }
    // As shown: a third of a minute is "±0 min", not "+0 min".
    final d = double.parse(delta.toStringAsFixed(outcome.decimals));
    final good = outcome.higherBetter == null || d == 0
        ? null
        : (d > 0) == outcome.higherBetter;
    final strong = cell.evidence == EffectEvidence.clear;
    final weak = cell.evidence == EffectEvidence.none;
    final color = weak || good == null
        ? (weak ? p.ink3 : p.ink)
        : p.on(good ? C.green : C.red);
    final u = outcome.unit;
    final mark = switch (cell.evidence) {
      EffectEvidence.clear => ' ●',
      EffectEvidence.hint => ' ○',
      _ => '',
    };
    return Text(
      '${d > 0 ? '+' : d < 0 ? '−' : '±'}'
      '${fmtNum(c, d.abs(), outcome.decimals)}${u.isEmpty ? '' : ' $u'}$mark',
      textAlign: TextAlign.right,
      style: F.cap.copyWith(
        color: color,
        fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final s = F.over.copyWith(color: p.ink3, height: 1.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            c,
            '● clear difference (holds after correcting for the many comparisons) · '
                '○ tendency, may be chance · grey: no clear difference · '
                '–: fewer than $kEffectMinDays days on one side. '
                'Green is better, red is worse.',
            '● deutlicher Unterschied (hält der Korrektur für die vielen '
                'Vergleiche stand) · ○ Tendenz, kann Zufall sein · grau: kein '
                'klarer Unterschied · –: weniger als $kEffectMinDays Tage auf einer '
                'Seite. Grün ist besser, Rot schlechter.',
          ),
          style: s,
        ),
        const SizedBox(height: S.x2),
        Text(
          tr(
            c,
            'Night values only show the night after: the night before cannot have '
                'been changed by what you did that day. A habit or medication '
                'not ticked counts as "without", every day from the first tick to '
                'yesterday; a tag, on days with a journal entry without it. Steps '
                'per wake day.',
            'Nachtwerte stehen nur für die Nacht danach: Die Nacht davor kann '
                'von dem, was du an dem Tag getan hast, nicht beeinflusst sein. Ein nicht '
                'abgehaktes Habit oder Medikament zählt als „ohne“, jeden Tag vom '
                'ersten Abhaken bis gestern; ein Journal-Stichwort nur an Tagen '
                'mit Journal-Eintrag ohne es. Schritte pro Wachtag.',
          ),
          style: s,
        ),
        const SizedBox(height: S.x2),
        Text(
          tr(
            c,
            'A long night is compared by the values of that same night, the day '
                'after it and the night after that. The average is the one of '
                'the range picked above. How long, deep or restful the long '
                'night itself was is not compared: that is the same sleep.',
            'Eine lange Nacht wird mit den Werten derselben Nacht, dem Tag '
                'danach und der nächsten Nacht verglichen. Der Schnitt ist der '
                'des oben gewählten Zeitraums. Dauer, Phasen und Effizienz der '
                'langen Nacht selbst werden nicht verglichen: Das ist derselbe '
                'Schlaf.',
          ),
          style: s,
        ),
        const SizedBox(height: S.x2),
        Text(
          tr(
            c,
            'Days tagged “sick” in the journal are left out, with the night '
                'before and the night after. Only the “Sick” entry itself '
                'uses them.',
            'Tage mit dem Journal-Stichwort „krank“ bleiben außen vor, samt '
                'der Nacht davor und danach. Nur der Eintrag „Krank“ selbst '
                'rechnet mit ihnen.',
          ),
          style: s,
        ),
        const SizedBox(height: S.x2),
        Text(
          tr(
            c,
            'A link on your own days, never a cause: the days you do a thing can '
                'differ in other ways too.',
            'Ein Zusammenhang an deinen eigenen Tagen, keine Ursache: An Tagen, '
                'an denen du etwas tust, kann auch anderes anders sein.',
          ),
          style: s,
        ),
      ],
    );
  }
}

// ══════════════════ wording ══════════════════

IconData _kindIcon(EffectActionKind k) => switch (k) {
      EffectActionKind.habit => LucideIcons.circleCheck,
      EffectActionKind.tag => LucideIcons.tag,
      EffectActionKind.dose => LucideIcons.cupSoda,
      EffectActionKind.medication => LucideIcons.pill,
      EffectActionKind.steps => LucideIcons.footprints,
      EffectActionKind.workout => LucideIcons.dumbbell,
      EffectActionKind.sleep => LucideIcons.moon,
    };

/// Minutes slept as "7:24 h", on one line.
String _hours(double min) {
  final m = min.round();
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}\u00A0h';
}

/// A number with [decimals] places, German decimal comma when German.
String fmtNum(BuildContext c, double v, int decimals) {
  var s = v.toStringAsFixed(decimals);
  if (decimals == 0 && v.abs() >= 1000) {
    final digits = v.round().abs().toString();
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        b.write(plusIsGerman(c) ? '.' : ',');
      }
      b.write(digits[i]);
    }
    s = '${v < 0 ? '-' : ''}$b';
  } else if (plusIsGerman(c)) {
    s = s.replaceAll('.', ',');
  }
  return s;
}

const _fieldNames = <String, (String, String)>{
  'water_ml': ('Water', 'Wasser'),
  'caffeine_mg': ('Caffeine', 'Koffein'),
  'alcohol_units': ('Alcohol', 'Alkohol'),
  'screens_min': ('Screens before bed', 'Bildschirm vor dem Schlafen'),
};

const _tagNames = <String, (String, String)>{
  'caffeine': ('Caffeine', 'Koffein'),
  'alcohol': ('Alcohol', 'Alkohol'),
  'late meal': ('Late meal', 'Spätes Essen'),
  'stress': ('Stress', 'Stress'),
  'poor sleep': ('Poor sleep', 'Schlecht geschlafen'),
  'travel': ('Travel', 'Reise'),
  'screens late': ('Screens late', 'Spät am Bildschirm'),
  'meds': ('Meds', 'Medikamente'),
  'sick': ('Sick', 'Krank'),
  'sauna': ('Sauna', 'Sauna'),
  'cold plunge': ('Cold plunge', 'Eisbad'),
  'social': ('Social', 'Unter Leuten'),
  'workout': ('Workout', 'Training'),
  'rest day': ('Rest day', 'Ruhetag'),
};

String actionTitle(BuildContext c, EffectAction a) {
  String name;
  switch (a.kind) {
    case EffectActionKind.sleep:
      final h = _hours(a.threshold ?? 0);
      return a.id == kSleepOverAverageId
          ? tr(c, 'Slept longer than your average ($h)',
              'Länger geschlafen als dein Schnitt ($h)')
          : tr(c, 'Slept longer than $h', 'Länger als $h geschlafen');
    case EffectActionKind.steps:
      name = tr(c, 'Steps', 'Schritte');
    case EffectActionKind.workout:
      name = tr(c, 'Workout', 'Training');
    case EffectActionKind.tag:
      final t = _tagNames[a.label];
      name = t == null ? a.label : tr(c, t.$1, t.$2);
    case EffectActionKind.dose:
      final f = _fieldNames[a.label];
      name = f == null ? a.label : tr(c, f.$1, f.$2);
    case EffectActionKind.habit:
    case EffectActionKind.medication:
      name = a.label;
  }
  final thr = a.threshold;
  if (thr == null) return name;
  final unit = a.kind == EffectActionKind.steps
      ? tr(c, 'steps', 'Schritte')
      : a.unit;
  final n = fmtNum(c, thr, thr == thr.roundToDouble() ? 0 : 1);
  return a.kind == EffectActionKind.steps
      ? tr(c, 'More than $n steps', 'Mehr als $n Schritte')
      : tr(c, '$name: more than $n $unit', '$name: mehr als $n $unit').trim();
}

const _outcomeNames = <String, (String, String)>{
  'rhr': ('Resting HR', 'Ruhepuls'),
  'rmssd': ('HRV', 'HRV'),
  'readiness': ('Recovery', 'Erholung'),
  'tst_min': ('Sleep', 'Schlafdauer'),
  'efficiency': ('Sleep efficiency', 'Schlafeffizienz'),
  'deep_min': ('Deep sleep', 'Tiefschlaf'),
  'rem_min': ('REM sleep', 'REM-Schlaf'),
  'awakenings': ('Awakenings', 'Aufwachen'),
  'stress': ('Stress (measured)', 'Stress (gemessen)'),
  'j:mood': ('Mood', 'Stimmung'),
  'j:energy': ('Energy', 'Energie'),
  'j:stress': ('Stress (felt)', 'Stress (gefühlt)'),
  'j:sleep_quality': ('Sleep quality (felt)', 'Schlafqualität (gefühlt)'),
  'j:soreness': ('Soreness', 'Muskelkater'),
};

String outcomeLabel(BuildContext c, EffectOutcome o) {
  if (o.label != null) return o.label!;
  final n = _outcomeNames[o.id];
  return n == null ? o.id : tr(c, n.$1, n.$2);
}

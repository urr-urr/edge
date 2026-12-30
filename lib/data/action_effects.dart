// What leads to what (fork addition).
//
// For every thing the user DOES — a habit, a journal tag, a dose (coffee,
// alcohol, …), a medication or supplement, steps, a workout — how the
// OUTCOMES (resting heart rate, HRV, recovery, sleep, mood, …) differed on
// days with it against days without it.
//
// Day outcomes (mood, energy, felt stress, soreness) are compared on the same
// day and on the day after. Night outcomes (resting HR, HRV, recovery, sleep,
// measured stress, felt sleep quality) ONLY on the night after: they belong to
// the day the night ENDS on (the app's day model), so the same-day value is
// the night BEFORE the action, which the action cannot have moved — sleeping
// worse does not come from a workout hours later.
//
// A long NIGHT is an action too: more than the range's own average, and more
// than 8:30 h. It is filed under the day it ends on, so its own readings
// (resting HR, HRV, recovery, …) are the same-day value and are compared; the
// other parts of the same sleep (its length, stages, efficiency) are not, only
// those of the night after.
//
// SICK DAYS are left out on both sides, with the nights around them (see
// sick_days.dart): nobody trains while ill, so every bad night of a flu would
// otherwise count as a night "without" the workout. Only the "sick" tag's own
// card keeps them, since that is what it is about.
//
// The comparison is a Welch t-test per cell. With a dozen actions, a dozen
// outcomes and two days, hundreds of cells are tested at once and ~5 % of them
// would look "significant" by chance, so a cell is only called CLEAR after a
// Benjamini–Hochberg correction over all of them (q < 0.10); an uncorrected
// p < 0.10 is a HINT, said as such. Fewer than three days on either side is
// "too few" and no number is claimed. A link, never a cause — the screen says
// that too.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'day_label.dart';
import 'db.dart';
import 'journal_fields.dart';
import 'med_store.dart';
import 'sick_days.dart';
import 'wake_day_steps.dart';

// ══════════════════ MODEL ══════════════════

enum EffectEvidence { tooFew, none, hint, clear }

enum EffectActionKind { habit, tag, dose, medication, steps, workout, sleep }

/// One thing the user does, as two sets of days.
@immutable
class EffectAction {
  const EffectAction({
    required this.id,
    required this.kind,
    required this.label,
    required this.withDays,
    required this.withoutDays,
    this.threshold,
    this.unit = '',
    this.retired = false,
  });

  final String id;
  final EffectActionKind kind;

  /// The user's own name (habit, medication, custom field) or a storage key
  /// the screen translates (built-in tag or field).
  final String label;

  final Set<String> withDays, withoutDays;

  /// Set when the action is "more than [threshold]" (steps, a dose split at
  /// its median, minutes slept) instead of "did it at all".
  final double? threshold;
  final String unit;

  /// A habit the user has retired: its days end there.
  final bool retired;

  EffectAction since(String from) => _where((d) => d.compareTo(from) >= 0);

  /// The same thing with [days] left out of both sides.
  EffectAction except(Set<String> days) =>
      days.isEmpty ? this : _where((d) => !days.contains(d));

  EffectAction _where(bool Function(String day) keep) => EffectAction(
        id: id,
        kind: kind,
        label: label,
        withDays: {for (final d in withDays) if (keep(d)) d},
        withoutDays: {for (final d in withoutDays) if (keep(d)) d},
        threshold: threshold,
        unit: unit,
        retired: retired,
      );
}

/// One outcome, by day.
@immutable
class EffectOutcome {
  const EffectOutcome({
    required this.id,
    required this.byDay,
    this.higherBetter,
    this.night = false,
    this.unit = '',
    this.decimals = 0,
    this.label,
  });

  final String id;
  final Map<String, double> byDay;

  /// Null when neither direction is better (a custom rating).
  final bool? higherBetter;

  /// Measured over the night that ENDS on the day.
  final bool night;
  final String unit;
  final int decimals;

  /// A user-given name (custom rating); built-ins are translated by [id].
  final String? label;

  /// The same outcome with [days] left out.
  EffectOutcome except(Set<String> days) => days.isEmpty
      ? this
      : EffectOutcome(
          id: id,
          byDay: {
            for (final e in byDay.entries)
              if (!days.contains(e.key)) e.key: e.value,
          },
          higherBetter: higherBetter,
          night: night,
          unit: unit,
          decimals: decimals,
          label: label,
        );
}

@immutable
class EffectCell {
  const EffectCell({
    required this.nWith,
    required this.nWithout,
    this.meanWith,
    this.meanWithout,
    this.p,
    this.q,
    this.evidence = EffectEvidence.tooFew,
  });

  final int nWith, nWithout;
  final double? meanWith, meanWithout;

  /// Two-sided Welch p, and its Benjamini–Hochberg q over the whole table.
  final double? p, q;
  final EffectEvidence evidence;

  double? get delta => meanWith == null || meanWithout == null
      ? null
      : meanWith! - meanWithout!;

  EffectCell withQ(double? q, EffectEvidence e) => EffectCell(
        nWith: nWith,
        nWithout: nWithout,
        meanWith: meanWith,
        meanWithout: meanWithout,
        p: p,
        q: q,
        evidence: e,
      );
}

@immutable
class OutcomeEffect {
  const OutcomeEffect(this.outcome, this.sameDay, this.nextDay);
  final EffectOutcome outcome;

  /// Null for a night outcome: the night before the action is not compared.
  /// For a long night it is that same night, and null only for the other parts
  /// of the same sleep.
  final EffectCell? sameDay;

  /// The day after; for a night outcome, the night after.
  final EffectCell nextDay;

  List<EffectCell> get cells => [?sameDay, nextDay];
}

@immutable
class ActionEffects {
  const ActionEffects(this.action, this.outcomes);
  final EffectAction action;
  final List<OutcomeEffect> outcomes;

  int count(EffectEvidence e) =>
      outcomes.where((o) => o.cells.any((c) => c.evidence == e)).length;

  bool get comparable => outcomes
      .any((o) => o.cells.any((c) => c.evidence != EffectEvidence.tooFew));
}

// ══════════════════ STATISTICS ══════════════════

/// Fewer days than this on either side: no claim.
const int kEffectMinDays = 3;
const double kEffectClearQ = 0.10;
const double kEffectHintP = 0.10;

/// Compare [outcome] on the action's days shifted by [lag] (0 = same day,
/// 1 = the day after) against the no-action days shifted the same way.
EffectCell compareEffect(
  EffectAction a,
  Map<String, double> outcome, {
  required int lag,
}) {
  List<double> values(Set<String> days) => [
        for (final d in days)
          if (_shift(d, lag) case final s? when outcome[s] != null) outcome[s]!,
      ];
  final w = values(a.withDays), wo = values(a.withoutDays);
  if (w.length < kEffectMinDays || wo.length < kEffectMinDays) {
    return EffectCell(
      nWith: w.length,
      nWithout: wo.length,
      meanWith: w.isEmpty ? null : _mean(w),
      meanWithout: wo.isEmpty ? null : _mean(wo),
    );
  }
  return EffectCell(
    nWith: w.length,
    nWithout: wo.length,
    meanWith: _mean(w),
    meanWithout: _mean(wo),
    p: welchP(w, wo),
    evidence: EffectEvidence.none,
  );
}

String? _shift(String day, int lag) =>
    lag == 0 ? day : dayLabelBefore(day, -lag);

/// Outcomes that are parts of the sleep itself. A long night has more deep
/// sleep because it is long, so a night's length is never compared with these
/// of the same night.
const Set<String> kSleepParts = {
  'tst_min',
  'efficiency',
  'deep_min',
  'rem_min',
  'awakenings',
};

/// Whether [a] can be compared with [o] on the action's own day: a day outcome
/// always, a night outcome only when the action IS that night.
bool comparesSameDay(EffectAction a, EffectOutcome o) =>
    a.kind == EffectActionKind.sleep ? !kSleepParts.contains(o.id) : !o.night;

/// Every action against every outcome — day outcomes on both days, night
/// outcomes on the night after only (a long night: see [comparesSameDay]) —
/// with the evidence label settled over the whole table.
///
/// [outcomesOf] gives one action its own version of the outcomes, for the one
/// that is about the days the rest leave out.
List<ActionEffects> computeActionEffects(
  List<EffectAction> actions,
  List<EffectOutcome> outcomes, {
  List<EffectOutcome>? Function(EffectAction a)? outcomesOf,
}) {
  final table = <ActionEffects>[
    for (final a in actions)
      ActionEffects(a, [
        for (final o in outcomesOf?.call(a) ?? outcomes)
          OutcomeEffect(
            o,
            comparesSameDay(a, o) ? compareEffect(a, o.byDay, lag: 0) : null,
            compareEffect(a, o.byDay, lag: 1),
          ),
      ]),
  ];
  final ps = <double>[
    for (final a in table)
      for (final o in a.outcomes)
        for (final c in o.cells)
          if (c.p != null) c.p!,
  ];
  final qOf = benjaminiHochberg(ps);
  var i = 0;
  EffectCell settle(EffectCell c) {
    if (c.p == null) return c;
    final q = qOf[i++];
    final e = q < kEffectClearQ
        ? EffectEvidence.clear
        : c.p! < kEffectHintP
            ? EffectEvidence.hint
            : EffectEvidence.none;
    return c.withQ(q, e);
  }

  // Walked in the same order the p-values were collected.
  return [
    for (final a in table)
      ActionEffects(a.action, [
        for (final o in a.outcomes)
          () {
            final s = o.sameDay == null ? null : settle(o.sameDay!);
            final n = settle(o.nextDay);
            return OutcomeEffect(o.outcome, s, n);
          }(),
      ]),
  ];
}

/// Benjamini–Hochberg adjusted q-values, in the input order.
List<double> benjaminiHochberg(List<double> ps) {
  final n = ps.length;
  if (n == 0) return const [];
  final idx = List<int>.generate(n, (i) => i)
    ..sort((a, b) => ps[a].compareTo(ps[b]));
  final q = List<double>.filled(n, 1);
  var running = 1.0;
  for (var r = n - 1; r >= 0; r--) {
    final i = idx[r];
    running = math.min(running, ps[i] * n / (r + 1));
    q[i] = running.clamp(0.0, 1.0);
  }
  return q;
}

/// Two-sided p of Welch's t-test, or 1 when both groups are flat and equal.
///
/// Two flat groups that differ have no scatter for it to work with, and it
/// would call them certain. Ratings from 1 to 5 are flat easily: three 4s
/// against three 3s. So those get what the counts alone allow, the chance that
/// a shuffle of the days separates them as cleanly: 1 in 10 for three against
/// three.
double welchP(List<double> a, List<double> b) {
  final n1 = a.length.toDouble(), n2 = b.length.toDouble();
  final m1 = _mean(a), m2 = _mean(b);
  final v1 = _var(a, m1), v2 = _var(b, m2);
  final se2 = v1 / n1 + v2 / n2;
  if (se2 <= 0) {
    if (m1 == m2) return 1;
    final ways = math.exp(
        _lgamma(n1 + n2 + 1) - _lgamma(n1 + 1) - _lgamma(n2 + 1));
    return math.min(1, 2 / ways);
  }
  final t = (m1 - m2) / math.sqrt(se2);
  final den = (v1 / n1) * (v1 / n1) / (n1 - 1) + (v2 / n2) * (v2 / n2) / (n2 - 1);
  final df = den <= 0 ? n1 + n2 - 2 : se2 * se2 / den;
  return studentTwoSidedP(t, df);
}

/// P(|T| ≥ |t|) for Student's t with [df] degrees of freedom.
double studentTwoSidedP(double t, double df) {
  if (t.isNaN || df <= 0) return 1;
  final x = df / (df + t * t);
  return _betaI(df / 2, 0.5, x).clamp(0.0, 1.0);
}

/// Regularized incomplete beta I_x(a, b) (Numerical Recipes, betai/betacf).
double _betaI(double a, double b, double x) {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  final lbt = _lgamma(a + b) -
      _lgamma(a) -
      _lgamma(b) +
      a * math.log(x) +
      b * math.log(1 - x);
  final bt = math.exp(lbt);
  if (x < (a + 1) / (a + b + 2)) return bt * _betaCf(a, b, x) / a;
  return 1 - bt * _betaCf(b, a, 1 - x) / b;
}

double _betaCf(double a, double b, double x) {
  const maxIt = 200, eps = 3e-14, fpMin = 1e-300;
  final qab = a + b, qap = a + 1, qam = a - 1;
  var c = 1.0;
  var d = 1 - qab * x / qap;
  if (d.abs() < fpMin) d = fpMin;
  d = 1 / d;
  var h = d;
  for (var m = 1; m <= maxIt; m++) {
    final m2 = 2 * m;
    var aa = m * (b - m) * x / ((qam + m2) * (a + m2));
    d = 1 + aa * d;
    if (d.abs() < fpMin) d = fpMin;
    c = 1 + aa / c;
    if (c.abs() < fpMin) c = fpMin;
    d = 1 / d;
    h *= d * c;
    aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2));
    d = 1 + aa * d;
    if (d.abs() < fpMin) d = fpMin;
    c = 1 + aa / c;
    if (c.abs() < fpMin) c = fpMin;
    d = 1 / d;
    final del = d * c;
    h *= del;
    if ((del - 1).abs() < eps) break;
  }
  return h;
}

/// ln Γ(x), Lanczos.
double _lgamma(double x) {
  const g = [
    76.18009172947146,
    -86.50532032941677,
    24.01409824083091,
    -1.231739572450155,
    0.1208650973866179e-2,
    -0.5395239384953e-5,
  ];
  var y = x;
  final tmp = x + 5.5 - (x + 0.5) * math.log(x + 5.5);
  var ser = 1.000000000190015;
  for (final c in g) {
    y += 1;
    ser += c / y;
  }
  return -tmp + math.log(2.5066282746310005 * ser / x);
}

double _mean(List<double> xs) => xs.reduce((a, b) => a + b) / xs.length;

double _var(List<double> xs, double m) {
  if (xs.length < 2) return 0;
  var s = 0.0;
  for (final x in xs) {
    s += (x - m) * (x - m);
  }
  return s / (xs.length - 1);
}

double _median(List<double> xs) {
  final s = [...xs]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

// ══════════════════ BUILDING ACTIONS ══════════════════

/// A day-by-value field as an action: "did it at all" when it has enough
/// zero days and enough non-zero days, else "more than its median". Null when
/// neither split leaves two sides.
EffectAction? splitAction({
  required String id,
  required EffectActionKind kind,
  required String label,
  required Map<String, double> byDay,
  String unit = '',
}) {
  if (byDay.isEmpty) return null;
  final zero = {for (final e in byDay.entries) if (e.value <= 0) e.key};
  final some = {for (final e in byDay.entries) if (e.value > 0) e.key};
  if (zero.length >= kEffectMinDays && some.length >= kEffectMinDays) {
    return EffectAction(
        id: id, kind: kind, label: label, withDays: some, withoutDays: zero);
  }
  final pos = [for (final v in byDay.values) if (v > 0) v];
  if (pos.length < 2 * kEffectMinDays) return null;
  final med = _median(pos);
  final above = {
    for (final e in byDay.entries) if (e.value > med) e.key,
  };
  final below = {
    for (final e in byDay.entries) if (e.value > 0 && e.value <= med) e.key,
  };
  if (above.isEmpty || below.isEmpty) return null;
  return EffectAction(
    id: id,
    kind: kind,
    label: label,
    withDays: above,
    withoutDays: below,
    threshold: med,
    unit: unit,
  );
}

/// A yes/no thing as an action: [done] against the [tracked] days from its
/// first use on, where it was not done.
EffectAction? presenceAction({
  required String id,
  required EffectActionKind kind,
  required String label,
  required Set<String> done,
  required Set<String> tracked,
  bool retired = false,
}) {
  if (done.isEmpty) return null;
  final first = done.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
  final without = {
    for (final d in tracked)
      if (d.compareTo(first) >= 0 && !done.contains(d)) d,
  };
  return EffectAction(
      id: id,
      kind: kind,
      label: label,
      withDays: done,
      withoutDays: without,
      retired: retired);
}

/// "Slept longer than 8:30 h", in minutes.
const double kLongSleepMin = 8 * 60 + 30;

/// The two long-night actions over [asleep], minutes slept by the day the night
/// ended on: longer than the average of these very nights, and longer than
/// [kLongSleepMin]. Empty without a night.
List<EffectAction> sleepActions(Map<String, double> asleep) {
  if (asleep.isEmpty) return const [];
  EffectAction over(String id, double min) => EffectAction(
        id: id,
        kind: EffectActionKind.sleep,
        label: id,
        withDays: {for (final e in asleep.entries) if (e.value > min) e.key},
        withoutDays: {
          for (final e in asleep.entries) if (e.value <= min) e.key
        },
        threshold: min,
        unit: 'min',
      );
  return [
    over(kSleepOverAverageId, _mean([...asleep.values])),
    over(kSleepOverLongId, kLongSleepMin),
  ];
}

const String kSleepOverAverageId = 'sleep:average';
const String kSleepOverLongId = 'sleep:long';

/// Every day label from [from] to [to], both included.
Set<String> daysBetween(String from, String to) {
  final out = <String>{};
  for (String? d = from;
      d != null && d.compareTo(to) <= 0;
      d = dayLabelBefore(d, -1)) {
    out.add(d);
  }
  return out;
}

/// Days a band was worn enough for its steps to stand for the day.
const int kEffectWornSteps = 1000;

// ══════════════════ LOADING ══════════════════

/// Everything the screen compares, read once for [days] days back.
class ActionEffectsData {
  ActionEffectsData(this.actions, this.outcomes, {this.sickDays = const {}});

  final List<EffectAction> actions;
  final List<EffectOutcome> outcomes;

  /// Days the journal says the user was ill.
  final Set<String> sickDays;

  static String _firstDay(int days, DateTime? now) {
    final t = now ?? DateTime.now();
    return dayLabelOf(DateTime(t.year, t.month, t.day - (days - 1)));
  }

  /// How many sick days the last [days] days leave out.
  int sickDaysLeftOut(int days, {DateTime? now}) {
    final from = _firstDay(days, now);
    return sickDays.where((d) => d.compareTo(from) >= 0).length;
  }

  /// The table for the last [days] days.
  List<ActionEffects> table(int days, {DateTime? now}) {
    final from = _firstDay(days, now);
    final sickNights = sickNightsOf(sickDays);
    final well = [
      for (final o in outcomes) o.except(o.night ? sickNights : sickDays),
    ];
    // The average is the range's own, so these two are built here and not once
    // for all ranges.
    final asleep = {
      for (final o in well)
        if (o.id == 'tst_min')
          for (final e in o.byDay.entries)
            if (e.key.compareTo(from) >= 0) e.key: e.value,
    };
    return computeActionEffects(
      [
        ...sleepActions(asleep),
        for (final a in actions)
          // A habit retired before this range has nothing to say about it.
          if ((a.id == _sickAction ? a : a.except(sickDays)).since(from)
              case final s
              when s.withDays.isNotEmpty || s.withoutDays.isNotEmpty)
            s,
      ],
      well,
      outcomesOf: (a) => a.id == _sickAction ? outcomes : null,
    );
  }

  static const _sickAction = 'tag:$kSickTag';

  static const metricOutcomes = <EffectOutcome>[
    EffectOutcome(id: 'rhr', byDay: {}, higherBetter: false, night: true, unit: 'bpm', decimals: 1),
    EffectOutcome(id: 'rmssd', byDay: {}, higherBetter: true, night: true, unit: 'ms', decimals: 1),
    EffectOutcome(id: 'readiness', byDay: {}, higherBetter: true, night: true),
    EffectOutcome(id: 'tst_min', byDay: {}, higherBetter: true, night: true, unit: 'min'),
    EffectOutcome(id: 'efficiency', byDay: {}, higherBetter: true, night: true, unit: '%', decimals: 1),
    EffectOutcome(id: 'deep_min', byDay: {}, higherBetter: true, night: true, unit: 'min'),
    EffectOutcome(id: 'rem_min', byDay: {}, higherBetter: true, night: true, unit: 'min'),
    EffectOutcome(id: 'awakenings', byDay: {}, higherBetter: false, night: true, decimals: 1),
    EffectOutcome(id: 'stress', byDay: {}, higherBetter: false, night: true, decimals: 1),
  ];

  /// Self-reported ratings that are outcomes. `j:` keeps the self-rated
  /// stress apart from the measured `stress` series.
  static const ratingOutcomes = <String, ({bool? higherBetter, bool night})>{
    'mood': (higherBetter: true, night: false),
    'energy': (higherBetter: true, night: false),
    'stress': (higherBetter: false, night: false),
    'sleep_quality': (higherBetter: true, night: true),
    'soreness': (higherBetter: false, night: false),
  };

  static Future<ActionEffectsData> load({int days = 365, DateTime? now}) async {
    final t = now ?? DateTime.now();
    final today = todayLabel(t);
    final since = dayLabelOf(DateTime(t.year, t.month, t.day - days));
    final actions = <EffectAction>[];
    final outcomes = <EffectOutcome>[];

    // ── outcomes: measured nights (no imported or other-device days) ──────
    final imported = await LocalDb.importedDates();
    for (final o in metricOutcomes) {
      final notOurs = await LocalDb.metricNotOursDates(o.id);
      final m = <String, double>{};
      for (final r in await LocalDb.metricSeries(o.id, from: since)) {
        final d = r['date'], v = (r['value'] as num?)?.toDouble();
        if (d is String && v != null && !imported.contains(d) &&
            !notOurs.contains(d)) {
          m[d] = v;
        }
      }
      if (m.isNotEmpty) {
        outcomes.add(EffectOutcome(
          id: o.id,
          byDay: m,
          higherBetter: o.higherBetter,
          night: o.night,
          unit: o.unit,
          decimals: o.decimals,
        ));
      }
    }

    // ── journal: tags, numbers, habits ─────────────────────────────────────
    final journal = await LocalDb.journalRows(sinceDaysEpoch: since);
    final metrics = await LocalDb.journalMetricsByDay(sinceDaysEpoch: since);
    final specs = [...kJournalFields, ...await LocalDb.journalFieldDefs()];
    final specOf = {for (final s in specs) s.key: s};
    final tagDays = <String>{};
    final byTag = <String, Set<String>>{};
    for (final r in journal) {
      final d = r['date'];
      if (d is! String) continue;
      tagDays.add(d);
      for (final tag in journalTagsOf(r['tags_json'])) {
        (byTag[tag] ??= {}).add(d);
      }
    }
    final fieldDays = <String, Map<String, double>>{};
    for (final e in metrics.entries) {
      for (final f in e.value.entries) {
        (fieldDays[f.key] ??= {})[e.key] = f.value.value;
      }
    }
    for (final e in fieldDays.entries) {
      final spec = specOf[e.key];
      final key = e.key;
      if (key == 'weight_kg') continue;
      // A habit FIRST: the Habits tab stores one as a custom RATING with a
      // ceiling of one (`_addHabit`), so the rating test below caught every
      // habit and filed it as an outcome.
      if (spec != null && spec.custom && spec.max == 1) {
        final done = {
          for (final d in e.value.entries) if (d.value >= 1) d.key,
        };
        if (done.isEmpty) continue;
        // Not ticked = not done: every day from the first tick to yesterday
        // (today is not over), its days off by the weekday schedule included —
        // a day off is a day without it. While it was retired nobody asked, so
        // those days say nothing.
        final first = done.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
        final a = presenceAction(
          id: 'habit:$key',
          kind: EffectActionKind.habit,
          label: spec.label,
          done: done,
          tracked: {
            for (final d
                in daysBetween(first, dayLabelBefore(today, 1) ?? today))
              if (spec.askedOn(d)) d,
          },
          retired: spec.retiredOn != null,
        );
        if (a != null) actions.add(a);
        continue;
      }
      final rating = ratingOutcomes[key];
      if (rating != null || spec?.kind == JournalFieldKind.rating) {
        outcomes.add(EffectOutcome(
          id: 'j:$key',
          byDay: e.value,
          higherBetter: rating?.higherBetter,
          night: rating?.night ?? false,
          decimals: 1,
          label: spec != null && spec.custom ? spec.label : null,
        ));
        continue;
      }
      final a = splitAction(
        id: 'dose:$key',
        kind: EffectActionKind.dose,
        label: spec != null && spec.custom ? spec.label : key,
        byDay: e.value,
        unit: spec?.unit ?? '',
      );
      if (a != null) actions.add(a);
    }
    for (final e in byTag.entries) {
      final a = presenceAction(
        id: 'tag:${e.key}',
        kind: EffectActionKind.tag,
        label: e.key,
        done: e.value,
        tracked: tagDays,
      );
      if (a != null) actions.add(a);
    }

    // ── medications and supplements ────────────────────────────────────────
    try {
      final db = await LocalDb.instance;
      final defs = await MedDb.defs(db, activeOnly: false);
      final doses = await MedDb.doses(db, from: since, to: today);
      for (final def in defs) {
        final taken = <String>{};
        for (final e in doses.entries) {
          final bar = e.key.indexOf('|');
          if (bar < 0 || e.key.substring(0, bar) != def.key) continue;
          if (e.value.values.any((r) => r['taken_ts'] != null)) {
            taken.add(e.key.substring(bar + 1));
          }
        }
        if (taken.isEmpty) continue;
        final created = def.createdAt == null
            ? taken.reduce((a, b) => a.compareTo(b) <= 0 ? a : b)
            : dayLabelOf(DateTime.fromMillisecondsSinceEpoch(def.createdAt!));
        final from = created.compareTo(since) > 0 ? created : since;
        // Today's dose may still be due: not a day without it yet.
        final all = daysBetween(from, dayLabelBefore(today, 1) ?? today);
        actions.add(EffectAction(
          id: 'med:${def.key}',
          kind: EffectActionKind.medication,
          label: def.label,
          withDays: taken,
          withoutDays: all.difference(taken),
        ));
      }
    } catch (e) {
      debugPrint('[effects] medications: $e');
    }

    // ── steps, per wake day; today is not over yet ─────────────────────────
    final worn = <String>{};
    try {
      final stored = <String, Object?>{
        for (final r in await LocalDb.metricSeries('steps', from: since))
          r['date'] as String: r['value'],
      };
      final recut = await WakeDaySteps.recut(stored, now: t);
      final steps = <String, double>{};
      for (final e in recut.entries) {
        final v = e.value;
        if (e.key == today || e.key.compareTo(since) < 0) continue;
        if (v is num && v >= kEffectWornSteps) steps[e.key] = v.toDouble();
      }
      worn.addAll(steps.keys);
      final a = splitAction(
        id: 'steps',
        kind: EffectActionKind.steps,
        label: 'steps',
        byDay: steps,
      );
      if (a != null) actions.add(a);
    } catch (e) {
      debugPrint('[effects] steps: $e');
    }

    // ── workouts ───────────────────────────────────────────────────────────
    try {
      final fromSec =
          DateTime(t.year, t.month, t.day - days).millisecondsSinceEpoch ~/ 1000;
      final rows = await (await LocalDb.instance).query(
        'sessions',
        columns: ['status', 'start_ts'],
        where: 'start_ts >= ?',
        whereArgs: [fromSec],
      );
      final done = <String>{
        for (final r in rows)
          if (r['status'] != 'live' && r['start_ts'] is num)
            dayLabelOf(DateTime.fromMillisecondsSinceEpoch(
                (r['start_ts'] as num).toInt() * 1000)),
      };
      final a = presenceAction(
        id: 'workout',
        kind: EffectActionKind.workout,
        label: 'workout',
        done: done,
        tracked: {...worn, ...done},
      );
      if (a != null) actions.add(a);
    } catch (e) {
      debugPrint('[effects] workouts: $e');
    }

    return ActionEffectsData(actions, outcomes, sickDays: sickDaysIn(journal));
  }
}

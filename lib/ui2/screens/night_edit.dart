// The "How the night went" card on the Sleep screen and its editor (fork
// addition). The event logic lives in night_timeline.dart; the record and how
// it counts in the analysis in data/night_log.dart.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../data/day_label.dart' show todayLabel;
import '../../data/db.dart';
import '../../data/night_log.dart';
import '../../l10n/app_localizations.dart';
import '../../notify/relay_night.dart';
import '../../state/app_state.dart';
import '../../state/clock_format.dart' show formatClockOf;
import '../../state/night_queue.dart';
import '../../sync/bedtime_marks.dart';
import '../ui2.dart';
import 'home_screen.dart' show clockOfTs, hm;
import 'night_timeline.dart';

/// The events a user-edited night record describes.
List<NightEvent> recordEvents(NightRecord r) {
  final out = <NightEvent>[];
  if (r.inBed != null) {
    out.add(NightEvent(NightEventKind.inBed, r.inBed!, marked: true));
  }
  if (r.asleep != null) out.add(NightEvent(NightEventKind.asleep, r.asleep!));
  final wakes = [...r.wakes]..sort((a, b) => a.$1.compareTo(b.$1));
  for (final (a, b) in wakes) {
    out.add(NightEvent(NightEventKind.awake, a));
    out.add(NightEvent(NightEventKind.asleepAgain, b, gapSec: b - a));
  }
  if (r.awake != null) out.add(NightEvent(NightEventKind.awake, r.awake!));
  if (r.up != null) out.add(NightEvent(NightEventKind.up, r.up!));
  return out;
}

/// Turn the events on screen into an editable record, adding the tile's
/// awakenings the band's staging does not show.
NightRecord recordFromEvents(List<NightEvent> events,
    {List<WakeSpan> tileWakes = const []}) {
  int? inBed, asleep, up, open;
  final wakes = <WakeSpan>[];
  for (final e in events) {
    switch (e.kind) {
      case NightEventKind.inBed:
        inBed = e.ts;
      case NightEventKind.asleep:
        asleep = e.ts;
      case NightEventKind.awake:
        open = e.ts;
      case NightEventKind.asleepAgain:
        if (open != null && e.ts > open) wakes.add((open, e.ts));
        open = null;
      case NightEventKind.up:
        up = e.ts;
    }
  }
  for (final t in tileWakes) {
    if (!wakes.any((w) => w.$1 < t.$2 && t.$1 < w.$2)) wakes.add(t);
  }
  wakes.sort((a, b) => a.$1.compareTo(b.$1));
  return NightRecord(
    inBed: inBed,
    asleep: asleep,
    awake: open,
    up: up,
    wakes: wakes,
    tileWakes: tileWakes,
  );
}

/// The card: the night as events, and the door to entering it yourself.
class NightTimelineCard extends StatefulWidget {
  final String? day;
  final Map<String, dynamic> night;

  /// The night was analysed again with what the user entered, so the screen
  /// re-reads its figures.
  final Future<void> Function()? onChanged;

  const NightTimelineCard(this.night, {super.key, this.day, this.onChanged});

  @override
  State<NightTimelineCard> createState() => _NightTimelineCardState();
}

class _NightTimelineCardState extends State<NightTimelineCard> {
  NightRecord? _record;

  /// Nights still being analysed again, null under a golden with no app.
  NightQueue? _nights;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    // A tap on the "Awake in the night" or "Going to bed" tile while this
    // screen is open shows up here at once, not on the next visit.
    NightLog.revision.addListener(_onMarks);
    BedtimeMarks.revision.addListener(_onMarks);
    _load();
  }

  void _onMarks() {
    if (mounted) _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_nights != null) return;
    try {
      _nights = context.read<AppState>().nights..addListener(_onNights);
    } catch (_) {
      return;
    }
    _working = _nights!.working(widget.day);
  }

  void _onNights() {
    if (!mounted) return;
    final was = _working;
    setState(() => _working = _nights!.working(widget.day));
    if (was && !_working) widget.onChanged?.call();
  }

  @override
  void dispose() {
    _nights?.removeListener(_onNights);
    NightLog.revision.removeListener(_onMarks);
    BedtimeMarks.revision.removeListener(_onMarks);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant NightTimelineCard old) {
    super.didUpdateWidget(old);
    if (old.day == widget.day) return;
    _record = null; // the other night's, and the editor would save it here
    _working = _nights?.working(widget.day) ?? false;
    _load();
  }

  Future<void> _load() async {
    final d = widget.day;
    final r = d == null ? null : await NightLog.forDay(d);
    if (mounted && d == widget.day) setState(() => _record = r);
  }

  bool get _mine => _record != null && _record!.edited;

  List<NightEvent> _autoEvents() {
    final night = widget.night;
    final t0 = (night['onset_ts'] as num?)?.round();
    final t1 = (night['wake_ts'] as num?)?.round();
    final mark = (t0 != null && t1 != null)
        ? BedtimeMarks.forNight(
            DateTime.fromMillisecondsSinceEpoch(t0 * 1000),
            DateTime.fromMillisecondsSinceEpoch(t1 * 1000),
          )
        : null;
    return nightEvents(
      hypnogram: hypnogramPoints(night['hypnogram']),
      windowStart: t0,
      windowEnd: t1,
      inBedMark: mark == null ? null : mark.millisecondsSinceEpoch ~/ 1000,
    );
  }

  Future<void> _edit(List<NightEvent> shown) async {
    final day = widget.day;
    if (day == null) return;
    var initial = _mine
        ? _record!
        : recordFromEvents(shown, tileWakes: _record?.tileWakes ?? const []);
    if (!_mine) {
      // While the night still counts as running, its "woke up" and "got up"
      // are only where the sync has got to. Offered as a prefill they would
      // be saved as the user's word and cut the night off there.
      if (await _stillRunning(day)) {
        initial = initial.copyWith(clearAwake: true, clearUp: true);
      }
      // No staged night yet, but the bedtime tile knows when it began.
      if (initial.inBed == null && initial.asleep == null) {
        initial = initial.copyWith(inBed: _tileBed(day));
      }
    }
    if (!mounted) return;
    // A save moves [NightLog.revision], which re-reads the entry here.
    final counts = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => NightEditScreen(
          day: day,
          initial: initial,
          hasRecord: _mine,
          hasWindow: widget.night['onset_ts'] is num,
        ),
      ),
    );
    if (counts != false || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
            context,
            'Saved. This night\'s recording is no longer on the phone, so its '
                'figures stay as they are.',
            'Gespeichert. Die Aufzeichnung dieser Nacht ist nicht mehr auf dem '
                'Handy, ihre Werte bleiben deshalb unverändert.'))));
  }

  /// Whether [day] is tonight's night and no wake of it is confirmed yet.
  Future<bool> _stillRunning(String day) async {
    if (day != todayLabel()) return false;
    try {
      final raw = (await LocalDb.computeFreshness('today'))?['payload_json'];
      final m = raw is String ? jsonDecode(raw) : null;
      return m is Map &&
          m['today_day'] == day &&
          m['recovery_state'] == 'night_in_progress';
    } catch (_) {
      return false;
    }
  }

  /// The newest bedtime-tile tap belonging to the night ending on [day].
  int? _tileBed(String day) {
    for (final m in BedtimeMarks.marks.reversed) {
      if (nightDayOf(m) == day) return m.millisecondsSinceEpoch ~/ 1000;
    }
    return null;
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final events = _mine ? recordEvents(_record!) : _autoEvents();
    final markedBed = events.isNotEmpty &&
        events.first.kind == NightEventKind.inBed &&
        events.first.marked;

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
          return tr(
              c, '${hm(d / 60)} in bed awake', '${hm(d / 60)} wach im Bett');
        }
      }
      return null;
    }

    final String source;
    if (_mine) {
      source = tr(c, "Entered by you — counts in the night's analysis.",
          'Von dir eingetragen – zählt für die Auswertung der Nacht.');
    } else if (markedBed || (_record?.tileWakes.isNotEmpty ?? false)) {
      source = tr(c, 'From the band and your tile taps.',
          'Vom Band und deinen Kachel-Taps.');
    } else {
      source = tr(
          c,
          'From the band. Tip: the Quick Settings tiles "Going to bed" and '
              '"Awake in the night" record it as it happens.',
          'Vom Band. Tipp: Die Schnelleinstellungs-Kacheln „Ich gehe '
              'schlafen“ und „Nachts wach“ halten es live fest.');
    }

    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (events.isEmpty)
            Text(
              tr(c, 'Nothing staged for this night yet.',
                  'Für diese Nacht ist noch nichts ausgewertet.'),
              style: F.cap.copyWith(color: p.ink3),
            ),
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
                    child:
                        Icon(icon(events[i].kind), size: 16, color: p.ink3),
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
          const SizedBox(height: S.x2),
          Text(source, style: F.over.copyWith(color: p.ink3, height: 1.4)),
          if (_working)
            Padding(
              padding: const EdgeInsets.only(top: S.x3),
              child: Row(children: [
                const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: S.x3),
                Expanded(
                  child: Text(
                    tr(
                        c,
                        'The night is being re-analysed in the background; '
                            'its figures update by themselves.',
                        'Die Nacht wird im Hintergrund neu ausgewertet, die '
                            'Werte aktualisieren sich von selbst.'),
                    style: F.cap.copyWith(color: p.ink2, height: 1.4),
                  ),
                ),
              ]),
            )
          else if (_nights?.failed(widget.day) ?? false) ...[
            const SizedBox(height: S.x3),
            Text(
              tr(
                  c,
                  'Your entry is saved, but the night could not be '
                      're-analysed.',
                  'Dein Eintrag ist gespeichert, aber die Nacht ließ sich '
                      'nicht neu auswerten.'),
              style: F.cap.copyWith(color: p.on(C.red), height: 1.4),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _nights!.add(widget.day!),
                child: Text(tr(c, 'Try again', 'Erneut versuchen')),
              ),
            ),
          ],
          if (widget.day != null) ...[
            const SizedBox(height: S.x2),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _edit(events),
                icon: const Icon(LucideIcons.pencil, size: 16),
                label: Text(_mine
                    ? tr(c, 'Change', 'Ändern')
                    : tr(c, 'Enter it myself', 'Selbst eintragen')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The editor: in bed, asleep, awakenings, awake for good, up. It closes as
/// soon as the entry is stored; the night is analysed again behind it. Pops
/// false when that is no longer possible, see [AppState.saveNight].
class NightEditScreen extends StatefulWidget {
  final String day;
  final NightRecord initial;
  final bool hasRecord;

  /// Whether the night already has a window of its own to apply this to.
  final bool hasWindow;

  const NightEditScreen({
    super.key,
    required this.day,
    required this.initial,
    this.hasRecord = false,
    this.hasWindow = true,
  });

  @override
  State<NightEditScreen> createState() => _NightEditScreenState();
}

class _NightEditScreenState extends State<NightEditScreen> {
  late int? _inBed = widget.initial.inBed;
  late int? _asleep = widget.initial.asleep;
  late int? _awake = widget.initial.awake;
  late int? _up = widget.initial.up;
  late final List<WakeSpan> _wakes = [...widget.initial.wakes];
  bool _busy = false;
  String? _error;

  int _anchor(TimeOfDay t, bool end) =>
      anchorNightTime(widget.day, t.hour, t.minute, end: end) ??
      DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// [end]: a time the night ends at, see [anchorNightTime].
  Future<int?> _pick(int? current, String help, {bool end = false}) async {
    final init = current == null
        ? TimeOfDay.now()
        : TimeOfDay.fromDateTime(
            DateTime.fromMillisecondsSinceEpoch(current * 1000));
    final t = await showTimePicker(
        context: context, initialTime: init, helpText: help);
    return t == null ? null : _anchor(t, end);
  }

  String _clock(int? ts) => ts == null
      ? '—'
      : formatClockOf(DateTime.fromMillisecondsSinceEpoch(ts * 1000));

  NightRecord get _draft => NightRecord(
        inBed: _inBed,
        asleep: _asleep,
        awake: _awake,
        up: _up,
        wakes: [..._wakes]..sort((a, b) => a.$1.compareTo(b.$1)),
        tileWakes: widget.initial.tileWakes,
        edited: true,
      );

  /// Whether [r] sets the night's window: it names both ends. Either will do:
  /// asleep stands in for in bed, awake for got up.
  static bool _spans(NightRecord r) =>
      (r.inBed ?? r.asleep) != null && r.nightEnd != null;

  Future<void> _save() async {
    final problem = nightRecordProblem(_draft);
    if (problem != null) {
      setState(() => _error = switch (problem) {
            NightProblem.order => tr(
                context,
                'The times must be in order: in bed, asleep, awake, up.',
                'Die Zeiten müssen in Reihenfolge sein: Bett, eingeschlafen, '
                    'wach, aufgestanden.'),
            NightProblem.wakeEmpty => tr(
                context,
                'An awakening must end after it starts.',
                'Eine Wachphase muss nach ihrem Beginn enden.'),
            NightProblem.wakeOutside => tr(
                context,
                'Awakenings belong between falling asleep and waking up.',
                'Wachphasen liegen zwischen Einschlafen und endgültigem '
                    'Aufwachen.'),
          });
      return;
    }
    final draft = _draft;
    final start = draft.inBed ?? draft.asleep;
    final end = draft.nightEnd;
    if (end != null && start == null && !widget.hasWindow) {
      setState(() => _error = tr(
          context,
          'The band has not worked this night out yet. Enter "In bed" or '
              '"Fell asleep" too.',
          'Das Band hat diese Nacht noch nicht ausgewertet. Trag bitte auch '
              '„Im Bett“ oder „Eingeschlafen“ ein.'));
      return;
    }
    final said = draft.saidAwake;
    await _store((app) async {
      // An end taken back takes the window saved with it along, or the night
      // would still end there, with nothing on screen saying so.
      final counts = await app.saveNight(widget.day, draft,
          dropWindow: widget.hasRecord && _spans(widget.initial));
      if (said != null && widget.day == todayLabel()) {
        RelayNight.noteMorning(
            DateTime.fromMillisecondsSinceEpoch(said * 1000));
        // Recovery is final once the record reaches the wake you entered. If
        // the band has not handed that part over yet, fetch it now instead of
        // at the next interval; the sync re-analyses today by itself.
        if ((await LocalDb.lastDecodedRecTs() ?? 0) < said) {
          unawaited(app.syncNow());
        }
      }
      return counts;
    });
  }

  Future<void> _reset() => _store((app) =>
      app.saveNight(widget.day, NightRecord.empty, dropWindow: true));

  Future<void> _store(Future<bool> Function(AppState app) write) async {
    final app = context.read<AppState>();
    setState(() => (_busy = true, _error = null));
    try {
      final counts = await write(app);
      if (mounted) Navigator.of(context).pop(counts);
    } catch (e) {
      if (!mounted) return;
      final l = AppLocalizations.of(context);
      setState(() => (_busy = false, _error = errorText(l, e)));
    }
  }

  Widget _row(BuildContext c, IconData icon, String label, int? value,
      Future<void> Function() onTap,
      {VoidCallback? onClear}) {
    final p = P.of(c);
    return Pressable(
      semanticLabel: label,
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: S.x3),
        child: Row(children: [
          Icon(icon, size: 18, color: p.ink3),
          const SizedBox(width: S.x3),
          Expanded(child: Text(label, style: F.body.copyWith(color: p.ink))),
          Text(_clock(value),
              style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
          if (onClear != null && value != null)
            IconButton(
              tooltip: tr(c, 'Clear', 'Leeren'),
              onPressed: _busy ? null : onClear,
              icon: Icon(LucideIcons.x, size: 16, color: p.ink3),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final parts = widget.day.split('-');
    final dayText =
        parts.length == 3 ? '${parts[2]}.${parts[1]}.' : widget.day;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        title: Text(tr(c, 'Night to $dayText', 'Nacht zum $dayText')),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(S.x4),
          children: [
            Text(
              tr(
                c,
                "What you enter here counts: the band's night is re-analysed "
                    'between your in-bed and got-up times, and every stretch '
                    'you were awake counts as awake.',
                'Was du hier einträgst, zählt: Die Nacht wird zwischen „Im '
                    'Bett“ und „Aufgestanden“ neu ausgewertet, und jede Zeit, '
                    'in der du wach warst, zählt als wach.',
              ),
              style: F.cap.copyWith(color: p.ink3, height: 1.45),
            ),
            const SizedBox(height: S.x4),
            Surface(
              child: Column(children: [
                _row(c, LucideIcons.bedDouble, tr(c, 'In bed', 'Im Bett'),
                    _inBed, () async {
                  final v = await _pick(_inBed, tr(c, 'IN BED', 'IM BETT'));
                  if (v != null) setState(() => _inBed = v);
                }, onClear: () => setState(() => _inBed = null)),
                Divider(color: p.line, height: 1),
                _row(c, LucideIcons.moon, tr(c, 'Fell asleep', 'Eingeschlafen'),
                    _asleep, () async {
                  final v = await _pick(
                      _asleep, tr(c, 'FELL ASLEEP', 'EINGESCHLAFEN'));
                  if (v != null) setState(() => _asleep = v);
                }, onClear: () => setState(() => _asleep = null)),
                for (var i = 0; i < _wakes.length; i++) ...[
                  Divider(color: p.line, height: 1),
                  _wakeRow(c, i),
                ],
                Divider(color: p.line, height: 1),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _busy ? null : () => _addWake(c),
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: Text(tr(c, 'Add a night-time awakening',
                        'Nächtliches Aufwachen hinzufügen')),
                  ),
                ),
                Divider(color: p.line, height: 1),
                _row(c, LucideIcons.eye,
                    tr(c, 'Woke up for good', 'Endgültig wach'), _awake,
                    () async {
                  final v = await _pick(
                      _awake, tr(c, 'WOKE UP', 'WACH GEWORDEN'), end: true);
                  if (v != null) setState(() => _awake = v);
                }, onClear: () => setState(() => _awake = null)),
                Divider(color: p.line, height: 1),
                _row(c, LucideIcons.sunrise, tr(c, 'Got up', 'Aufgestanden'),
                    _up, () async {
                  final v = await _pick(
                      _up, tr(c, 'GOT UP', 'AUFGESTANDEN'), end: true);
                  if (v != null) setState(() => _up = v);
                }, onClear: () => setState(() => _up = null)),
              ]),
            ),
            if (_error != null) ...[
              const SizedBox(height: S.x3),
              Text(_error!, style: F.cap.copyWith(color: p.on(C.red))),
            ],
            const SizedBox(height: S.x5),
            BigButton(
              tr(c, 'Save and re-analyse', 'Speichern und neu auswerten'),
              icon: LucideIcons.check,
              color: C.indigo,
              busy: _busy,
              onTap: _busy ? null : _save,
            ),
            if (widget.hasRecord) ...[
              const SizedBox(height: S.x3),
              BigButton(
                tr(c, "Back to the band's night",
                    'Zurück zur Band-Auswertung'),
                icon: LucideIcons.rotateCcw,
                color: C.red,
                soft: true,
                onTap: _busy ? null : _reset,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _wakeRow(BuildContext c, int i) {
    final p = P.of(c);
    final (a, b) = _wakes[i];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: S.x2),
      child: Row(children: [
        Icon(LucideIcons.eye, size: 18, color: p.ink3),
        const SizedBox(width: S.x3),
        Expanded(
          child: Wrap(spacing: S.x1, children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final v =
                          await _pick(a, tr(c, 'WOKE UP', 'WACH GEWORDEN'));
                      if (v != null) setState(() => _wakes[i] = (v, b));
                    },
              child: Text(tr(c, 'awake ${_clock(a)}', 'wach ${_clock(a)}')),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final v = await _pick(b,
                          tr(c, 'ASLEEP AGAIN', 'WIEDER EINGESCHLAFEN'));
                      if (v != null) setState(() => _wakes[i] = (a, v));
                    },
              child: Text(
                  tr(c, 'asleep ${_clock(b)}', 'schläft ${_clock(b)}')),
            ),
          ]),
        ),
        IconButton(
          tooltip: tr(c, 'Remove', 'Entfernen'),
          onPressed: _busy ? null : () => setState(() => _wakes.removeAt(i)),
          icon: Icon(LucideIcons.trash2, size: 16, color: p.ink3),
        ),
      ]),
    );
  }

  Future<void> _addWake(BuildContext c) async {
    final helpB = tr(c, 'ASLEEP AGAIN AT', 'WIEDER EINGESCHLAFEN UM');
    final a = await _pick(null, tr(c, 'WOKE UP AT', 'WACH GEWORDEN UM'));
    if (a == null || !mounted) return;
    final b = await _pick(a + 15 * 60, helpB);
    if (b == null || !mounted) return;
    setState(() => _wakes.add((a, b)));
  }
}

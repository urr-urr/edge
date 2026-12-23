// Band timers and routines (Edge+): the screen, the routine editor and the
// two pieces Home shows. The logic and the native bridge live in
// lib/state/band_timers.dart.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../state/band_timers.dart';
import '../../state/clock_format.dart' show formatClockOf;
import '../../state/prefs.dart';
import '../ui2.dart';
import 'journal_compose.dart' show OsTextField;
import 'metric_detail.dart' show detailScaffold;

/// Strength of the one-off timers, remembered between starts.
const String _kQuickStrength = 'plus_timer_quick_strength';

const List<int> _quickMinutes = [1, 3, 5, 10, 15, 20, 30, 45, 60];

String strengthLabel(BuildContext c, BuzzStrength s) => switch (s) {
      BuzzStrength.short => tr(c, 'Short', 'Kurz'),
      BuzzStrength.twice => tr(c, 'Double', 'Doppelt'),
      BuzzStrength.alarm => tr(c, 'Like the alarm', 'Wie der Wecker'),
    };

void _snack(BuildContext c, String text) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// What the snack bar says after a start: when the band will buzz, and that
/// it will not when it is not connected then.
String _startedLine(BuildContext c, List<int> steps) {
  final times = momentsOf(steps, DateTime.now()).map(formatClockOf).join(', ');
  final connected = c.read<AppState>().isConnected;
  final line = tr(c, 'The band buzzes at $times.', 'Das Band vibriert um $times.');
  if (connected) return line;
  return '$line ${tr(c, 'It is not connected right now — it only buzzes if it is connected then.', 'Es ist gerade nicht verbunden – es vibriert nur, wenn es dann verbunden ist.')}';
}

Future<void> startRoutine(BuildContext c, BandRoutine r) async {
  final ok = await BandTimers.startRoutine(r.id);
  if (!c.mounted) return;
  _snack(
      c,
      ok
          ? '${r.name}: ${_startedLine(c, r.steps)}'
          : tr(c, 'Could not start ${r.name}.',
              '${r.name} konnte nicht starten.'));
}

Future<void> _startQuick(BuildContext c, List<int> steps) async {
  final strength =
      BuzzStrength.of(Prefs.getString(_kQuickStrength, BuzzStrength.short.wire));
  final ok = await BandTimers.start(
    name: 'Timer ${stepsLabel(steps)}',
    steps: steps,
    strength: strength,
  );
  if (!c.mounted) return;
  _snack(
      c,
      ok
          ? _startedLine(c, steps)
          : tr(c, 'The timer could not start.',
              'Der Timer konnte nicht starten.'));
}

Future<void> openBandTimers(BuildContext c) => Navigator.of(c)
    .push(MaterialPageRoute<void>(builder: (_) => const BandTimersScreen()));

Future<void> _openEditor(BuildContext c,
        {BandRoutine? routine, List<int>? steps}) =>
    Navigator.of(c).push(MaterialPageRoute<void>(
        builder: (_) => RoutineEditor(routine: routine, initialSteps: steps)));

// ═══════════════════════════ the screen ═══════════════════════════

class BandTimersScreen extends StatefulWidget {
  const BandTimersScreen({super.key});

  @override
  State<BandTimersScreen> createState() => _BandTimersScreenState();
}

class _BandTimersScreenState extends State<BandTimersScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(BandTimers.refresh());
  }

  Future<void> _custom() async {
    final steps = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      builder: (c) => const _CustomTimerSheet(),
    );
    if (steps == null || !mounted) return;
    await _startQuick(context, steps);
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return ValueListenableBuilder<int>(
      valueListenable: BandTimers.revision,
      builder: (c, _, _) {
        final quick = BuzzStrength.of(
            Prefs.getString(_kQuickStrength, BuzzStrength.short.wire));
        final routines = BandTimers.routines;
        return detailScaffold(c, tr(c, 'Timers & routines', 'Timer & Routinen'), [
          Text(
            tr(
              c,
              'The band buzzes at the moments you set — also in Do Not '
                  'Disturb and with the app closed. If the band is not '
                  'connected at that moment, the buzz is skipped.',
              'Das Band vibriert zu den Zeitpunkten, die du einstellst – auch '
                  'bei „Nicht stören“ und bei geschlossener App. Ist das Band '
                  'in dem Moment nicht verbunden, fällt die Vibration aus.',
            ),
            style: F.cap.copyWith(color: p.ink3, height: 1.45),
          ),
          if (BandTimers.runs.isNotEmpty)
            Section(tr(c, 'Running', 'Läuft'), const BandTimerRuns()),
          Section(
            tr(c, 'Timer', 'Timer'),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr(c, 'Buzz in …', 'Vibrieren in …'),
                      style: F.cap.copyWith(color: p.ink3)),
                  const SizedBox(height: S.x2),
                  Wrap(spacing: S.x2, runSpacing: S.x2, children: [
                    for (final m in _quickMinutes)
                      Pressable(
                        onTap: () => _startQuick(c, [m * 60]),
                        semanticLabel: '$m min',
                        child: Pill('$m min', C.orange),
                      ),
                    Pressable(
                      onTap: _custom,
                      child: Pill(tr(c, 'Other …', 'Andere …'), C.blue,
                          icon: LucideIcons.pencil),
                    ),
                  ]),
                  const SizedBox(height: S.x4),
                  Text(tr(c, 'How the band buzzes', 'So vibriert das Band'),
                      style: F.cap.copyWith(color: p.ink3)),
                  const SizedBox(height: S.x2),
                  _StrengthChoice(
                    value: quick,
                    onChanged: (s) {
                      Prefs.setString(_kQuickStrength, s.wire);
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
          ),
          Section(
            tr(c, 'Routines', 'Routinen'),
            action: tr(c, 'New', 'Neu'),
            onAction: () => _openEditor(c),
            routines.isEmpty
                ? Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(
                            c,
                            'A routine buzzes several times from one start, '
                                'e.g. after 5 and after 11 minutes. Save one '
                                'and put it on a Quick Settings tile.',
                            'Eine Routine vibriert mehrmals ab einem Start, '
                                'z. B. nach 5 und nach 11 Minuten. Speichere '
                                'eine und leg sie auf eine Schnelleinstellungs-'
                                'Kachel.',
                          ),
                          style: F.cap.copyWith(color: p.ink3, height: 1.45),
                        ),
                        const SizedBox(height: S.x3),
                        BigButton(
                          tr(c, 'New routine', 'Neue Routine'),
                          icon: LucideIcons.plus,
                          color: C.orange,
                          soft: true,
                          onTap: () => _openEditor(c),
                        ),
                      ],
                    ),
                  )
                : Surface(
                    pad: const EdgeInsets.symmetric(horizontal: S.x4),
                    child: Column(children: [
                      for (var i = 0; i < routines.length; i++) ...[
                        _RoutineRow(routines[i]),
                        if (i < routines.length - 1)
                          Divider(color: p.line, height: 1),
                      ],
                    ]),
                  ),
          ),
          const SizedBox(height: S.x3),
          Text(
            tr(
              c,
              'Tiles: give a routine tile 1, 2 or 3 in its settings. From '
                  'Android 13 the app asks to add the tile right away; '
                  'otherwise swipe down twice, tap the pencil and drag in '
                  '"Band timer 1" (2, 3). A long press on the Edge+ icon lists '
                  'your first four routines, and each routine can go on the '
                  'home screen.',
              'Kacheln: Gib einer Routine in ihren Einstellungen Kachel 1, 2 '
                  'oder 3. Ab Android 13 fragt die App direkt, ob die Kachel '
                  'hinzugefügt werden soll; sonst zweimal herunterwischen, den '
                  'Stift antippen und „Band-Timer 1“ (2, 3) hineinziehen. '
                  'Langes Drücken auf das Edge+-Symbol zeigt deine ersten vier '
                  'Routinen, und jede Routine kann auf den Startbildschirm.',
            ),
            style: F.cap.copyWith(color: p.ink3, height: 1.45),
          ),
        ]);
      },
    );
  }
}

class _CustomTimerSheet extends StatefulWidget {
  const _CustomTimerSheet();

  @override
  State<_CustomTimerSheet> createState() => _CustomTimerSheetState();
}

class _CustomTimerSheetState extends State<_CustomTimerSheet> {
  final TextEditingController _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _go() {
    final steps = parseSteps(_ctrl.text);
    if (steps == null) {
      setState(() => _error = tr(context, 'Minutes, e.g. 25 or 5, 11 or 1:30',
          'Minuten, z. B. 25 oder 5, 11 oder 1:30'));
      return;
    }
    Navigator.of(context).pop(steps);
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          S.x4, S.x4, S.x4, MediaQuery.of(c).viewInsets.bottom + S.x4),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(c, 'Timer', 'Timer'),
                style: F.body.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: S.x3),
            OsTextField(
              controller: _ctrl,
              label: tr(c, 'Minutes from now', 'Minuten ab jetzt'),
              hint: tr(c, '25  ·  or several: 5, 11', '25  ·  oder mehrere: 5, 11'),
              keyboard: TextInputType.text,
            ),
            if (_error != null) ...[
              const SizedBox(height: S.x2),
              Text(_error!, style: F.cap.copyWith(color: p.on(C.red))),
            ],
            const SizedBox(height: S.x4),
            BigButton(tr(c, 'Start', 'Starten'),
                icon: LucideIcons.play, color: C.orange, onTap: _go),
          ],
        ),
      ),
    );
  }
}

class _StrengthChoice extends StatelessWidget {
  const _StrengthChoice({required this.value, required this.onChanged});
  final BuzzStrength value;
  final ValueChanged<BuzzStrength> onChanged;

  @override
  Widget build(BuildContext c) => Wrap(spacing: S.x2, runSpacing: S.x2, children: [
        for (final s in BuzzStrength.values)
          Semantics(
            selected: value == s,
            inMutuallyExclusiveGroup: true,
            child: Pressable(
              onTap: () => onChanged(s),
              child: Pill(
                strengthLabel(c, s),
                value == s ? C.orange : C.n400,
                icon: value == s ? LucideIcons.check : null,
              ),
            ),
          ),
      ]);
}

class _RoutineRow extends StatelessWidget {
  const _RoutineRow(this.r);
  final BandRoutine r;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final run = BandTimers.runOf(r.id);
    final slot = BandTimers.slotOf(r.id);
    final accent = run != null ? C.green : C.orange;
    final sub = [
      stepsLabel(r.steps),
      strengthLabel(c, r.strength),
      if (slot != null) tr(c, 'tile $slot', 'Kachel $slot'),
    ].join(' · ');
    return Pressable(
      onTap: () => _openEditor(c, routine: r),
      semanticLabel: '${r.name}. $sub',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: S.x3),
        child: Row(children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.wash(accent), borderRadius: R.rSm),
            child: Icon(LucideIcons.timer, size: 16, color: p.on(accent)),
          ),
          const SizedBox(width: S.x3),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.name, style: F.body.copyWith(color: p.ink)),
              Text(
                run != null
                    ? tr(c, 'Running · next ${formatClockOf(run.next)}',
                        'Läuft · nächste ${formatClockOf(run.next)}')
                    : sub,
                style: F.over.copyWith(color: p.ink3),
              ),
            ]),
          ),
          Pressable(
            onTap: () => run != null
                ? BandTimers.stop(run.id)
                : startRoutine(c, r),
            semanticLabel: run != null
                ? tr(c, 'Stop ${r.name}', '${r.name} stoppen')
                : tr(c, 'Start ${r.name}', '${r.name} starten'),
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: run != null ? p.wash(C.red) : p.fill(C.orange),
                shape: BoxShape.circle,
              ),
              child: Icon(
                run != null ? LucideIcons.square : LucideIcons.play,
                size: 18,
                color: run != null ? p.on(C.red) : p.inkOnFill,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ═══════════════════════ running timers (screen + Home) ═══════════════════════

/// The running timers and routines with a live countdown and a stop button.
/// Draws nothing when none runs.
class BandTimerRuns extends StatefulWidget {
  const BandTimerRuns({super.key});

  @override
  State<BandTimerRuns> createState() => _BandTimerRunsState();
}

class _BandTimerRunsState extends State<BandTimerRuns> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    BandTimers.revision.addListener(_onChange);
    _arm();
  }

  void _onChange() {
    if (!mounted) return;
    _arm();
    setState(() {});
  }

  void _arm() {
    if (BandTimers.runs.isEmpty) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    _tick ??= Timer.periodic(kCountdownTick, (_) {
      if (!mounted) return;
      // A moment that passed is consumed natively; read it back once it
      // should be.
      final now = DateTime.now();
      if (BandTimers.runs.any((r) => r.isOverdue(now))) {
        unawaited(BandTimers.refresh());
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    BandTimers.revision.removeListener(_onChange);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final runs = BandTimers.runs;
    if (runs.isEmpty) return const SizedBox.shrink();
    final now = DateTime.now();
    return Column(children: [
      for (var i = 0; i < runs.length; i++) ...[
        if (i > 0) const SizedBox(height: S.x2),
        _RunCard(run: runs[i], now: now),
      ],
    ]);
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({required this.run, required this.now});
  final TimerRun run;
  final DateTime now;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final left = run.remaining.length;
    final detail = left > 1
        ? tr(c, 'next ${formatClockOf(run.next)} · $left of ${run.total} left',
            'nächste ${formatClockOf(run.next)} · noch $left von ${run.total}')
        : tr(c, 'at ${formatClockOf(run.next)}', 'um ${formatClockOf(run.next)}');
    return Surface(
      child: Row(children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: p.wash(C.green), borderRadius: R.rSm),
          child: Icon(LucideIcons.timer, size: 16, color: p.on(C.green)),
        ),
        const SizedBox(width: S.x3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(run.name,
                style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            Text(detail, style: F.over.copyWith(color: p.ink3)),
          ]),
        ),
        const SizedBox(width: S.x2),
        Text(countdownText(run.next.difference(now)),
            style: F.n24.copyWith(color: p.ink)),
        const SizedBox(width: S.x2),
        Pressable(
          onTap: () => BandTimers.stop(run.id),
          semanticLabel: tr(c, 'Stop ${run.name}', '${run.name} stoppen'),
          child: Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.wash(C.red), shape: BoxShape.circle),
            child: Icon(LucideIcons.square, size: 18, color: p.on(C.red)),
          ),
        ),
      ]),
    );
  }
}

/// Home: the running timers, then one tap to start a routine or open the
/// timer screen.
class BandTimerHomeSection extends StatelessWidget {
  const BandTimerHomeSection({super.key});

  @override
  Widget build(BuildContext c) {
    if (!BandTimers.supported) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: BandTimers.revision,
      builder: (c, _, _) {
        final routines = BandTimers.routines;
        return Section(
          tr(c, 'Band timer', 'Band-Timer'),
          action: tr(c, 'All', 'Alle'),
          onAction: () => openBandTimers(c),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const BandTimerRuns(),
            if (BandTimers.runs.isNotEmpty) const SizedBox(height: S.x3),
            Wrap(spacing: S.x2, runSpacing: S.x2, children: [
              for (final r in routines)
                if (BandTimers.runOf(r.id) == null)
                  Pressable(
                    onTap: () => startRoutine(c, r),
                    semanticLabel: tr(c, 'Start ${r.name}', '${r.name} starten'),
                    child: Pill(r.name, C.orange, icon: LucideIcons.play),
                  ),
              Pressable(
                onTap: () => openBandTimers(c),
                child: Pill(
                    routines.isEmpty
                        ? tr(c, 'Set a timer', 'Timer stellen')
                        : tr(c, 'Timer …', 'Timer …'),
                    C.blue,
                    icon: LucideIcons.timer),
              ),
            ]),
          ]),
        );
      },
    );
  }
}

// ═══════════════════════════ the editor ═══════════════════════════

class RoutineEditor extends StatefulWidget {
  const RoutineEditor({super.key, this.routine, this.initialSteps});

  /// Null for a new routine.
  final BandRoutine? routine;
  final List<int>? initialSteps;

  @override
  State<RoutineEditor> createState() => _RoutineEditorState();
}

class _RoutineEditorState extends State<RoutineEditor> {
  late final TextEditingController _name;
  late final TextEditingController _steps;
  late BuzzStrength _strength;
  late final String _id;
  int? _initialSlot;
  int? _slot;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final r = widget.routine;
    _id = r?.id ?? BandTimers.newId();
    _name = TextEditingController(text: r?.name ?? '');
    _steps = TextEditingController(
        text: stepsInput(r?.steps ?? widget.initialSteps ?? const []));
    _strength = r?.strength ?? BuzzStrength.short;
    _initialSlot = r == null ? null : BandTimers.slotOf(r.id);
    _slot = _initialSlot;
    _steps.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _steps.dispose();
    super.dispose();
  }

  /// Saves; null when the input is not valid (the error shows).
  Future<BandRoutine?> _save() async {
    final c = context;
    final steps = parseSteps(_steps.text);
    if (steps == null) {
      setState(() => _error = tr(c,
          'Enter minutes from the start, e.g. 5, 11 (seconds: 1:30).',
          'Minuten ab Start eintragen, z. B. 5, 11 (Sekunden: 1:30).'));
      return null;
    }
    final name = _name.text.trim().isEmpty ? 'Timer ${stepsLabel(steps)}' : _name.text.trim();
    final r = BandRoutine(id: _id, name: name, steps: steps, strength: _strength);
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await BandTimers.saveRoutine(r);
      _offeredTile = false;
      if (_slot != _initialSlot) {
        if (_slot == null) {
          await BandTimers.assignTile(_initialSlot!, null);
        } else {
          await BandTimers.assignTile(_slot!, r.id);
          // A routine just put on a tile: offer the tile right away.
          await _offerTile(_slot!, r.name);
          _offeredTile = true;
        }
        _initialSlot = _slot;
      }
      return r;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Whether the last [_save] already asked to add the tile.
  bool _offeredTile = false;

  /// Ask the system to add the tile (Android 13+), or say how to.
  Future<void> _offerTile(int slot, String label) async {
    final c = context;
    if (!BandTimers.canAddTile) {
      if (c.mounted) {
        _snack(
            c,
            tr(
                c,
                'Swipe down twice, tap the pencil and drag in "Band timer $slot".',
                'Zweimal herunterwischen, Stift antippen und „Band-Timer $slot“ '
                    'hineinziehen.'));
      }
      return;
    }
    final code = await BandTimers.requestAddTile(slot, label);
    if (!c.mounted) return;
    if (code == 0) {
      _snack(c, tr(c, 'Tile not added. You can add it later in Quick Settings.',
          'Kachel nicht hinzugefügt. Du kannst sie später in den Schnelleinstellungen hinzufügen.'));
    } else if (code < 0) {
      _snack(
          c,
          tr(c, 'Could not ask for the tile. Swipe down twice, tap the pencil and drag in "Band timer $slot".',
              'Kachel konnte nicht angefragt werden. Zweimal herunterwischen, Stift antippen und „Band-Timer $slot“ hineinziehen.'));
    }
  }

  Future<void> _saveAndClose() async {
    final r = await _save();
    if (r == null || !mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _pin() async {
    final r = await _save();
    if (r == null || !mounted) return;
    final ok = await BandTimers.pinShortcut(r.id);
    if (!mounted || ok) return;
    _snack(context, tr(context, 'Your launcher does not accept shortcuts.',
        'Dein Startbildschirm nimmt keine Verknüpfungen an.'));
  }

  Future<void> _addTile() async {
    final r = await _save();
    if (r == null || !mounted || _slot == null || _offeredTile) return;
    await _offerTile(_slot!, r.name);
  }

  Future<void> _test() async {
    final ok = await context.read<AppState>().testTimerBuzz(_strength);
    if (!mounted || ok) return;
    _snack(context, tr(context, 'The band is not connected.',
        'Das Band ist nicht verbunden.'));
  }

  Future<void> _delete() async {
    final r = widget.routine;
    if (r == null) return;
    final c = context;
    final yes = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: Text(tr(d, 'Delete ${r.name}?', '${r.name} löschen?')),
        content: Text(tr(d, 'Its tile and shortcuts stop working.',
            'Ihre Kachel und Verknüpfungen funktionieren dann nicht mehr.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: Text(tr(d, 'Cancel', 'Abbrechen'))),
          TextButton(
              onPressed: () => Navigator.of(d).pop(true),
              child: Text(tr(d, 'Delete', 'Löschen'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await BandTimers.deleteRoutine(r.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  String? _slotOwner(int slot) {
    final id = BandTimers.tiles[slot];
    if (id == null || id == _id) return null;
    return BandTimers.routine(id)?.name;
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final steps = parseSteps(_steps.text);
    final preview = steps == null
        ? null
        : tr(
            c,
            'Buzzes ${steps.length == 1 ? 'once' : '${steps.length} times'}: '
                '${steps.map((s) => '${stepText(s)} min').join(', ')} after the start.',
            'Vibriert ${steps.length == 1 ? 'einmal' : '${steps.length}-mal'}: '
                '${steps.map((s) => '${stepText(s)} min').join(', ')} nach dem Start.');
    final owner = _slot == null ? null : _slotOwner(_slot!);
    return detailScaffold(
      c,
      widget.routine == null
          ? tr(c, 'New routine', 'Neue Routine')
          : tr(c, 'Routine', 'Routine'),
      [
        const SizedBox(height: S.x2),
        OsTextField(
          controller: _name,
          label: tr(c, 'Name', 'Name'),
          hint: tr(c, 'Tea, intervals, laundry …', 'Tee, Intervalle, Wäsche …'),
        ),
        const SizedBox(height: S.x4),
        OsTextField(
          controller: _steps,
          label: tr(c, 'Minutes from the start', 'Minuten ab Start'),
          hint: tr(c, '5, 11', '5, 11'),
        ),
        const SizedBox(height: S.x2),
        Text(
          _error ?? preview ?? tr(c, 'One or more times, e.g. 20 or 5, 11.',
              'Ein oder mehrere Zeitpunkte, z. B. 20 oder 5, 11.'),
          style: F.cap.copyWith(color: _error != null ? p.on(C.red) : p.ink3),
        ),
        const SizedBox(height: S.x4),
        Text(tr(c, 'HOW THE BAND BUZZES', 'SO VIBRIERT DAS BAND'),
            style: F.over.copyWith(color: p.ink3)),
        const SizedBox(height: S.x2),
        _StrengthChoice(value: _strength, onChanged: (s) => setState(() => _strength = s)),
        const SizedBox(height: S.x2),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _test,
            icon: const Icon(LucideIcons.vibrate, size: 16),
            label: Text(tr(c, 'Try it on the band', 'Am Band ausprobieren')),
          ),
        ),
        const SizedBox(height: S.x3),
        Text(tr(c, 'QUICK SETTINGS TILE', 'SCHNELLEINSTELLUNGS-KACHEL'),
            style: F.over.copyWith(color: p.ink3)),
        const SizedBox(height: S.x2),
        Wrap(spacing: S.x2, runSpacing: S.x2, children: [
          for (final s in <int?>[null, 1, 2, 3])
            Semantics(
              selected: _slot == s,
              inMutuallyExclusiveGroup: true,
              child: Pressable(
                onTap: () => setState(() => _slot = s),
                child: Pill(
                  s == null
                      ? tr(c, 'None', 'Keine')
                      : tr(c, 'Tile $s', 'Kachel $s'),
                  _slot == s ? C.orange : C.n400,
                  icon: _slot == s ? LucideIcons.check : null,
                ),
              ),
            ),
        ]),
        if (owner != null) ...[
          const SizedBox(height: S.x2),
          Text(
            tr(c, 'Tile $_slot is "$owner" now — this routine takes its place.',
                'Kachel $_slot ist gerade „$owner“ – diese Routine ersetzt sie.'),
            style: F.cap.copyWith(color: p.ink3),
          ),
        ],
        const SizedBox(height: S.x6),
        BigButton(
          tr(c, 'Save', 'Speichern'),
          icon: LucideIcons.check,
          color: C.orange,
          busy: _busy,
          onTap: _busy ? null : _saveAndClose,
        ),
        if (_slot != null && BandTimers.canAddTile) ...[
          const SizedBox(height: S.x2),
          BigButton(
            tr(c, 'Add tile $_slot to Quick Settings',
                'Kachel $_slot zu den Schnelleinstellungen'),
            icon: LucideIcons.panelTop,
            color: C.blue,
            soft: true,
            onTap: _busy ? null : _addTile,
          ),
        ],
        if (BandTimers.canPin) ...[
          const SizedBox(height: S.x2),
          BigButton(
            tr(c, 'Put on the home screen', 'Auf den Startbildschirm'),
            icon: LucideIcons.housePlus,
            color: C.blue,
            soft: true,
            onTap: _busy ? null : _pin,
          ),
        ],
        if (widget.routine != null) ...[
          const SizedBox(height: S.x5),
          Center(
            child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(LucideIcons.trash2, size: 16, color: p.on(C.red)),
              label: Text(tr(c, 'Delete routine', 'Routine löschen'),
                  style: TextStyle(color: p.on(C.red))),
            ),
          ),
        ],
      ],
    );
  }
}

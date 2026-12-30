// Fork: the Edge+ screens under the two sweeps every gallery component gets
// (ui2_component_sweep_test.dart): nothing overflows at any text scale a phone
// can reach, and every tap target clears 44 pt. Filled the way they are in use,
// in both languages — German is the longer one.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/action_effects.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/habit_schedule.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/notification_relay.dart';
import 'package:openstrap_edge/state/alarm_skip.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/band_timers.dart';
import 'package:openstrap_edge/state/clock_format.dart' show formatClockOf;
import 'package:openstrap_edge/state/night_queue.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/smart_wake_need.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/sync/sync_schedule.dart';
import 'package:openstrap_edge/ui2/profile/band_notifications.dart';
import 'package:openstrap_edge/ui2/profile/sync_schedule_screen.dart';
import 'package:openstrap_edge/ui2/profile/wake_settings.dart';
import 'package:openstrap_edge/ui2/screens/action_effects.dart';
import 'package:openstrap_edge/ui2/screens/band_timers.dart';
import 'package:openstrap_edge/ui2/screens/day_check_in.dart';
import 'package:openstrap_edge/ui2/screens/mood_overview.dart';
import 'package:openstrap_edge/ui2/screens/night_edit.dart';
import 'package:openstrap_edge/ui2/screens/stress_explained.dart';
import 'package:openstrap_edge/ui2/streak/habit_streak.dart';
import 'package:openstrap_edge/ui2/streak/habit_streak_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/bundled_fonts.dart';

/// Woken a moment ago, so the alarm screen shows all it has.
class _App extends AppState {
  _App() : super.forTesting() {
    nights
      ..add(_notAnalysed)
      ..add(_beingAnalysed);
  }
  @override
  bool get wakeGuardActive => true;

  late final _queue = NightQueue(
      analyse: (day) =>
          day == _notAnalysed ? Future.value(false) : Completer<bool>().future,
      log: (_) {});
  @override
  NightQueue get nights => _queue;
}

const _night = '2026-12-17';

/// Saved nights without an analysis: it failed, or is still to come.
const _notAnalysed = '2026-12-18', _beingAnalysed = '2026-12-19';
int _at(int h, int m, [int d = 17]) =>
    DateTime(2026, 12, d, h, m).millisecondsSinceEpoch ~/ 1000;

/// In bed at 23:00, asleep 23:20 to 06:50 with a spell awake at three.
final _hypnogram = <String, dynamic>{
  'onset_ts': _at(23, 0, 16),
  'wake_ts': _at(6, 50),
  'hypnogram': [
    {'t': _at(23, 0, 16), 'stage': 'wake'},
    {'t': _at(23, 20, 16), 'stage': 'light'},
    {'t': _at(3, 0), 'stage': 'wake'},
    {'t': _at(3, 25), 'stage': 'light'},
    {'t': _at(6, 50), 'stage': 'light'},
  ],
};
final _entry = NightRecord(
  inBed: _at(23, 0, 16),
  asleep: _at(23, 20, 16),
  wakes: [(_at(3, 0), _at(3, 25))],
  awake: _at(6, 50),
  up: _at(7, 5),
  edited: true,
);

/// Two months of evenings: a habit that shows, a tag with too few days.
ActionEffectsData _effects() {
  final now = DateTime.now();
  String day(int back) =>
      dayLabelOf(DateTime(now.year, now.month, now.day - back));
  final done = {for (var i = 2; i < 60; i += 2) day(i)};
  final not = {for (var i = 3; i < 60; i += 2) day(i)};
  EffectOutcome outcome(String id, double with_, double without,
          {bool night = false, String unit = '', int decimals = 0}) =>
      EffectOutcome(
        id: id,
        byDay: {
          // The day after an even day is an odd one.
          for (var i = 1; i < 60; i++)
            day(i): (i.isOdd ? with_ : without) + (i % 5) * .1,
        },
        higherBetter: true,
        night: night,
        unit: unit,
        decimals: decimals,
      );
  return ActionEffectsData([
    EffectAction(
      id: 'habit:meditation',
      kind: EffectActionKind.habit,
      label: 'Zehn Minuten Meditation vor dem Schlafengehen',
      withDays: done,
      withoutDays: not,
    ),
    EffectAction(
      id: 'steps',
      kind: EffectActionKind.steps,
      label: 'steps',
      threshold: 12500,
      withDays: done,
      withoutDays: not,
    ),
    EffectAction(
      id: 'tag:sauna',
      kind: EffectActionKind.tag,
      label: 'sauna',
      withDays: {day(4)},
      withoutDays: not,
    ),
  ], [
    outcome('rmssd', 62, 48, night: true, unit: 'ms', decimals: 1),
    outcome('tst_min', 460, 421, night: true, unit: 'min'),
    outcome('deep_min', 90.3, 90, night: true, unit: 'min'),
    outcome('j:sleep_quality', 4, 3, decimals: 1),
    outcome('j:mood', 4, 3, decimals: 1),
  ], sickDays: {day(30), day(31)});
}

/// A year and a half of moods, one day in five left out.
final _moods = {
  for (var i = 0; i < 540; i++)
    if (i % 5 != 2) dayLabelBefore(_night, i)!: 1.0 + (i ~/ 9) % 5,
};

/// Five weeks of a habit with a miss, days off and two days in bed.
final _streak = HabitStreak.of(
  JournalFieldSpec(
    key: 'meditation',
    label: 'Zehn Minuten Meditation vor dem Schlafengehen',
    kind: JournalFieldKind.rating,
    unit: '',
    max: 1,
    step: 1,
    weekdays: habitMaskFromDays([1, 2, 3, 4, 5]),
    custom: true,
  ),
  {
    for (var i = 0; i < 35; i++)
      if (i != 8 && i != 20 && i != 21) dayLabelBefore(_night, i)!,
  },
  today: _night,
  sick: {dayLabelBefore(_night, 20)!, dayLabelBefore(_night, 21)!},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    dir = await Directory.systemTemp.createTemp('plus_layout_');
    LocalDb.dbName = p.join(dir.path, 'plus_screens_layout_test.db');
    await LocalDb.putJournalFieldDef(const JournalFieldSpec(
      key: 'meditation',
      label: 'Zehn Minuten Meditation vor dem Schlafengehen',
      kind: JournalFieldKind.rating,
      unit: '',
      max: 1,
      step: 1,
      custom: true,
    ));
    await LocalDb.putJournalMetrics(
        _night, {'meditation': const JournalMetricValue(1)});
    await NightLog.save(_night, _entry);
  });
  tearDownAll(() async {
    await LocalDb.close();
    // Windows can still hold a just-closed SQLite file for a moment.
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({
      WakeSettings.kEnabled: true,
      WakeSettings.kBackupMin: 5,
      SyncSchedule.kNightPause: true,
      SmartWakeNeed.kEnabled: true,
      AlarmSkip.kSkippedEpoch: now.millisecondsSinceEpoch ~/ 1000 - 3600,
    });
    await Prefs.reload();
    SmartWakeNeed.last.value = SmartWakeNeedCheck(
      at: now,
      gate: SmartWakeNeedGate.notMet,
      needMin: 455,
      sleptSec: 6 * 3600,
    );
    BandTimers.debugSupported = true;
    int inMin(int m) => now.add(Duration(minutes: m)).millisecondsSinceEpoch;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('openstrap/band_timer'),
            (call) async {
      if (call.method != 'state') return null;
      return {
        'routines': [
          {'id': 'a', 'name': 'Tee, erst kurz und dann noch einmal länger ziehen lassen', 'steps': [300, 660, 5400], 'strength': 'double'},
          {'id': 'b', 'name': 'Wäsche', 'steps': [3600], 'strength': 'alarm'},
        ],
        'runs': [
          {'id': 'r', 'routine': 'a', 'name': 'Tee, erst kurz und dann noch einmal länger ziehen lassen', 'strength': 'double', 'started': inMin(-1), 'total': 3, 'at': [inMin(4), inMin(89)]},
        ],
        'tiles': {'1': 'b', '2': 'a'},
        'canAddTile': true,
        'canPin': true,
      };
    });
    await BandTimers.refresh();
  });
  tearDown(() {
    BandTimers.debugSupported = false;
    SmartWakeNeed.last.value = null;
  });

  Widget card(Widget child) => Scaffold(
        body: SingleChildScrollView(
          child: Padding(padding: const EdgeInsets.all(S.x4), child: child),
        ),
      );

  final posted = DateTime(2026, 12, 3, 14, 2);
  final asleep = formatClockOf(DateTime(2026, 12, 16, 23, 20));
  // Each with something of its own to show, so an empty one does not pass.
  const habit = 'Zehn Minuten Meditation vor dem Schlafengehen';
  final screens = <String, (Widget Function(), Pattern)>{
    'timers': (() => const BandTimersScreen(), 'Wäsche'),
    'timers on Today': (() => card(const BandTimerHomeSection()), 'Wäsche'),
    'a routine': (
      () => RoutineEditor(routine: BandTimers.routine('a')),
      '5, 11, 90'
    ),
    'a new routine': (() => const RoutineEditor(), '5, 11'),
    'sync schedule': (() => const SyncScheduleScreen(), '90 min'),
    'alarm': (() => card(const WakeGuardSettings()), '7:35 h'),
    'ringing alarm': (
      () => WakeRingingScreen(now: DateTime(2026, 12, 23, 7, 2), onStop: () {}),
      RegExp('7:02')
    ),
    'quiet band': (
      () => card(RelayNightSettings(
          last: RelayOutcome('com.example.a_messenger_with_a_long_name',
              posted, RelayVerdict.quietHours))),
      formatClockOf(posted)
    ),
    'effects': (() => ActionEffectsScreen(data: _effects()), habit),
    'mood overview': (
      () => MoodOverview(today: _night, byDay: _moods),
      RegExp('Logged on|eingetragen')
    ),
    'habit streak': (() => HabitStreakScreen(_streak), habit),
    'check-in': (() => card(const DayCheckIn()), habit),
    'check-in on a past day': (
      () => card(const DayCheckIn(day: _night)),
      habit
    ),
    'night': (() => card(NightTimelineCard(_hypnogram, day: _night)), asleep),
    'night being analysed': (
      () => card(NightTimelineCard(_hypnogram, day: _beingAnalysed)),
      RegExp('in the background|im Hintergrund')
    ),
    'night not analysed': (
      () => card(NightTimelineCard(_hypnogram, day: _notAnalysed)),
      RegExp('Try again|Erneut versuchen')
    ),
    'night editor': (
      () => NightEditScreen(day: _night, initial: _entry, hasRecord: true),
      asleep
    ),
    'stress explained': (
      () => card(const StressExplained()),
      RegExp('What this number means|Was die Zahl bedeutet')
    ),
  };

  Future<void> show(
      WidgetTester t, Widget screen, String language, double scale) async {
    final app = _App()
      ..repo = LocalRepositoryImpl(getProfileMap: () => const {});
    addTearDown(app.dispose);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        key: UniqueKey(),
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: screen,
      ),
    ));
    // The cards that read the database.
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty && i > 3) {
        break;
      }
    }
  }

  for (final language in ['en', 'de']) {
    for (final scale in const [1.0, 1.4, 2.0, 3.0, 3.1]) {
      testWidgets('$language at ${scale}x: nothing overflows, 44 pt to tap',
          (t) async {
        t.view.physicalSize = const Size(390 * 3, 6000 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final broke = <String>[];
        for (final e in screens.entries) {
          final previous = FlutterError.onError;
          FlutterError.onError =
              (d) => broke.add('${e.key}: ${d.exceptionAsString()}');
          await show(t, e.value.$1(), language, scale);
          FlutterError.onError = previous;
          expect(find.textContaining(e.value.$2), findsWidgets,
              reason: '${e.key} is not filled');
          for (final w in t.widgetList<Pressable>(find.byType(Pressable))) {
            if (w.onTap == null) continue;
            final s = t.getSize(find.byWidget(w));
            if (s.height < S.tap || s.width < S.tap) {
              broke.add('${e.key} · ${w.semanticLabel ?? 'unlabelled'} '
                  'is ${s.width} × ${s.height}');
            }
          }
        }
        await t.pumpWidget(const SizedBox());
        expect(broke, isEmpty, reason: broke.join('\n'));
      });
    }
  }

  testWidgets('the chosen day fills its half of the switch', (t) async {
    await show(t, card(const DayCheckIn()), 'de', 1);
    final half = find.ancestor(
        of: find.text('Heute'), matching: find.byType(AnimatedContainer));
    final both = find.ancestor(of: half, matching: find.byType(Row));
    expect(t.getSize(half).width, closeTo(t.getSize(both.first).width / 2, 1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an outcome keeps its whole name, and one day is one day',
      (t) async {
    t.view.physicalSize = const Size(390 * 3, 3000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await show(t, ActionEffectsScreen(data: _effects()), 'de', 1);
    // Not "Schlafqualität (gef…", which could be the measured one.
    final name = find.text('Schlafqualität (gefühlt)');
    expect(name, findsWidgets);
    expect(t.renderObject<RenderParagraph>(name.first).didExceedMaxLines,
        isFalse);
    expect(find.textContaining('Sauna · 1 Tag mit'), findsOneWidget);
    // 20 seconds more deep sleep, shown in whole minutes, is no gain.
    expect(find.textContaining('±0 min'), findsWidgets);
    expect(find.textContaining('+0 min'), findsNothing);
  });

  testWidgets('a screen reader hears what is ticked and what is chosen',
      (t) async {
    final handle = t.ensureSemantics();
    SemanticsNode node(String text) => t.getSemantics(find.text(text).first);
    const habit = 'Zehn Minuten Meditation vor dem Schlafengehen';

    await show(t, card(const DayCheckIn()), 'de', 1);
    expect(node(habit), isSemantics(hasCheckedState: true, isChecked: false));
    expect(node('Heute'), isSemantics(isButton: true, isSelected: true));
    expect(node('Gestern'), isSemantics(isButton: true, isSelected: false));

    await show(t, card(const DayCheckIn(day: _night)), 'de', 1);
    expect(node(habit), isSemantics(hasCheckedState: true, isChecked: true));

    await show(t, RoutineEditor(routine: BandTimers.routine('a')), 'de', 1);
    expect(node('Doppelt'), isSemantics(isSelected: true));
    expect(node('Kurz'), isSemantics(isSelected: false));
    expect(node('Kachel 2'), isSemantics(isSelected: true));
    expect(node('Keine'), isSemantics(isSelected: false));
    await t.pumpWidget(const SizedBox());
    handle.dispose();
  });
}

// Fork: the bedtime was counted back from the usual wake-up time and never
// looked at the alarm, so it did not fit the sleep need named beside it. It ends
// with the coming alarm now where one is set, and the screens say what it is for.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ai/ai_prefs.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/alarm_bedtime.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/sync_schedule.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/bundled_fonts.dart';

/// A need of 9:40 and half an hour awake in bed before the usual 10:03.
const _bed = 23 * 60 + 52, _wake = 10 * 60 + 3, _inBed = 611;

AlarmItem _alarm(int hour, [int minute = 0, int days = kAlarmEveryDayMask]) =>
    AlarmItem(id: '$hour:$minute', hour: hour, minute: minute, weekdaysMask: days);

NightPlan _plan(DateTime now, List<AlarmItem> alarms) => planNight(
    bedMin: _bed,
    wakeMin: _wake,
    now: now,
    alarmAfter: (t) => nextAlarmHit(alarms, t)?.at);

int _min(int h, [int m = 0]) => h * 60 + m;

Map<String, dynamic> _rollup() => {
      'algo_version': kAlgoVersion,
      'built_for_day': todayLabel(),
      'sleep_coach': {
        'need': {
          'value': {'need_sec': 580 * 60},
          'confidence': .7,
        },
        'bedtime': {
          'value': {'bedtime_min_of_day': _bed + .4},
          'confidence': .6,
        },
        'wake': {
          'value': {'wake_min_of_day': _wake + .4},
          'confidence': .55,
        },
      },
    };

/// A day with nothing but its plan.
class _Plan extends LocalRepository {
  _Plan(this.insights);
  final Map<String, dynamic> insights;

  @override
  Future<Map<String, dynamic>> getInsights() async => insights;
  @override
  Future<Map<String, dynamic>> getDayStress(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getChart(String metric,
          {int? from, int? to, Set<String> signals = const {}}) async =>
      const {};
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String day) async =>
      const {};
  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => SyncSchedule.alarmAfter = null);

  group('the night ends', () {
    // A Wednesday.
    final evening = DateTime(2026, 12, 30, 20);

    test('with the alarm of its morning', () {
      final plan = _plan(evening, [_alarm(9)]);
      expect(plan, (bedMin: _min(22, 49), wakeMin: _min(9), byAlarm: true));
    });

    test('at the usual time without one', () {
      const usual = (bedMin: _bed, wakeMin: _wake, byAlarm: false);
      expect(_plan(evening, const []), usual);
      // Only on Saturdays.
      expect(_plan(evening, [_alarm(9, 0, 1 << 5)]), usual);
      expect(_plan(evening, [_alarm(9).copyWith(enabled: false)]), usual);
    });

    test('the same way through the whole evening and night', () {
      final alarms = [_alarm(9)];
      for (final now in [
        DateTime(2026, 12, 30, 11),
        DateTime(2026, 12, 30, 22, 55),
        DateTime(2026, 12, 31, 0, 30),
        DateTime(2026, 12, 31, 4),
      ]) {
        expect(_plan(now, alarms).bedMin, _min(22, 49), reason: '$now');
      }
    });

    test('and in the morning it is about the next one', () {
      // Thursday's nine o'clock is still ahead at eight, but that night is over.
      final thursday = [_alarm(9, 0, 1 << 3)];
      expect(_plan(DateTime(2026, 12, 31, 4), thursday).byAlarm, isTrue);
      expect(_plan(DateTime(2026, 12, 31, 8), thursday).byAlarm, isFalse);
      final friday = [...thursday, _alarm(7, 30, 1 << 4)];
      expect(_plan(DateTime(2026, 12, 31, 8), friday).wakeMin, _min(7, 30));
    });

    test('early for a flight, late for a lie-in, never for an afternoon', () {
      expect(_plan(evening, [_alarm(5)]).bedMin, _min(18, 49));
      expect(_plan(evening, [_alarm(11, 30)]).bedMin, _min(1, 19));
      expect(_plan(evening, [_alarm(14)]).byAlarm, isFalse);
      // A reminder at night does not end it, the alarm after it does.
      expect(_plan(evening, [_alarm(1), _alarm(9)]).wakeMin, _min(9));
      // The first of two is the one to get up for.
      expect(_plan(evening, [_alarm(9, 30), _alarm(8)]).wakeMin, _min(8));
    });

    test('for someone who sleeps by day', () {
      final plan = planNight(
          bedMin: _min(8),
          wakeMin: _min(16),
          now: DateTime(2026, 12, 30, 2),
          alarmAfter: (t) => nextAlarmHit([_alarm(15)], t)?.at);
      expect(plan, (bedMin: _min(7), wakeMin: _min(15), byAlarm: true));
    });

    test('after as many hours in bed on the night the clocks change', () {
      // In a zone without the change this is any other night.
      for (final day in [DateTime(2026, 3, 29), DateTime(2026, 10, 25)]) {
        final at = DateTime(day.year, day.month, day.day, 9);
        final bed = at.subtract(const Duration(minutes: _inBed));
        final plan =
            _plan(DateTime(day.year, day.month, day.day - 1, 20), [_alarm(9)]);
        expect(plan.bedMin, bed.hour * 60 + bed.minute, reason: '$day');
      }
    });
  });

  group('the stored plan', () {
    final evening = DateTime(2026, 12, 30, 20);

    test('is not written to', () {
      SyncSchedule.alarmAfter = (t) => nextAlarmHit([_alarm(9)], t)?.at;
      final cd = _rollup();
      final before = jsonEncode(cd);
      final served = withNextAlarm(cd, now: evening);
      expect(jsonEncode(cd), before);
      expect(served['sleep_coach']['bedtime'],
          {'value': {'bedtime_min_of_day': _min(22, 49)}, 'confidence': .6});
      expect(served['sleep_coach']['need'], cd['sleep_coach']['need']);
      expect(wakeTargetOf(served['sleep_coach']), (min: _min(9), byAlarm: true));
    });

    test('is served as it is without an alarm, or without a plan', () {
      final cd = _rollup();
      expect(withNextAlarm(cd, now: evening), same(cd));
      expect(wakeTargetOf(cd['sleep_coach']), (min: _wake, byAlarm: false));
      SyncSchedule.alarmAfter = (t) => nextAlarmHit([_alarm(9)], t)?.at;
      for (final none in <Map<String, dynamic>>[
        {},
        {'sleep_coach': null},
        {'sleep_coach': {'need': {'value': null}}},
        {
          'sleep_coach': {
            'bedtime': {'value': null, 'note': 'need_input:name=wake_time'},
            'wake': {'value': null},
          },
        },
      ]) {
        expect(withNextAlarm(none, now: evening), same(none));
      }
      expect(wakeTargetOf(null), isNull);
    });
  });

  group('in the app', () {
    late String path;
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'plus_alarm_bedtime_test.db';
      path = p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName);
      await databaseFactory.deleteDatabase(path);
    });
    tearDownAll(() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(path);
    });

    test('the plan and the reminders follow an alarm that is set', () async {
      SharedPreferences.setMockInitialValues({});
      await LocalDb.putBaseline('crossday', jsonEncode(_rollup()));
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      // As AppState wires it at the start.
      SyncSchedule.alarmAfter = (t) => nextAlarmHit(app.alarms, t)?.at;
      final repo = LocalRepositoryImpl(getProfileMap: () => const {});

      Future<num> served() async => (await repo.getInsights())['sleep_coach']
          ['bedtime']['value']['bedtime_min_of_day'] as num;
      const lead = AiPrefs.eveningBedtimeLeadMin;
      const nine = (min: 9 * 60, byAlarm: true);
      expect(await served(), closeTo(_bed, 1));
      expect(await app.eveningSlotMin(), _bed - lead);

      // Whatever the time is now, nine is before the next usual wake-up.
      final revision = app.insightsRevision;
      final before = revision.value;
      await app.saveAlarm(_alarm(9));
      app.wakeSettingsChanged();
      expect(revision.value, greaterThan(before), reason: 'Today reads again');
      expect(await served(), _min(22, 49));
      expect(await app.eveningSlotMin(), _min(22, 49) - lead);
      final today = await HomeData.load(repo);
      expect((today.bedtime.value, today.wakeTarget), (_min(22, 49), nine));
      final sleep = await SleepData.load(repo);
      expect((sleep.bedtime.value, sleep.wakeTarget), (_min(22, 49), nine));

      final settled = revision.value;
      app.wakeSettingsChanged();
      expect(revision.value, settled, reason: 'nothing changed');

      await app.toggleAlarm('9:0', false);
      app.wakeSettingsChanged();
      expect(revision.value, greaterThan(settled));
      expect(await served(), closeTo(_bed, 1));
    });

    for (final (lang, usual, alarm) in [
      ('en', 'Target wake', 'Alarm'),
      ('de', 'Empfohlene Aufstehzeit', 'Wecker'),
    ]) {
      testWidgets('the sleep plan names the row for it ($lang)', (t) async {
        t.view.physicalSize = const Size(390 * 3, 3000 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        Future<void> plan(int min) async {
          final app = AppState.forTesting()
            ..repo = _Plan(withNextAlarm(_rollup()));
          addTearDown(app.dispose);
          await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
            key: UniqueKey(),
            value: app,
            child: MaterialApp(
              locale: Locale(lang),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildTheme(Brightness.light),
              home: Scaffold(
                  body: ListView(
                      children: const [WellnessScreen(sleepPlanOnly: true)])),
            ),
          ));
          // The page reads the real database.
          for (var i = 0; i < 80 && find.text(clock(min)).evaluate().isEmpty; i++) {
            await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 25)));
            await t.pump(const Duration(milliseconds: 50));
          }
          expect(find.text(clock(min)), findsOneWidget);
        }

        await plan(_wake);
        expect(find.text(usual), findsOneWidget);
        expect(find.text(alarm), findsNothing);
        SyncSchedule.alarmAfter = (t) => nextAlarmHit([_alarm(9)], t)?.at;
        await plan(_min(9));
        expect(find.text(alarm), findsOneWidget);
        expect(find.text(usual), findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      });
    }
  });

  group('on screen', () {
    // The real letters: a row that runs over fails the test.
    setUpAll(loadFonts);

    Future<void> pump(WidgetTester t, Widget page, String lang,
        {double scale = 1}) async {
      t.view.physicalSize = const Size(360 * 3, 9000 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: MaterialApp(
          key: UniqueKey(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(Brightness.light),
          home: page,
        ),
      ));
      await t.pumpAndSettle();
    }

    const need = Metric(value: 580, unit: 'min', confidence: .7);
    const alarm = (min: 9 * 60, byAlarm: true);
    const usual = (min: _wake, byAlarm: false);

    for (final (lang, forAlarm, forUsual) in [
      (
        'en',
        'Tonight, for your ${clock(540)} alarm',
        'Tonight, for your usual wake-up at ${clock(_wake)}'
      ),
      (
        'de',
        'Heute Nacht, für deinen Wecker um ${clock(540)}',
        'Heute Nacht, für deine übliche Aufwachzeit ${clock(_wake)}'
      ),
    ]) {
      testWidgets('Today names the wake-up ($lang)', (t) async {
        Future<void> today(Metric bed, WakeTarget to, {double scale = 1}) => pump(
            t,
            Scaffold(
                body: HomeScreen(
                    hour: 20,
                    data: HomeData(
                        dayId: todayLabel(),
                        readiness: const Metric(value: 70, confidence: .8),
                        sleepMin: const Metric(value: 440, confidence: .8),
                        strain: const Metric(value: 8, confidence: .8),
                        sleepNeedMin: need,
                        bedtime: bed,
                        wakeTarget: to))),
            lang,
            scale: scale);
        const bed = Metric(value: 1369, confidence: .6);
        for (final scale in [1.0, 1.15, 1.3, 2.0]) {
          await today(bed, alarm, scale: scale);
          expect(find.text(forAlarm), findsOneWidget);
          expect(find.textContaining(clock(1369)), findsOneWidget);
        }
        await today(bed, usual);
        expect(find.text(forUsual), findsOneWidget);
        // A need without a bedtime names no wake-up either.
        await today(Metric.empty, usual);
        expect(find.text(lang == 'en' ? 'Tonight' : 'Heute Nacht'),
            findsOneWidget);
      });
    }

    for (final (lang, forAlarm, forUsual, bare) in [
      (
        'en',
        'Counted back from your alarm at ${clock(540)}, with the 31m you are '
            'usually awake in bed.',
        'Counted back from ${clock(_wake)}, when you usually wake up, with the '
            '31m you are usually awake in bed.',
        'Counted back from your alarm at ${clock(540)}.'
      ),
      (
        'de',
        'Zurückgerechnet von deinem Wecker um ${clock(540)}, mit den 31m, die '
            'du im Bett meist wach bist.',
        'Zurückgerechnet von ${clock(_wake)}, deiner üblichen Aufwachzeit, mit '
            'den 31m, die du im Bett meist wach bist.',
        'Zurückgerechnet von deinem Wecker um ${clock(540)}.'
      ),
    ]) {
      testWidgets('Sleep adds it up ($lang)', (t) async {
        Future<void> sleep(Metric need, int bed, WakeTarget to) => pump(
            t,
            SleepDetail(
                data: SleepData(
                    day: todayLabel(),
                    night: const {'duration_min': 440, 'in_bed_min': 470},
                    need: need,
                    bedtime: Metric(value: bed, confidence: .6),
                    wakeTarget: to)),
            lang);
        await sleep(need, 1369, alarm);
        expect(find.text(clock(1369)), findsOneWidget);
        expect(find.text(forAlarm), findsOneWidget);
        await sleep(need, _bed, usual);
        expect(find.text(forUsual), findsOneWidget);
        await sleep(Metric.empty, 1369, alarm);
        expect(find.text(bare), findsOneWidget);
      });
    }
  });
}

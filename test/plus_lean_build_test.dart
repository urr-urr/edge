// Fork: a build with --dart-define=EDGE_LEAN=true leaves out everything a
// language model writes (the coach, briefings, the journal chat, the ECG
// reading) and the links to the community. Any other build keeps all of it.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ai/ai_prefs.dart';
import 'package:openstrap_edge/ai/reminder_plan.dart';
import 'package:openstrap_edge/app.dart' show screenForRoute;
import 'package:openstrap_edge/ble/adapters/_registry.dart';
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/ecg/ecg_models.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/notify/tap_router.dart';
import 'package:openstrap_edge/state/lean_build.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/vitals_only.dart';
import 'package:openstrap_edge/ui2/guides/guide_catalogue.dart';
import 'package:openstrap_edge/ui2/guides/guide_coach_setup.dart';
import 'package:openstrap_edge/ui2/pairing/pair_help.dart';
import 'package:openstrap_edge/ui2/profile/connected_apps.dart';
import 'package:openstrap_edge/ui2/profile/data.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart';
import 'package:openstrap_edge/ui2/profile/settings_search.dart';
import 'package:openstrap_edge/ui2/screens/ecg.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:openstrap_edge/ui2/screens/journal_compose.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import 'support/settings_pages.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _de = lookupAppLocalizations(const Locale('de'));

Metric _m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);

final _day = HomeData(
  dayId: '2026-11-20',
  readiness: _m(70),
  rhr: _m(54),
  hrv: _m(60),
  sleepMin: _m(450),
  sleepNeedMin: _m(480),
  strain: _m(8),
  strainTarget: const {'value': 10, 'low': 8, 'high': 12},
  steps: _m(8000),
  calories: _m(400),
);

/// Every word on the page, the ones a screen reader says included.
List<String> _words(WidgetTester t) => [
      for (final w in t.allWidgets) ...[
        if (w is Text) w.data ?? w.textSpan?.toPlainText() ?? '',
        if (w is RichText) w.text.toPlainText(),
        if (w is Pressable) w.semanticLabel ?? '',
        if (w is Semantics) w.properties.label ?? '',
      ],
    ];

/// What the coach's button at the top is called while none is set up.
const _coach = 'Set up the coach';

final _ai = RegExp(
    r'\b(AI|KI|LLM|ChatGPT|OpenAI|Ollama|[Cc]oach\w*|[Bb]riefing\w*)\b');
final _community =
    RegExp(r'\b(Discord|Reddit|GitHub|Sponsor\w*|Community)\b');

void main() {
  useSettingsPhone('plus_lean_build');

  /// Runs [body] on the full app and again on the lean one.
  void both(String name, Future<void> Function(WidgetTester t, bool lean) body) {
    for (final lean in [false, true]) {
      testWidgets('$name (${lean ? 'lean' : 'full'})', (t) async {
        LeanBuild.debugOverride = lean;
        await body(t, lean);
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  Matcher unless(bool lean) => lean ? findsNothing : findsOneWidget;

  test('only a build that asks for it is lean, and GitHub never asks', () {
    expect(LeanBuild.on, isFalse);
    for (final f in Directory('.github/workflows').listSync()) {
      expect((f as File).readAsStringSync(), isNot(contains('EDGE_LEAN')),
          reason: f.path);
    }
  });

  group('Today', () {
    Future<void> today(WidgetTester t, HomeData d) =>
        show(t, Scaffold(body: HomeScreen(data: d, hour: 9)), height: 6000);

    both('no briefing and no coach, the plan stays', (t, lean) async {
      await today(t, _day);
      await settle(t, ms: 300);
      expect(find.text('Briefing'), unless(lean));
      expect(_words(t), lean ? isNot(contains(_coach)) : contains(_coach));
      expect(find.byKey(const ValueKey('home-plan')), findsOneWidget);
      expect(find.text('Breakdown of your day'), findsOneWidget);
      if (lean) expect(_words(t).where(_ai.hasMatch), isEmpty);
    });

    both('nor with Vitals only', (t, lean) async {
      VitalsOnlyMode.instance.set(true);
      addTearDown(() => VitalsOnlyMode.instance.set(false));
      await today(t, _day);
      await settle(t, ms: 300);
      expect(find.text('Briefing'), unless(lean));
      expect(_words(t), lean ? isNot(contains(_coach)) : contains(_coach));
      if (lean) expect(_words(t).where(_ai.hasMatch), isEmpty);
    });

    both('nor before the first night', (t, lean) async {
      await today(t, const HomeData(dayId: '2026-11-20'));
      await settle(t, ms: 300);
      expect(_words(t), lean ? isNot(contains(_coach)) : contains(_coach));
      if (lean) expect(_words(t).where(_ai.hasMatch), isEmpty);
    });

    both('no invitation to Discord or to sponsor', (t, lean) async {
      // Developer mode shows both whatever was tapped away before.
      Prefs.setBool(Prefs.devMode, true);
      await show(t, const Scaffold(body: CommunityNudge()));
      await t.pump();
      expect(find.text('Join Discord'), unless(lean));
      expect(find.text('Support the project'), unless(lean));
    });
  });

  group('settings', () {
    Future<Set<String>> named(WidgetTester t, Widget page, bool lean) async {
      LeanBuild.debugOverride = lean;
      await show(t, page, height: 9000);
      await settle(t);
      return rows(t).toSet();
    }

    testWidgets('Profile only loses the coach and its community rows',
        (t) async {
      const page = ProfileHomeView(version: '', stats: ProfileStats());
      final full = await named(t, page, false);
      expect(find.text('Community'), findsOneWidget);
      final lean = await named(t, page, true);
      expect(find.text('Community'), findsNothing);
      expect(full.difference(lean),
          {'Coach', 'GitHub', 'Reddit', 'Discord', 'Sponsor'});
      expect(lean.difference(full), isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets("Connections only lose the coach's calendar", (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final full = await named(t, const ConnectedApps(), false);
        final lean = await named(t, const ConnectedApps(), true);
        expect(full.difference(lean), {'Calendar'});
        expect(lean.difference(full), isEmpty);
        // The weather still has its reason, and its source is still named.
        final weather = t.widget<SetRow>(find.byWidgetPredicate(
            (w) => w is SetRow && w.title == 'Weather and air'));
        expect(weather.sub, contains('Open-Meteo.com'));
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    for (final lang in ['en', 'de']) {
      final l = lang == 'en' ? _en : _de;

      test('the search does not find them either ($lang)', () {
        for (final q in [
          'coach', 'briefing', 'discord', 'reddit', 'sponsor', 'github',
          'community', 'ollama', 'chatgpt', //
        ]) {
          LeanBuild.debugOverride = false;
          expect(SettingsFinder(l).find(q, const SettingsFacts()), isNotEmpty,
              reason: q);
          LeanBuild.debugOverride = true;
          expect(SettingsFinder(l).find(q, const SettingsFacts()), isEmpty,
              reason: q);
        }
      });

      LeanBuild.debugOverride = true;
      final index = settingsIndex;
      LeanBuild.debugOverride = null;
      final pages = <String, Widget Function()>{
        'Profile': () =>
            const ProfileHomeView(version: '', stats: ProfileStats()),
        for (final e in index)
          if (e.page != null &&
              e.when?.call(const SettingsFacts(developer: true)) != false)
            e.page!.road(l): e.page!.open,
        for (final s in DataSection.values)
          'Data: ${s.name}': () => DataScreen(section: s),
      };
      for (final MapEntry(key: name, value: page) in pages.entries) {
        testWidgets('no word of them is left on "$name" ($lang)', (t) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          LeanBuild.debugOverride = true;
          try {
            await show(t, page(), lang: lang, height: 9000);
            await settle(t);
            final words = _words(t);
            expect(words, isNotEmpty);
            expect(
                words.where((w) =>
                    // How to be reached about a report: not an invitation.
                    w != l.reportContactHint &&
                    (_ai.hasMatch(w) || _community.hasMatch(w))),
                isEmpty);
            await t.pumpWidget(const SizedBox());
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
  });

  group('elsewhere', () {
    both('an ECG keeps its PDF and loses the reading by a model',
        (t, lean) async {
      await show(
          t,
          EcgDetailScreen(
              data: EcgDetailData(
                  reading: const EcgReading(
                    id: 'ecg_1',
                    deviceId: '',
                    wrist: EcgWrist.left,
                    startTs: 1787823754,
                    endTs: 1787823784,
                    strapTerminalTs: 1787823784,
                    strapTerminalSubsec: 0,
                    resultCode: 1,
                    category: EcgCategory.sinusRhythm,
                    avgHr: 77,
                    quality: 3,
                    unreadableMask: 0,
                    interruptions: 0,
                    sampleCount: 0,
                    minUv: -150,
                    maxUv: 149,
                    rmsUv: 86.6,
                    missingSegments: 0,
                    status: EcgReadingStatus.completed,
                    notes: null,
                    createdAt: 1787823784000,
                  ),
                  packets: const [])),
          height: 4000);
      await settle(t, ms: 300);
      expect(find.text('Analyze now'), lean ? findsNothing : findsWidgets);
      expect(find.text('Share as PDF for your doctor'), findsOneWidget);
      if (lean) expect(_words(t).where(_ai.hasMatch), isEmpty);
    });

    both('the pairing help keeps its steps and loses Discord',
        (t, lean) async {
      await show(
          t,
          Scaffold(
              body: SingleChildScrollView(
                  child: TroubleConnectingCard(entries: [kWhoopGen4]))));
      await t.pump();
      expect(find.text('Ask on Discord'), unless(lean));
      expect(find.byKey(ValueKey('trouble-link-${kWhoopGen4.id}')),
          findsOneWidget);
    });

    test('Help loses the guide to the coach, nothing else', () {
      final full = [for (final e in kGuideCatalogue) e.guide.id];
      LeanBuild.debugOverride = true;
      final lean = [for (final e in kGuideCatalogue) e.guide.id];
      expect(full, contains(coachSetupGuide.id));
      expect(lean, [...full]..remove(coachSetupGuide.id));
    });
  });

  // Updating from a full build keeps a key, a provider or an armed
  // notification from before. None of them may still do anything.
  group('a coach set up before', () {
    Future<CoachConfig> saved() async {
      final cfg = CoachConfig();
      await cfg.save(
          baseUrl: 'http://localhost:11434/v1', apiKey: null, model: 'm');
      return cfg;
    }

    test('is no longer asked anything', () async {
      final cfg = await saved();
      expect(cfg.configured, isTrue);
      expect(aiRemindersConfigured(cfg), isTrue);
      LeanBuild.debugOverride = true;
      expect(cfg.configured, isFalse);
      expect(cfg.keyUnreadable, isFalse);
      expect(cfg.remindersConfigured, isFalse);
      expect(aiRemindersConfigured(cfg), isFalse);
    });

    test('announces no briefing; the journal reminder stays', () async {
      final cfg = await saved();
      List<int> ids() => [
            for (final s in aiReminderPlan(const AiPrefs(),
                remindersEnabled: true,
                aiConfigured: aiRemindersConfigured(cfg),
                lastNightDataReady: true,
                journalDoneToday: false,
                sweepHeadline: 'Your resting heart rate is up.'))
              s.id,
          ];
      final full = ids();
      expect(full, hasLength(3));
      LeanBuild.debugOverride = true;
      expect(ids(), [full.last]);
    });

    test('its notification from before opens Today', () {
      for (final r in [kRouteAiMorning, kRouteAiEvening]) {
        expect(screenForRoute(r), isNotNull);
        LeanBuild.debugOverride = true;
        expect(screenForRoute(r), isNull);
        LeanBuild.debugOverride = null;
      }
      LeanBuild.debugOverride = true;
      expect(screenForRoute(kRouteJournalCompose), isNotNull);
    });

    both('offers no chat in the journal', (t, lean) async {
      final cfg = (await t.runAsync(saved))!;
      LeanBuild.debugOverride = lean;
      await show(
          t,
          ChangeNotifierProvider<CoachConfig>.value(
              value: cfg,
              child: const Scaffold(body: JournalCompose(date: '2026-11-20'))),
          height: 4000);
      await settle(t);
      expect(find.text('Talk it through with AI'), unless(lean));
    });
  });
}

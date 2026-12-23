// Fork: a night without a breathing rate or a temperature says why, in words a
// person can use and in the app's language. The breathing reasons are the notes
// the estimator really writes, produced here by giving it such a night, so a
// reworded note in a newer analytics version fails this test instead of
// reaching the screen as it is.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/l10n/presentation_text.dart';
import 'package:openstrap_edge/models/metric.dart' show whyFromNote;
import 'package:openstrap_edge/models/plain_reason.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

const _day = '2026-12-17';

/// Three hours of beats at [hr] bpm. [rsa] ms of breathing at [br] br/min on
/// top of [noise] ms at random.
({List<double> nn, List<double> t}) _beats(double hr,
    {double br = 15, double rsa = 40, double noise = 8, bool gappy = false}) {
  final r = math.Random(7);
  final nn = <double>[], t = <double>[];
  for (var ms = 0.0; ms < 3 * 3600000;) {
    final v = 60000 / hr +
        rsa * math.sin(2 * math.pi * br / 60 * ms / 1000) +
        noise * (r.nextDouble() * 2 - 1);
    ms += v;
    if (gappy && (ms ~/ 60000) % 2 == 0) continue;
    nn.add(v);
    t.add(ms);
  }
  return (nn: nn, t: t);
}

String _note(({List<double> nn, List<double> t}) b, {double artifact = .02}) {
  final m = rsaRespRate(b.nn, b.t, artifactFraction: artifact);
  expect(m.present, isFalse, reason: 'this night has a rate');
  return m.note!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every reason the estimator gives reads as a plain sentence', () async {
    final de = await AppLocalizations.delegate.load(const Locale('de'));
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    final broken = _beats(60);
    broken.t[900] = 5;
    final notes = {
      'a slow heart': (_note(_beats(9)), 'too slowly'),
      'fast breathing under a slow heart':
          (_note(_beats(40, br: 22)), 'too slowly'),
      'misread beats': (_note(_beats(60), artifact: .5), 'missed or misread'),
      'holes': (_note(_beats(60, gappy: true)), 'missed or misread'),
      'a handful of beats': (
        rsaRespRate(const [900, 910], const [900, 1810], artifactFraction: 0)
            .note!,
        'missed or misread'
      ),
      'no breathing': (_note(_beats(60, rsa: 0, noise: 40)), 'did not agree'),
      'wrong times': (_note(broken), 'wrong times'),
    };
    for (final e in notes.entries) {
      final (note, expected) = e.value;
      final why = whyFromNote(note)!;
      expect(why, contains(expected), reason: '${e.key}: $note');
      expect(why, isNot(contains('sub-windows')), reason: e.key);
      expect(presentationText(en, why), why);
      final german = presentationText(de, why);
      expect(german, isNot(why), reason: '${e.key} has no German');
      expect(german, plainReasonDe(why));
    }
  });

  test('the temperature reasons have both languages', () async {
    final de = await AppLocalizations.delegate.load(const Locale('de'));
    for (final name in [
      'skin_temp',
      'settled_skin_temp',
      'scored_night',
      'resting_hr_range',
    ]) {
      final why = whyFromNote('need_input:name=$name')!;
      expect(presentationText(de, why), isNot(why), reason: name);
    }
  });

  Future<void> vitals(WidgetTester t, VitalsData v,
      {Map<String, dynamic> today = const {}, String language = 'en'}) async {
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      key: UniqueKey(),
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HealthScreen(
            data: HealthData(daysWithData: 9, today: today), vitals: v, tab: 3),
      ),
    ));
    await t.pumpAndSettle();
  }

  VitalsData day({Object? resp, bool night = true}) => VitalsData(
        day: _day,
        days: const [_day, '2026-12-16'],
        wear: const {'worn_min': 1200},
        lungs: {
          'resp': resp,
          'sleep_window': {'start': night ? 1 : null, 'end': night ? 2 : null},
        },
      );
  late final unstable = _note(_beats(60, rsa: 0, noise: 40));

  testWidgets('Vitals names what is missing and why', (t) async {
    await vitals(t, day(resp: {'value': null, 'note': unstable}), today: {
      'skin_temp': {'value': null, 'note': 'need_baseline:have=1,need=3'},
    });
    expect(find.text('No respiratory rate'), findsOneWidget);
    expect(find.textContaining('did not agree on one breathing rate'),
        findsOneWidget);
    expect(find.text('No skin temperature'), findsOneWidget);
    expect(find.text('Need 2 more nights'), findsOneWidget);
    expect(find.textContaining('sub-windows'), findsNothing);
  });

  testWidgets('in German too', (t) async {
    await vitals(t, day(resp: {'value': null, 'note': unstable}),
        today: {
          'skin_temp': {
            'value': null,
            'note': 'need_input:name=settled_skin_temp',
          },
        },
        language: 'de');
    expect(find.textContaining('keine einheitliche Atemfrequenz'),
        findsOneWidget);
    expect(find.textContaining('viel kälter als deine Haut'), findsOneWidget);
  });

  testWidgets('measured values bring no card', (t) async {
    await vitals(t, day(resp: {'value': 14.2, 'confidence': .8}), today: {
      'skin_temp': {'value': .4, 'confidence': .5},
    });
    expect(find.text('14.2'), findsOneWidget);
    expect(find.byType(StatusCard), findsNothing);
  });

  testWidgets('a day without a night says that', (t) async {
    await vitals(t, day(night: false), today: const {
      'skin_temp': {'value': null},
    });
    expect(find.textContaining('no scored night'), findsNWidgets(2));
  });

  testWidgets('a day with nothing at all has one reason', (t) async {
    await vitals(t, const VitalsData(day: _day, days: [_day]), today: const {
      'skin_temp': {'value': null},
    });
    expect(find.byType(StatusCard), findsOneWidget);
  });

  testWidgets("the newest night's temperature is not missed on an older day",
      (t) async {
    await vitals(t, day(resp: {'value': 14.2, 'confidence': .8}), today: {
      'skin_temp': {'value': null, 'note': 'need_input:name=skin_temp'},
    });
    expect(find.text('No skin temperature'), findsOneWidget);
    t.widget<DayNav>(find.byType(DayNav)).onDay('2026-12-16');
    await t.pump();
    expect(find.text('No skin temperature'), findsNothing);
  });
}

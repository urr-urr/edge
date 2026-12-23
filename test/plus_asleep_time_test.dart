// Fork: "Did you fall asleep at your usual time?" compares when you FELL
// ASLEEP. It used to compare where the sleep window starts, which is the same
// thing only on a night the band found by itself: once you enter a night, the
// window starts when you went to bed. That time has its own row, "Did you go to
// bed at your usual time?", and only where you said it. Also pins that the
// clock times under both "Through the night" charts stand centred under the
// points they name.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/night_log.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/sync/bedtime_marks.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

int _at(int day, int h, int m) =>
    DateTime(2026, 12, day, h, m).millisecondsSinceEpoch ~/ 1000;

/// Nothing recorded, which is all it takes to count the screen's reads.
class _NoNight extends LocalRepository {
  int reads = 0;
  @override
  Future<Map<String, dynamic>> getToday() async {
    reads++;
    return const {};
  }

  @override
  Future<List<String>> availableDays() async => const [];
}

/// A stored night: the window, and a first stretch awake before the sleep.
Future<void> _store(String day,
    {required int from, required int asleep, required int to}) {
  final window = {
    'onset_ms': from * 1000,
    'offset_ms': to * 1000,
    'spt_sec': to - from,
  };
  return LocalDb.putDayResult(
    dayId: day,
    algoVersion: kAlgoVersion,
    windowJson: jsonEncode(window),
    payloadJson: jsonEncode({
      'date': day,
      'sleep_source': 'auto',
      'sleep': {
        'window': {'value': window},
        'accounting': {
          'value': {'tst_sec': to - asleep, 'efficiency_pct': 90.0},
          'confidence': .6,
        },
      },
      'series': {
        'hypnogram': [
          if (asleep > from) {'start': from, 'end': asleep, 'stage': 'wake'},
          {'start': asleep, 'end': asleep + 3600, 'stage': 'light'},
          {'start': asleep + 3600, 'end': to, 'stage': 'deep'},
        ],
      },
    }),
  );
}

void main() {
  group('the record', () {
    test('only a night you saved yourself says when you fell asleep', () {
      const tiles = NightRecord(asleep: 100, tileWakes: [(200, 260)]);
      expect(tiles.saidAsleep, isNull);
      expect(const NightRecord(asleep: 100, edited: true).saidAsleep, 100);
      // "In bed" is not it.
      expect(const NightRecord(inBed: 90, edited: true).saidAsleep, isNull);
    });

    test('the first staged sleep, past the wake the night starts with', () {
      expect(
          firstAsleepTs([
            {'t': 10, 'stage': 'wake'},
            {'t': 40, 'stage': 'unobserved'},
            {'t': 70, 'stage': 'rem'},
            {'t': 90, 'stage': 'deep'},
          ]),
          70);
      expect(firstAsleepTs([{'t': 10, 'stage': 'wake'}]), isNull);
      expect(firstAsleepTs(null), isNull);
      expect(firstAsleepTs('—'), isNull);
    });
  });

  group('from the store', () {
    late Directory dir;
    final repo = LocalRepositoryImpl(
        getProfileMap: () => const <String, dynamic>{'age': 34, 'sex': 'male'});

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      dir = await Directory.systemTemp.createTemp('plus_asleep_');
      await databaseFactory.setDatabasesPath(dir.path);
      LocalDb.dbName = p.join(dir.path, 'plus_asleep_time_test.db');
    });
    tearDownAll(() async {
      await LocalDb.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('your entry wins, else the measured time, never the bedtime',
        () async {
      // The 14th: found by the band, awake for its first 8 minutes.
      await _store('2026-12-14',
          from: _at(13, 23, 0), asleep: _at(13, 23, 8), to: _at(14, 7, 0));
      // The 15th: you set the window (bed 22:30) and said 23:40.
      await _store('2026-12-15',
          from: _at(14, 22, 30), asleep: _at(14, 23, 45), to: _at(15, 7, 0));
      await NightLog.save(
          '2026-12-15',
          NightRecord(
              inBed: _at(14, 22, 30), asleep: _at(14, 23, 40), edited: true));
      // The 16th: you set the window and left "fell asleep" to the band.
      await _store('2026-12-16',
          from: _at(15, 22, 0), asleep: _at(15, 23, 20), to: _at(16, 7, 0));
      await NightLog.save('2026-12-16',
          NightRecord(inBed: _at(15, 22, 0), up: _at(16, 7, 0), edited: true));

      final rows = {
        for (final r in await repo.sleepWindows(days: 10)) r['date']: r,
      };
      expect(rows['2026-12-14']!['asleep_ts'], _at(13, 23, 8));
      expect(rows['2026-12-15']!['asleep_ts'], _at(14, 23, 40));
      expect(rows['2026-12-16']!['asleep_ts'], _at(15, 23, 20));
      // The window itself is untouched.
      expect(rows['2026-12-15']!['onset_ts'], _at(14, 22, 30));

      // The night on screen says the same thing.
      for (final e in rows.entries) {
        final n = await repo.getDaySleepV2(e.key as String);
        expect(n['asleep_ts'], e.value['asleep_ts'], reason: '${e.key}');
        expect(n['onset_ts'], e.value['onset_ts'], reason: '${e.key}');
      }
      // And what the screen loads is that history, oldest first, without the
      // night it is compared with.
      final d = await repo.sleepWindows(days: 10, before: '2026-12-16');
      expect([for (final r in d) r['date']], ['2026-12-15', '2026-12-14']);
    });

    test('when you went to bed: your entry, a typed window, the tile',
        () async {
      addTearDown(() => BedtimeMarks.debugMarks = const []);
      BedtimeMarks.debugMarks = [
        for (final (day, h, m) in [(13, 22, 40), (14, 21, 0), (15, 21, 0), (17, 23, 5)])
          DateTime(2026, 12, day, h, m),
      ];
      // The 17th: nobody said anything. The 18th: a window typed on the card
      // above and a tap; what was typed came later. The 19th: an entry that
      // leaves "in bed" open, with the window the editor made of it.
      await _store('2026-12-17',
          from: _at(16, 23, 0), asleep: _at(16, 23, 8), to: _at(17, 7, 0));
      await _store('2026-12-18',
          from: _at(17, 22, 50), asleep: _at(17, 23, 20), to: _at(18, 7, 0));
      await _store('2026-12-19',
          from: _at(18, 23, 30), asleep: _at(18, 23, 30), to: _at(19, 7, 0));
      for (final (day, from, to) in [
        ('2026-12-18', _at(17, 22, 50), _at(18, 7, 0)),
        ('2026-12-19', _at(18, 23, 30), _at(19, 7, 0)),
      ]) {
        await LocalDb.putSleepOverride(
            dayId: day, onsetTs: from, offsetTs: to, source: 'manual');
      }
      await NightLog.save('2026-12-19',
          NightRecord(asleep: _at(18, 23, 30), up: _at(19, 7, 0), edited: true));

      final beds = {
        for (final r in await repo.sleepWindows(days: 10))
          r['date'] as String: r['bed_ts'],
      };
      expect(beds['2026-12-14'], _at(13, 22, 40), reason: 'the tile');
      expect(beds['2026-12-15'], _at(14, 22, 30), reason: 'your entry');
      expect(beds['2026-12-16'], _at(15, 22, 0), reason: 'your entry');
      expect(beds['2026-12-17'], isNull, reason: "the band's start is no bedtime");
      expect(beds['2026-12-18'], _at(17, 22, 50), reason: 'the typed window');
      expect(beds['2026-12-19'], isNull, reason: 'you left it open');
      // "These times are right" confirms the band's window, not a bedtime.
      await LocalDb.putSleepOverride(
          dayId: '2026-12-17',
          onsetTs: _at(16, 23, 0),
          offsetTs: _at(17, 7, 0),
          source: 'confirmed');
      for (final e in beds.entries) {
        expect((await repo.getDaySleepV2(e.key))['bed_ts'], e.value,
            reason: e.key);
      }
    });

    test('a night without stages, or a phone without JSON1, has no time',
        () async {
      await LocalDb.putDayResult(
        dayId: '2026-12-10',
        algoVersion: kAlgoVersion,
        windowJson: jsonEncode({
          'onset_ms': _at(9, 23, 0) * 1000,
          'offset_ms': _at(10, 7, 0) * 1000,
        }),
        payloadJson: 'not json',
      );
      Future<Map<String, dynamic>> night(String day) async =>
          (await repo.sleepWindows(days: 30)).firstWhere((r) => r['date'] == day);
      final plain = await night('2026-12-10');
      expect(plain['asleep_ts'], isNull);
      expect(plain['onset_ts'], _at(9, 23, 0));

      LocalDb.debugJson1 = false;
      addTearDown(() => LocalDb.debugJson1 = null);
      expect((await night('2026-12-14'))['asleep_ts'], isNull);
      // Your own entry needs no JSON1.
      expect((await night('2026-12-15'))['asleep_ts'], _at(14, 23, 40));
    });
  });

  group('on the sleep screen', () {
    // The bundled type, so a time is as wide here as on a phone.
    setUpAll(() async {
      for (final family in const ['Manrope', '.SF Pro Text']) {
        final loader = FontLoader(family);
        for (final f in Directory('assets/fonts/Manrope')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.ttf'))) {
          loader.addFont(f
              .readAsBytes()
              .then((b) => ByteData.sublistView(Uint8List.fromList(b))));
        }
        await loader.load();
      }
    });

    final bed = _at(14, 22, 30), asleep = _at(14, 23, 40), up = _at(15, 7, 10);
    Map<String, dynamic> night({int? asleepTs}) => {
          'duration_min': 420,
          'in_bed_min': (up - bed) ~/ 60,
          'awake_min': 70,
          'efficiency': .86,
          'onset_ts': bed,
          'asleep_ts': ?asleepTs,
          'wake_ts': up,
          'light_min': 250,
          'deep_min': 80,
          'rem_min': 90,
          'hypnogram': [
            {'t': bed, 'stage': 'wake'},
            {'t': asleep, 'stage': 'light'},
            {'t': asleep + 7200, 'stage': 'deep'},
            {'t': asleep + 14400, 'stage': 'rem'},
            {'t': up, 'stage': 'rem'},
          ],
        };

    Future<void> pump(WidgetTester t, SleepData d,
        {double width = 411, double scale = 1, String lang = 'en'}) async {
      t.view.physicalSize = Size(width * 3, 5200 * 3 * scale);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        // A fresh state each time: it reads its data once, in initState.
        home: SleepDetail(key: UniqueKey(), data: d),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    testWidgets('the usual-time row reads the time you fell asleep', (t) async {
      // Twenty nights asleep at 23:35: 23:40 is five minutes off, the bedtime
      // would be more than an hour early.
      final usual = [
        for (var i = 1; i <= 20; i++) _at(14 - i, 23, 35),
      ];
      final row = find.ancestor(
          of: find.text('Did you fall asleep at your usual time?'),
          matching: find.byType(Row));
      Finder inRow(int ts) =>
          find.descendant(of: row.first, matching: find.text(clockOfTs(ts)));

      await pump(t,
          SleepData(day: '2026-12-15', night: night(asleepTs: asleep), onsetHistory: usual));
      expect(inRow(asleep), findsOneWidget);
      expect(inRow(bed), findsNothing);

      // A night that says nothing about it keeps the window's start.
      await pump(t,
          SleepData(day: '2026-12-15', night: night(), onsetHistory: usual));
      expect(inRow(bed), findsOneWidget);
    });

    testWidgets('and the row above it when you went to bed', (t) async {
      final before = [for (var i = 1; i <= 20; i++) _at(14 - i, 21, 55)];
      const ask = 'Did you go to bed at your usual time?';
      SleepData night_({int? at, List<int> beds = const []}) => SleepData(
            day: '2026-12-15',
            night: {...night(asleepTs: asleep), 'bed_ts': ?at},
            onsetHistory: [for (final b in before) b + 6000], // 23:35
            bedHistory: beds,
          );
      Finder says(String s) => find.textContaining(s);

      await pump(t, night_(at: bed, beds: before));
      expect(find.text(ask), findsOneWidget);
      expect(says('35m later than usual'), findsOneWidget); // 22:30, not 21:55
      expect(find.textContaining(RegExp('^5m later than usual')),
          findsOneWidget); // asleep 23:40, not 23:35
      expect(t.getTopLeft(find.text(ask)).dy,
          lessThan(t.getTopLeft(find.text('Did you fall asleep at your usual time?')).dy));

      // Too few of your own bedtimes: the time, and no verdict on it.
      await pump(t, night_(at: bed, beds: before.take(3).toList()));
      expect(says('3 of 7 nights'), findsOneWidget);

      // A night without one says how to have it, in place of the band's guess.
      await pump(t, night_(beds: before), lang: 'de');
      expect(find.text('Bist du zur üblichen Zeit ins Bett gegangen?'),
          findsOneWidget);
      expect(says('Tippe abends auf die Kachel „Ich gehe schlafen“'),
          findsOneWidget);
    });

    testWidgets('an entry shows at once, without a re-analysis', (t) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _NoNight();
      final app = AppState.forTesting()..repo = repo;
      addTearDown(app.dispose);
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
            theme: buildTheme(Brightness.light), home: const SleepDetail()),
      ));
      await t.pumpAndSettle();
      final reads = repo.reads;
      NightLog.revision.value++;
      await t.pumpAndSettle();
      expect(repo.reads, reads + 1);
      BedtimeMarks.revision.value++;
      await t.pumpAndSettle();
      expect(repo.reads, reads + 2);
      await t.pumpWidget(const SizedBox());
      NightLog.revision.value++; // no listener left on a closed screen
      expect(t.takeException(), isNull);
    });

    // The plot sits between the stage names and the totals; the times name
    // moments ON it, so each stands centred under its own point: the first
    // under the start of the night, the last under its end, the middle one
    // under the middle. The lanes below ("Through the night" again: heart
    // rate, HRV, breathing) do the same.
    Map<String, dynamic> lanes() => {
          'hr': [
            for (var i = 0; i <= 8; i++)
              {'t': bed + (up - bed) * i ~/ 8, 'v': 50 + i},
          ],
          'resp': [
            for (var i = 0; i <= 8; i++)
              {'t': bed + (up - bed) * i ~/ 8, 'v': 14 + i / 4},
          ],
        };
    for (final (lang, width, scale, clock) in const [
      ('en', 411.0, 1.0, ClockFormat.h24),
      ('de', 411.0, 1.0, ClockFormat.h24),
      ('en', 360.0, 1.0, ClockFormat.h24),
      ('en', 320.0, 1.0, ClockFormat.h12),
      ('en', 411.0, 1.0, ClockFormat.h12),
      ('en', 411.0, 1.2, ClockFormat.h12),
      ('de', 800.0, 1.0, ClockFormat.h24),
      ('en', 360.0, 2.0, ClockFormat.h24),
      ('ru', 360.0, 1.0, ClockFormat.h12),
      ('de', 411.0, 3.1, ClockFormat.h24),
    ]) {
      testWidgets(
          'the times are centred under the ends of the plot: $lang, '
          '${width}pt, ${scale}x, ${clock.name}', (t) async {
        ClockFormatController.seed(clock);
        addTearDown(ClockFormatController.debugReset);
        await pump(
            t, SleepData(day: '2026-12-15', night: night(), timeline: lanes()),
            width: width, scale: scale, lang: lang);
        final frames = find.byWidgetPredicate((w) =>
            w is ChartFrame &&
            w.title ==
                lookupAppLocalizations(Locale(lang))
                    .sleepDetailThroughTheNight);
        expect(frames, findsNWidgets(2), reason: 'the stages and the lanes');
        for (var i = 0; i < 2; i++) {
          final frame = frames.at(i);
          final plot = t.getRect(find.descendant(
              of: frame,
              matching: find.byWidgetPredicate((w) =>
                  w is CustomPaint &&
                  (i == 0 ? w.painter is Hypnogram : w.painter is NightStack))));
          Rect label(int ts) => t.getRect(
              find.descendant(of: frame, matching: find.text(clockOfTs(ts))));
          final card = t.getRect(frame);
          expect(label(bed).center.dx, moreOrLessEquals(plot.left, epsilon: .6));
          // On a narrow phone or at a very large text size the plot comes
          // first: there the last time moves in as far as it must to stay
          // whole, and only there.
          final past = plot.right + label(up).width / 2 - card.right;
          expect(label(up).center.dx,
              moreOrLessEquals(plot.right - math.max(0, past), epsilon: .6));
          if (past > .6) {
            expect(i == 0 && (width <= 360 || scale >= 2), isTrue,
                reason: 'on an ordinary phone there is room');
            expect(plot.width / card.width, moreOrLessEquals(.61, epsilon: .01));
          }
          final all = [label(bed), label(up)];
          final mid = find.descendant(
              of: frame,
              matching: find.text(clockOfTs(bed + (up - bed) ~/ 2)));
          if (mid.evaluate().isNotEmpty) {
            all.insert(1, t.getRect(mid));
            expect(all[1].center.dx,
                moreOrLessEquals(plot.center.dx, epsilon: .6));
          }
          // None runs into the next, and none out of the card.
          for (var k = 1; k < all.length; k++) {
            expect(all[k].left - all[k - 1].right, greaterThanOrEqualTo(S.x2 - .6));
          }
          expect(all.first.left, greaterThanOrEqualTo(card.left - .1));
          expect(all.last.right, lessThanOrEqualTo(card.right + .1));
          // The names really are beside the first plot, or centring under it
          // would prove nothing; the lanes give up no more than half a time.
          if (i == 0) {
            expect(plot.left - card.left, greaterThan(20));
          } else {
            expect(plot.left - card.left,
                moreOrLessEquals(all.first.width / 2, epsilon: 6));
          }
          // No time is cut off.
          for (final ts in [bed, up]) {
            final text = t.widget<Text>(
                find.descendant(of: frame, matching: find.text(clockOfTs(ts))));
            final tp = TextPainter(
                text: TextSpan(text: text.data, style: text.style),
                textScaler: TextScaler.linear(scale),
                textDirection: TextDirection.ltr)
              ..layout();
            expect(tp.width, lessThanOrEqualTo(label(ts).width + .5));
          }
        }
      });
    }

    // Too large to stand beside each other under the plot: the times share the
    // whole card, and the plot gives up nothing for them.
    testWidgets('the largest text on the narrowest phone: no time over the '
        'next, none out of the card', (t) async {
      ClockFormatController.seed(ClockFormat.h12);
      addTearDown(ClockFormatController.debugReset);
      await pump(
          t, SleepData(day: '2026-12-15', night: night(), timeline: lanes()),
          width: 320, scale: 3.1);
      final frames = find.byWidgetPredicate(
          (w) => w is ChartFrame && w.title == 'Through the night');
      expect(frames, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final card = t.getRect(frames.at(i));
        final (from, to) = (
          t.getRect(find.descendant(
              of: frames.at(i), matching: find.text(clockOfTs(bed)))),
          t.getRect(find.descendant(
              of: frames.at(i), matching: find.text(clockOfTs(up)))),
        );
        expect(from.left, greaterThanOrEqualTo(card.left - .1));
        expect(to.right, lessThanOrEqualTo(card.right + .1));
        expect(from.right, lessThanOrEqualTo(to.left + .1));
      }
    });
  });
}

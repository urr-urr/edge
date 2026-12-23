// Fork: the search over the settings, at the top of the Profile page.
//
// Its index is written by hand, so the first half of this file holds it to the
// pages: every row any of them shows is known to the search, and every entry
// leads to the row it promises. A row that a merge brings along fails here
// until it is in the index.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/adapters/signals.dart' show InputSignal;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/notification_prefs.dart';
import 'package:openstrap_edge/notify/notification_relay.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/ui2/profile/band_notifications.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/profile/settings_search.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/settings_pages.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _de = lookupAppLocalizations(const Locale('de'));

void main() {
  useSettingsPhone('plus_settings_search');

  group('the index knows', () {
    final known = {
      for (final e in settingsIndex) ...{
        e.title(_en),
        for (final x in e.covers) x(_en),
      },
    };

    /// Shown in a list of settings, but nothing to find by its name: what the
    /// storage is made of, and the parts of a report.
    const notSettings = {
      "Couldn't measure this. Open the page again to retry",
      'Everything else',
      'Scores and summaries',
      'Second-by-second readings',
      'ECG and workout routes',
      'Archived raw readings',
    };
    const forms = {'Privacy › Report an issue'};

    Future<void> holds(WidgetTester t, String page, Widget screen) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        // Tall enough that the lazy lists build all their rows.
        await show(t, screen, height: 9000);
        await settle(t);
        final all = rows(t);
        expect(all, isNotEmpty, reason: '$page is empty');
        expect([
          for (final r in all)
            if (!known.contains(r) && !notSettings.contains(r)) r,
        ], isEmpty,
            reason: '$page shows rows the search does not know. Add them to '
                'settingsIndex in lib/ui2/profile/settings_search.dart.');
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets('every row of Profile', (t) async {
      await holds(t, 'Profile',
          const ProfileHomeView(version: '', stats: ProfileStats()));
    });

    for (final s in SettingsSection.values) {
      testWidgets('every row of the ${s.name} settings', (t) async {
        await holds(t, s.name, MoreSettings(section: s));
      });
    }

    testWidgets('every row of the notifications', (t) async {
      await holds(
          t,
          'Notifications',
          const NotificationSettingsView(
              relaySupported: true,
              prefs: NotificationPrefs(waterEnabled: true)));
    });

    testWidgets('every row of the band notifications', (t) async {
      await holds(
          t,
          'Band notifications',
          BandNotificationsView(
              enabled: true,
              granted: true,
              night: RelayNightSettings(
                  last: RelayOutcome(
                      'a.b', DateTime(2026, 12, 3), RelayVerdict.buzzed))));
    });

    testWidgets('every row of the devices', (t) async {
      await holds(
          t,
          'My devices',
          MyDevicesView(
              onAddSensor: () {},
              onSignalPriority: () {},
              contendedSignals: [InputSignal.values.first]));
    });

    // The other pages an entry opens, as they are.
    final opened = <String, SettingsPage>{
      for (final e in settingsIndex)
        if (e.page != null && !forms.contains(e.page!.road(_en)))
          e.page!.road(_en): e.page!,
    };
    for (final MapEntry(key: name, value: page) in opened.entries) {
      testWidgets('every row of "$name"', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await show(t, page.open(), height: 9000);
          await settle(t);
          expect([
            for (final r in rows(t))
              if (!known.contains(r) && !notSettings.contains(r)) r,
          ], isEmpty,
              reason: '$name shows rows the search does not know.');
          await t.pumpWidget(const SizedBox());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  });

  group('a hit leads to its row:', () {
    for (final lang in ['en', 'de']) {
      final l = lang == 'en' ? _en : _de;
      for (final e in settingsIndex.where((e) => e.isRow)) {
        testWidgets('$lang: ${e.road(l)} › ${e.title(l)}', (t) async {
          debugDefaultTargetPlatformOverride =
              e.when?.call(const SettingsFacts(android: false)) == true &&
                      e.when?.call(const SettingsFacts()) != true
                  ? TargetPlatform.iOS
                  : TargetPlatform.android;
          Prefs.setBool(Prefs.devMode, true);
          try {
            await show(
                t,
                FindRow(
                    title: e.title(l),
                    under: e.under?.call(l),
                    child: e.page!.open()),
                lang: lang);
            await settle(t);
            expect(t.state<FindRowState>(find.byType(FindRow)).found,
                e.title(l));
            // And it is in view. The icon's row is no SetRow.
            final own = find.byWidgetPredicate(
                (w) => w is SetRow && w.title == e.title(l));
            final row = t.getRect(own.evaluate().isEmpty
                ? find.text(e.title(l))
                : own.first);
            expect(row.top, greaterThanOrEqualTo(0));
            expect(row.bottom, lessThanOrEqualTo(844.1));
            await t.pumpWidget(const SizedBox());
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
  });

  group('matching', () {
    final finders = <AppLocalizations, SettingsFinder>{};
    List<String> names(String q,
        {AppLocalizations? l, SettingsFacts f = const SettingsFacts()}) {
      l ??= _en;
      final finder = finders[l] ??= SettingsFinder(l);
      return [for (final e in finder.find(q, f)) e.title(l)];
    }

    test('nothing typed finds nothing', () {
      expect(names(''), isEmpty);
      expect(names('  · '), isEmpty);
    });

    test('the name first, then what has the word elsewhere', () {
      final alarm = names('alarm');
      expect(alarm.first, 'Alarm');
      expect(alarm, containsAll(['Phone alarm', 'Quiet until the alarm']));
      expect(alarm.indexOf('Phone alarm'),
          lessThan(alarm.indexOf('Keep buzzing')),
          reason: 'only its page has the word');
    });

    test('every word counts, in any order, and part of a word will do', () {
      expect(names('quiet hours').first, 'Quiet hours');
      expect(names('hours quiet').first, 'Quiet hours');
      expect(names('quiet zebra'), isEmpty);
      expect(names('notif'), contains('Manage notifications'));
    });

    test('up to three letters only begin a word', () {
      expect(names('st'), contains('Steps'));
      expect(names('st').first, startsWith('St'));
      expect(names('hm'), isNot(contains('Theme')));
      // Not storage, language, usage.
      expect(names('age'), ['Edit profile']);
      expect(names('ton', l: _de), isNot(contains('Weiter vibrieren')));
    });

    test('unless the language writes without spaces', () {
      final zh = lookupAppLocalizations(const Locale('zh'));
      final name = zh.dataBackupFolder;
      expect(name.length, greaterThan(2));
      expect(names(name.substring(name.length - 2), l: zh), contains(name));
    });

    test('an ending more does no harm, nor do the words around it', () {
      expect(names('alarms').first, 'Alarm');
      expect(names('timers').first, 'Timers & routines');
      expect(names('zones'), contains('HR zone alert'));
      expect(names('Sicherungen', l: _de), contains('Backup'));
      expect(names('find my phone').first, 'Double-tap');
      expect(names('turn off notifications').first, 'Manage notifications');
      expect(names('Sprache ändern', l: _de).first, 'Sprache');
      expect(names('Wecker einstellen', l: _de).first, 'Wecker');
      // But "back" does not find "backup", nor "stand" "Standort".
      expect(names('backup'), isNot(contains(_en.alarmBackToSleepTitle)));
      expect(names('Standort', l: _de), isNot(contains('Bewegungserinnerung')));
      // The names that hold such a word are still found by it.
      expect(names('do not disturb').first, 'Do Not Disturb');
      expect(names('edit').first, 'Edit profile');
    });

    test('what the app prints comes before what people also call it', () {
      final backup = names('backup');
      expect(backup.first, 'Backup');
      expect(backup.indexOf('Back up now'),
          lessThan(backup.indexOf('Phone alarm')));
    });

    test('German and English both find it, whatever the app speaks', () {
      expect(names('Wecker').first, 'Alarm');
      expect(names('Nachtpause').first, 'Night pause');
      expect(names('schrittzähler'), contains('Steps'));
      expect(names('alarm', l: _de), contains('Wecker'));
      expect(names('Night pause', l: _de).first, 'Nachtpause');
      // Without the dots, as typed on a foreign keyboard.
      expect(names('einschlafen gerat', l: _de), isNotEmpty);
    });

    test('other words people use for it', () {
      expect(names('dark mode').first, 'Theme');
      expect(names('fingerprint').first, 'App lock');
      expect(names('restore'), contains('Import a file'));
      expect(names('whatsapp').first, 'Buzz on app notifications');
      expect(names('weight').first, 'Edit profile');
      expect(names('sign in').first, 'intervals.icu');
      expect(names('Wasser', l: _de), ['Trinkerinnerung']);
      expect(names('vibration'), contains('Keep buzzing'));
    });

    test('a row that only shows beside another leads to that one', () {
      expect(names('battery'), contains('Band alerts'));
      expect(names('alert me at').first, 'Band alerts');
      expect(names('target zone').first, 'HR zone alert');
    });

    test('nothing that this phone or band does not show', () {
      const bare = SettingsFacts(
          band: false,
          android: false,
          timers: false,
          hrBroadcast: false,
          phoneSteps: false,
          healthShare: false,
          updateChecks: false);
      for (final q in ['alarm', 'sync schedule', 'double-tap', 'broadcast']) {
        expect(names(q, f: bare), isNot(anyElement(equalsIgnoringCase(q))));
      }
      expect(names('battery optimization', f: bare), isEmpty);
      expect(names('check for updates', f: bare), isEmpty);
      expect(names('recovery ready', f: const SettingsFacts(vitalsOnly: true)),
          isEmpty);
      expect(names('developer mode'), isEmpty);
      expect(names('developer mode', f: const SettingsFacts(developer: true)),
          ['Developer mode']);
    });

    test('no two entries say the same', () {
      for (final l in [_en, _de]) {
        final all = [for (final e in settingsIndex) '${e.road(l)} › ${e.title(l)}'];
        expect(all.toSet().length, all.length);
      }
    });
  });

  group('on the Profile page', () {
    final field = find.byKey(const ValueKey('settings-search'));

    testWidgets('type, open, look at the row, come back to the hits',
        (t) async {
      await show(t, const ProfileHome());
      await settle(t, ms: 300);
      expect(find.text('My devices'), findsOneWidget);

      await t.enterText(field, 'wind');
      await t.pump();
      expect(find.text('My devices'), findsNothing, reason: 'the groups go');
      final hit = find.widgetWithText(SetRow, 'Wind-down');
      expect(hit, findsOneWidget);
      expect(t.widget<SetRow>(hit).sub, 'App settings › Manage notifications');

      await t.tap(hit);
      await settle(t);
      expect(find.byType(NotificationSettings), findsOneWidget);
      expect(t.state<FindRowState>(find.byType(FindRow)).found, 'Wind-down');
      // The switch was not touched.
      expect((await NotificationPrefs.load()).windDownEnabled, isFalse);

      await t.tap(find.bySemanticsLabel('Back').last);
      await settle(t);
      expect(hit, findsOneWidget, reason: 'the hits are still there');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Back leaves the search before it leaves the page', (t) async {
      await show(t, Builder(
          builder: (c) => Center(
              child: TextButton(
                  onPressed: () => goto(c, const ProfileHome()),
                  child: const Text('open')))));
      await t.tap(find.text('open'));
      await settle(t, ms: 600);
      await t.enterText(field, 'theme');
      await t.pump();
      expect(find.widgetWithText(SetRow, 'Theme'), findsOneWidget);

      await t.binding.handlePopRoute();
      await settle(t, ms: 600);
      expect(find.byType(ProfileHome), findsOneWidget);
      expect(find.text('My devices'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, isEmpty);

      await t.binding.handlePopRoute();
      await settle(t, ms: 600);
      expect(find.byType(ProfileHome), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the cross empties it, and nothing found says so', (t) async {
      await show(t, const ProfileHome(), lang: 'de');
      await settle(t, ms: 300);
      expect(find.text('Einstellungen durchsuchen'), findsOneWidget);
      await t.enterText(field, 'qqq');
      await t.pump();
      expect(find.text('Nichts gefunden'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Suche leeren'));
      await t.pump();
      expect(find.text('Nichts gefunden'), findsNothing);
      expect(find.text('Meine Geräte'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the hits follow the language of the app', (t) async {
      final lang = ValueNotifier('en');
      await show(
          t,
          ValueListenableBuilder(
              valueListenable: lang,
              builder: (c, to, _) => Localizations.override(
                  context: c,
                  locale: Locale(to),
                  child: const ProfileHome())));
      await settle(t, ms: 300);
      await t.enterText(field, 'theme');
      await t.pump();
      expect(find.widgetWithText(SetRow, 'Theme'), findsOneWidget);

      lang.value = 'de';
      await settle(t, ms: 300);
      expect(t.widget<TextField>(field).controller!.text, 'theme');
      expect(find.widgetWithText(SetRow, 'Theme'), findsNothing);
      expect(find.widgetWithText(SetRow, _de.settingsThemeRowTitle),
          findsOneWidget);
      // So does their order: the language shown goes before the others.
      final facts =
          SettingsFacts.of(t.element(find.byType(SettingsSearch)));
      List<String> order(AppLocalizations l) => [
            for (final e in SettingsFinder(l).find('zeit', facts)) e.title(_de),
          ];
      expect(order(_de), isNot(order(_en)));
      await t.enterText(field, 'zeit');
      await t.pump();
      expect(rows(t), order(_de));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a row that is switched off away leads to what brings it',
        (t) async {
      SharedPreferences.setMockInitialValues({WakeSettings.kEnabled: false});
      await Prefs.reload();
      await show(t, const ProfileHome());
      await settle(t, ms: 300);
      await t.enterText(field, 'phone alarm');
      await t.pump();
      await t.tap(find.widgetWithText(SetRow, 'Phone alarm'));
      await settle(t);
      expect(t.state<FindRowState>(find.byType(FindRow)).found, 'Keep buzzing');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the row is tinted, and the tint goes', (t) async {
      await show(
          t,
          FindRow(
              title: 'Reset all data',
              child: const MoreSettings(section: SettingsSection.data)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final tint = find.byWidgetPredicate((w) =>
          w is CustomPaint && '${w.painter.runtimeType}' == '_GlowPainter');
      expect(tint, paints..rrect());
      await settle(t, ms: 2400);
      expect(tint, isNot(paints..rrect()));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('whoever scrolls away is left alone', (t) async {
      await show(
          t,
          FindRow(
              title: 'Wind-down',
              child: const NotificationSettings()));
      await settle(t, ms: 400);
      await t.drag(find.byType(ListView), const Offset(0, 3000));
      await settle(t, ms: 900);
      expect(
          t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels,
          0);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the hits begin at the top, however far down the page was',
        (t) async {
      await show(t, const ProfileHome());
      await settle(t, ms: 300);
      double offset() => t
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(ListView), matching: find.byType(Scrollable))
              .first)
          .position
          .pixels;
      await t.drag(find.byType(ListView), const Offset(0, -500));
      await settle(t, ms: 300);
      expect(offset(), greaterThan(300));
      await t.enterText(field, 'a');
      await t.pump();
      expect(offset(), 0);
      expect(find.textContaining(' results'), findsOneWidget);
      // And again for the next word.
      await t.drag(find.byType(ListView), const Offset(0, -500));
      await settle(t, ms: 300);
      expect(offset(), greaterThan(300));
      await t.enterText(field, 'al');
      await t.pump();
      expect(offset(), 0);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('the search at every text size:', () {
    for (final lang in ['en', 'de']) {
      for (final scale in const [1.0, 1.4, 2.0, 3.0, 3.1]) {
        for (final width in const [320.0, 390.0]) {
          testWidgets('$lang, ${width.round()} pt, ${scale}x', (t) async {
            final broke = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => broke.add(d.exceptionAsString());
            addTearDown(() => FlutterError.onError = previous);
            await show(t, const ProfileHome(),
                lang: lang, width: width, height: 6000, scale: scale);
            await settle(t, ms: 300);
            // Many hits with long roads, a brand's own mark, none at all.
            for (final q in ['', 'e', 'reddit', 'qqqq']) {
              await t.enterText(
                  find.byKey(const ValueKey('settings-search')), q);
              await t.pump();
              for (final w in t.widgetList<Pressable>(find.byType(Pressable))) {
                if (w.onTap == null) continue;
                final s = t.getSize(find.byWidget(w));
                if (s.height < S.tap || s.width < S.tap) {
                  broke.add('"$q" · ${w.semanticLabel ?? 'unlabelled'} '
                      'is ${s.width} × ${s.height}');
                }
              }
            }
            FlutterError.onError = previous;
            expect(broke, isEmpty, reason: broke.join('\n'));
            await t.pumpWidget(const SizedBox());
          });
        }
      }
    }
  });
}

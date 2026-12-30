// `ui_text_literals_translated_test.dart` checks literals handed straight to
// `uiText`. Text that takes a detour (a local `say`/`t` helper, an exception's
// own words) slipped past it, and in a German app Connections and sending a
// workout answered in English.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/adapters/_registry.dart';
import 'package:openstrap_edge/ble/hrs_link.dart';
import 'package:openstrap_edge/compute/manual_session.dart';
import 'package:openstrap_edge/import/backup_crypto.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/l10n/display_text.dart';
import 'package:openstrap_edge/stress/session_effect.dart';
import 'package:openstrap_edge/ui2/plus_text.dart';

const _lit = r"'(?:[^'\\\n]|\\.)*'";

/// Every string literal inside the parentheses that open after [call].
Iterable<String> _literals(String src, RegExp call) sync* {
  for (final m in call.allMatches(src)) {
    var depth = 1, i = m.end;
    while (i < src.length && depth > 0) {
      final lit = RegExp('(?:$_lit\\s*)+').matchAsPrefix(src, i);
      if (lit != null) {
        yield [
          for (final p in RegExp(_lit).allMatches(lit[0]!))
            p[0]!.substring(1, p[0]!.length - 1),
        ].join().replaceAll(r"\'", "'");
        i = lit.end;
        continue;
      }
      if (src[i] == '(') depth++;
      if (src[i] == ')') depth--;
      i++;
    }
  }
}

/// What the interpolations stand for on screen.
String _filled(String s) => s
    .replaceAll(r'$name', 'run-2026-12-25.gpx')
    .replaceAll(r'$n', '3')
    .replaceAll(r'$ip', '192.168.1.20')
    .replaceAll(r'$what', 'upload')
    .replaceAll(r'$_hueRoomName', 'Schlafzimmer')
    .replaceAll(r'$kWeatherAttribution', 'Open-Meteo')
    .replaceAll(r'${r.statusCode}', '500')
    .replaceAll(r'($e)', '(x)')
    .replaceAll(r'${starts[i]}', '7')
    .replaceAll(r'${_errText(d)}', 'x')
    .replaceAll(r'${entry.label}', 'Garmin watch')
    .replaceAll(
        r'${missing.map((u) => u.substring(0, 8)).join(", ")}', '00002a37');

/// The same word in German.
const _same = {'Training', 'intervals.icu', 'Philips Hue', 'Health'};

/// What stands beside an .arb text, which has its own German: only for a
/// screen without the app's texts around it.
final _fallback = RegExp('(?:AppLocalizations\\.of\\(\\w+\\)|\\bl)\\?\\.\\w+'
    '(?:\\([^()]*\\))?\\s*\\?\\?\\s*(?:$_lit\\s*)+');

void main() {
  final de = lookupAppLocalizations(const Locale('de'));

  test('texts that reach uiText through a helper have German', () {
    final calls = {
      'lib/ui2/profile/connected_apps.dart': RegExp(r'\b(?:_say|t|uiText)\('),
      'lib/ui2/activity/summary.dart': RegExp(r'\bsay\('),
      'lib/ui2/profile/settings_search.dart': RegExp(r'\b_ui\('),
      'lib/integrations/intervals_icu.dart': RegExp(r'\bIntervalsException\('),
      'lib/integrations/hue.dart': RegExp(r'\bHueException\('),
      'lib/integrations/oauth_loopback.dart': RegExp(r'\bOAuthException\('),
      'lib/data/activity_store.dart': RegExp(r'\bActivityReviewException\('),
      'lib/ble/hrs_link.dart': RegExp(r'\bPairOutcome\.failed\('),
      'lib/import/own_export_import.dart':
          RegExp(r'\b(?:OwnExportZip|SettingsCsvFormat)Exception\('),
    };
    final missing = <String>[];
    var checked = 0;
    for (final MapEntry(key: path, value: call) in calls.entries) {
      final src = File(path).readAsStringSync().replaceAll(_fallback, '');
      for (final raw in _literals(src, call)) {
        // A message cut off by a quoted key inside its interpolation.
        final text = _filled(raw).replaceFirst(RegExp(r'\$\{q\[.*$'), 'x');
        // An error code, a key: nothing anyone reads.
        if (!RegExp('^(?:[A-Z]|intervals).*[a-z]').hasMatch(text)) continue;
        if (_same.contains(text)) continue;
        checked++;
        if (localizedText(de, text) == text) missing.add('$path  $text');
      }
    }
    expect(checked, greaterThan(50), reason: 'the scan found too little');
    expect(missing, isEmpty);
  });

  test('the before and after of calm breathing reads in German', () {
    for (final e in const [
      BreathingEffect(pairs: 0, p: null, direction: 0),
      BreathingEffect(pairs: 1, p: null, direction: 0),
      BreathingEffect(pairs: 5, p: null, direction: 0),
      BreathingEffect(pairs: 14, p: .4, direction: 0),
      BreathingEffect(pairs: 14, p: .01, direction: 1),
      BreathingEffect(pairs: 14, p: .01, direction: -1),
    ]) {
      expect(breathingEffectLine(e, de), isNot(breathingEffectLine(e)));
    }
    expect(de.breathingEffectCaveat, isNot(kBreathingEffectCaveat));
    expect(localizedText(de, 'Analyzing 3/40'), 'Wertet aus 3/40');
    expect(localizedText(de, 'Analyzing…'), 'Wertet aus …');
  });

  test('small labels that stayed English', () {
    // "Strain" is the German app's own word for it.
    for (final en in const [
      'Time', 'Distance', 'Pace', 'Steps', 'Heart rate', 'Calories', //
      'Elevation', 'Volume', 'Sets', 'Reps', 'Laps', 'Rounds', 'Poses',
      'Breathing', 'Hard minutes', 'Avg HR', 'Max HR', 'HR recovery',
      'Your rating', 'No data yet', 'As directed', '8 of 10',
      'seconds', 'Unrecognised sensor',
      // Body clock
      'early type', 'moderate early type', 'intermediate type',
      'moderate evening type', 'evening type', 'the small hours',
      'early morning', 'mid-morning', 'early afternoon', 'late afternoon',
      'evening', 'late evening',
    ]) {
      expect(localizedText(de, en), isNot(en), reason: en);
    }
  });

  test('a refused workout window says why in German', () {
    for (final e in ManualWindowError.values) {
      expect(localizedText(de, e.message), isNot(e.message));
    }
  });

  test('a file that could not be imported says why in German', () {
    for (final en in const [
      'not an OpenStrap backup',
      'this backup was written by a newer version of the app (format 9)',
      'unsupported key derivation',
      'corrupt backup header',
      'a backup needs a passphrase',
      'wrong passphrase, or this backup has been modified',
      'Not enough free storage to unpack “a.zip” safely. Free up space on '
          'this device and try again; restoring also needs room for the '
          'imported database and temporary files.',
      'Could not check available storage for “a.zip”, so unpacking stopped at '
          'the 2 GiB safety limit. Try again, or unpack the file on another '
          'device and import the uncompressed file.',
      '“a.db.gz” is incomplete or damaged — the compressed data does not '
          'match the checksum stored in the file. If it came from a cloud '
          'folder, wait for it to finish downloading, or export it again.',
      'Could not read “a.zip” as an archive: FormatException: x',
      'Could not read “a.gz” as a gzip archive: x',
      '“a.zip” unpacks to 9.5 GB, which is not something we can import.',
      '“a.zip” unpacks to more than 9.5 GB of CSV, which is not something we '
          'can import.',
      'Unpacking that backup stopped at 12 MB of 900 MB — the phone is '
          'probably out of space. Free some up and try again.',
      '“a.zip” does not hold what it says it does — its database does not '
          'match the archive checksum. It is likely damaged; export it again.',
      '“a.db” is a database file, not a WHOOP CSV export.',
      '“a.gz” unpacks to something that is not a WHOOP CSV export.',
      '“a.csv” is saved as UTF-16 text. Re-save it as UTF-8 CSV and import it '
          'again.',
      '“a.bin” is not a text file, so there is nothing to read as a WHOOP CSV '
          'export.',
      '“a.zip” holds 9000 entries, which is far more than any WHOOP export — '
          'refusing to unpack it.',
      '“a.zip” is an archive with no CSV files inside (1 entry). Pick the '
          'WHOOP CSV export instead.',
      'None of those files look like a WHOOP export. We match the English and '
          'French column names for recovery, sleep and workouts (e.g. '
          '"Recovery score %", "Activity name", "Sleep onset"). If your export '
          'uses another language, re-download it with WHOOP set to English. '
          'Columns found: a, b.',
      'That archive holds 3 CSV files (a.csv, b.csv…). Import the raw sensor '
          'CSV on its own so nothing is silently skipped.',
      'That file does not look like a NOOP raw-sensor export: no "unix_s,…" '
          'header row was found. In NOOP, use Export → raw sensor CSV, or '
          'import a .noopbak backup.',
    ]) {
      expect(localizedText(de, en), isNot(en));
    }
    expect(localizedText(de, 'Could not read “a.zip” as an archive: x'),
        '„a.zip“ ließ sich nicht als Archiv lesen: x');
  });

  test('an error loses the class name Dart puts in front', () {
    expect(errorText(null, Exception('Alarm not set')), 'Alarm not set');
    expect(errorText(de, Exception('Alarm not set')), 'Wecker nicht gestellt');
    expect(errorText(de, StateError('Pairing was cancelled.')),
        'Das Koppeln wurde abgebrochen.');
    expect(
        errorText(
            de,
            const BackupFormatException(
                'wrong passphrase, or this backup has been modified')),
        'Falsche Passphrase, oder das Backup wurde verändert.');
    // Nothing is made up for an error nobody translated.
    expect(errorText(de, Exception('disk I/O error')), 'disk I/O error');
  });

  test('what the alarm and pairing refuse with exists in German', () {
    final src = File('lib/state/app_state.dart').readAsStringSync();
    final missing = [
      for (final t in _literals(src, RegExp(r'\bthrow Exception\(')))
        if (localizedText(de, t) == t) t,
      for (final m in RegExp(r'throw Exception\(\s*"([^"]+)"').allMatches(src))
        if (localizedText(de, m[1]!) == m[1]) m[1],
    ];
    expect(missing, isEmpty);
  });

  test('a sensor of the wrong kind is refused in German', () {
    for (final said in [
      HrsLink.identityRefusal(kCoros, services: const []),
      HrsLink.identityRefusal(kPolarPmd,
          services: const [], pmdFeatures: const [0x0F, 0x01]),
    ]) {
      expect(said, isNotNull);
      expect(localizedText(de, said!), endsWith('Es wurde nichts gespeichert.'));
    }
  });

  test('numbers and names stay in the German sentence', () {
    expect(localizedText(de, 'Sent 1 days to intervals.icu.'),
        '1 Tag an intervals.icu gesendet.');
    expect(localizedText(de, 'Saved run.gpx.'), 'run.gpx gespeichert.');
    // A note that merely starts alike is left alone.
    expect(localizedText(de, 'Saved by the bell.'), 'Saved by the bell.');
  });

  test('every Android text the app writes itself exists in German', () {
    Set<String> names(String path) => {
          for (final m in RegExp('<string name="([^"]+)"')
              .allMatches(File(path).readAsStringSync()))
            m[1]!,
        };
    const res = 'android/app/src/main/res';
    for (final f in ['plus_strings.xml', 'widget_strings.xml']) {
      expect(
          names('$res/values/$f').difference({
            ...names('$res/values-de/plus_strings.xml'),
            ...names('$res/values-de/widget_strings.xml'),
          }),
          isEmpty,
          reason: f);
    }
  });
}

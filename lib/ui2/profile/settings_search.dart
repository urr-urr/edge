// Fork: search over the settings, at the top of the Profile page.
//
// The settings are spread over some twenty pages, and knowing which one holds
// a switch is the hard part of changing it. A hit says where its row lives and
// goes there: the page opens at the row, which is tinted for a moment. It
// never flips anything by itself.
//
// [settingsIndex] is written by hand, because a page builds its rows only once
// it is open. test/plus_settings_search_test.dart opens every page and fails
// on a row that is missing here, so one that a merge brings along is noticed.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../health/health_export.dart' show HealthExporter;
import '../../l10n/app_localizations.dart';
import '../../l10n/display_text.dart' show localizedText;
import '../../state/app_state.dart';
import '../../state/band_timers.dart' show BandTimers;
import '../../state/lean_build.dart';
import '../../state/prefs.dart';
import '../../state/vitals_only.dart';
import '../../telemetry/health_uploader.dart'
    show kHealthDataContributionEnabled;
import '../activity/catalogue.dart' show searchFold;
import '../guides/help_entry.dart' show helpScreenFor;
import '../screens/band_timers.dart' show BandTimersScreen;
import '../screens/coach.dart' show CoachSetup;
import '../skeleton/guide_plot.dart' show GuideDecoration;
import '../ui2.dart';
import 'alarm.dart';
import 'band_notifications.dart';
import 'connected_apps.dart';
import 'data.dart';
import 'devices.dart';
import 'gestures.dart';
import 'health_store.dart';
import 'profile.dart' show SetRow;
import 'report_issue.dart';
import 'settings.dart';
import 'step_calibration.dart';
import 'sync_schedule_screen.dart';
import 'voice_cues_screen.dart';

// ══════════════════ THE INDEX ══════════════════

/// A text of the app, in the language of [l].
typedef SettingsText = String Function(AppLocalizations l);

/// A text this fork adds, in its two languages (see plus_text.dart).
SettingsText _tr(String en, String de) =>
    (l) => l.localeName.toLowerCase().startsWith('de') ? de : en;

/// A text upstream writes in English and translates where it is shown.
SettingsText _ui(String en) => (l) => localizedText(l, en);

/// A page of the settings: its name, itself, and the page it is opened from.
class SettingsPage {
  final SettingsText name;
  final Widget Function() open;
  final SettingsPage? from;
  const SettingsPage(this.name, this.open, [this.from]);

  /// The way here from Profile, as a hit prints it.
  String road(AppLocalizations l) => from == null
      ? name(l)
      : '${from!.road(l)} › ${name(l)}';
}

/// What decides whether a row is drawn at all.
class SettingsFacts {
  final bool band, android, timers, hrBroadcast, phoneSteps, vitalsOnly;
  final bool countReps, healthShare, updateChecks, developer;

  const SettingsFacts({
    this.band = true,
    this.android = true,
    this.timers = true,
    this.hrBroadcast = true,
    this.countReps = true,
    this.phoneSteps = true,
    this.vitalsOnly = false,
    this.healthShare = true,
    this.updateChecks = true,
    this.developer = false,
  });

  factory SettingsFacts.of(BuildContext c) {
    // Nullable: view-only hosts (tests, gallery) have no AppState.
    final app = c.read<AppState?>();
    return SettingsFacts(
      band: app?.isPaired ?? false,
      android: defaultTargetPlatform == TargetPlatform.android,
      timers: BandTimers.supported,
      hrBroadcast:
          app != null && (!app.isConnected || app.engine.isWhoopLink),
      countReps: app != null && (!app.isConnected || app.engine.isWhoopLink),
      phoneSteps: app?.phoneStepsEnabled ?? false,
      vitalsOnly: VitalsOnlyMode.instance.on,
      healthShare: kHealthDataContributionEnabled ||
          (app?.healthShareConsent ?? false),
      updateChecks: app?.updateChecksAvailable ?? false,
      developer: Prefs.getBool(Prefs.devMode, false),
    );
  }
}

/// One thing to find: a page, a row on a page, or a link out of the app.
class SettingsEntry {
  final IconData icon;
  final Color color;
  final SettingsText title;

  /// The page a hit opens. Null for a row of Profile itself.
  final SettingsPage? page;

  /// False for the page as such, true for the row [title] on it.
  final bool isRow;

  /// The row that brings this one: shown when this one is not drawn, because
  /// what it belongs to is switched off.
  final SettingsText? under;

  /// Rows that only make sense beside this one ("From", "Until"). Their names
  /// find this one.
  final List<SettingsText> covers;

  /// What else people call it, in English and German.
  final String words;

  /// Whether the row is drawn at all. Null: always.
  final bool Function(SettingsFacts f)? when;

  /// What a tap does where it opens no page of the settings, and whether that
  /// leaves the app.
  final void Function(BuildContext c)? act;
  final bool external;

  /// A brand mark in place of [icon], as on its row (see [SetRow.brand]).
  final Widget Function(Color tint)? glyph;

  const SettingsEntry.page(
    SettingsPage this.page,
    this.icon,
    this.color, {
    required this.title,
    this.covers = const [],
    this.words = '',
    this.when,
  })  : isRow = false,
        under = null,
        act = null,
        external = false,
        glyph = null;

  const SettingsEntry.row(
    SettingsPage this.page,
    this.icon,
    this.color,
    this.title, {
    this.under,
    this.covers = const [],
    this.words = '',
    this.when,
  })  : isRow = true,
        act = null,
        external = false,
        glyph = null;

  const SettingsEntry.act(
    this.icon,
    this.color,
    this.title,
    void Function(BuildContext c) this.act, {
    this.external = true,
    this.glyph,
    this.words = '',
    this.when,
  })  : page = null,
        isRow = false,
        under = null,
        covers = const [];

  /// Where it lives, for the line under its name. Empty for a page that is
  /// opened straight from Profile.
  String road(AppLocalizations l) =>
      (isRow ? page : page?.from)?.road(l) ?? '';
}

SettingsEntry _page(SettingsPage page, IconData icon, Color color,
        {List<SettingsText> covers = const [],
        String words = '',
        bool Function(SettingsFacts f)? when}) =>
    SettingsEntry.page(page, icon, color,
        title: page.name, covers: covers, words: words, when: when);

bool _band(SettingsFacts f) => f.band;

SettingsPage _section(SettingsSection s, SettingsText name) =>
    SettingsPage(name, () => MoreSettings(section: s));

final _devices =
    SettingsPage((l) => l.profileMyDevices, () => const MyDevices());
final _editProfile =
    SettingsPage((l) => l.profileEditProfile, () => const EditProfile());
final _device =
    _section(SettingsSection.band, (l) => l.profileSettingsDevice);
final _app = _section(SettingsSection.app, (l) => l.profileSettingsApp);
final _connections =
    SettingsPage((l) => l.profileConnectedApps, () => const ConnectedApps());
final _analytics =
    _section(SettingsSection.analytics, (l) => l.profileSettingsAnalytics);
final _data = _section(SettingsSection.data, (l) => l.profileSettingsData);
final _privacy =
    _section(SettingsSection.privacy, (l) => l.settingsGroupPrivacy);
final _advanced =
    _section(SettingsSection.advanced, (l) => l.settingsGroupAdvanced);

final _alarm = SettingsPage(
    (l) => l.settingsAlarmRowTitle, () => const AlarmScreen(), _device);
final _sync = SettingsPage(_tr('Sync schedule', 'Sync-Zeitplan'),
    () => const SyncScheduleScreen(), _device);
final _timers = SettingsPage(_tr('Timers & routines', 'Timer & Routinen'),
    () => const BandTimersScreen(), _device);
final _doubleTap = SettingsPage(
    (l) => l.settingsDoubleTapRowTitle, () => const BandGestures(), _device);
final _notifications = SettingsPage((l) => l.settingsManageNotificationsRowTitle,
    () => const NotificationSettings(), _app);
final _relay = SettingsPage((l) => l.settingsBuzzOnAppNotificationsRowTitle,
    () => const BandNotifications(), _notifications);
final _voiceCues = SettingsPage(
    (l) => l.voiceCuesTitle, () => const VoiceCuesScreen(), _app);
final _health = SettingsPage((l) => HealthExporter.storeName,
    () => const HealthStoreScreen(), _connections);
final _coach =
    SettingsPage((l) => l.coachNavTitle, () => const CoachSetup());
final _stepCalibration = SettingsPage((l) => l.settingsStepCalibration,
    () => const StepCalibrationScreen(), _analytics);
final _export = SettingsPage((l) => l.dataExportGroup,
    () => const DataScreen(section: DataSection.export), _data);
final _backup = SettingsPage((l) => l.dataBackupTitle,
    () => const DataScreen(section: DataSection.backup), _data);
final _import = SettingsPage((l) => l.dataImportTitle,
    () => const DataScreen(section: DataSection.import), _data);
final _storage = SettingsPage((l) => l.dataStorageGroup,
    () => const DataScreen(section: DataSection.storage), _data);
final _report = SettingsPage(
    (l) => l.settingsReportIssueRowTitle, () => const ReportIssueScreen());
final _automation = SettingsPage((l) => l.settingsTaskerShortcutsRowTitle,
    () => const AutomationSettings(), _advanced);

final _noAlarm = _tr('Without an alarm, until', 'Ohne Wecker bis');
final _from = _tr('From', 'Ab');

/// Everything the search knows, in the order the pages show it.
List<SettingsEntry> get settingsIndex => [
  // ── Profile ──
  _page(_devices, LucideIcons.watch, C.blue,
      covers: [
        (l) => l.devicesName,
        (l) => l.devicesWornOn,
        (l) => l.devicesBattery,
        (l) => l.devicesBuzzTheBand,
        (l) => l.devicesForgetThisBand,
        (l) => l.bandFirmwareLabel,
        (l) => l.devicesWhichSourceWins,
      ],
      words: 'band whoop strap wristband armband sensor source quelle '
          'charge charging laden rename umbenennen unpair remove entfernen '
          'vergessen connect verbinden bluetooth wrist handgelenk find finden '
          'suchen update priority priorität'),
  SettingsEntry.row(
      _devices, LucideIcons.plus, C.green, (l) => l.pairAddDevice,
      words: 'pair koppeln connect verbinden new neu chest strap brustgurt '
          'ring watch uhr scale waage sensor'),
  _page(_editProfile, LucideIcons.userPen, C.purple,
      words: 'name photo picture foto bild sex gender geschlecht age alter '
          'birthday geburtstag height größe weight gewicht body körper'),

  if (!LeanBuild.on)
    _page(_coach, LucideIcons.sparkles, C.purple,
        words: 'ai ki chatgpt openai openrouter claude ollama model modell '
            'api key schlüssel briefing chat'),

  // ── Device settings ──
  _page(_device, LucideIcons.watch, C.blue, words: 'band strap armband'),
  _page(_alarm, LucideIcons.alarmClock, C.orange,
      when: _band,
      covers: [(l) => l.alarmAdd],
      words: 'wake up aufwachen wecken aufstehen smart wake window '
          'zeitfenster fenster weekdays wochentage vibrate vibration '
          'vibrieren'),
  SettingsEntry.row(_alarm, LucideIcons.bellRing, C.orange,
      (l) => l.alarmBackToSleepTitle,
      when: _band,
      under: (l) => l.alarmAdd,
      words: 'snooze schlummern fall asleep again wieder einschlafen pulse'),
  SettingsEntry.row(_alarm, LucideIcons.vibrate, C.orange,
      _tr('Keep buzzing', 'Weiter vibrieren'),
      when: _band,
      covers: [_tr('Awake from', 'Wach ab')],
      words: 'until i am up bis ich wach bin wake guard repeat again '
          'wiederholen nochmal pulse puls heart rate vibrate vibration'),
  SettingsEntry.row(_alarm, LucideIcons.smartphone, C.blue,
      _tr('Phone alarm', 'Handy-Wecker'),
      when: _band,
      under: _tr('Keep buzzing', 'Weiter vibrieren'),
      covers: [_tr('Test the phone alarm', 'Handy-Wecker testen')],
      words: 'backup ring sound loud klingeln ton laut smartphone reserve'),
  SettingsEntry.row(
      _alarm,
      LucideIcons.moon,
      C.purple,
      _tr('Only once the sleep need is met',
          'Erst wenn der Schlafbedarf erreicht ist'),
      when: _band,
      words: 'smart wake enough genug geschlafen early früher'),
  SettingsEntry.row(
      _alarm,
      LucideIcons.alarmClockOff,
      C.green,
      _tr('No second alarm once you are up',
          'Kein zweites Wecken, wenn du wach bist'),
      when: _band,
      under: _tr('Keep buzzing', 'Weiter vibrieren'),
      words: 'smart wake skip überspringen twice doppelt'),
  _page(_sync, LucideIcons.refreshCw, C.blue,
      when: _band,
      words: 'synchronisation synchronisierung battery akku interval '
          'intervall'),
  SettingsEntry.row(_sync, LucideIcons.refreshCw, C.blue,
      _tr('Sync', 'Synchronisieren'),
      when: _band,
      words: 'interval intervall minutes minuten how often wie oft manual '
          'manuell automatic automatisch'),
  SettingsEntry.row(_sync, LucideIcons.smartphone, C.green,
      _tr('Sync when the app opens', 'Beim Öffnen der App syncen'),
      when: _band, words: 'start launch starten synchronisieren'),
  SettingsEntry.row(_sync, LucideIcons.moon, C.indigo,
      _tr('Night pause', 'Nachtpause'),
      when: _band,
      covers: [
        _from,
        _noAlarm,
        _tr('Resume before the alarm', 'Wieder syncen vor dem Wecker'),
      ],
      words: 'sleep schlaf bluetooth radio funk'),
  _page(_timers, LucideIcons.timer, C.orange,
      when: (f) => f.band && f.timers,
      words: 'countdown stopwatch reminder erinnerung tile kachel quick '
          'settings schnelleinstellungen intervals intervalle tea tee '
          'pomodoro'),
  SettingsEntry.row(_device, LucideIcons.moon, C.purple,
      (l) => l.settingsBedtimeGuardRowTitle,
      when: _band,
      words: 'sleep schlafen insomnia einschlafen high heart rate puls '
          'relax beruhigen'),
  SettingsEntry.row(_device, LucideIcons.heartPulse, C.red,
      (l) => l.settingsZoneAlertRowTitle,
      when: _band,
      covers: [(l) => l.settingsZoneAlertTargetRowTitle],
      words: 'heart rate zone herzfrequenz training workout buzz vibrate '
          'vibration vibrieren'),
  _page(_doubleTap, LucideIcons.hand, C.orange,
      when: _band,
      words: 'gesture geste tap twice zweimal tippen action aktion music '
          'musik flashlight taschenlampe find phone handy finden'),
  SettingsEntry.row(_device, LucideIcons.repeat2, C.purple,
      (l) => l.settingsCountRepsRowTitle,
      when: (f) => f.band && f.countReps,
      words: 'repetitions strength kraft krafttraining curls trizeps bizeps '
          'sets sätze'),
  SettingsEntry.row(_device, LucideIcons.radio, C.blue,
      (l) => l.settingsHrBroadcastRowTitle,
      when: (f) => f.band && f.hrBroadcast,
      words: 'heart rate herzfrequenz puls bluetooth gym equipment treadmill '
          'laufband zwift bike send senden'),
  SettingsEntry.row(_device, LucideIcons.heartPulse, C.red,
      (l) => l.settingsHrAlertRowTitle,
      words: 'pulse puls herzfrequenz high hoch warning warnung limit '
          'grenze'),
  SettingsEntry.row(_device, LucideIcons.batteryCharging, C.green,
      (l) => l.settingsKeepAliveRowTitle,
      when: (f) => f.android,
      covers: [(l) => l.settingsAutostartRowTitle],
      words: 'battery optimization optimisation saver akku akkuoptimierung '
          'energiesparen autostart sync hintergrund'),

  // ── App settings ──
  _page(_app, LucideIcons.smartphone, C.indigo),
  SettingsEntry.row(
      _app, LucideIcons.languages, C.blue, (l) => l.profileLanguage,
      words: 'english deutsch german englisch übersetzung translation'),
  SettingsEntry.row(
      _app, LucideIcons.ruler, C.blue, (l) => l.settingsUnitsRowTitle,
      words: 'metric imperial metrisch km miles meilen kg pounds pfund '
          'celsius fahrenheit'),
  SettingsEntry.row(
      _app, LucideIcons.clock, C.teal, (l) => l.settingsClockFormatRowTitle,
      words: '24h 12h am pm clock uhr uhrzeit'),
  SettingsEntry.row(
      _app, LucideIcons.sunMoon, C.indigo, (l) => l.settingsLogDayRowTitle,
      words: 'midnight mitternacht new day neuer tag tageswechsel '
          'tagesgrenze start beginn habits gewohnheiten journal'),
  _page(_notifications, LucideIcons.bell, C.blue,
      words: 'notifications benachrichtigungen alerts mitteilungen push '
          'meldungen hinweise'),
  SettingsEntry.row(_notifications, LucideIcons.heartPulse, C.red,
      (l) => l.settingsHealthExceptionsRowTitle,
      words: 'illness krank unusual ungewöhnlich warning warnung'),
  SettingsEntry.row(_notifications, LucideIcons.watch, C.orange,
      (l) => l.settingsBandAlertsRowTitle,
      covers: [(l) => l.settingsAlertMeAtRowTitle],
      words: 'battery low akku leer charge laden percent prozent'),
  SettingsEntry.row(_notifications, LucideIcons.alarmClock, C.red,
      (l) => l.settingsAlarmLatchFailedRowTitle,
      words: 'wake alarm wecker fails schlägt fehl'),
  SettingsEntry.row(_notifications, LucideIcons.moon, C.red,
      (l) => l.settingsAlarmNightCheckRowTitle,
      words: 'wake alarm wecker evening abend forgot vergessen'),
  SettingsEntry.row(_notifications, LucideIcons.activity, C.green,
      (l) => l.settingsRecoveryReadyRowTitle,
      when: (f) => !f.vitalsOnly,
      words: 'morning morgen score erholung readiness'),
  SettingsEntry.row(_notifications, LucideIcons.calendarDays, C.purple,
      (l) => l.settingsWeeklyLookbackRowTitle,
      words: 'week woche sunday sonntag summary zusammenfassung recap'),
  SettingsEntry.row(_notifications, LucideIcons.radar, C.green,
      (l) => l.settingsDetectedWorkoutsRowTitle,
      words: 'activity aktivität automatic automatisch erkannt training'),
  SettingsEntry.row(_notifications, LucideIcons.moon, C.blue,
      (l) => l.activityNapAlerts,
      words: 'nap nickerchen mittagsschlaf powernap automatic automatisch'),
  SettingsEntry.row(_notifications, LucideIcons.footprints, C.orange,
      (l) => l.settingsMovementNudgeRowTitle,
      words: 'sitting sitzen inactive inaktiv stand up aufstehen desk '
          'schreibtisch posture haltung move'),
  SettingsEntry.row(_notifications, LucideIcons.moonStar, C.indigo,
      (l) => l.settingsWindDownRowTitle,
      words: 'bedtime schlafenszeit bett go to bed schlafen gehen'),
  SettingsEntry.row(_notifications, LucideIcons.trophy, C.orange,
      (l) => l.settingsStepGoalAlertsRowTitle,
      words: 'steps schritte ziel reached erreicht'),
  SettingsEntry.row(_notifications, LucideIcons.pill, C.blue,
      (l) => l.settingsMedicationRemindersRowTitle,
      words: 'meds pills tabletten medikamente dose dosis einnahme'),
  SettingsEntry.row(_notifications, LucideIcons.notebookPen, C.purple,
      (l) => l.settingsDailyCheckInRowTitle,
      words: 'journal tagebuch mood stimmung evening abend diary'),
  SettingsEntry.row(_notifications, LucideIcons.glassWater, C.teal,
      (l) => l.settingsWaterReminderRowTitle,
      covers: [(l) => l.settingsRemindMeEveryRowTitle],
      words: 'drink trinken wasser hydration interval intervall'),
  _page(_relay, LucideIcons.bellRing, C.purple,
      when: (f) => f.band && f.android,
      covers: [
        (l) => l.bandNotifAppsArmed,
        _tr('Last notification', 'Letzte Benachrichtigung'),
      ],
      words: 'whatsapp telegram signal messages nachrichten calls anrufe '
          'vibrate vibration vibrieren strap band relay'),
  SettingsEntry.row(_relay, LucideIcons.bellOff, C.red,
      _tr('Do Not Disturb', 'Nicht stören'),
      when: (f) => f.band && f.android,
      under: (l) => l.bandNotifBuzzOnAppNotifs,
      words: 'dnd silent lautlos stumm mute quiet ruhe focus fokus'),
  SettingsEntry.row(_relay, LucideIcons.star, C.red,
      _tr('Exceptions buzz anyway', 'Ausnahmen trotzdem vibrieren'),
      when: (f) => f.band && f.android,
      under: (l) => l.bandNotifBuzzOnAppNotifs,
      words: 'priority priorität favourites favoriten important wichtig dnd'),
  SettingsEntry.row(_relay, LucideIcons.moon, C.indigo,
      _tr('Quiet until the alarm', 'Still bis zum Wecker'),
      when: (f) => f.band && f.android,
      under: (l) => l.bandNotifBuzzOnAppNotifs,
      covers: [_from, _noAlarm],
      words: 'night nacht nachtruhe sleep schlaf silent lautlos'),
  SettingsEntry.row(_notifications, LucideIcons.moon, C.indigo,
      (l) => l.settingsQuietHoursRowTitle,
      covers: [
        (l) => l.settingsQuietHoursStartsRowTitle,
        (l) => l.settingsQuietHoursEndsRowTitle,
        (l) => l.settingsHealthExceptionsBreakThroughRowTitle,
      ],
      words: 'night nacht silent lautlos do not disturb nicht stören dnd'),
  SettingsEntry.row(_app, LucideIcons.droplet, C.pink,
      (l) => l.settingsCycleTrackingRowTitle,
      words: 'period periode menstruation zyklus ovulation eisprung'),
  SettingsEntry.row(
      _app, LucideIcons.sun, C.yellow, (l) => l.settingsThemeRowTitle,
      words: 'dark mode light dunkel hell appearance darstellung aussehen '
          'colour color farbe'),
  SettingsEntry.row(
      _app, LucideIcons.image, C.indigo, (l) => l.settingsIconRowTitle,
      when: (f) => !f.android, words: 'app icon home screen symbol'),
  SettingsEntry.row(_app, LucideIcons.activity, C.red,
      (l) => l.settingsVitalsOnlyRowTitle,
      words: 'hide scores ausblenden recovery strain stress simple einfach'),
  _page(_voiceCues, LucideIcons.volume2, C.teal,
      covers: [(l) => l.voiceCuesSwitchTitle],
      words: 'speech voice stimme sprache ansagen sound ton workout'),
  SettingsEntry.row(_app, LucideIcons.map, C.green,
      (l) => l.settingsWorkoutMapRowTitle,
      words: 'route strecke gps karte'),
  SettingsEntry.row(
      _app, LucideIcons.mapPin, C.green, (l) => l.settingsLiveMapRowTitle,
      words: 'route strecke gps karte run laufen ride radfahren carto '
          'location standort'),
  SettingsEntry.row(
      _app, LucideIcons.pause, C.orange, (l) => l.settingsAutoPauseRowTitle,
      words: 'gps run laufen ride radfahren stop anhalten pausieren'),

  // ── Connections ──
  _page(_connections, LucideIcons.plug, C.purple,
      words: 'apps services dienste integrations link verknüpfen'),
  _page(_health, LucideIcons.heartPulse, C.red,
      covers: [
        (l) => l.settingsWriteToHealthStoreRowTitle(HealthExporter.storeName),
        (l) => l.settingsHealthManageStoreRowTitle(HealthExporter.storeName),
        (l) => l.settingsHealthRequestPermsTitle,
      ],
      words: 'google fit samsung health apple health sync write schreiben '
          'permissions berechtigungen'),
  SettingsEntry.row(_connections, LucideIcons.chartLine, C.blue,
      _ui('intervals.icu'),
      words: 'training upload hochladen strava garmin send senden account '
          'konto login sign in anmelden'),
  SettingsEntry.row(_connections, LucideIcons.cloudSun, C.teal,
      (l) => l.connectedAppsWeather,
      words: 'wetter luft temperature temperatur heat hitze pollen quality '
          'location standort'),
  if (!LeanBuild.on)
    SettingsEntry.row(_connections, LucideIcons.calendar, C.indigo,
        (l) => l.connectedAppsCalendar, words: 'kalender events termine'),
  SettingsEntry.row(_connections, LucideIcons.lightbulb, C.yellow,
      _ui('Philips Hue'),
      words: 'lights licht lampen sunrise sonnenaufgang dim dimmen'),

  // ── Analytics ──
  _page(_analytics, LucideIcons.chartLine, C.teal,
      words: 'analyse auswertung calculation berechnung'),
  SettingsEntry.row(_analytics, LucideIcons.moonStar, C.indigo,
      (l) => l.settingsSleepHmmRowTitle,
      words: 'sleep stages schlafphasen rem deep tiefschlaf algorithm '
          'algorithmus'),
  SettingsEntry.row(_analytics, LucideIcons.footprints, C.teal,
      (l) => l.settingsStepsRowTitle,
      words: 'phone counter handy schrittzähler pedometer count zählen'),
  SettingsEntry.row(
      _analytics,
      LucideIcons.sunrise,
      C.teal,
      _tr('Count steps from waking up', 'Schritte ab dem Aufwachen zählen'),
      words: 'midnight mitternacht day tag'),
  SettingsEntry.row(
      _analytics,
      LucideIcons.history,
      C.teal,
      _tr('Earlier steps from Health Connect',
          'Frühere Schritte aus Health Connect'),
      when: (f) => f.phoneSteps,
      words: 'backfill import nachtragen past vergangene history verlauf'),
  _page(_stepCalibration, LucideIcons.footprints, C.teal,
      when: _band,
      words: 'steps schritte accuracy genauigkeit kalibrieren walk gehen'),
  SettingsEntry.row(_analytics, LucideIcons.refreshCcw, C.blue,
      (l) => l.dataReanalyzeEverything,
      words: 'recalculate recompute neu berechnen refresh auswerten scores'),

  // ── Data & storage ──
  _page(_data, LucideIcons.database, C.green),
  _page(_export, LucideIcons.download, C.green,
      covers: [
        (l) => l.dataExportDates,
        (l) => l.dataExportScopeFull,
        (l) => l.dataExportScopeMetrics,
        (l) => l.dataExportScopeSettings,
        (l) => l.dataExportFormatDb,
        (l) => l.dataExportFormatCsv,
        (l) => l.dataExportFormatEncrypted,
      ],
      words: 'csv excel spreadsheet tabelle database datenbank share teilen '
          'save speichern'),
  _page(_backup, LucideIcons.hardDriveDownload, C.purple,
      covers: [(l) => l.dataHowOften, (l) => l.dataLastBackup],
      words: 'sicherung sichern automatic automatisch copy kopie daily '
          'täglich'),
  SettingsEntry.row(_backup, LucideIcons.folder, C.purple,
      (l) => l.dataBackupFolder,
      covers: [(l) => l.dataBackupFolderUseDefault],
      words: 'backup location speicherort ordner path pfad'),
  SettingsEntry.row(_backup, LucideIcons.hardDriveDownload, C.teal,
      (l) => l.dataBackUpNow,
      words: 'backup sicherung manual manuell'),
  _page(_import, LucideIcons.upload, C.orange,
      words: 'restore wiederherstellen backup sicherung load laden'),
  SettingsEntry.row(
      _import, LucideIcons.upload, C.orange, (l) => l.dataImportFile,
      words: 'restore wiederherstellen backup sicherung database datenbank '
          'csv whoop garmin oura'),
  SettingsEntry.row(_import, LucideIcons.utensilsCrossed, C.domFood,
      (l) => l.settingsImportFoodCsvRowTitle,
      words: 'nutrition ernährung essen calories kalorien myfitnesspal'),
  SettingsEntry.row(
      _import, LucideIcons.smartphone, C.blue, (l) => l.dataFromYourPhone,
      words: 'health connect apple health blood pressure blutdruck glucose '
          'glukose temperature temperatur handy'),
  _page(_storage, LucideIcons.database, C.teal,
      covers: [(l) => l.storageOnDisk, (l) => l.storageCatFree],
      words: 'space platz size größe speicherplatz memory full voll'),
  SettingsEntry.row(
      _storage, LucideIcons.archive, C.teal, (l) => l.dataKeepHistory,
      words: 'raw rohdaten history verlauf delete löschen days tage'),
  SettingsEntry.row(
      _storage, LucideIcons.minimize2, C.blue, (l) => l.dataCompact,
      words: 'free space platz freigeben clean aufräumen vacuum'),
  SettingsEntry.row(_data, LucideIcons.trash2, C.red,
      (l) => l.settingsResetAllDataRowTitle,
      words: 'delete löschen erase wipe factory werkseinstellungen'),

  // ── Privacy ──
  _page(_privacy, LucideIcons.shield, C.orange,
      words: 'datenschutz security sicherheit'),
  SettingsEntry.row(_privacy, LucideIcons.bug, C.orange,
      (l) => l.settingsCrashReportsRowTitle,
      words: 'telemetry telemetrie statistics statistik usage nutzung '
          'absturz diagnostics diagnose'),
  SettingsEntry.row(_privacy, LucideIcons.scanBarcode, C.domFood,
      (l) => l.settingsBarcodeLookupRowTitle,
      words: 'food essen scanner scan open food facts lebensmittel'),
  SettingsEntry.row(
      _privacy, LucideIcons.lock, C.blue, (l) => l.settingsAppLockRowTitle,
      words: 'pin password passwort fingerprint fingerabdruck face id '
          'biometric biometrie security sicherheit sperre'),
  SettingsEntry.row(_privacy, LucideIcons.cloudUpload, C.red,
      (l) => l.settingsContributeHealthDataRowTitle,
      when: (f) => f.healthShare,
      words: 'upload hochladen share teilen donate spenden'),
  SettingsEntry.row(_privacy, LucideIcons.refreshCw, C.blue,
      (l) => l.settingsCheckForUpdatesRowTitle,
      when: (f) => f.updateChecks,
      words: 'new version neue version aktualisierung apk release'),

  // ── Advanced ──
  _page(_advanced, LucideIcons.workflow, C.n500,
      words: 'expert experte erweitert'),
  _page(_automation, LucideIcons.workflow, C.indigo,
      words: 'automation automatisierung intent token macrodroid '
          'kurzbefehle'),
  SettingsEntry.row(_advanced, LucideIcons.layoutGrid, C.purple,
      (l) => l.settingsComponentGalleryRowTitle,
      when: (f) => f.developer),
  SettingsEntry.row(_advanced, LucideIcons.code, C.n500,
      (l) => l.settingsDeveloperModeRowTitle,
      when: (f) => f.developer),

  // ── the rest of Profile ──
  if (!LeanBuild.on) ...[
    SettingsEntry.act(LucideIcons.code, C.n500, (l) => l.profileGithubTitle,
        (c) => open3rdPartyLink(kGithubUrl),
        glyph: brandGlyph('assets/icons/github.svg'),
        words: 'community source code quellcode'),
    SettingsEntry.act(LucideIcons.messagesSquare, C.orange,
        (l) => l.profileRedditTitle, (c) => open3rdPartyLink(kRedditUrl),
        glyph: brandGlyph('assets/icons/reddit.svg'),
        words: 'community forum'),
    SettingsEntry.act(LucideIcons.messagesSquare, C.indigo,
        (l) => l.profileDiscordTitle, (c) => open3rdPartyLink(kDiscordUrl),
        glyph: brandGlyph('assets/icons/discord.svg'),
        words: 'community chat'),
    SettingsEntry.act(LucideIcons.heartHandshake, C.pink,
        (l) => l.profileSponsorTitle, (c) => open3rdPartyLink(kSponsorUrl),
        words: 'community donate spenden unterstützen'),
  ],
  SettingsEntry.act(LucideIcons.circleHelp, C.blue, (l) => l.profileHelpRow,
      (c) => _push(c, helpScreenFor(c)),
      external: false,
      words: 'guide anleitung how to tutorial support faq'),
  _page(_report, LucideIcons.messageSquareWarning, C.orange,
      words: 'bug error fehler feedback support contact kontakt problem '
          'log protokoll'),
  SettingsEntry.act(
      LucideIcons.scale,
      C.n500,
      (l) => l.settingsNoticesLicencesRowTitle,
      (c) => launchUrl(
          Uri.parse('https://openstrap.github.io/edge/notice.html'),
          mode: LaunchMode.externalApplication),
      words: 'license legal rechtliches open source'),
];

Future<void> _push(BuildContext c, Widget page) =>
    Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page));

// ══════════════════ MATCHING ══════════════════

final _notAWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

List<String> _words(String s) =>
    [for (final w in searchFold(s).split(_notAWord)) if (w.isNotEmpty) w];

final _en = lookupAppLocalizations(const Locale('en'));
final _de = lookupAppLocalizations(const Locale('de'));

/// Typed along with the word that matters ("find my phone", "Wecker
/// einstellen"). Beside others, a hit need not have them.
final _fillers = {
  ..._words('a an the my me to of in on at for and or with how turn off now '
      'change set der die das den dem ein eine einen mein meine meinen im am '
      'an auf aus für und oder mit zu zum zur wie bei jetzt ändern einstellen '
      'einschalten ausschalten'),
};

/// Written without spaces, so a word there is seldom one of its own.
final _spaceless = RegExp(r'[\p{Script=Han}\p{Script=Thai}]', unicode: true);

/// What a word may have more than the one it is found by: "alarms", "Zonen".
const _endings = {'s', 'es', 'e', 'n', 'en', 'er', 'ern', 'ing'};

/// Whether [asked] is found in [word].
///
/// From four letters on also inside it ("wecker" in "Reservewecker"). Fewer
/// only say how a word begins: "age" stands in "storage" and in "language"
/// as well.
bool _in(String word, String asked) =>
    asked.length < 4 && !_spaceless.hasMatch(asked)
        ? word.startsWith(asked)
        : word.contains(asked) ||
            (word.length >= 4 &&
                asked.startsWith(word) &&
                _endings.contains(asked.substring(word.length)));

/// An entry with its texts ready to be compared: in the language of the app,
/// in English and in German, so a name read in a guide works too.
class _Known {
  final SettingsEntry entry;

  /// Its name, and those of the rows it stands for.
  final Set<String> titles, covers;

  /// What people also call it, as it is written in the index.
  final String called;

  /// The words of its name, and of all the app prints about it: the name, the
  /// way there and the rows it stands for. In all three languages ([title],
  /// [printed]) and in the app's own ([own], [near]).
  final Set<String> title, printed, own, near;

  /// All of it, [called] included.
  final Set<String> all;

  _Known._(this.entry, this.titles, this.covers, this.called, this.own,
      this.near, Set<String> roads)
      : title = _split(titles),
        printed = _split({...titles, ...covers, ...roads}),
        all = _split({...titles, ...covers, ...roads, called});

  factory _Known(SettingsEntry e, AppLocalizations l) {
    String plain(String s) => _words(s).join(' ');
    Set<String> covers(AppLocalizations x) =>
        {for (final t in e.covers) plain(t(x))};
    final langs = [l, _en, _de];
    return _Known._(
      e,
      {for (final x in langs) plain(e.title(x))},
      {for (final x in langs) ...covers(x)},
      plain(e.words),
      _split({plain(e.title(l))}),
      _split({plain(e.title(l)), plain(e.road(l)), ...covers(l)}),
      {for (final x in langs) plain(e.road(x))},
    );
  }

  static Set<String> _split(Set<String> of) =>
      {for (final s in of) ...s.split(' ')};
}

/// Finds settings in the language of [l].
class SettingsFinder {
  final List<_Known> _known;

  SettingsFinder(AppLocalizations l)
      : _known = [for (final e in settingsIndex) _Known(e, l)];

  /// What [query] finds, best first. Every word of it that matters has to be
  /// in the entry: in its name, in what stands around it, or among the words
  /// people also use for it.
  List<SettingsEntry> find(String query, SettingsFacts facts) {
    final typed = _words(query);
    if (typed.isEmpty) return const [];
    final whole = typed.join(' ');
    final telling = [
      for (final w in typed)
        if (!_fillers.contains(w)) w,
    ];
    final asked = telling.isEmpty ? typed : telling;
    bool begins(Set<String> among, String a) =>
        among.any((w) => w.startsWith(a));
    bool holds(Set<String> among, String a) => among.any((w) => _in(w, a));

    // In a language the app is not shown in, a word counts from its beginning
    // first: "sign in" is not looking for "Design".
    int? rank(_Known k) {
      if (k.titles.any((t) => t.startsWith(whole))) return 0;
      if (k.covers.any((t) => t.startsWith(whole))) return 1;
      if (asked.every((a) => begins(k.title, a))) return 2;
      if (asked.every((a) => holds(k.own, a))) return 3;
      if (asked.every((a) => holds(k.near, a) || begins(k.printed, a))) {
        return 4;
      }
      if (' ${k.called} '.contains(' $whole ')) return 5;
      if (asked.every((a) => holds(k.all, a))) return 6;
      return null;
    }

    // Within one rank in the order of the pages.
    final ranks = List.generate(7, (_) => <SettingsEntry>[]);
    for (final k in _known) {
      if (k.entry.when != null && !k.entry.when!(facts)) continue;
      if (rank(k) case final r?) ranks[r].add(k.entry);
    }
    return [for (final r in ranks) ...r];
  }
}

// ══════════════════ THE FIELD ══════════════════

/// The search field above [child], the groups of the Profile page. While
/// something is typed, what it finds stands in their place.
class SettingsSearch extends StatefulWidget {
  final Widget child;

  /// Opens a hit's page. Returns when it is left again.
  final Future<void> Function(Widget page)? onOpen;

  const SettingsSearch({super.key, required this.child, this.onOpen});

  @override
  State<SettingsSearch> createState() => _SettingsSearchState();
}

class _SettingsSearchState extends State<SettingsSearch> {
  final _field = TextEditingController();
  String get _query => _field.text.trim();

  /// Made for the first letter typed, and again when the language changes.
  SettingsFinder? _finder;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _finder = null;
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _clear() => setState(_field.clear);

  void _open(BuildContext c, SettingsEntry e, AppLocalizations l) {
    // The keyboard is not wanted on the page, nor back when it is left.
    FocusManager.instance.primaryFocus?.unfocus();
    if (e.act case final act?) return act(c);
    final page = e.isRow
        ? FindRow(
            title: e.title(l), under: e.under?.call(l), child: e.page!.open())
        : e.page!.open();
    unawaited(widget.onOpen?.call(page) ?? _push(c, page));
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c) ?? _en;
    final searching = _query.isNotEmpty;
    final label = tr(c, 'Search settings', 'Einstellungen durchsuchen');
    return PopScope(
      // Back leaves the search first, then the page.
      canPop: !searching,
      onPopInvokedWithResult: (left, _) {
        if (!left) _clear();
      },
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: S.x4),
          child: Container(
            constraints: const BoxConstraints(minHeight: S.tap),
            padding: EdgeInsets.only(
                left: S.x4, right: _field.text.isEmpty ? S.x4 : 0),
            decoration: BoxDecoration(color: p.card2, borderRadius: R.rMd),
            child: Row(children: [
              Icon(LucideIcons.search, size: 17, color: p.ink3),
              const SizedBox(width: S.x2),
              Expanded(
                child: Semantics(
                  label: label,
                  textField: true,
                  child: TextField(
                    key: const ValueKey('settings-search'),
                    controller: _field,
                    onChanged: (_) => setState(() {}),
                    // A German word on an English keyboard stays as typed.
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    style: F.body.copyWith(color: p.ink),
                    cursorColor: p.on(C.blue),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(vertical: S.x3),
                      hintText: label,
                      hintStyle: F.body.copyWith(color: p.ink3),
                    ),
                  ),
                ),
              ),
              if (_field.text.isNotEmpty)
                Pressable(
                  semanticLabel: tr(c, 'Clear search', 'Suche leeren'),
                  onTap: _clear,
                  child: Icon(LucideIcons.x, size: 17, color: p.ink3),
                ),
            ]),
          ),
        ),
        Expanded(child: searching ? _hits(c, l) : widget.child),
      ]),
    );
  }

  Widget _hits(BuildContext c, AppLocalizations l) {
    final p = P.of(c);
    final hits =
        (_finder ??= SettingsFinder(l)).find(_query, SettingsFacts.of(c));
    return ListView(
      // Without a key of its own this list takes over how far the page, or the
      // hits of the word before, had been scrolled.
      key: ValueKey(_query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(S.x4, S.x4, S.x4, S.x10),
      children: [
        if (hits.isEmpty)
          Semantics(
            liveRegion: true,
            child: StatusCard(
              tr(c, 'Nothing found', 'Nichts gefunden'),
              tr(c, 'Try a shorter word or another name for it.',
                  'Versuch ein kürzeres Wort oder einen anderen Namen dafür.'),
              icon: LucideIcons.searchX,
            ),
          )
        else ...[
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(S.x1, 0, S.x1, S.x2),
              child: Text(
                hits.length == 1
                    ? tr(c, '1 result', '1 Treffer')
                    : tr(c, '${hits.length} results',
                        '${hits.length} Treffer'),
                style: F.over.copyWith(color: p.ink3),
              ),
            ),
          ),
          Surface(
            pad: const EdgeInsets.symmetric(horizontal: S.x4),
            child: Column(children: [
              for (final (i, e) in hits.indexed) ...[
                if (i > 0) Divider(color: p.line, height: 1),
                if (e.glyph case final glyph?)
                  SetRow.brand(glyph, e.color, e.title(l),
                      external: e.external, onTap: () => _open(c, e, l))
                else
                  SetRow(e.icon, e.color, e.title(l),
                      sub: e.road(l),
                      external: e.external,
                      onTap: () => _open(c, e, l)),
              ],
            ]),
          ),
        ],
      ],
    );
  }
}

// ══════════════════ THE WAY TO THE ROW ══════════════════

/// [child] with its row called [title] in view, tinted for a moment and read
/// out first.
///
/// The row is found by its name, so no page has to know about the search. A
/// long page builds its rows as they come into view and some wait for a read,
/// so this walks down the page, and again when the page has grown, until the
/// row is there or the user scrolls.
class FindRow extends StatefulWidget {
  final String title;

  /// The row to show when [title] is not on the page.
  final String? under;
  final Widget child;

  const FindRow(
      {super.key, required this.title, this.under, required this.child});

  @override
  State<FindRow> createState() => FindRowState();
}

class FindRowState extends State<FindRow> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: Motion.reveal * 2.5,
    // The tint is a pointer, not decoration: with reduced motion it stands
    // still instead of fading (see [_GlowPainter]).
    animationBehavior: AnimationBehavior.preserve,
  );
  final _asked = Stopwatch()..start();
  Element? _row;
  bool _looking = false, _over = false;

  /// The name of the row that was found, once one was.
  String? get found => _found;
  String? _found;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  /// What carries [name] among the things built so far: its [SetRow] (true),
  /// else the button or the plain text that reads so.
  (Element?, bool) _named(String name) {
    Element? row, text;
    void visit(Element e) {
      if (row != null) return;
      final w = e.widget;
      if (w is SetRow && w.title == name) {
        row = e;
        return;
      }
      if (text == null &&
          w is Text &&
          (w.data ?? w.textSpan?.toPlainText()) == name &&
          // Not the title in the bar above the page.
          e.findAncestorStateOfType<ScrollableState>() != null) {
        text = e;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    if (row != null || text == null) return (row, true);
    Element? button;
    text!.visitAncestorElements((a) {
      if (a.widget is Pressable) button = a;
      return button == null && a.widget is! Scrollable;
    });
    return (button ?? text, false);
  }

  /// The page's own list: the first one down the tree.
  ScrollPosition? _list() {
    ScrollableState? list;
    void visit(Element e) {
      if (list != null) return;
      if (e is StatefulElement) {
        final s = e.state;
        if (s is ScrollableState &&
            axisDirectionToAxis(s.axisDirection) == Axis.vertical) {
          list = s;
          return;
        }
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    final at = list?.position;
    return at != null && at.hasContentDimensions ? at : null;
  }

  /// Moves the list to [to] and waits until its rows there are built. False
  /// when there is nothing left to look for.
  Future<bool> _go(ScrollPosition list, double to) async {
    if (list.pixels != to) {
      list.jumpTo(to);
      await WidgetsBinding.instance.endOfFrame;
    }
    return mounted && !_over;
  }

  Future<void> _look() async {
    if (_looking || _over || !mounted) return;
    _looking = true;
    try {
      final names = [widget.title, ?widget.under];
      // The row itself ends the walk. Anything less is only remembered, and
      // taken when the whole page has nothing better.
      var best = names.length * 2;
      String? instead;
      var insteadAt = 0.0;
      for (var steps = 0;; steps++) {
        final list = _list();
        for (final (i, name) in names.indexed) {
          final (row, isRow) = _named(name);
          if (row == null) continue;
          final rank = isRow ? i : i + names.length;
          if (rank == 0) return _show(row, name);
          if (rank >= best) continue;
          (best, instead, insteadAt) = (rank, name, list?.pixels ?? 0);
        }
        if (list == null) break;
        // A second walk (the page has grown) starts over from the top.
        if (steps == 0 && list.pixels > 0) {
          if (!await _go(list, 0)) return;
          continue;
        }
        if (list.pixels >= list.maxScrollExtent - .5 || steps > 60) break;
        if (!await _go(
            list,
            math.min(list.pixels + list.viewportDimension * .7,
                list.maxScrollExtent))) {
          return;
        }
      }
      if (_list() case final list?) {
        if (!await _go(list, math.min(insteadAt, list.maxScrollExtent))) return;
      }
      if (instead == null) return;
      final (row, _) = _named(instead);
      if (row != null) _show(row, instead);
    } finally {
      _looking = false;
    }
  }

  void _show(Element row, String name) {
    _row = row;
    _found = name;
    final list = row.findAncestorStateOfType<ScrollableState>();
    final box = row.renderObject, view = list?.context.findRenderObject();
    if (box is RenderBox && view is RenderBox && box.hasSize) {
      final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
      if (top < 0 || top + box.size.height > view.size.height) {
        Scrollable.ensureVisible(row, alignment: .3);
      }
    }
    if (_glow.isAnimating || _glow.isCompleted) return;
    _glow.forward().whenCompleteOrCancel(() => _over = true);
    // Once the page has slid in: before that the screen reader is still
    // reading where it was.
    void focus() {
      if (mounted && row.mounted) {
        row.renderObject?.sendSemanticsEvent(const FocusSemanticEvent());
      }
    }

    final slide = ModalRoute.of(context)?.animation;
    if (slide == null || slide.isCompleted) return focus();
    void arrived(AnimationStatus s) {
      if (s != AnimationStatus.completed) return;
      slide.removeStatusListener(arrived);
      focus();
    }

    slide.addStatusListener(arrived);
  }

  /// The page has grown or shrunk: a read has landed, or a row was built.
  void _grown() {
    // What takes longer than this no longer belongs to the tap that asked.
    if (_over || _asked.elapsedMilliseconds > 5000) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _over || _looking) return;
      final row = _row;
      if (row != null && row.mounted && _found == widget.title) {
        _show(row, widget.title);
      } else {
        unawaited(_look());
      }
    });
  }

  /// Where the found row is now, inside the list it scrolls in.
  (Rect, Rect)? _place() {
    final row = _row;
    if (row == null || !row.mounted || !mounted) return null;
    final me = context.findRenderObject(), box = row.renderObject;
    final list = row.findAncestorStateOfType<ScrollableState>();
    final view = list?.context.findRenderObject();
    if (me is! RenderBox || box is! RenderBox || !box.hasSize) return null;
    Rect of(RenderBox b) =>
        MatrixUtils.transformRect(b.getTransformTo(me), Offset.zero & b.size);
    return (
      of(box),
      view is RenderBox && view.hasSize ? of(view) : Offset.zero & me.size,
    );
  }

  @override
  Widget build(BuildContext c) => NotificationListener<Notification>(
        onNotification: (n) {
          if (n is ScrollMetricsNotification) _grown();
          // The user has taken over.
          if (n is UserScrollNotification) _over = true;
          return false;
        },
        child: Stack(children: [
          Positioned.fill(child: widget.child),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _GlowPainter(_glow, _place, P.of(c).on(C.blue),
                    fades: Motion.enabled(c)),
              ),
            ),
          ),
        ]),
      );
}

/// The tint over the row that was found.
class _GlowPainter extends CustomPainter implements GuideDecoration {
  final Animation<double> glow;
  final (Rect, Rect)? Function() place;
  final Color color;
  final bool fades;

  _GlowPainter(this.glow, this.place, this.color, {required this.fades})
      : super(repaint: glow);

  @override
  void paint(Canvas canvas, Size size) {
    if (glow.value <= 0 || glow.value >= 1) return;
    final at = place();
    if (at == null) return;
    final (row, list) = at;
    final left = fades ? (1 - glow.value).clamp(0.0, .4) / .4 : 1.0;
    canvas
      ..save()
      ..clipRect(list)
      ..drawRRect(
          R.rMd.toRRect(Rect.fromLTRB(
              row.left - S.x2, row.top, row.right + S.x2, row.bottom)),
          Paint()..color = color.withValues(alpha: .16 * left))
      ..restore();
  }

  @override
  bool shouldRepaint(_GlowPainter o) => o.color != color || o.fades != fades;
}

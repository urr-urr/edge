// Fork: a phone on which every settings page has all its rows, shared by the
// tests that go through all of them (plus_settings_search_test.dart,
// plus_lean_build_test.dart).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/notification_relay.dart';
import 'package:openstrap_edge/state/alarm_schedule.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/band_timers.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/lean_build.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/sync/paired_device.dart';
import 'package:openstrap_edge/sync/sync_schedule.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart' show SetRow;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'bundled_fonts.dart';

class _Relay extends NotificationRelay {
  _Relay() : super(buzz: () async {}, isConnected: () => false);
  @override
  bool get supported => true;
  @override
  bool get enabled => true;
  @override
  bool get permissionGranted => true;
}

/// A phone where every row has a reason to be there: a paired band, an alarm,
/// steps from the phone, a maker that needs the auto-start switch.
class SettingsPhoneApp extends AppState {
  SettingsPhoneApp() : super.forTesting() {
    paired = PairedDevice('AA:BB:CC:DD:EE:FF', 'SER1', generation: 'gen4');
    phoneStepsEnabled = true;
  }
  final _relay = _Relay();
  @override
  NotificationRelay get notificationRelay => _relay;
  @override
  Future<bool?> isIgnoringBatteryOptimizations() async => false;
  @override
  Future<bool> hasOemAutostartSettings() async => true;
  @override
  bool get updateChecksAvailable => true;
  @override
  bool get healthShareConsent => true;
  @override
  List<AlarmItem> get alarms =>
      const [AlarmItem(id: 'a', hour: 7, minute: 0, weekdaysMask: 127)];
}

/// Call once at the top of `main`: the database, the fonts, and before each
/// test the settings that bring a row along switched on.
void useSettingsPhone(String name) {
  late Directory dir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    dir = await Directory.systemTemp.createTemp('${name}_');
    LocalDb.dbName = p.join(dir.path, '$name.db');
  });
  tearDownAll(() async {
    await LocalDb.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    // An iPhone that can change the app's icon.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('openstrap/app_icon'),
            (call) async => call.method == 'available' ? true : null);
    SharedPreferences.setMockInitialValues({
      WakeSettings.kEnabled: true,
      SyncSchedule.kNightPause: true,
      'notif_relay_enabled': true,
      'notif_water': true,
      'zone_alert_enabled': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    await Prefs.reload();
    BandTimers.debugSupported = true;
  });
  tearDown(() {
    BandTimers.debugSupported = false;
    LeanBuild.debugOverride = null;
  });
}

/// Puts [home] on that phone.
Future<void> show(WidgetTester t, Widget home,
    {String lang = 'en',
    double width = 390,
    double height = 844,
    double scale = 1}) async {
  t.view.physicalSize = Size(width * 3, height * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final app = SettingsPhoneApp()
    ..repo = LocalRepositoryImpl(getProfileMap: () => const {});
  addTearDown(app.dispose);
  await t.pumpWidget(MultiProvider(
    key: UniqueKey(),
    providers: [
      ChangeNotifierProvider<AppState>.value(value: app),
      ChangeNotifierProvider(create: (_) => LocaleController.seed(null)),
      ChangeNotifierProvider(create: (_) => CoachConfig()),
      ChangeNotifierProvider(
          create: (_) => UnitsController.seed(UnitSystem.metric)),
      ChangeNotifierProvider(
          create: (_) =>
              ThemeController.seed(AppThemeChoice.light, Brightness.light)),
      ChangeNotifierProvider(
          create: (_) => ClockFormatController.seed(ClockFormat.h24)),
    ],
    child: MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    ),
  ));
}

/// Until the page has read what it reads and stands still.
Future<void> settle(WidgetTester t, {int ms = 1200}) async {
  for (var i = 0; i < ms ~/ 60; i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)));
    await t.pump(const Duration(milliseconds: 60));
  }
}

/// The names of the rows on the page.
List<String> rows(WidgetTester t) => [
      for (final r in t.widgetList<SetRow>(find.byType(SetRow))) r.title,
    ];

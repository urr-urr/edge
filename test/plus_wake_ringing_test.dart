// Fork: the phone alarm keeps ringing until someone stops it.
//
// With the screen off Android opens the app by itself when the alarm rings, and
// the plugin reports that exactly like a tap on the notification. The app took
// it for one: the alarm was silent after a quarter of a second, the band stopped
// buzzing with it, and the user slept on.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsFlag;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show AndroidFlutterLocalNotificationsPlugin;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/notification_service.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:openstrap_edge/state/wake_ringing.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The notifications the OS is showing. [showing] null: it does not answer.
class _Phone implements NotificationService {
  _Phone([Set<int>? showing = const {}])
      : showing = showing == null ? null : {...showing};
  Set<int>? showing;
  int asked = 0;

  @override
  Future<Set<int>?> activeIds() async {
    asked++;
    return showing == null ? null : {...showing!};
  }

  @override
  Future<bool> cancel(int id) async {
    showing?.remove(id);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _ahead = NotificationService.idWakeAheadBase;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  group('what the plugin reports', () {
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = binding.defaultBinaryMessenger;
    late List<int> cancelled;
    late int opened, stopped;

    setUp(() async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      cancelled = [];
      opened = stopped = 0;
      messenger.setMockMethodCallHandler(plugin, (call) async {
        if (call.method == 'cancel') {
          cancelled.add((call.arguments as Map)['id'] as int);
        }
        return call.method == 'initialize' ? true : null;
      });
      messenger.setMockMethodCallHandler(
          const MethodChannel('flutter_timezone'), (_) async => 'Europe/Berlin');
      NotificationService.onWakeOpened = () => opened++;
      NotificationService.onWakeStopped = () => stopped++;
      await NotificationService.instance.init();
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(plugin, null);
      NotificationService.onWakeOpened = NotificationService.onWakeStopped = null;
    });

    /// What FlutterLocalNotificationsPlugin.java sends: type 0 when the
    /// notification's own intent opened the app, 1 for one of its buttons.
    Future<void> report(int id, {String? action, String? payload}) async {
      await messenger.handlePlatformMessage(
          plugin.name,
          plugin.codec.encodeMethodCall(
              MethodCall('didReceiveNotificationResponse', {
            'notificationId': id,
            'actionId': action,
            'input': null,
            'payload': payload,
            'notificationResponseType': action == null ? 0 : 1,
          })),
          (_) {});
      await pumpEventQueue();
    }

    test('the app opened from the ringing alarm: it rings on', () async {
      for (final id in [NotificationService.idWakeBackup, _ahead, _ahead + 4]) {
        await report(id);
      }
      expect(cancelled, isEmpty);
      expect(stopped, 0, reason: 'the band goes on buzzing too');
      expect(opened, 3, reason: 'the app offers Stop');
    });

    test('its Stop button ends it', () async {
      await report(_ahead, action: NotificationService.wakeStopAction);
      expect(cancelled, [_ahead]);
      expect((stopped, opened), (1, 0));
    });

    test('that of the test alarm says nothing about being up', () async {
      await report(NotificationService.idWakeTest,
          action: NotificationService.wakeStopAction);
      expect(cancelled, [NotificationService.idWakeTest]);
      expect((stopped, opened), (0, 0));
    });

    test('any other notification still opens its page', () async {
      final routes = <String>[];
      final sub = NotificationService.instance.taps.listen(routes.add);
      await report(1001, payload: 'sleep');
      await sub.cancel();
      expect(routes, ['sleep']);
      expect((stopped, opened), (0, 0));
    });
  });

  group('Stop in the app', () {
    late _Phone phone;
    late int stops;
    final screen = find.byType(WakeRingingScreen);

    Future<void> show(WidgetTester t, {Locale locale = const Locale('en')}) async {
      stops = 0;
      await t.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => WakeRingingScope(
          watch: WakeRinging(
              notifications: phone, clock: () => DateTime(2026, 12, 23, 7, 2)),
          onStop: () async {
            stops++;
            phone.showing?.removeWhere(NotificationService.isWakeId);
          },
          child: child!,
        ),
        home: const Scaffold(body: TextField()),
      ));
      await t.pump();
    }

    testWidgets('no alarm: nothing in the way, and nobody keeps asking',
        (t) async {
      phone = _Phone({1001, 2300});
      await show(t);
      expect(screen, findsNothing);
      await t.pump(const Duration(minutes: 5));
      expect(phone.asked, 1);
    });

    testWidgets('ringing: the time and Stop, over whatever was open', (t) async {
      phone = _Phone();
      await show(t);
      await t.enterText(find.byType(TextField), 'half written');
      phone.showing = {_ahead};
      NotificationService.onWakeOpened!();
      await t.pump();
      expect(screen, findsOneWidget);
      expect(find.textContaining('7:02'), findsOneWidget);

      await t.tap(find.text('Stop'));
      await t.pump();
      expect(stops, 1);
      expect(screen, findsNothing);
      await t.pump(WakeRinging.every);
      expect(screen, findsNothing);
      expect(find.text('half written'), findsOneWidget);
    });

    testWidgets('in German', (t) async {
      phone = _Phone({_ahead});
      await show(t, locale: const Locale('de'));
      expect(find.text('Stopp'), findsOneWidget);
      expect(find.text('Es ist Zeit aufzuwachen'), findsOneWidget);
      await t.tap(find.text('Stopp'));
      await t.pump(WakeRinging.every);
    });

    testWidgets('Stop is in view on a small phone with the largest text',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 3.1;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in const [Size(320, 480), Size(640, 320)]) {
        t.view.physicalSize = size;
        phone = _Phone({_ahead});
        await show(t);
        expect(find.text('Stop').hitTestable(), findsOneWidget, reason: '$size');
        final button = t.getRect(find.byType(Pressable));
        expect(button.height, greaterThanOrEqualTo(120));
        expect((Offset.zero & size).contains(button.bottomRight), isTrue,
            reason: '$size');
        phone.showing = {};
        await t.pump(WakeRinging.every);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('stopped on the lock screen, or by the pulse: gone here too',
        (t) async {
      phone = _Phone({NotificationService.idWakeBackup});
      await show(t);
      expect(screen, findsOneWidget);
      phone.showing = {};
      await t.pump(WakeRinging.every);
      await t.pump();
      expect(screen, findsNothing);
      expect(stops, 0);
    });

    testWidgets('it did not stop: the offer comes back', (t) async {
      phone = _Phone({_ahead});
      await show(t);
      await t.tap(find.text('Stop'));
      phone.showing = {_ahead};
      await t.pump();
      expect(screen, findsNothing);
      await t.pump(WakeRinging.every);
      await t.pump();
      expect(screen, findsOneWidget);
      await t.tap(find.text('Stop'));
      await t.pump(WakeRinging.every);
    });

    testWidgets('an OS that does not answer has not said it stopped', (t) async {
      phone = _Phone({_ahead});
      await show(t);
      phone.showing = null;
      await t.pump(WakeRinging.every);
      await t.pump();
      expect(screen, findsOneWidget);
      phone.showing = {};
      await t.pump(WakeRinging.every);
      await t.pump();
      expect(screen, findsNothing);
    });

    testWidgets('out of sight it asks nothing, back in view it looks', (t) async {
      phone = _Phone({_ahead});
      await show(t);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      final asked = phone.asked;
      await t.pump(const Duration(minutes: 1));
      expect(phone.asked, asked);

      phone.showing = {};
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      await t.pump();
      expect(screen, findsNothing);
    });

    testWidgets('nothing below it can be reached by touch or screen reader',
        (t) async {
      final semantics = t.ensureSemantics();
      phone = _Phone();
      await show(t);
      final field = find.semantics.byFlag(SemanticsFlag.isTextField);
      expect(field, findsOne);
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      phone.showing = {_ahead};
      NotificationService.onWakeOpened!();
      await t.pump(); // the answer of the OS ...
      await t.pump(); // ... and the frame it asks for
      expect(screen, findsOneWidget);
      expect(find.byType(TextField).hitTestable(), findsNothing);
      expect(field, findsNothing);
      // A button of its own, not the whole page read out as one.
      final stop = find.semantics.byLabel('Stop');
      expect(stop, findsOne);
      expect(stop.evaluate().single.rect.size, t.getSize(find.byType(Pressable)));
      phone.showing = {};
      await t.pump(WakeRinging.every);
      semantics.dispose();
    });
  });

  group('AppState.stopPhoneAlarm', () {
    late _Phone phone;
    late AppState app;
    setUp(() {
      phone = _Phone();
      app = AppState.forTesting()..wakeNotifications = phone;
    });
    tearDown(() => app.dispose());

    test('ends every ringing alarm, noted or not, and nothing else', () async {
      phone.showing = {1001, _ahead, _ahead + 1, NotificationService.idWakeBackup};
      await app.stopPhoneAlarm();
      expect(phone.showing, {1001});
    });

    test('is a sign of being up; ending the test alarm is not', () async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      // Two alarms noted as due. Being up calls both off.
      Prefs.setString('plus_wake_upcoming', '${now - 60}:$_ahead:2');
      phone.showing = {NotificationService.idWakeTest};
      await app.stopPhoneAlarm();
      expect(phone.showing, isEmpty);
      expect(Prefs.getString('plus_wake_upcoming', ''), isNotEmpty,
          reason: 'the real one still rings');

      phone.showing = {_ahead};
      await app.stopPhoneAlarm();
      expect(phone.showing, isEmpty);
      expect(Prefs.getString('plus_wake_upcoming', ''), isEmpty);
    });
  });

  test('the test alarm has an id of its own', () {
    final real = {
      NotificationService.idWakeBackup,
      for (var i = 0; i < NotificationService.maxWakeAheadSlots; i++) _ahead + i,
    };
    expect(real, isNot(contains(NotificationService.idWakeTest)));
    expect([...real, NotificationService.idWakeTest]
        .every(NotificationService.isWakeId), isTrue);
    expect(WakeBackup.maxAhead < NotificationService.maxWakeAheadSlots, isTrue);
    expect([null, 1001, 2411, 2899, 2920, 100000]
        .any(NotificationService.isWakeId), isFalse);
  });
}

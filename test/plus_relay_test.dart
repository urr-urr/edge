// The fork's rules for when a phone notification may buzz the band: not for a
// re-post of something old, not through Do Not Disturb, not at night before
// the alarm.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:openstrap_edge/notify/notification_relay.dart';
import 'package:openstrap_edge/notify/relay_night.dart';
import 'package:openstrap_edge/notify/relay_posts.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/sync/sync_schedule.dart';
import 'package:openstrap_edge/ui2/profile/band_notifications.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

const wa = 'com.whatsapp';
const min = 60 * 1000;

/// A WhatsApp chat as Android shows it: one notification per chat, and the
/// same id on all of them.
RelayPost chat(String name, {required int message, required int posted,
        bool blocked = false}) =>
    RelayPost(
      key: '0|$wa|1|$name|10123',
      group: '0|$wa|g:messages',
      alertOnce: true,
      postMs: posted,
      whenMs: posted,
      messageMs: message,
      blocked: blocked,
    );

RelayPost header({required int posted}) => RelayPost(
      key: '0|$wa|1|null|10123',
      group: '0|$wa|g:messages',
      summary: true,
      postMs: posted,
      whenMs: posted,
    );

ServiceNotificationEvent event({bool removed = false}) =>
    ServiceNotificationEvent(
      id: 1,
      title: '',
      canReply: false,
      haveExtraPicture: false,
      hasRemoved: removed,
      packageName: wa,
      content: '',
      onGoing: false,
      timestamp: 0,
      appIcon: null,
      extrasPicture: null,
      largeIcon: null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what is new', () {
    late RelayFreshness f;
    const t0 = 1800000000000;
    setUp(() => f = RelayFreshness());

    List<String> take(List<RelayPost> posts, int now) =>
        [for (final p in f.take(wa, posts, now)) p.key.split('|')[3]];

    test('a message is new once', () {
      final a = chat('A', message: t0, posted: t0);
      expect(take([a], t0 + 50), ['A']);
      expect(take([a], t0 + 500), isEmpty);
    });

    test('opening one chat re-posts the others: nothing is new', () {
      final a = chat('A', message: t0, posted: t0);
      expect(take([header(posted: t0), a], t0 + 50), ['A']);
      final b = chat('B', message: t0 + min, posted: t0 + min);
      expect(take([header(posted: t0 + min), a, b], t0 + min + 50), ['B']);
      // An hour later A is opened: WhatsApp takes it away and posts the header
      // and B again, as new notifications with the old message in them.
      const later = t0 + 60 * min;
      final left = [
        header(posted: later),
        chat('B', message: t0 + min, posted: later),
      ];
      f.noteRemoved(wa, left);
      expect(take(left, later + 50), isEmpty);
    });

    test('also when the old chat was cleared before it comes back', () {
      expect(take([chat('B', message: t0, posted: t0)], t0 + 50), ['B']);
      f.noteRemoved(wa, const []);
      expect(take([chat('B', message: t0, posted: t0 + 30 * min)],
          t0 + 30 * min), isEmpty);
    });

    test('a new message among re-posts still counts', () {
      expect(take([chat('A', message: t0, posted: t0)], t0 + 50), ['A']);
      const later = t0 + 10 * min;
      expect(
          take([
            chat('A', message: t0, posted: later),
            chat('B', message: later, posted: later),
          ], later + 50),
          ['B']);
    });

    test('a newer message in the same chat counts, update or not', () {
      expect(take([chat('A', message: t0, posted: t0)], t0 + 50), ['A']);
      expect(take([chat('A', message: t0 + min, posted: t0 + min)],
          t0 + min + 50), ['A']);
    });

    test('a message that came late is not old', () {
      expect(take([chat('A', message: t0, posted: t0)], t0 + 50), ['A']);
      // Sent 40 minutes ago, delivered now (phone was offline).
      const now = t0 + 60 * min;
      expect(take([chat('B', message: now - 40 * min, posted: now)], now + 50),
          ['B']);
    });

    test('a server clock ahead of the phone does not make it new twice', () {
      expect(take([chat('A', message: t0 + 3000, posted: t0)], t0 + 50), ['A']);
      expect(take([chat('A', message: t0 + 3000, posted: t0 + min)],
          t0 + min + 50), isEmpty);
    });

    test('a conversation Android redacts is not new on every look', () {
      // Redacted copies carry the time of the read as the message time.
      expect(take([chat('A', message: t0 + 40, posted: t0)], t0 + 50), ['A']);
      expect(take([chat('A', message: t0 + 5 * min, posted: t0)],
          t0 + 5 * min), isEmpty);
    });

    test('first look after a start: what was already up is not news', () {
      expect(
          take([
            chat('A', message: t0, posted: t0),
            // Re-posted just now, message from an hour ago.
            chat('B', message: t0 - 60 * min, posted: t0 + 5 * min),
            // Really new.
            chat('C', message: t0 + 5 * min, posted: t0 + 5 * min),
          ], t0 + 5 * min + 50),
          ['C']);
    });

    test('a bundle header alone is news only for something newer', () {
      final a = chat('A', message: t0, posted: t0);
      expect(take([header(posted: t0), a], t0 + 50), ['A']);
      RelayPost lone(int at) => RelayPost(
            key: '0|$wa|1|null|10123',
            group: '0|$wa|g:messages',
            summary: true,
            postMs: at + 1000,
            whenMs: at,
          );
      expect(take([lone(t0)], t0 + min), isEmpty);
      expect(take([lone(t0 + 2 * min)], t0 + 2 * min + 1050), ['null']);
    });

    test('an update the app asked not to alert for is not new', () {
      RelayPost mail(int at) => RelayPost(
          key: '0|$wa|7|null|10123', alertOnce: true, postMs: at, whenMs: at);
      expect(take([mail(t0)], t0 + 50), ['null']);
      expect(take([mail(t0 + min)], t0 + min + 50), isEmpty);
      // Cleared, then posted again: that one alerts.
      f.noteRemoved(wa, const []);
      expect(take([mail(t0 + 2 * min)], t0 + 2 * min + 50), ['null']);
    });

    test('an ordinary app that posts again buzzes again', () {
      RelayPost p(int at) =>
          RelayPost(key: '0|$wa|7|null|10123', postMs: at, whenMs: at);
      expect(take([p(t0)], t0 + 50), ['null']);
      expect(take([p(t0 + min)], t0 + min + 50), ['null']);
    });

    test('one that alerts through its header waits for the header', () {
      RelayPost child(int at) => RelayPost(
          key: '0|$wa|5|A|10123',
          group: '0|$wa|g:messages',
          viaHeader: true,
          postMs: at,
          whenMs: at);
      // Posted first, its header right behind it: one buzz, on the header.
      expect(take([child(t0)], t0 + 10), isEmpty);
      expect(take([child(t0), header(posted: t0 + 20)], t0 + 30), ['A']);
      expect(take([child(t0), header(posted: t0 + 20)], t0 + 60), isEmpty);
    });

    test('one posted silently by its app has no header that alerts', () {
      RelayPost child(int at) => RelayPost(
          key: '0|$wa|5|A|10123',
          group: '0|$wa|g:silent',
          viaHeader: true,
          postMs: at,
          whenMs: at);
      expect(take([child(t0)], t0 + 10), isEmpty);
      expect(
          take([
            child(t0),
            const RelayPost(
                key: '0|$wa|9|null|10123',
                group: '0|$wa|g:silent',
                summary: true,
                silent: true,
                postMs: t0 + 20,
                whenMs: t0 + 20),
          ], t0 + 30),
          isEmpty);
    });

    test('ongoing notifications never count', () {
      expect(
          take([
            const RelayPost(
                key: '0|$wa|9|null|1', ongoing: true, postMs: t0, whenMs: t0)
          ], t0 + 50),
          isEmpty);
    });
  });

  group('the relay', () {
    late int buzzes;
    late bool connected;
    RelaySnapshot? snap;

    bool? dndNow;

    NotificationRelay relay({Future<bool> Function()? quiet}) {
      SharedPreferences.setMockInitialValues(const {});
      dndNow = false;
      buzzes = 0;
      connected = true;
      return NotificationRelay(
        buzz: () async => buzzes++,
        isConnected: () => connected,
        quietNow: quiet ?? () async => false,
        snapshot: (_) async => snap,
        dndNow: () async => dndNow,
      )
        ..debugEnabled = true
        ..packages.add(wa);
    }

    Future<void> settle() => Future<void>.delayed(Duration.zero);
    int now() => DateTime.now().millisecondsSinceEpoch;

    test('a message Do Not Disturb holds back does not buzz, then or later',
        () async {
      final r = relay();
      final t = now();
      snap = RelaySnapshot(
          dnd: true,
          posts: [chat('A', message: t, posted: t, blocked: true)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      // Do Not Disturb ends and WhatsApp posts the chat again.
      snap = RelaySnapshot(
          dnd: false, posts: [chat('A', message: t, posted: t + 1)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
    });

    test('Do Not Disturb is still for what it lets through too', () async {
      final r = relay();
      final t = now();
      snap = RelaySnapshot(dnd: true, posts: [chat('A', message: t, posted: t)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      expect(r.lastOutcome?.verdict, RelayVerdict.dnd);
    });

    test('unless its exceptions are asked for', () async {
      final r = relay();
      SharedPreferences.setMockInitialValues({PhoneDnd.kExceptions: true});
      await Prefs.reload();
      addTearDown(() async {
        SharedPreferences.setMockInitialValues(const {});
        await Prefs.reload();
      });
      final t = now();
      snap = RelaySnapshot(
          dnd: true,
          posts: [chat('B', message: t, posted: t, blocked: true)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      snap = RelaySnapshot(dnd: true, posts: [chat('A', message: t, posted: t)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
      expect(r.lastOutcome?.verdict, RelayVerdict.buzzed);
    });

    test('Android not answering is no licence to buzz', () async {
      final r = relay();
      snap = null;
      // Neither the notifications nor the mode could be read.
      dndNow = null;
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      // Only the mode could: on, then off.
      dndNow = true;
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      dndNow = false;
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
    });

    test('a silent notification does not buzz, then or on a re-post', () async {
      final r = relay();
      final t = now();
      RelayPost quiet({bool silent = true}) => RelayPost(
          key: '0|$wa|1|A|10123',
          postMs: t,
          whenMs: t,
          messageMs: t,
          silent: silent);
      snap = RelaySnapshot(dnd: false, posts: [quiet()]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      snap = RelaySnapshot(dnd: false, posts: [quiet(silent: false)]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
    });

    test('a silent chat does not hush a new message in another', () async {
      final r = relay();
      final t = now();
      snap = RelaySnapshot(dnd: false, posts: [
        RelayPost(
            key: '0|$wa|1|muted|10123',
            postMs: t,
            whenMs: t,
            messageMs: t,
            silent: true),
        chat('B', message: t, posted: t),
      ]);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
    });

    test('the native answer is read in full', () {
      final p = RelayPost.parse(
          {'key': 'k', 'silent': true, 'viaHeader': true, 'postMs': 5})!;
      expect(p.silent, isTrue);
      expect(p.viaHeader, isTrue);
      expect(p.mayBuzz, isFalse);
      expect(RelayPost.parse({'key': 'k'})!.mayBuzz, isTrue);
    });

    test('in Do Not Disturb with nothing to judge by, it stays still',
        () async {
      final r = relay();
      snap = const RelaySnapshot(dnd: true);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
      snap = const RelaySnapshot(dnd: false);
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
    });

    test('two posts of one message at once buzz once', () async {
      final r = relay();
      final t = now();
      snap =
          RelaySnapshot(dnd: false, posts: [chat('A', message: t, posted: t)]);
      r.debugOnNotification(event());
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
    });

    test('a message seen while the strap was away does not buzz on a re-post',
        () async {
      final r = relay();
      final t = now();
      connected = false;
      snap =
          RelaySnapshot(dnd: false, posts: [chat('A', message: t, posted: t)]);
      r.debugOnNotification(event());
      await settle();
      connected = true;
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 0);
    });

    test('a removal never buzzes', () async {
      final r = relay();
      final t = now();
      snap =
          RelaySnapshot(dnd: false, posts: [chat('A', message: t, posted: t)]);
      r.debugOnNotification(event(removed: true));
      await settle();
      expect(buzzes, 0);
      // Nor does it use up the message still on its way in.
      r.debugOnNotification(event());
      await settle();
      expect(buzzes, 1);
    });
  });

  group('quiet until the alarm', () {
    final alarm = DateTime(2026, 12, 2, 6, 30);
    bool quiet(DateTime now,
            {DateTime? next, DateTime? bed, DateTime? morning}) =>
        relayNightQuiet(
          now: now,
          fromMin: 23 * 60,
          untilMin: 9 * 60,
          nextAlarm: next,
          bedtime: bed,
          morningAt: morning,
        );

    test('from the clock time to the alarm itself', () {
      expect(quiet(DateTime(2026, 12, 1, 22, 59), next: alarm), isFalse);
      expect(quiet(DateTime(2026, 12, 1, 23, 0), next: alarm), isTrue);
      expect(quiet(DateTime(2026, 12, 2, 6, 29), next: alarm), isTrue);
      expect(quiet(DateTime(2026, 12, 2, 6, 30), next: alarm), isFalse);
    });

    test('the bedtime tile starts it early', () {
      final bed = DateTime(2026, 12, 1, 21, 30);
      expect(quiet(DateTime(2026, 12, 1, 21, 29), next: alarm, bed: bed),
          isFalse);
      expect(quiet(DateTime(2026, 12, 1, 22, 0), next: alarm, bed: bed), isTrue);
    });

    test('smart wake firing early opens it, with tomorrow armed already', () {
      final fired = DateTime(2026, 12, 2, 6, 5);
      final tomorrow = DateTime(2026, 12, 3, 6, 30);
      expect(quiet(DateTime(2026, 12, 2, 6, 4), next: alarm), isTrue);
      expect(quiet(DateTime(2026, 12, 2, 6, 6), next: tomorrow, morning: fired),
          isFalse);
      expect(quiet(DateTime(2026, 12, 2, 20, 0), next: tomorrow, morning: fired),
          isFalse);
    });

    test("yesterday's alarm does not open tonight", () {
      expect(
          quiet(DateTime(2026, 12, 2, 2, 0),
              next: alarm, morning: DateTime(2026, 12, 1, 6, 30)),
          isTrue);
    });

    test('without an alarm the clock time or "I am awake" ends it', () {
      expect(quiet(DateTime(2026, 12, 2, 8, 59)), isTrue);
      expect(quiet(DateTime(2026, 12, 2, 9, 0)), isFalse);
      expect(
          quiet(DateTime(2026, 12, 2, 8, 0),
              morning: DateTime(2026, 12, 2, 7, 40)),
          isFalse);
    });

    test('the morning only moves forward, and never into the future', () async {
      SharedPreferences.setMockInitialValues(const {});
      await Prefs.reload();
      final now = DateTime.now();
      RelayNight.noteMorning(now.add(const Duration(hours: 2)));
      expect(RelayNight.morningAt, isNull);
      final at = now.subtract(const Duration(hours: 1));
      RelayNight.noteMorning(at);
      RelayNight.noteMorning(at.subtract(const Duration(days: 1)));
      expect(RelayNight.morningAt?.millisecondsSinceEpoch,
          at.millisecondsSinceEpoch);
    });

    test('off means off', () async {
      SharedPreferences.setMockInitialValues({RelayNight.kEnabled: false});
      await Prefs.reload();
      expect(RelayNight.quietNow(DateTime(2026, 12, 2, 2, 0)), isFalse);
      SharedPreferences.setMockInitialValues(const {});
      await Prefs.reload();
      SyncSchedule.nextAlarm = null;
      expect(RelayNight.quietNow(DateTime(2026, 12, 2, 2, 0)), isTrue);
    });
  });

  group('the quiet settings', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('show, fit and switch off at ${scale}x text', (t) async {
        SharedPreferences.setMockInitialValues(const {});
        await Prefs.reload();
        t.view.physicalSize = Size(390 * 3, 2400 * 3 * scale);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: BandNotificationsView(
              enabled: true,
              granted: true,
              night: RelayNightSettings(
                  last: RelayOutcome(
                      wa, DateTime(2026, 12, 3, 14, 2), RelayVerdict.dnd)),
            ),
          ),
        ));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.textContaining('still (Do Not Disturb)'), findsOneWidget);
        expect(find.text('Quiet until the alarm'), findsOneWidget);
        expect(find.text('Without an alarm, until'), findsOneWidget);
        expect(find.text('Exceptions buzz anyway'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('dnd-exceptions')));
        await t.pumpAndSettle();
        expect(PhoneDnd.exceptions, isTrue);
        await t.tap(find.byKey(const ValueKey('relay-night')));
        await t.pumpAndSettle();
        expect(RelayNight.enabled, isFalse);
        expect(find.text('Without an alarm, until'), findsNothing);
      });
    }

    testWidgets('stay away while the relay is off', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const BandNotificationsView(night: RelayNightSettings()),
      ));
      expect(find.text('Quiet until the alarm'), findsNothing);
    });
  });
}

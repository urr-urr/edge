// Fork: the phone alarm behind the band alarm, and the night window the
// medication buzz keeps to.
//
// After a smart-wake early buzz the user is up BEFORE the alarm's set time.
// The periodic re-arm used to put that alarm's phone alarm back, so it rang
// two minutes after the set time whenever the phone missed the band's own
// fallback buzz — with the user long out of bed.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/notify/notification_service.dart';
import 'package:openstrap_edge/notify/relay_night.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/wake_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what would be scheduled and cancelled with the OS.
class _FakeNotify implements NotificationService {
  final Map<int, DateTime> scheduled = {};
  final List<int> cancelled = [];
  int calls = 0;

  @override
  Future<bool> scheduleWakeBackup({
    int id = NotificationService.idWakeBackup,
    required DateTime at,
    required String title,
    required String body,
    required String stopLabel,
    bool allowPrompt = false,
  }) async {
    calls++;
    scheduled[id] = at;
    return true;
  }

  @override
  Future<bool> cancel(int id) async {
    cancelled.add(id);
    scheduled.remove(id);
    return true;
  }

  /// What the OS shows and what it still has to come. Unset, everything
  /// scheduled counts as showing.
  Set<int>? showing, pending;

  @override
  Future<Set<int>?> activeIds() async => showing ?? scheduled.keys.toSet();

  @override
  Future<Set<int>?> pendingIds() async => pending;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WakeGuard _guard(
  _FakeNotify n, {
  DateTime Function()? clock,
  void Function(int)? onAwakeFor,
}) =>
    WakeGuard(
      buzz: () async => true,
      liveHr: () => null,
      onActiveChanged: (_) {},
      log: (_) {},
      onAwakeFor: onAwakeFor,
      clock: clock,
      notifications: n,
    );

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    await Prefs.reload();
    WakeBackup.forgetProcess();
  });

  group('which alarm gets a phone alarm ahead', () {
    const now = 1000000;
    const soon = now + 1800, later = now + 2100;
    List<int> want({
      bool enabled = true,
      int backup = 2,
      List<int> alarms = const [soon, later],
      int awake = 0,
    }) =>
        wakeBackupsWanted(
          enabled: enabled,
          backupMin: backup,
          alarmEpochs: alarms,
          nowSec: now,
          awakeEpochSec: awake,
        );

    test('the alarms still to come', () {
      expect(want(), [soon, later]);
    });
    test('none while off, without a phone alarm, or for a past alarm', () {
      expect(want(enabled: false), isEmpty);
      expect(want(backup: 0), isEmpty);
      expect(want(alarms: const []), isEmpty);
      expect(want(alarms: const [now, soon]), [soon]);
    });
    test('none for the alarm the user is already up for', () {
      expect(want(awake: soon), [later]);
      expect(want(awake: soon - 86400), [soon, later]);
    });
  });

  test('up after a smart-wake early buzz: that alarm rings no more', () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final alarm = now.add(const Duration(minutes: 25));
    final epoch = _sec(alarm);

    // Armed ahead while the alarm is set.
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled.values.single,
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
            .add(const Duration(minutes: 2)));
    final ahead = n.scheduled.keys.single;

    // Smart wake buzzes early: the guard starts, and the phone alarm moves to
    // two minutes after the real buzz.
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    expect(guard.active, isTrue);
    expect(n.cancelled, contains(ahead));
    expect(n.scheduled.keys, [NotificationService.idWakeBackup]);

    // Up: the pulse held (or Stop was pressed).
    await guard.stop('awake');
    expect(guard.active, isFalse);
    expect(n.scheduled, isEmpty);

    // The ten-minute re-arm runs while the set time is still ahead.
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled, isEmpty, reason: 'no phone alarm for an alarm the user is up for');

    // The band's own fallback buzz at the set time does not start it over —
    // also after a restart, when only the stored note is left.
    final restarted = _guard(n);
    await restarted.start(alarm, firedEpochSec: epoch);
    expect(restarted.active, isFalse);
    expect(n.scheduled, isEmpty);

    // Tomorrow's alarm is armed as usual.
    await WakeBackup.reconcile([epoch + 86400], notifications: n);
    expect(n.scheduled.length, 1);
  });

  test('a re-arm made while the guard ran goes when the phone alarm is stopped',
      () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 25)));
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    // The periodic re-arm, before anyone is awake: back ahead for the alarm.
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled.length, 2);

    // Stopped on the lock screen; the guard notices it is gone.
    await guard.stop('phone alarm dismissed', cancelPhone: false);
    expect(n.scheduled.keys, [NotificationService.idWakeBackup],
        reason: 'only the dismissed one is left to the OS');
  });

  test('the guard names the alarm it saw the user up for, not on giving up',
      () async {
    final n = _FakeNotify();
    final seen = <int>[];
    final guard = _guard(n, onAwakeFor: seen.add);
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 20)));
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('gave up', cancelPhone: false, awake: false);
    expect(seen, isEmpty);
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('awake — heart rate held');
    expect(seen, [epoch]);
  });

  test('giving up is not being awake: the alarm keeps its phone alarm',
      () async {
    final n = _FakeNotify();
    final now = DateTime.now();
    final epoch = _sec(now.add(const Duration(minutes: 25)));
    final guard = _guard(n);
    await guard.start(now, firedEpochSec: epoch);
    await guard.stop('gave up', cancelPhone: false, awake: false);
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled.length, 2);
  });

  group('one phone alarm due, the next one already set', () {
    const a = NotificationService.idWakeAheadBase;
    const b = a + 1;

    // This morning's alarm time has come half a minute ago, its phone alarm is
    // about to ring, and the next alarm is half an hour away.
    Future<({_FakeNotify n, int due, int next})> morning() async {
      final n = _FakeNotify();
      final now = _sec(DateTime.now());
      final due = now - 30, next = now + 1800;
      SharedPreferences.setMockInitialValues(
          {'plus_wake_upcoming': '$due:$a:2'});
      await Prefs.reload();
      n.scheduled[a] = DateTime.fromMillisecondsSinceEpoch(due * 1000)
          .add(const Duration(minutes: 2));
      await WakeBackup.reconcile([next], notifications: n);
      expect(n.scheduled.keys, [a, b]);
      expect(n.cancelled, isEmpty);
      return (n: n, due: due, next: next);
    }

    test('the band reports its buzz: only the due one makes way', () async {
      final (:n, :due, :next) = await morning();
      final guard = _guard(n);
      await guard.start(DateTime.now(), firedEpochSec: due);
      expect(n.cancelled, [a]);
      expect(n.scheduled.keys, [b, NotificationService.idWakeBackup]);
      await guard.stop('awake');
      expect(n.scheduled.keys, [b], reason: 'the next alarm still rings');
    });

    test('a buzz without its alarm time takes the nearest one', () async {
      final (:n, :due, :next) = await morning();
      DateTime at(int sec) => DateTime.fromMillisecondsSinceEpoch(sec * 1000);
      // The band's clock is a few seconds off.
      await WakeBackup.cancelUpcomingFor(null, at(due + 9), n);
      expect(n.scheduled.keys, [b]);
      // Told once more: the next alarm is not meant.
      await WakeBackup.cancelUpcomingFor(null, at(due + 9), n);
      await WakeBackup.cancelUpcomingFor(due, at(due), n);
      expect(n.scheduled.keys, [b]);
    });

    test('seen awake without a report from the band', () async {
      final (:n, :due, :next) = await morning();
      await _guard(n).stop('stopped from the phone alarm');
      expect(n.scheduled.keys, [b]);
    });

    test('the next alarm moves: the one that may be ringing is left alone',
        () async {
      final (:n, :due, :next) = await morning();
      await WakeBackup.reconcile([next + 600], notifications: n);
      expect(n.cancelled, [b]);
      expect(n.scheduled.keys, [a, b]);
      expect(
          n.scheduled[b],
          DateTime.fromMillisecondsSinceEpoch((next + 600) * 1000)
              .add(const Duration(minutes: 2)));
    });

    test('no next alarm: the due one still rings, and can be called off',
        () async {
      final (:n, :due, :next) = await morning();
      await WakeBackup.reconcile(const [], notifications: n);
      expect(n.scheduled.keys, [a]);
      await WakeBackup.cancelDueUpcoming(n);
      expect(n.scheduled, isEmpty);
    });
  });

  test('another delay applies to the alarm already set', () async {
    final n = _FakeNotify();
    final epoch = _sec(DateTime.now()) + 3600;
    await WakeBackup.reconcile([epoch], notifications: n);
    Prefs.setInt(WakeSettings.kBackupMin, 10);
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(
        n.scheduled.values.single,
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
            .add(const Duration(minutes: 10)));
    Prefs.setInt(WakeSettings.kBackupMin, 0);
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled, isEmpty);
  });

  test('after a restart the noted phone alarm is set once more', () async {
    final n = _FakeNotify();
    final epoch = _sec(DateTime.now()) + 3600;
    await WakeBackup.reconcile([epoch], notifications: n);
    // Force-stopped: Android drops the app's alarms, the note survives.
    n.scheduled.clear();
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled, isEmpty, reason: 'same process: nothing to do');
    WakeBackup.forgetProcess();
    await WakeBackup.reconcile([epoch], notifications: n);
    expect(n.scheduled.length, 1);
  });

  group('several alarms ahead', () {
    DateTime rings(int epoch) =>
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
            .add(const Duration(minutes: 2));

    test('each has its phone alarm, and only a changed one is touched',
        () async {
      final n = _FakeNotify();
      final t = _sec(DateTime.now()) + 3600;
      await WakeBackup.reconcile([t, t + 300, t + 600], notifications: n);
      expect(n.scheduled.values, [rings(t), rings(t + 300), rings(t + 600)]);

      // The middle one is switched off, and one more comes after the last.
      n.calls = 0;
      await WakeBackup.reconcile([t, t + 600, t + 900], notifications: n);
      expect(n.scheduled.values.toSet(),
          {rings(t), rings(t + 600), rings(t + 900)});
      expect(n.cancelled, hasLength(1));
      expect(n.calls, 1);
    });

    test('up for the first of them: the others still ring', () async {
      final n = _FakeNotify();
      final now = DateTime.now();
      final t = _sec(now) + 60;
      await WakeBackup.reconcile([t, t + 300], notifications: n);
      final guard = _guard(n);
      await guard.start(now, firedEpochSec: t);
      await guard.stop('awake');
      expect(n.scheduled.values, [rings(t + 300)]);
      await WakeBackup.reconcile([t, t + 300], notifications: n);
      expect(n.scheduled.values, [rings(t + 300)]);
    });

    test('one that may be ringing is never replaced by one ahead', () async {
      // Mornings stopped on the lock screen: the app keeps their notes.
      final n = _FakeNotify();
      final now = _sec(DateTime.now());
      const slots = NotificationService.maxWakeAheadSlots;
      final past = [
        for (var i = 0; i < slots; i++)
          '${now - (slots - i) * 60}:${NotificationService.idWakeAheadBase + i}:2',
      ];
      SharedPreferences.setMockInitialValues(
          {'plus_wake_upcoming': past.join(';')});
      await Prefs.reload();
      final ahead = [
        for (var i = 1; i <= WakeBackup.maxAhead; i++) now + i * 300,
      ];
      await WakeBackup.reconcile(ahead, notifications: n);
      // The longest past ones made room, and no two share an id.
      expect(n.scheduled.values, [for (final t in ahead) rings(t)]);
      expect(n.scheduled.keys, [
        for (var i = 0; i < WakeBackup.maxAhead; i++)
          NotificationService.idWakeAheadBase + i,
      ]);
      expect(n.cancelled, isEmpty);
    });

    test('the last of many does not take the first one\'s place', () async {
      final n = _FakeNotify();
      final t = _sec(DateTime.now()) + 3600;
      final all = [for (var i = 0; i < WakeBackup.maxAhead; i++) t + i * 300];
      await WakeBackup.reconcile(all, notifications: n);
      expect(n.scheduled, hasLength(WakeBackup.maxAhead));
      expect(n.scheduled.keys.every(NotificationService.isWakeId), isTrue);
    });

    test('the note of an older version: set anew, not a second time', () async {
      // Up to plus.19: one alarm, without the delay, on the second id.
      final n = _FakeNotify();
      final t = _sec(DateTime.now()) + 3600;
      SharedPreferences.setMockInitialValues({'plus_wake_upcoming': '$t:2902'});
      await Prefs.reload();
      await WakeBackup.reconcile([t], notifications: n);
      expect(n.scheduled, {2902: rings(t)});
      await WakeBackup.reconcile(const [], notifications: n);
      expect(n.scheduled, isEmpty);
    });
  });

  // The second is there for falling asleep again after the first. Being up for
  // the first used to answer for every alarm of the next ninety minutes: the
  // band buzzed once, nothing followed, and the phone alarm was called off.
  group('a second alarm twenty minutes later', () {
    late _FakeNotify n;
    late int first, second;
    late DateTime now;
    late List<int> upFor;
    late WakeGuard guard;
    DateTime at(int sec) => DateTime.fromMillisecondsSinceEpoch(sec * 1000);

    setUp(() async {
      n = _FakeNotify();
      second = _sec(DateTime.now()) + 600;
      first = second - 1200;
      now = at(first);
      upFor = [];
      guard = _guard(n, clock: () => now, onAwakeFor: upFor.add);
      await WakeBackup.reconcile([second], notifications: n);
    });
    // Its timer must not outlive the test.
    tearDown(() => guard.stop('test over', awake: false));

    final backup = NotificationService.idWakeBackup;
    DateTime rings(int epoch) => at(epoch + 120);

    test('up for the first: the second wakes in full', () async {
      await guard.start(now, firedEpochSec: first);
      now = at(first + 180);
      await guard.stop('stopped from the phone alarm');
      expect(n.scheduled.values, [rings(second)]);

      now = at(second);
      await guard.start(now, firedEpochSec: second);
      expect(guard.active, isTrue);
      expect(n.scheduled, {backup: rings(second)});
    });

    test('so does smart wake, early for the second', () async {
      await guard.start(now, firedEpochSec: first);
      now = at(first + 60);
      await guard.stop('awake');
      now = at(second - 600);
      await guard.start(now, firedEpochSec: second);
      expect(guard.active, isTrue);
      expect(n.scheduled, {backup: rings(second - 600)});
      // Up now: nothing more at its set time.
      now = at(second - 540);
      await guard.stop('awake');
      now = at(second);
      await guard.start(now, firedEpochSec: second);
      expect(guard.active, isFalse);
      expect(n.scheduled, isEmpty);
      expect(upFor, [first, second]);
    });

    test('the first reported late, already stopped on the phone: over', () async {
      // The band was out of reach at its time.
      now = at(first + 180);
      await guard.stop('stopped from the phone alarm');
      now = at(first + 300);
      await guard.start(at(first), firedEpochSec: first);
      expect(guard.active, isFalse);
      // The same from a band that no longer knows which alarm it was.
      await guard.start(at(first), firedEpochSec: null);
      expect(guard.active, isFalse);
      expect(n.scheduled.values, [rings(second)]);
    });

    group('reported late, its phone alarm set ahead had its time', () {
      late int ahead;
      setUp(() async {
        // The band's alarm three minutes ago, its phone alarm one minute ago.
        first = _sec(DateTime.now()) - 180;
        now = at(first - 60);
        n.scheduled.clear();
        SharedPreferences.setMockInitialValues({
          'plus_wake_upcoming': '$first:${NotificationService.idWakeAheadBase}:2',
        });
        await Prefs.reload();
        ahead = NotificationService.idWakeAheadBase;
        now = at(first + 180);
      });

      test('stopped on the lock screen: it does not start over', () async {
        n
          ..showing = {}
          ..pending = {};
        await guard.start(at(first), firedEpochSec: first);
        expect(guard.active, isFalse);
        expect(n.scheduled, isEmpty);
        expect(upFor, [first]);
      });

      test('still ringing: the band buzzes too', () async {
        n
          ..showing = {ahead}
          ..pending = {};
        await guard.start(at(first), firedEpochSec: first);
        expect(guard.active, isTrue);
        expect(n.scheduled.keys, [backup]);
      });

      test('it never rang, or the OS does not say: wake in full', () async {
        n
          ..showing = {}
          ..pending = {ahead};
        await guard.start(at(first), firedEpochSec: first);
        expect(guard.active, isTrue);
        expect(n.scheduled.keys, [backup]);
      });

      test('no answer from the OS: wake in full', () async {
        n.showing = {};
        await guard.start(at(first), firedEpochSec: first);
        expect(guard.active, isTrue);
      });
    });

    test('the band still buzzes for the first: full time for the second too',
        () async {
      await guard.start(now, firedEpochSec: first);
      now = at(second - 60);
      await guard.start(now, firedEpochSec: second);
      // The first one's twenty minutes are over, the second one's are not.
      now = at(second + 60);
      await guard.debugTick();
      expect(guard.active, isTrue);
      now = at(second + 1140);
      await guard.debugTick();
      expect(guard.active, isFalse);
      expect(n.scheduled.values, contains(rings(second)),
          reason: 'giving up is not being awake');
    });

    test('up while the band buzzes for both: up for the second', () async {
      await guard.start(now, firedEpochSec: first);
      now = at(second - 600);
      await guard.start(now, firedEpochSec: second);
      await guard.stop('awake');
      expect(upFor, [second]);
      expect(n.scheduled, isEmpty);
    });
  });

  test('medication buzz: the night holds whatever the relay switch says',
      () async {
    SharedPreferences.setMockInitialValues({RelayNight.kEnabled: false});
    await Prefs.reload();
    final night = DateTime(2026, 12, 11, 2, 0);
    final day = DateTime(2026, 12, 11, 14, 0);
    // The relay's own night quiet is switched off …
    expect(RelayNight.quietNow(night), isFalse);
    // … but the night is still the night (23:00 until 09:00 without alarm).
    expect(RelayNight.nightNow(night), isTrue);
    expect(RelayNight.nightNow(day), isFalse);

    SharedPreferences.setMockInitialValues(const {});
    await Prefs.reload();
    expect(RelayNight.quietNow(night), isTrue);
    expect(RelayNight.nightNow(night), isTrue);
  });
}

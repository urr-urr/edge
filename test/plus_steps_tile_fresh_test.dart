// Today's steps tile and the page behind it read the same stored step spans.
// The page reads them when it opens; the tile only when the screens are told
// that data changed. That word used to come from the derive alone, so the tile
// kept the old count until the queued pass had run.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/wake_day_steps.dart';
import 'package:openstrap_edge/health/phone_pedometer.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_state_sync_harness.dart';

const _db = 'plus_steps_tile_fresh.db';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> prefs([Map<String, Object> more = const {}]) async {
    SharedPreferences.setMockInitialValues(
        {'phone_steps_healthstore_purged': true, ...more});
    await Prefs.reload();
  }

  void sensor(int Function() perHour) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            phoneStepsChannel,
            (call) async => switch (call.method) {
                  'authorized' => true,
                  'stepsInInterval' => perHour(),
                  _ => null,
                });
  }

  setUp(() async {
    await deriveDbSetUp(_db);
    await prefs();
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(phoneStepsChannel, null);
    await deriveDbTearDown(_db);
    await prefs();
  });

  test('new phone steps reach the screens while a band sync holds the derive',
      syncCase((rig, timers) async {
    rig.app.phoneStepsEnabled = true;
    rig.app.debugDeriveScheduler.setOffloadActive(true);
    final seen = <int>[];
    void read() async => seen.add(await LocalDb.phoneStepsForDay(todayLabel()));
    rig.app.insightsRevision.addListener(read);

    sensor(() => 12);
    await rig.app.syncPhoneSteps(days: 1);
    await rig.waitFor(() => seen.isNotEmpty);
    expect(seen.single, greaterThan(0),
        reason: 'the rows are stored before the screens are told');
    expect(rig.passes, isEmpty, reason: 'and no derive was needed for it');

    // Nothing walked since: nothing to read again.
    await rig.app.syncPhoneSteps(days: 1);
    await settleMs();
    expect(seen, hasLength(1));

    sensor(() => 20);
    await rig.app.syncPhoneSteps(days: 1);
    await rig.waitFor(() => seen.length > 1);
    expect(seen.last, greaterThan(seen.first));
    rig.app.insightsRevision.removeListener(read);
    rig.app.debugDeriveScheduler.setOffloadActive(false);
  }, paired: false));

  test('with calendar days the figure is the derived one, so the derive says so',
      syncCase((rig, timers) async {
    await prefs({WakeDaySteps.kEnabled: false});
    rig.app.phoneStepsEnabled = true;
    final before = rig.app.insightsRevision.value;
    sensor(() => 12);
    await rig.app.syncPhoneSteps(days: 1);
    await rig.jobQueued('derive_light');
    expect(rig.app.insightsRevision.value, before);
  }, paired: false));
}

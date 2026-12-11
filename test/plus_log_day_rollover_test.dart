// Fork: Edge+'s 04:00 check-in day now rides on upstream's "Day rolls over at"
// setting (Prefs.logDayRollover). The fork's 04:00 is written into it once,
// while it was never chosen; a choice made since — Midnight included — stays.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    await Prefs.reload();
  }

  test("a never-chosen setting gets the fork's 04:00, once", () async {
    await prefsWith({});
    expect(AppState.seedPlusLogDayRollover(), isTrue);
    expect(Prefs.logDayRollover, kCheckInRolloverHour * 60);
    expect(AppState.seedPlusLogDayRollover(), isFalse);
    expect(Prefs.logDayRollover, kCheckInRolloverHour * 60);
  });

  test('a choice stays, Midnight included', () async {
    await prefsWith({Prefs.logDayRolloverMin: 0});
    expect(AppState.seedPlusLogDayRollover(), isFalse);
    expect(Prefs.logDayRollover, 0);

    await prefsWith({Prefs.logDayRolloverMin: 180});
    expect(AppState.seedPlusLogDayRollover(), isFalse);
    expect(Prefs.logDayRollover, 180);
  });

  test('the check-in day follows the setting', () {
    final t = DateTime(2026, 12, 11, 2, 30);
    expect(checkInDayLabel(t, 240), '2026-12-10');
    expect(checkInDayLabel(t, 120), '2026-12-11');
    expect(checkInDayLabel(t, 0), '2026-12-11');
    // Without a setting passed: the fork's own default, 04:00.
    expect(checkInDayLabel(t), '2026-12-10');
    // The same cut as upstream's log day for the same setting.
    expect(checkInDayLabel(t, 180), logDayLabel(t, 180));
  });
}

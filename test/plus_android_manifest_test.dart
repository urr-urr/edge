// Edge+ and the original can bring the same component into the manifest. Git
// merges both without a conflict, `flutter analyze` and every other test pass,
// and only the APK build stops on it ("duplicated with element declared at").
// Seen on 2026-12-30: both had declared the receivers behind scheduled
// notifications.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _comment = RegExp(r'<!--.*?-->', dotAll: true);
final _component = RegExp(
    r'<(activity|activity-alias|service|receiver|provider)\s[^>]*?'
    r'android:name="([^"]+)"');

List<String> _components(String manifest) => [
      for (final m in _component.allMatches(manifest.replaceAll(_comment, '')))
        '${m[1]} ${m[2]}',
    ];

void main() {
  final names = _components(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync());

  test('no component is declared twice', () {
    expect(names, isNotEmpty);
    final seen = <String>{};
    expect([
      for (final n in names)
        if (!seen.add(n)) n,
    ], isEmpty, reason: 'the APK build refuses the manifest');
  });

  test('scheduled notifications and their buttons have their receivers', () {
    const pkg = 'com.dexterous.flutterlocalnotifications';
    expect(
        names,
        containsAll([
          'receiver $pkg.ScheduledNotificationReceiver',
          'receiver $pkg.ScheduledNotificationBootReceiver',
          'receiver $pkg.ActionBroadcastReceiver',
        ]));
  });
}

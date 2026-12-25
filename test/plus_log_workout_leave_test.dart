// Edge+: a workout form left while it was still saving closed the page under
// it when the write came back.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/log_workout.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SlowRepo extends LocalRepository {
  final write = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> setWorkoutWindow(String id,
          {required int startTs, required int endTs}) =>
      write.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final leave in [true, false]) {
    testWidgets(
        leave
            ? 'leaving mid-save keeps the page below'
            : 'staying closes the form alone', (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final repo = _SlowRepo();
      final app = AppState.forTesting()..repo = repo;
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          navigatorKey: nav,
          theme: buildTheme(Brightness.light),
          home: const Scaffold(body: Text('home')),
        ),
      ));
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('details')))));
      await t.pumpAndSettle();
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => LogWorkout(
                sessionId: 's1',
                start: DateTime(2026, 8, 19, 18, 30),
                end: DateTime(2026, 8, 19, 19, 31),
                spans: const [],
                now: DateTime(2026, 8, 19, 21),
              ))));
      await t.pumpAndSettle();

      await t.tap(find.text('Save the new times'));
      await t.pump();
      if (leave) {
        nav.currentState!.pop();
        await t.pumpAndSettle();
      }
      repo.write.complete({'workout_id': 's1'});
      await t.pumpAndSettle();

      expect(find.byType(LogWorkout), findsNothing);
      expect(find.text('details'), findsOneWidget);
    });
  }
}

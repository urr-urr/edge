// Edge+: the journal reads its rows by range and REPLACES the day it saves.
// Read with a fixed 30 days, a day older than that opened empty, and Save put
// the empty tags and note over the stored ones.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/journal_compose.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

/// Answers a range the way the real repository does.
class _Repo extends LocalRepository {
  _Repo(this.date);
  final String date;
  List<String> tags = ['gym', 'moment 21:04'];
  String note = 'A long day';

  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => const [];
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String d) async =>
      const {};
  @override
  Future<void> postJournalMetrics(
      String d, Map<String, JournalMetricValue> values) async {}
  @override
  Future<List<Map<String, dynamic>>> getJournal({String range = '30d'}) async {
    final days = int.parse(range.replaceAll('d', ''));
    final since = dayLabelBefore(todayLabel(), days)!;
    return [
      if (date.compareTo(since) >= 0)
        {'date': date, 'tags': [...tags], 'note': note},
    ];
  }

  @override
  Future<void> postJournal(String d, List<String> t, String n) async {
    tags = [...t];
    note = n;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final ago in [0, 30, 31, 200]) {
    testWidgets('a day $ago days back keeps its tags and note', (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final day = dayLabelBefore(todayLabel(), ago)!;
      final repo = _Repo(day);
      final app = AppState.forTesting()..repo = repo;
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ChangeNotifierProvider<AppState>.value(
          value: app,
          child: Scaffold(body: JournalCompose(date: day)),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('A long day'), findsOneWidget);

      await t.tap(find.text('Save').first);
      await t.pumpAndSettle();
      expect(repo.tags, containsAll(['gym', 'moment 21:04']));
      expect(repo.note, 'A long day');
    });
  }

  test('the range reaches the day, and is never shorter than before', () {
    final now = DateTime(2026, 12, 25, 9);
    expect(journalRangeFor('2026-12-25', now: now), '30d');
    expect(journalRangeFor('2026-11-26', now: now), '30d');
    expect(journalRangeFor('2026-11-25', now: now), '31d');
    expect(journalRangeFor('2025-12-25', now: now), '366d');
    expect(journalRangeFor('nonsense', now: now), '30d');
  });
}

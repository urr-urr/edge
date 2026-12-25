// "Max" on a metric's page: everything recorded so far, for as long as there is
// not enough of it for "6 months".

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

int _noon(int back) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day - back, 12).millisecondsSinceEpoch ~/
      1000;
}

/// One point a day for [days] days up to today, 50 bpm and 60 in the last 30.
MetricData _data(int days, {int? available}) => MetricData(
      daysAvailable: available ?? days,
      series: [
        for (var i = days - 1; i >= 0; i--) (t: _noon(i), v: i < 30 ? 60.0 : 50.0),
      ],
    );

void main() {
  Future<void> pump(WidgetTester t, MetricData d) async {
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: MetricDetail('resting_hr', data: d))));
    await t.pumpAndSettle();
  }

  List<String> tabs(WidgetTester t) =>
      t.widget<SubTabs>(find.byType(SubTabs).first).items;

  // The row scrolls sideways, and the test font is wide enough to need it.
  Future<void> tapMax(WidgetTester t) async {
    await t.ensureVisible(find.text('Max'));
    await t.pumpAndSettle();
    await t.tap(find.text('Max'));
    await t.pumpAndSettle();
  }

  testWidgets('97 days: Max shows all 97', (t) async {
    await pump(t, _data(97));
    expect(tabs(t), ['Today', '7 days', '30 days', 'Max']);
    // Why there is no half year yet is still said.
    expect(find.textContaining('6 months needs 182 days'), findsOneWidget);

    await t.tap(find.text('30 days'));
    await t.pumpAndSettle();
    expect(find.textContaining('30 of 30 days'), findsOneWidget);
    expect(find.text('60'), findsWidgets);

    await tapMax(t);
    expect(find.textContaining('97 of 97 days'), findsOneWidget);
    // (30 x 60 + 67 x 50) / 97: the older days are in the average.
    expect(find.text('53'), findsWidgets);
    expect(find.textContaining('96 days ago'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('it counts calendar days, so a gap inside stays a gap', (t) async {
    await pump(
        t,
        MetricData(daysAvailable: 40, series: [
          for (var i = 79; i >= 60; i--) (t: _noon(i), v: 50.0),
          for (var i = 19; i >= 0; i--) (t: _noon(i), v: 60.0),
        ]));
    await tapMax(t);
    expect(find.textContaining('40 of 80 days'), findsOneWidget);
  });

  testWidgets('from half a year on, 6 months takes its place', (t) async {
    await pump(t, _data(181));
    expect(tabs(t).last, 'Max');
    await pump(t, _data(182));
    expect(tabs(t), ['Today', '7 days', '30 days', '6 months']);
    await pump(t, _data(400));
    expect(tabs(t).last, 'Year');
  });

  testWidgets('not offered where it shows nothing new', (t) async {
    // Exactly what 30 days shows; a metric younger than the install; today only.
    for (final d in [
      _data(30),
      _data(12, available: 90),
      _data(1),
      const MetricData(daysAvailable: 90),
    ]) {
      await pump(t, d);
      expect(tabs(t), isNot(contains('Max')));
    }
  });

  testWidgets('the first weeks get it too', (t) async {
    await pump(t, _data(5));
    expect(tabs(t), ['Today', 'Max']);
    await pump(t, _data(20));
    expect(tabs(t), ['Today', '7 days', 'Max']);
    await tapMax(t);
    expect(find.textContaining('20 of 20 days'), findsOneWidget);
  });
}

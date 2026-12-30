// day_heatmap.dart (fork): days as a calendar of small squares.
//
// Weeks are columns, the newest on the right, Monday on top. What a square
// looks like is the caller's (a mood, a day a habit was done); the grid, the
// month names, the weekday letters and picking a week are here.
//
// A longer span is several blocks of [kHeatWeeks] weeks under each other, not
// smaller squares: a day stays as large in a year as it is in half a year.
//
// A square is far below a finger's width, so the squares themselves are not
// tappable. The block is one [Scrubber] that picks the WEEK under the finger,
// and the caller shows that week large enough to read and to tap.

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../data/day_label.dart';
import '../l10n/date_text.dart';
import '../l10n/app_localizations.dart';
import 'grammar.dart';
import 'skeleton/guide_plot.dart' show GuideDecoration, GuidePlot;
import 'theme.dart';

/// Weeks in one block, the span the activity streak looks back over.
const int kHeatWeeks = 26;

/// How one day is drawn. [fill] is the square, [edge] a line around it, [dot]
/// a mark in the middle. All null draws nothing.
@immutable
class HeatSquare {
  const HeatSquare({this.fill, this.edge, this.dot});
  final Color? fill, edge, dot;

  @override
  bool operator ==(Object other) =>
      other is HeatSquare &&
      other.fill == fill &&
      other.edge == edge &&
      other.dot == dot;

  @override
  int get hashCode => Object.hash(fill, edge, dot);
}

/// The Monday of [day]'s week.
String mondayOf(String day) {
  final d = DateTime.parse(day);
  return dayLabelBefore(day, d.weekday - 1) ?? day;
}

/// The Mondays of the block [back] blocks before the one [today] is in, oldest
/// first.
List<String> heatMondays(String today, [int back = 0]) {
  final last = mondayOf(today);
  return [
    for (var w = kHeatWeeks - 1; w >= 0; w--)
      dayLabelBefore(last, (back * kHeatWeeks + w) * 7) ?? last,
  ];
}

class DayHeatMap extends StatelessWidget {
  const DayHeatMap({
    super.key,
    required this.today,
    required this.squareOf,
    required this.label,
    this.back = 0,
    this.week,
    this.onWeek,
    this.describeWeek,
  });

  /// The newest day: the block at [back] 0 ends with its week.
  final String today;

  /// Which block of [kHeatWeeks] weeks: 0 the last ones, 1 the ones before.
  final int back;

  /// How [day] is drawn, or null for not at all.
  final HeatSquare? Function(String day) squareOf;

  /// What the squares say, for a screen reader.
  final String label;

  /// The Monday of the week that is picked, and what picking one calls. Without
  /// [onWeek] the block is a picture.
  final String? week;
  final ValueChanged<String>? onWeek;

  /// A week in words, for a screen reader stepping through them.
  final String Function(String monday)? describeWeek;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final mondays = heatMondays(today, back);
    final squares = [
      for (final m in mondays)
        for (var d = 0; d < 7; d++) squareOf(dayLabelBefore(m, -d) ?? m),
    ];
    final picked = week == null ? -1 : mondays.indexOf(week!);
    // The words around the grid stop growing at 1.3x: they are ticks on a grid
    // that cannot grow with them, and the label says what they say.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: LayoutBuilder(builder: (c, box) {
        final gutter = MediaQuery.textScalerOf(c).scale(18) + S.x1;
        final w = box.maxWidth - gutter;
        // A square is .84 of its column, so the last one ends on the margin.
        final pitch = w / (kHeatWeeks - .16);
        final grid = CustomPaint(
          size: Size(w, pitch * 7),
          painter: _Squares(squares, pitch, picked, p.ink),
        );
        final pick = onWeek;
        int columnAt(double v) =>
            (v * w / pitch).floor().clamp(0, kHeatWeeks - 1);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.only(left: gutter),
                child: _MonthNames(mondays, pitch, w),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: SizedBox(
                    width: gutter,
                    height: pitch * 7,
                    child: _WeekdayNames(pitch),
                  ),
                ),
                Expanded(
                  child: pick == null
                      ? Semantics(
                          label: label,
                          image: true,
                          child: ExcludeSemantics(child: grid),
                        )
                      : Scrubber(
                          value: picked < 0
                              ? null
                              : (picked + .42) * pitch / w,
                          label: label,
                          step: pitch / w,
                          describe: (v) {
                            final m = mondays[columnAt(v)];
                            return describeWeek?.call(m) ?? m;
                          },
                          onChanged: (v) => pick(mondays[columnAt(v)]),
                          child: grid,
                        ),
                ),
              ],
            ),
          ],
        );
      }),
    );
  }
}

/// One square on its own, for a legend.
Widget heatSwatch(HeatSquare s, {double size = 14}) => ExcludeSemantics(
      child: CustomPaint(
          size: Size.square(size), painter: _Swatch(s)),
    );

/// Draws [s] as a square of [side] with its corner at [x], [y].
void _paintSquare(
    Canvas canvas, HeatSquare s, double x, double y, double side) {
  final radius = Radius.circular(side * .22);
  final line = side * .12 < 1 ? 1.0 : side * .12;
  if (s.fill case final f?) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, side, side), radius),
        Paint()..color = f);
  }
  if (s.edge case final e?) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(
                x + line / 2, y + line / 2, side - line, side - line),
            radius),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line
          ..color = e);
  }
  if (s.dot case final d?) {
    canvas.drawCircle(Offset(x + side / 2, y + side / 2), side * .17,
        Paint()..color = d);
  }
}

class _Swatch extends CustomPainter implements GuideDecoration {
  const _Swatch(this.square);
  final HeatSquare square;

  @override
  void paint(Canvas canvas, Size size) =>
      _paintSquare(canvas, square, 0, 0, size.width);

  @override
  bool shouldRepaint(_Swatch o) => o.square != square;
}

class _Squares extends CustomPainter implements GuidePlot {
  const _Squares(this.squares, this.pitch, this.picked, this.ink);

  /// One per day, column by column.
  final List<HeatSquare?> squares;
  final double pitch;

  /// The column with a line around it, or -1.
  final int picked;
  final Color ink;

  @override
  Color get guideLineColor => ink;

  @override
  void paint(Canvas canvas, Size size) {
    final side = pitch * .84;
    for (var i = 0; i < squares.length; i++) {
      final s = squares[i];
      if (s != null) {
        _paintSquare(canvas, s, (i ~/ 7) * pitch, (i % 7) * pitch, side);
      }
    }
    if (picked >= 0) {
      // In the gap around the column, so no square is covered.
      final gap = pitch - side;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(picked * pitch - gap, -gap, side + 2 * gap,
              pitch * 7 - gap + 2 * gap),
          Radius.circular(pitch * .3),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = ink,
      );
    }
  }

  @override
  bool shouldRepaint(_Squares o) =>
      o.pitch != pitch ||
      o.picked != picked ||
      o.ink != ink ||
      !listEquals(o.squares, squares);
}

String _locale(BuildContext c) =>
    AppLocalizations.of(c)?.localeName ?? Localizations.localeOf(c).languageCode;

/// The month's name over the first column that starts in its first week. A name
/// has the room up to the next one and shrinks rather than run into it.
class _MonthNames extends StatelessWidget {
  const _MonthNames(this.mondays, this.pitch, this.width);
  final List<String> mondays;
  final double pitch, width;

  @override
  Widget build(BuildContext c) {
    final style = F.over.copyWith(
        color: P.of(c).ink3, fontWeight: FontWeight.w400, letterSpacing: 0);
    final code = _locale(c);
    final at = <(double, String)>[
      for (final (i, m) in mondays.indexed)
        if (DateTime.parse(m) case final d when d.day <= 7)
          (i * pitch, localizedDate(d, code, pattern: 'MMM')),
    ];
    // The last one, close to the edge, moves in so it is not cut off.
    if (at.isNotEmpty && width - at.last.$1 < 3 * pitch) {
      at[at.length - 1] = (width - 3 * pitch, at.last.$2);
    }
    return SizedBox(
      height: MediaQuery.textScalerOf(c).scale(16),
      child: Stack(children: [
        for (final (i, (left, name)) in at.indexed)
          Positioned(
            left: left,
            width: (i + 1 < at.length ? at[i + 1].$1 : width) - left,
            top: 0,
            bottom: 0,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(name, style: style, maxLines: 1),
            ),
          ),
      ]),
    );
  }
}

/// Monday, Wednesday, Friday and Sunday beside their rows.
class _WeekdayNames extends StatelessWidget {
  const _WeekdayNames(this.pitch);
  final double pitch;

  @override
  Widget build(BuildContext c) {
    final style = F.over.copyWith(
        color: P.of(c).ink3, fontWeight: FontWeight.w400, letterSpacing: 0);
    final code = _locale(c);
    return Stack(children: [
      for (final row in const [0, 2, 4, 6])
        Positioned(
          left: 0,
          right: S.x1,
          top: row * pitch,
          height: pitch * .84,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            // 2024-01-01 was a Monday.
            child: Text(
              localizedDate(DateTime(2024, 1, 1 + row), code, pattern: 'E'),
              style: style,
              maxLines: 1,
            ),
          ),
        ),
    ]);
  }
}

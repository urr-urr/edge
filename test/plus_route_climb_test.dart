// Edge+ (fork): the climb of a recorded route.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:openstrap_edge/ui2/screens/workout_screen.dart';

RoutePoint _at(int i, double? alt) =>
    RoutePoint(seq: i, tsMs: i * 1000, lat: 48 + i * 1e-5, lng: 11, alt: alt);

void main() {
  test('a steady climb counts although no single step is over a metre', () {
    // 5 m between fixes at 8 %: 0.4 m each, 100 m in all.
    final up = [for (var i = 0; i <= 250; i++) 500 + i * .4];
    final c = climbOf([...up, ...up.reversed]);
    expect(c.up, closeTo(100, 5));
    expect(c.down, closeTo(100, 5));
  });

  test('altitude wandering on the flat is not a climb', () {
    final c = climbOf([for (var i = 0; i < 600; i++) 500 + (i % 5) - 2.0]);
    expect(c.up, 0);
    expect(c.down, 0);
    expect(climbOf(const []).up, 0);
  });

  test('a fix without altitude is not a fall to sea level', () {
    final alt = routeAltitudes([
      _at(0, 0), _at(1, 500), _at(2, 501), _at(3, 0), _at(4, null), //
      _at(5, 502), _at(6, 503), _at(7, 503),
    ]);
    expect(alt, [500, 500, 501, 501, 501, 502, 503, 503]);
    expect(climbOf(alt).down, 0);
  });

  test('a route mostly without altitude has no profile', () {
    expect(
        routeAltitudes([_at(0, 0), _at(1, 0), _at(2, 0), _at(3, 500), _at(4, 0)]),
        isEmpty);
    expect(routeAltitudes(const []), isEmpty);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import 'package:uber_driver_app/utils/live_route_tracker.dart';

void main() {
  group('LiveRouteTracker', () {
    test('mantém progresso monotónico em uma via reta', () {
      const route = <LatLng>[
        LatLng(-20.0000, -40.0000),
        LatLng(-20.0000, -39.9990),
        LatLng(-20.0000, -39.9980),
        LatLng(-20.0000, -39.9970),
      ];

      final first = LiveRouteTracker.advance(
        position: const LatLng(-20.00001, -39.99945),
        route: route,
        startSegmentIndex: 0,
        previousProgressMeters: 0,
      )!;
      final second = LiveRouteTracker.advance(
        position: const LatLng(-20.00001, -39.99862),
        route: route,
        startSegmentIndex: first.segmentIndex,
        previousProgressMeters: first.progressMeters,
      )!;

      expect(second.progressMeters, greaterThan(first.progressMeters));
      expect(second.segmentIndex, greaterThanOrEqualTo(first.segmentIndex));
      expect(second.distanceToRouteMeters, lessThan(5));
    });

    test('não salta para um ramo futuro em cruzamento', () {
      const route = <LatLng>[
        LatLng(-20.0010, -40.0010),
        LatLng(-20.0000, -40.0000),
        LatLng(-19.9990, -40.0010),
        LatLng(-19.9990, -39.9990),
        LatLng(-20.0000, -40.0000),
        LatLng(-20.0010, -39.9990),
      ];

      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-20.00001, -40.00001),
        route: route,
        startSegmentIndex: 0,
        backwardSegmentAllowance: 0,
        maxForwardSearchMeters: 175,
        movementBearing: 45,
        previousProgressMeters: 120,
        maxProgressAdvanceMeters: 90,
      )!;

      expect(snapshot.segmentIndex, lessThan(2));
      expect(snapshot.progressMeters, lessThan(230));
    });

    test('absorve jitter sem voltar vários segmentos', () {
      const route = <LatLng>[
        LatLng(-20.0000, -40.0040),
        LatLng(-20.0000, -40.0030),
        LatLng(-20.0000, -40.0020),
        LatLng(-20.0000, -40.0010),
        LatLng(-20.0000, -40.0000),
      ];

      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-20.00003, -40.00108),
        route: route,
        startSegmentIndex: 3,
        backwardSegmentAllowance: 2,
        previousProgressMeters: 315,
        maxProgressAdvanceMeters: 80,
      )!;

      expect(snapshot.segmentIndex, greaterThanOrEqualTo(2));
      expect(snapshot.progressMeters, greaterThan(285));
    });

    test('prefere segmento compatível com o sentido de movimento', () {
      const route = <LatLng>[
        LatLng(-20.00000, -40.0020),
        LatLng(-20.00000, -40.0000),
        LatLng(-19.99992, -40.0000),
        LatLng(-19.99992, -40.0020),
      ];

      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-19.99996, -40.0010),
        route: route,
        startSegmentIndex: 0,
        maxForwardSearchMeters: 300,
        movementBearing: 90,
        previousProgressMeters: 80,
        maxProgressAdvanceMeters: 120,
      )!;

      expect(snapshot.segmentIndex, 0);
      expect(
        LiveRouteTracker.bearingDistance(snapshot.bearing, 90),
        lessThan(20),
      );
    });

    test('pré-processa distâncias e evita copiar a rota por amostra', () {
      const route = <LatLng>[
        LatLng(-20.0000, -40.0030),
        LatLng(-20.0000, -40.0020),
        LatLng(-20.0000, -40.0010),
        LatLng(-20.0000, -40.0000),
      ];
      final cumulative = LiveRouteTracker.cumulativeDistances(route);
      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-20.00001, -40.0015),
        route: route,
        cumulativeMeters: cumulative,
        includeRemainingPoints: false,
      )!;

      expect(cumulative.length, route.length);
      expect(cumulative.last, greaterThan(300));
      expect(snapshot.remainingPoints, isEmpty);
    });

    test('simplifica a geometria visual preservando início e fim', () {
      final route = List<LatLng>.generate(
        80,
        (index) => LatLng(
          -20 + (index.isEven ? 0.000001 : -0.000001),
          -40 + index * 0.00001,
        ),
      );
      final simplified = LiveRouteTracker.simplifyPolyline(
        route,
        toleranceMeters: 1.2,
      );

      expect(simplified.length, lessThan(route.length));
      expect(simplified.first, route.first);
      expect(simplified.last, route.last);
    });

  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import 'package:uber_client_app/utils/live_route_tracker.dart';

void main() {
  group('LiveRouteTracker', () {
    test('continua avançando em rotas maiores que 900 metros', () {
      final route = <LatLng>[
        for (var i = 0; i <= 30; i++)
          LatLng(-20.300000 + (i * .00045), -40.300000),
      ];

      final first = LiveRouteTracker.advance(
        position: route[18],
        route: route,
        startSegmentIndex: 15,
        maxForwardSearchMeters: 1100,
        movementBearing: 0,
      );

      expect(first, isNotNull);
      expect(first!.segmentIndex, greaterThanOrEqualTo(17));
      expect(first.remainingPoints.first.latitude, closeTo(route[18].latitude, .0001));
    });

    test('não volta para o início quando recebe pequeno jitter', () {
      const route = <LatLng>[
        LatLng(-20.3000, -40.3000),
        LatLng(-20.2990, -40.3000),
        LatLng(-20.2980, -40.3000),
        LatLng(-20.2970, -40.3000),
        LatLng(-20.2960, -40.3000),
      ];

      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-20.29795, -40.30001),
        route: route,
        startSegmentIndex: 1,
        movementBearing: 0,
      );

      expect(snapshot, isNotNull);
      expect(snapshot!.segmentIndex, greaterThanOrEqualTo(1));
      expect(snapshot.remainingPoints.length, lessThan(route.length));
    });

    test('mantém o heading alinhado ao segmento da rota', () {
      const route = <LatLng>[
        LatLng(-20.3000, -40.3000),
        LatLng(-20.3000, -40.2990),
        LatLng(-20.3000, -40.2980),
      ];

      final snapshot = LiveRouteTracker.advance(
        position: const LatLng(-20.30002, -40.2995),
        route: route,
        movementBearing: 90,
      );

      expect(snapshot, isNotNull);
      expect(snapshot!.bearing, closeTo(90, 4));
      expect(snapshot.distanceToRouteMeters, lessThan(5));
    });
  });
}

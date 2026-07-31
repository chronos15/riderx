import 'dart:math' as math;

import 'package:uber_client_app/core/maps/app_lat_lng.dart';

class LiveRouteSnapshot {
  final List<LatLng> remainingPoints;
  final LatLng projectedPosition;
  final double distanceToRouteMeters;
  final double remainingDistanceMeters;
  final double bearing;
  final int segmentIndex;

  const LiveRouteSnapshot({
    required this.remainingPoints,
    required this.projectedPosition,
    required this.distanceToRouteMeters,
    required this.remainingDistanceMeters,
    required this.bearing,
    required this.segmentIndex,
  });
}

class LiveRouteTracker {
  const LiveRouteTracker._();

  static LiveRouteSnapshot? advance({
    required LatLng position,
    required List<LatLng> route,
    double maxForwardSearchMeters = 650,
    double snapThresholdMeters = 45,
    double lookAheadMeters = 28,
    double? movementBearing,
    double bearingPenaltyMeters = 28,
    int startSegmentIndex = 0,
  }) {
    if (route.length < 2) return null;

    final firstSegment =
        startSegmentIndex.clamp(0, route.length - 2).toInt();
    var nearestSegment = firstSegment;
    var nearestT = 0.0;
    var nearestDistance = double.infinity;
    var nearestScore = double.infinity;
    var projected = route[firstSegment];
    var searchedMeters = 0.0;

    for (var i = firstSegment; i < route.length - 1; i++) {
      final segmentLength = distanceMeters(route[i], route[i + 1]);
      if (i > firstSegment && searchedMeters > maxForwardSearchMeters) break;

      final candidate = _projectOnSegment(position, route[i], route[i + 1]);
      final candidateDistance = distanceMeters(position, candidate.point);
      var candidateScore = candidateDistance;
      if (movementBearing != null &&
          movementBearing.isFinite &&
          segmentLength >= 4) {
        final segmentBearing = bearing(route[i], route[i + 1]);
        final difference = bearingDistance(movementBearing, segmentBearing);
        if (difference > 42) {
          final normalizedPenalty =
              ((difference - 42) / 138).clamp(0.0, 1.0).toDouble();
          candidateScore += bearingPenaltyMeters * normalizedPenalty;
        }
      }
      if (candidateScore < nearestScore) {
        nearestScore = candidateScore;
        nearestDistance = candidateDistance;
        nearestSegment = i;
        nearestT = candidate.t;
        projected = candidate.point;
      }
      searchedMeters += segmentLength;
    }

    // Mantém a referência da rota real mesmo quando o GPS está fora dela.
    // Incluir a posição crua criaria um segmento artificial até a polyline e
    // faria a próxima leitura parecer falsamente "dentro da rota".
    final points = <LatLng>[projected];
    for (var i = nearestSegment + 1; i < route.length; i++) {
      if (distanceMeters(points.last, route[i]) >= .8) {
        points.add(route[i]);
      }
    }
    if (points.length < 2) points.add(route.last);

    final headingTarget = _pointAhead(
      route,
      nearestSegment,
      nearestT,
      lookAheadMeters,
    );
    final resolvedBearing = distanceMeters(projected, headingTarget) > .5
        ? bearing(projected, headingTarget)
        : bearing(route[nearestSegment], route[nearestSegment + 1]);

    return LiveRouteSnapshot(
      remainingPoints: points,
      projectedPosition:
          nearestDistance <= snapThresholdMeters ? projected : position,
      distanceToRouteMeters: nearestDistance,
      remainingDistanceMeters: polylineLengthMeters(points),
      bearing: resolvedBearing,
      segmentIndex: nearestSegment,
    );
  }

  static double polylineLengthMeters(List<LatLng> points) {
    var total = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      total += distanceMeters(points[i], points[i + 1]);
    }
    return total;
  }

  static double distanceMeters(LatLng a, LatLng b) {
    const earthRadius = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  static double bearing(LatLng a, LatLng b) {
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  static double interpolateBearing(double from, double to, double amount) {
    final delta = ((to - from + 540) % 360) - 180;
    return (from + delta * amount + 360) % 360;
  }

  static double bearingDistance(double a, double b) {
    return (((a - b + 540) % 360) - 180).abs();
  }

  static _SegmentProjection _projectOnSegment(
    LatLng point,
    LatLng start,
    LatLng end,
  ) {
    final referenceLat =
        ((start.latitude + end.latitude + point.latitude) / 3) *
            math.pi /
            180;
    const metersPerDegreeLat = 111320.0;
    final metersPerDegreeLng = metersPerDegreeLat * math.cos(referenceLat);

    final bx = (end.longitude - start.longitude) * metersPerDegreeLng;
    final by = (end.latitude - start.latitude) * metersPerDegreeLat;
    final px = (point.longitude - start.longitude) * metersPerDegreeLng;
    final py = (point.latitude - start.latitude) * metersPerDegreeLat;
    final lengthSquared = bx * bx + by * by;
    final t = lengthSquared <= 0
        ? 0.0
        : ((px * bx + py * by) / lengthSquared).clamp(0.0, 1.0);

    return _SegmentProjection(
      point: LatLng(
        start.latitude + (end.latitude - start.latitude) * t,
        start.longitude + (end.longitude - start.longitude) * t,
      ),
      t: t,
    );
  }

  static LatLng _pointAhead(
    List<LatLng> points,
    int segmentIndex,
    double segmentT,
    double distanceMetersAhead,
  ) {
    var remaining = distanceMetersAhead;
    var current = LatLng(
      points[segmentIndex].latitude +
          (points[segmentIndex + 1].latitude -
                  points[segmentIndex].latitude) *
              segmentT,
      points[segmentIndex].longitude +
          (points[segmentIndex + 1].longitude -
                  points[segmentIndex].longitude) *
              segmentT,
    );

    for (var i = segmentIndex; i < points.length - 1; i++) {
      final end = points[i + 1];
      final segmentDistance = distanceMeters(current, end);
      if (segmentDistance >= remaining && segmentDistance > 0) {
        final t = remaining / segmentDistance;
        return LatLng(
          current.latitude + (end.latitude - current.latitude) * t,
          current.longitude + (end.longitude - current.longitude) * t,
        );
      }
      remaining -= segmentDistance;
      current = end;
    }
    return points.last;
  }
}

class _SegmentProjection {
  final LatLng point;
  final double t;

  const _SegmentProjection({required this.point, required this.t});
}

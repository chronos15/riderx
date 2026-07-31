import 'dart:math' as math;

import 'package:uber_driver_app/core/maps/app_lat_lng.dart';

class LiveRouteSnapshot {
  final List<LatLng> remainingPoints;
  final LatLng projectedPosition;
  final double distanceToRouteMeters;
  final double remainingDistanceMeters;
  final double bearing;
  final int segmentIndex;
  final double segmentT;
  final double progressMeters;

  const LiveRouteSnapshot({
    required this.remainingPoints,
    required this.projectedPosition,
    required this.distanceToRouteMeters,
    required this.remainingDistanceMeters,
    required this.bearing,
    required this.segmentIndex,
    required this.segmentT,
    required this.progressMeters,
  });
}

/// Faz map matching leve e determinístico sobre uma rota já calculada.
///
/// A rota passada deve permanecer imutável durante a navegação. O cursor do
/// segmento limita a busca à vizinhança do progresso atual, evitando saltos
/// para ruas paralelas, retornos, alças ou trechos futuros que estejam
/// geograficamente próximos.
class LiveRouteTracker {
  const LiveRouteTracker._();

  static LiveRouteSnapshot? advance({
    required LatLng position,
    required List<LatLng> route,
    int startSegmentIndex = 0,
    int backwardSegmentAllowance = 2,
    double maxForwardSearchMeters = 320,
    double snapThresholdMeters = 42,
    double lookAheadMeters = 28,
    double? movementBearing,
    double bearingPenaltyMeters = 34,
    double? previousProgressMeters,
    double maxProgressAdvanceMeters = 150,
    List<double>? cumulativeMeters,
    bool includeRemainingPoints = true,
  }) {
    if (route.length < 2) return null;

    final segmentCount = route.length - 1;
    final cursor = startSegmentIndex.clamp(0, segmentCount - 1).toInt();
    final searchStart = math.max(0, cursor - backwardSegmentAllowance);

    final cumulative = cumulativeMeters != null &&
            cumulativeMeters.length == route.length
        ? cumulativeMeters
        : cumulativeDistances(route);

    var bestSegment = cursor;
    var bestT = 0.0;
    var bestDistance = double.infinity;
    var bestScore = double.infinity;
    var bestProgress = cumulative[cursor];
    var projected = route[cursor];
    var searchedForwardMeters = 0.0;

    for (var i = searchStart; i < segmentCount; i++) {
      final segmentLength = cumulative[i + 1] - cumulative[i];
      if (i >= cursor) {
        if (i > cursor && searchedForwardMeters > maxForwardSearchMeters) break;
        searchedForwardMeters += segmentLength;
      }

      final candidate = _projectOnSegment(position, route[i], route[i + 1]);
      final candidateDistance = distanceMeters(position, candidate.point);
      final candidateProgress = cumulative[i] + segmentLength * candidate.t;
      var candidateScore = candidateDistance;

      // Segmentos anteriores ainda são considerados para absorver jitter, mas
      // recebem uma penalidade crescente. O progresso visual nunca deve voltar
      // vários segmentos por causa de uma leitura isolada do GPS.
      if (i < cursor) {
        candidateScore += 16 + (cursor - i) * 8;
      }

      if (movementBearing != null &&
          movementBearing.isFinite &&
          segmentLength >= 3) {
        final headingTarget = _pointAhead(
          route,
          i,
          candidate.t,
          math.max(12.0, math.min(lookAheadMeters, 36.0)).toDouble(),
        );
        final routeBearing = distanceMeters(candidate.point, headingTarget) > .5
            ? bearing(candidate.point, headingTarget)
            : bearing(route[i], route[i + 1]);
        final difference = bearingDistance(movementBearing, routeBearing);
        if (difference > 28) {
          final normalizedPenalty =
              ((difference - 28) / 152).clamp(0.0, 1.0).toDouble();
          candidateScore += bearingPenaltyMeters * normalizedPenalty;
        }
      }

      if (previousProgressMeters != null && previousProgressMeters.isFinite) {
        final delta = candidateProgress - previousProgressMeters;
        if (delta < -7) {
          candidateScore += 55 + (-delta - 7) * .9;
        } else if (delta > maxProgressAdvanceMeters) {
          candidateScore += 45 + (delta - maxProgressAdvanceMeters) * .55;
        }
      }

      if (candidateScore < bestScore) {
        bestScore = candidateScore;
        bestDistance = candidateDistance;
        bestSegment = i;
        bestT = candidate.t;
        bestProgress = candidateProgress;
        projected = candidate.point;
      }
    }

    final points = includeRemainingPoints
        ? remainingRoute(
            route: route,
            segmentIndex: bestSegment,
            projectedPosition: projected,
          )
        : const <LatLng>[];

    final headingTarget = _pointAhead(
      route,
      bestSegment,
      bestT,
      lookAheadMeters,
    );
    final resolvedBearing = distanceMeters(projected, headingTarget) > .5
        ? bearing(projected, headingTarget)
        : bearing(route[bestSegment], route[bestSegment + 1]);

    return LiveRouteSnapshot(
      remainingPoints: points,
      projectedPosition:
          bestDistance <= snapThresholdMeters ? projected : position,
      distanceToRouteMeters: bestDistance,
      remainingDistanceMeters:
          math.max(0.0, cumulative.last - bestProgress).toDouble(),
      bearing: resolvedBearing,
      segmentIndex: bestSegment,
      segmentT: bestT,
      progressMeters: bestProgress,
    );
  }


  static List<double> cumulativeDistances(List<LatLng> points) {
    if (points.isEmpty) return const <double>[];
    final cumulative = List<double>.filled(points.length, 0);
    for (var i = 1; i < points.length; i++) {
      cumulative[i] =
          cumulative[i - 1] + distanceMeters(points[i - 1], points[i]);
    }
    return List<double>.unmodifiable(cumulative);
  }

  static List<LatLng> remainingRoute({
    required List<LatLng> route,
    required int segmentIndex,
    required LatLng projectedPosition,
  }) {
    if (route.length < 2) return const <LatLng>[];
    final safeSegment = segmentIndex.clamp(0, route.length - 2).toInt();
    final points = <LatLng>[projectedPosition];
    for (var i = safeSegment + 1; i < route.length; i++) {
      if (distanceMeters(points.last, route[i]) >= .8) {
        points.add(route[i]);
      }
    }
    if (points.length < 2) points.add(route.last);
    return points;
  }

  static List<LatLng> simplifyPolyline(
    List<LatLng> points, {
    double toleranceMeters = 1.2,
  }) {
    if (points.length <= 2 || toleranceMeters <= 0) {
      return List<LatLng>.from(points, growable: false);
    }

    final keep = List<bool>.filled(points.length, false);
    keep[0] = true;
    keep[points.length - 1] = true;
    final stack = <(int, int)>[(0, points.length - 1)];

    while (stack.isNotEmpty) {
      final range = stack.removeLast();
      var furthestIndex = -1;
      var furthestDistance = 0.0;
      for (var i = range.$1 + 1; i < range.$2; i++) {
        final projection = _projectOnSegment(
          points[i],
          points[range.$1],
          points[range.$2],
        );
        final distance = distanceMeters(points[i], projection.point);
        if (distance > furthestDistance) {
          furthestDistance = distance;
          furthestIndex = i;
        }
      }
      if (furthestIndex >= 0 && furthestDistance > toleranceMeters) {
        keep[furthestIndex] = true;
        stack
          ..add((range.$1, furthestIndex))
          ..add((furthestIndex, range.$2));
      }
    }

    final simplified = <LatLng>[];
    for (var i = 0; i < points.length; i++) {
      if (keep[i]) simplified.add(points[i]);
    }
    return simplified.length >= 2
        ? simplified
        : <LatLng>[points.first, points.last];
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

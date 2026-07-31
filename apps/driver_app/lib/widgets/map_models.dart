import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import 'package:uber_driver_app/models/map_point_model.dart';

class MapVehicleMarker {
  final String id;
  final LatLng position;
  final double bearing;
  final String vehicleType;

  const MapVehicleMarker({
    required this.id,
    required this.position,
    this.bearing = 0,
    this.vehicleType = 'car',
  });
}

class MapRouteOption {
  final String id;
  final List<LatLng> points;
  final double distanceKm;
  final int durationMin;

  const MapRouteOption({
    required this.id,
    required this.points,
    required this.distanceKm,
    required this.durationMin,
  });
}


class NativeNavigationRouteUpdate {
  final String routeId;
  final List<LatLng> points;
  final double distanceKm;
  final int durationMin;
  final bool rerouted;
  final List<NavigationStepModel> navigationSteps;

  const NativeNavigationRouteUpdate({
    required this.routeId,
    required this.points,
    required this.distanceKm,
    required this.durationMin,
    required this.rerouted,
    this.navigationSteps = const [],
  });
}

class NativeNavigationTelemetry {
  final double latitude;
  final double longitude;
  final double bearing;
  final double speedMps;
  final double accuracyMeters;
  final double altitudeMeters;
  final double remainingDistanceMeters;
  final double remainingDurationSeconds;
  final double routeProgress;
  final bool offRoute;
  final bool isEnhancedLocation;
  final bool routeProgressStale;
  final int routeGeometryIndex;
  final int currentStepIndex;
  final double distanceToNextManeuverMeters;
  final String routeProgressState;
  final bool arrived;
  final DateTime recordedAt;

  const NativeNavigationTelemetry({
    required this.latitude,
    required this.longitude,
    required this.bearing,
    required this.speedMps,
    required this.accuracyMeters,
    required this.altitudeMeters,
    required this.remainingDistanceMeters,
    required this.remainingDurationSeconds,
    required this.routeProgress,
    required this.offRoute,
    required this.isEnhancedLocation,
    required this.routeProgressStale,
    required this.routeGeometryIndex,
    required this.currentStepIndex,
    required this.distanceToNextManeuverMeters,
    required this.routeProgressState,
    required this.arrived,
    required this.recordedAt,
  });

  LatLng get position => LatLng(latitude, longitude);
}


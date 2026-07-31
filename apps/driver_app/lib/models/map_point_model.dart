import 'package:uber_driver_app/core/maps/app_lat_lng.dart';

class MapPoint {
  final String label;
  final String address;
  final double lat;
  final double lng;

  const MapPoint({
    required this.label,
    required this.address,
    required this.lat,
    required this.lng,
  });

  LatLng toLatLng() => LatLng(lat, lng);

  Map<String, dynamic> toJson() => {
        'label': label,
        'address': address,
        'lat': lat,
        'lng': lng,
      };
}

class NavigationStepModel {
  final String name;
  final String reference;
  final String destinations;
  final String maneuverType;
  final String maneuverModifier;
  final String instruction;
  final double distanceMeters;
  final double durationSeconds;
  final double bearingBefore;
  final double bearingAfter;
  final MapPoint location;

  const NavigationStepModel({
    required this.name,
    required this.reference,
    required this.destinations,
    required this.maneuverType,
    required this.maneuverModifier,
    required this.instruction,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.bearingBefore,
    required this.bearingAfter,
    required this.location,
  });

  String get roadLabel {
    final cleanName = name.trim();
    final cleanReference = reference.trim();
    if (cleanName.isNotEmpty && cleanReference.isNotEmpty) {
      return '$cleanName · $cleanReference';
    }
    if (cleanName.isNotEmpty) return cleanName;
    if (cleanReference.isNotEmpty) return cleanReference;
    final cleanDestinations = destinations.trim();
    return cleanDestinations.isNotEmpty ? cleanDestinations : 'via indicada';
  }
}

class RouteOptionModel {
  final String id;
  final double distanceKm;
  final int durationMin;
  final List<MapPoint> points;
  final List<NavigationStepModel> navigationSteps;
  final List<double?> segmentSpeedLimitsKph;

  const RouteOptionModel({
    required this.id,
    required this.distanceKm,
    required this.durationMin,
    required this.points,
    this.navigationSteps = const [],
    this.segmentSpeedLimitsKph = const [],
  });
}

class RoutePreviewModel {
  final MapPoint pickup;
  final MapPoint destination;
  final double distanceKm;
  final int durationMin;
  final List<MapPoint> points;
  final List<NavigationStepModel> navigationSteps;
  final List<double?> segmentSpeedLimitsKph;
  final List<RouteOptionModel> routeOptions;
  final String provider;

  const RoutePreviewModel({
    required this.pickup,
    required this.destination,
    required this.distanceKm,
    required this.durationMin,
    required this.points,
    this.navigationSteps = const [],
    this.segmentSpeedLimitsKph = const [],
    this.routeOptions = const [],
    this.provider = 'local_fallback',
  });
}

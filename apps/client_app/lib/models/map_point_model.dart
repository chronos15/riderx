import 'package:uber_client_app/core/maps/app_lat_lng.dart';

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

class RoutePreviewModel {
  final MapPoint pickup;
  final MapPoint destination;
  final double distanceKm;
  final int durationMin;
  final List<MapPoint> points;
  final String provider;

  const RoutePreviewModel({
    required this.pickup,
    required this.destination,
    required this.distanceKm,
    required this.durationMin,
    required this.points,
    this.provider = 'local_fallback',
  });
}

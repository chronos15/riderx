import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import 'map_point_model.dart';

class PickupCandidateModel {
  final String id;
  final String label;
  final String address;
  final double lat;
  final double lng;
  final int walkingDistanceM;
  final double routeDistanceKm;
  final int routeDurationMin;

  const PickupCandidateModel({
    required this.id,
    required this.label,
    required this.address,
    required this.lat,
    required this.lng,
    required this.walkingDistanceM,
    required this.routeDistanceKm,
    required this.routeDurationMin,
  });

  factory PickupCandidateModel.fromMap(Map<String, dynamic> map) {
    double number(dynamic value) =>
        value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    int integer(dynamic value) =>
        value is int ? value : (value is num ? value.round() : int.tryParse('$value') ?? 0);

    return PickupCandidateModel(
      id: '${map['id'] ?? ''}',
      label: '${map['label'] ?? 'Ponto de embarque'}',
      address: '${map['address'] ?? 'Ponto sugerido na via'}',
      lat: number(map['lat']),
      lng: number(map['lng']),
      walkingDistanceM: integer(map['walking_distance_m']),
      routeDistanceKm: number(map['route_distance_km']),
      routeDurationMin: integer(map['route_duration_min']),
    );
  }

  MapPoint get point => MapPoint(
        label: label,
        address: address,
        lat: lat,
        lng: lng,
      );

  LatLng get position => LatLng(lat, lng);
}

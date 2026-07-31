import '../core/maps/app_lat_lng.dart';

class RideNavigationRouteModel {
  final String rideId;
  final String driverId;
  final String? routeId;
  final String encodedPolyline;
  final String geometryFormat;
  final double? distanceMeters;
  final double? durationSeconds;
  final bool headingToPickup;
  final DateTime? updatedAt;

  const RideNavigationRouteModel({
    required this.rideId,
    required this.driverId,
    this.routeId,
    required this.encodedPolyline,
    required this.geometryFormat,
    this.distanceMeters,
    this.durationSeconds,
    required this.headingToPickup,
    this.updatedAt,
  });

  factory RideNavigationRouteModel.fromMap(Map<String, dynamic> map) {
    double? number(dynamic value) {
      if (value is num) return value.toDouble();
      return double.tryParse('${value ?? ''}');
    }

    return RideNavigationRouteModel(
      rideId: '${map['ride_id'] ?? ''}',
      driverId: '${map['driver_id'] ?? ''}',
      routeId: map['route_id']?.toString(),
      encodedPolyline: '${map['encoded_polyline'] ?? ''}',
      geometryFormat: '${map['geometry_format'] ?? 'polyline6'}',
      distanceMeters: number(map['distance_m']),
      durationSeconds: number(map['duration_s']),
      headingToPickup: map['heading_to_pickup'] == true,
      updatedAt: DateTime.tryParse('${map['updated_at'] ?? ''}')?.toLocal(),
    );
  }

  List<LatLng> decodePoints() {
    final precision = geometryFormat == 'polyline5' ? 1E5 : 1E6;
    final encoded = encodedPolyline;
    if (encoded.isEmpty) return const [];

    final points = <LatLng>[];
    var index = 0;
    var latitude = 0;
    var longitude = 0;

    int? decodeDelta() {
      var result = 0;
      var shift = 0;
      while (index < encoded.length) {
        final byte = encoded.codeUnitAt(index++) - 63;
        if (byte < 0) return null;
        result |= (byte & 0x1f) << shift;
        if (byte < 0x20) {
          return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
        }
        shift += 5;
        if (shift > 30) return null;
      }
      return null;
    }

    while (index < encoded.length) {
      final latitudeDelta = decodeDelta();
      final longitudeDelta = decodeDelta();
      if (latitudeDelta == null || longitudeDelta == null) break;
      latitude += latitudeDelta;
      longitude += longitudeDelta;
      final point = LatLng(latitude / precision, longitude / precision);
      if (point.latitude.abs() <= 90 && point.longitude.abs() <= 180) {
        points.add(point);
      }
    }
    return List<LatLng>.unmodifiable(points);
  }
}

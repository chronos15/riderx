import 'package:uber_client_app/core/maps/app_lat_lng.dart';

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

class MapPickupMarker {
  final String id;
  final LatLng position;
  final bool selected;

  const MapPickupMarker({
    required this.id,
    required this.position,
    this.selected = false,
  });
}

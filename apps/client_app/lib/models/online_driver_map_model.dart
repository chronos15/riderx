class OnlineDriverMapModel {
  final String driverId;
  final double lat;
  final double lng;
  final double bearing;
  final String vehicleType;
  final bool isOnline;
  final DateTime? lastLocationAt;

  const OnlineDriverMapModel({
    required this.driverId,
    required this.lat,
    required this.lng,
    required this.bearing,
    required this.vehicleType,
    required this.isOnline,
    this.lastLocationAt,
  });

  factory OnlineDriverMapModel.fromMap(Map<String, dynamic> map) {
    double number(dynamic value, [double fallback = 0]) {
      if (value is num) return value.toDouble();
      return double.tryParse('$value') ?? fallback;
    }

    return OnlineDriverMapModel(
      driverId: '${map['driver_id'] ?? ''}',
      lat: number(map['lat']),
      lng: number(map['lng']),
      bearing: number(map['bearing']),
      vehicleType: '${map['vehicle_type'] ?? 'car'}'.toLowerCase() == 'moto'
          ? 'moto'
          : 'car',
      isOnline: map['is_online'] == true,
      lastLocationAt:
          DateTime.tryParse('${map['last_location_at'] ?? ''}')?.toLocal(),
    );
  }
}

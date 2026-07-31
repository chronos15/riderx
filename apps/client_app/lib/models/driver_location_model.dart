class DriverLocationModel {
  final double lat;
  final double lng;
  final double? bearing;
  final double? speedMps;
  final double? accuracyMeters;
  final DateTime? recordedAt;
  final DateTime? createdAt;

  const DriverLocationModel({
    required this.lat,
    required this.lng,
    this.bearing,
    this.speedMps,
    this.accuracyMeters,
    this.recordedAt,
    this.createdAt,
  });

  DateTime? get effectiveAt => recordedAt ?? createdAt;

  factory DriverLocationModel.fromMap(Map<String, dynamic> map) {
    double parseCoordinate(dynamic value) {
      if (value is num) return value.toDouble();
      return double.parse(value.toString());
    }

    double? parseOptional(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toDouble();
      return double.tryParse(value.toString());
    }

    return DriverLocationModel(
      lat: parseCoordinate(map['lat']),
      lng: parseCoordinate(map['lng']),
      bearing: parseOptional(map['bearing']),
      speedMps: parseOptional(map['speed_mps']),
      accuracyMeters: parseOptional(map['accuracy_m']),
      recordedAt: DateTime.tryParse('${map['recorded_at'] ?? ''}')?.toLocal(),
      createdAt: DateTime.tryParse('${map['created_at'] ?? ''}')?.toLocal(),
    );
  }
}

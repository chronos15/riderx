class VehicleModel {
  final String id;
  final String driverId;
  final String? brand;
  final String? model;
  final String? plate;
  final String status;

  VehicleModel({
    required this.id,
    required this.driverId,
    this.brand,
    this.model,
    this.plate,
    required this.status,
  });

  factory VehicleModel.fromMap(Map<String, dynamic> map) {
    return VehicleModel(
      id: map['id'],
      driverId: map['driver_id'],
      brand: map['brand'],
      model: map['model'],
      plate: map['plate'],
      status: map['status'] ?? 'pending',
    );
  }
}

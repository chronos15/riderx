class VehicleModel {
  final String id;
  final String driverId;
  final String? brand;
  final String? model;
  final int? year;
  final String? color;
  final String? plate;
  final String? category;
  final String vehicleType;
  final String status;
  final String? photoUrl;
  final bool isPrimary;
  final String? registrationDocumentUrl;
  final String? notes;

  const VehicleModel({
    required this.id,
    required this.driverId,
    this.brand,
    this.model,
    this.year,
    this.color,
    this.plate,
    this.category,
    this.vehicleType = 'car',
    required this.status,
    this.photoUrl,
    this.isPrimary = false,
    this.registrationDocumentUrl,
    this.notes,
  });

  factory VehicleModel.fromMap(Map<String, dynamic> map) {
    return VehicleModel(
      id: map['id']?.toString() ?? '',
      driverId: map['driver_id']?.toString() ?? '',
      brand: map['brand']?.toString(),
      model: map['model']?.toString(),
      year: int.tryParse('${map['year'] ?? ''}'),
      color: map['color']?.toString(),
      plate: map['plate']?.toString(),
      category: map['category']?.toString(),
      vehicleType: map['vehicle_type']?.toString() ?? 'car',
      status: map['status']?.toString() ?? 'pending',
      photoUrl: map['photo_url']?.toString(),
      isPrimary: map['is_primary'] == true,
      registrationDocumentUrl:
          map['registration_document_url']?.toString(),
      notes: map['notes']?.toString(),
    );
  }

  String get displayName {
    final value = [brand, model]
        .where((item) => item != null && item!.trim().isNotEmpty)
        .map((item) => item!.trim())
        .join(' ');
    return value.isEmpty ? 'Veículo sem nome' : value;
  }

  String get plateLabel {
    final value = plate?.trim().toUpperCase();
    return value == null || value.isEmpty ? 'Placa não informada' : value;
  }
}

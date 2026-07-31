class RideRequestModel {
  final String id;
  final String clientId;
  final String status;
  final String? pickupAddress;
  final String? destinationAddress;
  final num? estimatedDistanceKm;
  final int? estimatedDurationMin;
  final num? estimatedPrice;
  final String? selectedDriverId;
  final String? paymentMethod;
  final String? paymentTiming;
  final String? paymentChannel;
  final DateTime? createdAt;

  RideRequestModel({
    required this.id,
    required this.clientId,
    required this.status,
    this.pickupAddress,
    this.destinationAddress,
    this.estimatedDistanceKm,
    this.estimatedDurationMin,
    this.estimatedPrice,
    this.selectedDriverId,
    this.paymentMethod,
    this.paymentTiming,
    this.paymentChannel,
    this.createdAt,
  });

  factory RideRequestModel.fromMap(Map<String, dynamic> map) {
    return RideRequestModel(
      id: map['id']?.toString() ?? '',
      clientId: map['client_id']?.toString() ?? '',
      status: map['status']?.toString() ?? 'searching',
      pickupAddress: map['pickup_address']?.toString(),
      destinationAddress: map['destination_address']?.toString(),
      estimatedDistanceKm: map['estimated_distance_km'] as num?,
      estimatedDurationMin: map['estimated_duration_min'] is int
          ? map['estimated_duration_min'] as int
          : int.tryParse('${map['estimated_duration_min'] ?? ''}'),
      estimatedPrice: map['estimated_price'] as num?,
      selectedDriverId: map['selected_driver_id']?.toString(),
      paymentMethod: map['payment_method']?.toString(),
      paymentTiming: map['payment_timing']?.toString(),
      paymentChannel: map['payment_channel']?.toString(),
      createdAt: DateTime.tryParse('${map['created_at'] ?? ''}'),
    );
  }
}

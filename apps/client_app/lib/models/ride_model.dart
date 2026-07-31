class RideModel {
  final String id;
  final String rideRequestId;
  final String clientId;
  final String driverId;
  final String status;
  final int routeRevision;
  final DateTime? lastRouteChangeAt;
  final String? passengerName;
  final String? passengerPhone;
  final String? pickupAddress;
  final String? destinationAddress;
  final double? pickupLat;
  final double? pickupLng;
  final double? destinationLat;
  final double? destinationLng;
  final num? distanceKm;
  final int? durationMin;
  final num? finalPrice;
  final num? platformFee;
  final num? driverEarning;
  final String? paymentMethod;
  final String? paymentTiming;
  final String? paymentChannel;
  final String? paymentConfirmationMode;
  final String? paymentStatus;
  final String? paymentReference;
  final String? paymentProvider;
  final Map<String, dynamic>? physicalPaymentSnapshot;
  final String? vehicleCategory;
  final DateTime? driverArrivedAt;
  final String? boardingCode;
  final DateTime? boardingConfirmedAt;
  final num? actualDistanceKm;
  final int? actualDurationMin;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final DateTime? paidAt;
  final DateTime? refundedAt;
  final bool earlyFinish;
  final num? distanceToDestinationM;
  final String? finishReasonCode;
  final String? finishReasonText;
  final String? cancellationActorRole;
  final String? cancellationReasonCode;
  final num? cancellationFee;
  final String? cancellationFeeStatus;
  final bool emergencyActive;
  final String? safetyStatus;
  final DateTime? createdAt;

  RideModel({
    required this.id,
    required this.rideRequestId,
    required this.clientId,
    required this.driverId,
    required this.status,
    this.routeRevision = 0,
    this.lastRouteChangeAt,
    this.passengerName,
    this.passengerPhone,
    this.pickupAddress,
    this.destinationAddress,
    this.pickupLat,
    this.pickupLng,
    this.destinationLat,
    this.destinationLng,
    this.distanceKm,
    this.durationMin,
    this.finalPrice,
    this.platformFee,
    this.driverEarning,
    this.paymentMethod,
    this.paymentTiming,
    this.paymentChannel,
    this.paymentConfirmationMode,
    this.paymentStatus,
    this.paymentReference,
    this.paymentProvider,
    this.physicalPaymentSnapshot,
    this.vehicleCategory,
    this.driverArrivedAt,
    this.boardingCode,
    this.boardingConfirmedAt,
    this.actualDistanceKm,
    this.actualDurationMin,
    this.startedAt,
    this.finishedAt,
    this.paidAt,
    this.refundedAt,
    this.earlyFinish = false,
    this.distanceToDestinationM,
    this.finishReasonCode,
    this.finishReasonText,
    this.cancellationActorRole,
    this.cancellationReasonCode,
    this.cancellationFee,
    this.cancellationFeeStatus,
    this.emergencyActive = false,
    this.safetyStatus,
    this.createdAt,
  });

  RideModel copyWithRouteMutation({
    String? pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String? destinationAddress,
    double? destinationLat,
    double? destinationLng,
    num? distanceKm,
    int? durationMin,
    num? finalPrice,
    int? routeRevision,
    DateTime? lastRouteChangeAt,
  }) {
    return RideModel(
      id: id,
      rideRequestId: rideRequestId,
      clientId: clientId,
      driverId: driverId,
      status: status,
      routeRevision: routeRevision ?? this.routeRevision,
      lastRouteChangeAt: lastRouteChangeAt ?? this.lastRouteChangeAt,
      passengerName: passengerName,
      passengerPhone: passengerPhone,
      pickupAddress: pickupAddress ?? this.pickupAddress,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      destinationAddress: destinationAddress ?? this.destinationAddress,
      destinationLat: destinationLat ?? this.destinationLat,
      destinationLng: destinationLng ?? this.destinationLng,
      distanceKm: distanceKm ?? this.distanceKm,
      durationMin: durationMin ?? this.durationMin,
      finalPrice: finalPrice ?? this.finalPrice,
      platformFee: platformFee,
      driverEarning: driverEarning,
      paymentMethod: paymentMethod,
      paymentTiming: paymentTiming,
      paymentChannel: paymentChannel,
      paymentConfirmationMode: paymentConfirmationMode,
      paymentStatus: paymentStatus,
      paymentReference: paymentReference,
      paymentProvider: paymentProvider,
      physicalPaymentSnapshot: physicalPaymentSnapshot,
      vehicleCategory: vehicleCategory,
      driverArrivedAt: driverArrivedAt,
      boardingCode: boardingCode,
      boardingConfirmedAt: boardingConfirmedAt,
      actualDistanceKm: actualDistanceKm,
      actualDurationMin: actualDurationMin,
      startedAt: startedAt,
      finishedAt: finishedAt,
      paidAt: paidAt,
      refundedAt: refundedAt,
      earlyFinish: earlyFinish,
      distanceToDestinationM: distanceToDestinationM,
      finishReasonCode: finishReasonCode,
      finishReasonText: finishReasonText,
      cancellationActorRole: cancellationActorRole,
      cancellationReasonCode: cancellationReasonCode,
      cancellationFee: cancellationFee,
      cancellationFeeStatus: cancellationFeeStatus,
      emergencyActive: emergencyActive,
      safetyStatus: safetyStatus,
      createdAt: createdAt,
    );
  }

  static num? _numValue(dynamic value) {
    if (value == null) return null;
    if (value is num) return value;
    return num.tryParse(value.toString());
  }

  static DateTime? _dateValue(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  factory RideModel.fromMap(Map<String, dynamic> map) {
    return RideModel(
      id: map['id']?.toString() ?? '',
      rideRequestId: map['ride_request_id']?.toString() ?? '',
      clientId: map['client_id']?.toString() ?? '',
      driverId: map['driver_id']?.toString() ?? '',
      status: map['status']?.toString() ?? 'accepted',
      routeRevision: int.tryParse('${map['route_revision'] ?? 0}') ?? 0,
      lastRouteChangeAt: _dateValue(map['last_route_change_at']),
      passengerName: map['passenger_name']?.toString(),
      passengerPhone: map['passenger_phone']?.toString(),
      pickupAddress: map['pickup_address']?.toString(),
      destinationAddress: map['destination_address']?.toString(),
      pickupLat: _numValue(map['pickup_lat'])?.toDouble(),
      pickupLng: _numValue(map['pickup_lng'])?.toDouble(),
      destinationLat: _numValue(map['destination_lat'])?.toDouble(),
      destinationLng: _numValue(map['destination_lng'])?.toDouble(),
      distanceKm: _numValue(map['distance_km']),
      durationMin: map['duration_min'] is int ? map['duration_min'] as int : int.tryParse('${map['duration_min'] ?? ''}'),
      finalPrice: _numValue(map['final_price']),
      platformFee: _numValue(map['platform_fee']),
      driverEarning: _numValue(map['driver_earning']),
      paymentMethod: map['payment_method']?.toString(),
      paymentTiming: map['payment_timing']?.toString(),
      paymentChannel: map['payment_channel']?.toString(),
      paymentConfirmationMode: map['payment_confirmation_mode']?.toString(),
      paymentStatus: map['payment_status']?.toString(),
      paymentReference: map['payment_reference']?.toString(),
      paymentProvider: map['payment_provider']?.toString(),
      physicalPaymentSnapshot: map['physical_payment_snapshot'] is Map
          ? Map<String, dynamic>.from(map['physical_payment_snapshot'] as Map)
          : null,
      vehicleCategory: map['vehicle_category']?.toString(),
      driverArrivedAt: _dateValue(map['driver_arrived_at']),
      boardingCode: map['boarding_code']?.toString(),
      boardingConfirmedAt: _dateValue(map['boarding_confirmed_at']),
      actualDistanceKm: _numValue(map['actual_distance_km']),
      actualDurationMin: map['actual_duration_min'] is int
          ? map['actual_duration_min'] as int
          : int.tryParse('${map['actual_duration_min'] ?? ''}'),
      startedAt: _dateValue(map['started_at']),
      finishedAt: _dateValue(map['finished_at']),
      paidAt: _dateValue(map['paid_at']),
      refundedAt: _dateValue(map['refunded_at']),
      earlyFinish: map['early_finish'] == true,
      distanceToDestinationM: _numValue(map['distance_to_destination_m']),
      finishReasonCode: map['finish_reason_code']?.toString(),
      finishReasonText: map['finish_reason_text']?.toString(),
      cancellationActorRole: map['cancellation_actor_role']?.toString(),
      cancellationReasonCode: map['cancellation_reason_code']?.toString(),
      cancellationFee: _numValue(map['cancellation_fee']),
      cancellationFeeStatus: map['cancellation_fee_status']?.toString(),
      emergencyActive: map['emergency_active'] == true,
      safetyStatus: map['safety_status']?.toString(),
      createdAt: _dateValue(map['created_at']),
    );
  }
}

class RideRequestModel {
  final String id;
  final String clientId;
  final String status;
  final int routeRevision;
  final DateTime? lastRouteChangeAt;
  final String? passengerName;
  final String? passengerPhone;
  final DateTime? scheduledFor;
  final String? scheduleStatus;
  final String? scheduleConfirmationStatus;
  final DateTime? scheduleReminderSentAt;
  final String? pickupAddress;
  final String? destinationAddress;
  final double? pickupLat;
  final double? pickupLng;
  final double? destinationLat;
  final double? destinationLng;
  final num? estimatedDistanceKm;
  final int? estimatedDurationMin;
  final num? estimatedPrice;
  final String? selectedDriverId;
  final String? paymentMethod;
  final String? paymentTiming;
  final String? paymentChannel;
  final String? paymentConfirmationMode;
  final String? paymentStatus;
  final String? paymentProvider;
  final String? paymentReference;
  final num? paymentRefundedAmount;
  final num? paymentRetainedAmount;
  final String? vehicleCategory;
  final String? cancellationActorRole;
  final String? cancellationReasonCode;
  final num? cancellationFee;
  final String? cancellationFeeStatus;
  final Map<String, dynamic>? operationSnapshot;
  final DateTime? createdAt;

  RideRequestModel({
    required this.id,
    required this.clientId,
    required this.status,
    this.routeRevision = 0,
    this.lastRouteChangeAt,
    this.passengerName,
    this.passengerPhone,
    this.scheduledFor,
    this.scheduleStatus,
    this.scheduleConfirmationStatus,
    this.scheduleReminderSentAt,
    this.pickupAddress,
    this.destinationAddress,
    this.pickupLat,
    this.pickupLng,
    this.destinationLat,
    this.destinationLng,
    this.estimatedDistanceKm,
    this.estimatedDurationMin,
    this.estimatedPrice,
    this.selectedDriverId,
    this.paymentMethod,
    this.paymentTiming,
    this.paymentChannel,
    this.paymentConfirmationMode,
    this.paymentStatus,
    this.paymentProvider,
    this.paymentReference,
    this.paymentRefundedAmount,
    this.paymentRetainedAmount,
    this.vehicleCategory,
    this.cancellationActorRole,
    this.cancellationReasonCode,
    this.cancellationFee,
    this.cancellationFeeStatus,
    this.operationSnapshot,
    this.createdAt,
  });

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  RideRequestModel copyWithRouteMutation({
    String? pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String? destinationAddress,
    double? destinationLat,
    double? destinationLng,
    num? estimatedDistanceKm,
    int? estimatedDurationMin,
    num? estimatedPrice,
    int? routeRevision,
    DateTime? lastRouteChangeAt,
  }) {
    return RideRequestModel(
      id: id,
      clientId: clientId,
      status: status,
      routeRevision: routeRevision ?? this.routeRevision,
      lastRouteChangeAt: lastRouteChangeAt ?? this.lastRouteChangeAt,
      passengerName: passengerName,
      passengerPhone: passengerPhone,
      scheduledFor: scheduledFor,
      scheduleStatus: scheduleStatus,
      scheduleConfirmationStatus: scheduleConfirmationStatus,
      scheduleReminderSentAt: scheduleReminderSentAt,
      pickupAddress: pickupAddress ?? this.pickupAddress,
      destinationAddress: destinationAddress ?? this.destinationAddress,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      destinationLat: destinationLat ?? this.destinationLat,
      destinationLng: destinationLng ?? this.destinationLng,
      estimatedDistanceKm: estimatedDistanceKm ?? this.estimatedDistanceKm,
      estimatedDurationMin: estimatedDurationMin ?? this.estimatedDurationMin,
      estimatedPrice: estimatedPrice ?? this.estimatedPrice,
      selectedDriverId: selectedDriverId,
      paymentMethod: paymentMethod,
      paymentTiming: paymentTiming,
      paymentChannel: paymentChannel,
      paymentConfirmationMode: paymentConfirmationMode,
      paymentStatus: paymentStatus,
      paymentProvider: paymentProvider,
      paymentReference: paymentReference,
      paymentRefundedAmount: paymentRefundedAmount,
      paymentRetainedAmount: paymentRetainedAmount,
      vehicleCategory: vehicleCategory,
      cancellationActorRole: cancellationActorRole,
      cancellationReasonCode: cancellationReasonCode,
      cancellationFee: cancellationFee,
      cancellationFeeStatus: cancellationFeeStatus,
      operationSnapshot: operationSnapshot,
      createdAt: createdAt,
    );
  }

  factory RideRequestModel.fromMap(Map<String, dynamic> map) {
    return RideRequestModel(
      id: map['id']?.toString() ?? '',
      clientId: map['client_id']?.toString() ?? '',
      status: map['status']?.toString() ?? 'searching',
      routeRevision: int.tryParse('${map['route_revision'] ?? 0}') ?? 0,
      lastRouteChangeAt: DateTime.tryParse(
        '${map['last_route_change_at'] ?? ''}',
      )?.toLocal(),
      passengerName: map['passenger_name']?.toString(),
      passengerPhone: map['passenger_phone']?.toString(),
      scheduledFor: DateTime.tryParse('${map['scheduled_for'] ?? ''}')?.toLocal(),
      scheduleStatus: map['schedule_status']?.toString(),
      scheduleConfirmationStatus:
          map['schedule_confirmation_status']?.toString(),
      scheduleReminderSentAt:
          DateTime.tryParse('${map['schedule_reminder_sent_at'] ?? ''}')
              ?.toLocal(),
      pickupAddress: map['pickup_address']?.toString(),
      destinationAddress: map['destination_address']?.toString(),
      pickupLat: _toDouble(map['pickup_lat']),
      pickupLng: _toDouble(map['pickup_lng']),
      destinationLat: _toDouble(map['destination_lat']),
      destinationLng: _toDouble(map['destination_lng']),
      estimatedDistanceKm: map['estimated_distance_km'] as num?,
      estimatedDurationMin: map['estimated_duration_min'] is int
          ? map['estimated_duration_min'] as int
          : int.tryParse('${map['estimated_duration_min'] ?? ''}'),
      estimatedPrice: map['estimated_price'] as num?,
      selectedDriverId: map['selected_driver_id']?.toString(),
      paymentMethod: map['payment_method']?.toString(),
      paymentTiming: map['payment_timing']?.toString(),
      paymentChannel: map['payment_channel']?.toString(),
      paymentConfirmationMode: map['payment_confirmation_mode']?.toString(),
      paymentStatus: map['payment_status']?.toString(),
      paymentProvider: map['payment_provider']?.toString(),
      paymentReference: map['payment_reference']?.toString(),
      paymentRefundedAmount: _toDouble(map['payment_refunded_amount']),
      paymentRetainedAmount: _toDouble(map['payment_retained_amount']),
      vehicleCategory: map['vehicle_category']?.toString(),
      cancellationActorRole: map['cancellation_actor_role']?.toString(),
      cancellationReasonCode: map['cancellation_reason_code']?.toString(),
      cancellationFee: _toDouble(map['cancellation_fee']),
      cancellationFeeStatus: map['cancellation_fee_status']?.toString(),
      operationSnapshot: map['operation_snapshot'] is Map
          ? Map<String, dynamic>.from(map['operation_snapshot'] as Map)
          : null,
      createdAt: DateTime.tryParse('${map['created_at'] ?? ''}'),
    );
  }
}

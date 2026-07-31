import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/app_env.dart';
import '../models/driver_location_model.dart';
import '../models/online_driver_map_model.dart';
import '../models/ride_model.dart';
import '../models/ride_navigation_route_model.dart';
import '../models/ride_request_model.dart';
import '../models/saved_passenger_model.dart';
import 'supabase_service.dart';

class RideService {
  static final ValueNotifier<Map<String, dynamic>?>
      defaultPaymentMethodNotifier = ValueNotifier(null);

  final SupabaseClient _client = SupabaseService.client;

  Future<FunctionResponse> _invokeRaw(
    String functionName,
    Map<String, dynamic> body,
  ) {
    return _client.functions
        .invoke(functionName, body: body)
        .timeout(const Duration(seconds: 35));
  }

  Future<Map<String, dynamic>> _invoke(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    Future<FunctionResponse> execute() => _invokeRaw(functionName, body);

    try {
      FunctionResponse response;
      try {
        response = await execute();
      } on FunctionException catch (error) {
        if (error.status != 401) rethrow;
        try {
          await _client.auth.refreshSession();
          response = await execute();
        } on FunctionException catch (retryError) {
          throw Exception(_functionErrorMessage(functionName, retryError));
        } catch (_) {
          throw Exception(
            'Sua sessão expirou. Entre novamente e repita a operação.',
          );
        }
      }

      final envelope = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{'error': response.data?.toString()};
      if (response.status < 200 ||
          response.status >= 300 ||
          envelope['error'] != null) {
        throw Exception(
          _errorText(
            envelope['error'],
            fallback: _httpFunctionFallback(functionName, response.status),
          ),
        );
      }
      final data = envelope['data'];
      return data is Map
          ? Map<String, dynamic>.from(data)
          : <String, dynamic>{};
    } on FunctionException catch (error) {
      throw Exception(_functionErrorMessage(functionName, error));
    } on TimeoutException {
      throw Exception(
        'A função $functionName demorou mais de 35 segundos. '
        'Verifique a conexão e tente novamente.',
      );
    }
  }

  String _httpFunctionFallback(String functionName, int status) {
    if (status == 401) {
      return 'Sua sessão expirou. Entre novamente e repita a operação.';
    }
    if (status == 404) {
      return 'A função $functionName não está publicada no Supabase. '
          'Execute o script de publicação do backend 10.46.6.';
    }
    if (status == 503) {
      return 'O gateway de pagamento está indisponível ou sem credenciais configuradas.';
    }
    return 'A função $functionName falhou no servidor (HTTP $status).';
  }

  String _functionErrorMessage(
    String functionName,
    FunctionException exception,
  ) {
    final fallback = _httpFunctionFallback(functionName, exception.status);
    final details = exception.details;
    String message;
    if (details is String && details.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(details);
        message = _errorText(
          decoded is Map && decoded['error'] != null
              ? decoded['error']
              : decoded,
          fallback: fallback,
        );
      } catch (_) {
        message = details.trim();
      }
    } else if (details is Map && details['error'] != null) {
      message = _errorText(details['error'], fallback: fallback);
    } else {
      message = _errorText(details, fallback: fallback);
    }

    final reason = exception.reasonPhrase?.trim() ?? '';
    final suffix = <String>[
      'HTTP ${exception.status}',
      if (reason.isNotEmpty && !message.contains(reason)) reason,
    ].join(' · ');
    return message.contains('HTTP ${exception.status}')
        ? message
        : '$message ($suffix)';
  }

  String _errorText(
    Object? value, {
    required String fallback,
  }) {
    if (value == null) return fallback;
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return fallback;
      if (_isOpaqueObjectError(text)) {
        return _fallbackWithBackendVersion(fallback, text);
      }
      return text;
    }
    if (value is Iterable) {
      final parts = value
          .map((item) => _errorText(item, fallback: ''))
          .where((item) => item.isNotEmpty)
          .toSet()
          .toList();
      return parts.isEmpty ? fallback : parts.join(' · ');
    }
    if (value is Map) {
      const keys = <String>[
        'message',
        'description',
        'error_description',
        'error',
        'cause',
        'details',
        'status_detail',
      ];
      final parts = <String>[];
      for (final key in keys) {
        if (!value.containsKey(key)) continue;
        final text = _errorText(value[key], fallback: '');
        if (text.isNotEmpty && !parts.contains(text)) parts.add(text);
      }
      if (parts.isNotEmpty) return parts.join(' · ');
    }
    final text = value.toString().trim();
    if (text.isEmpty) return fallback;
    if (_isOpaqueObjectError(text)) {
      return _fallbackWithBackendVersion(fallback, text);
    }
    return text;
  }

  bool _isOpaqueObjectError(String value) {
    final normalized = value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return normalized.contains('[object object]') ||
        normalized == 'object object' ||
        normalized.startsWith('object object ');
  }

  String _fallbackWithBackendVersion(String fallback, String original) {
    final match = RegExp(
      r'\[backend\s+[^\]]+\]',
      caseSensitive: false,
    ).firstMatch(original);
    final version = match?.group(0)?.trim() ?? '';
    return version.isEmpty ? fallback : '$fallback $version';
  }

  Future<List<OnlineDriverMapModel>> nearbyOnlineDrivers({
    required double centerLat,
    required double centerLng,
    required String vehicleType,
    double radiusKm = 30,
  }) async {
    final latDelta = radiusKm / 111.0;
    final cosLat = math.cos(centerLat * math.pi / 180).abs();
    final lngDelta = radiusKm / (111.0 * (cosLat < .15 ? .15 : cosLat));
    final cutoff = DateTime.now()
        .subtract(const Duration(minutes: 15))
        .toUtc()
        .toIso8601String();

    final rows = await _client
        .from('driver_public_locations')
        .select('driver_id,lat,lng,bearing,vehicle_type,is_online,last_location_at')
        .eq('is_online', true)
        .eq('vehicle_type', vehicleType == 'moto' ? 'moto' : 'car')
        .gte('last_location_at', cutoff)
        .gte('lat', centerLat - latDelta)
        .lte('lat', centerLat + latDelta)
        .gte('lng', centerLng - lngDelta)
        .lte('lng', centerLng + lngDelta)
        .order('last_location_at', ascending: false)
        .limit(80);

    return (rows as List)
        .map((row) => OnlineDriverMapModel.fromMap(
              Map<String, dynamic>.from(row as Map),
            ))
        .where((driver) => driver.driverId.isNotEmpty)
        .toList();
  }

  RealtimeChannel subscribeOnlineDrivers({
    required String vehicleType,
    required void Function(OnlineDriverMapModel driver) onChange,
    required void Function(String driverId) onRemove,
  }) {
    final normalizedType = vehicleType == 'moto' ? 'moto' : 'car';
    final channel = _client.channel('client_online_fleet_$normalizedType');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'driver_public_locations',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vehicle_type',
            value: normalizedType,
          ),
          callback: (payload) {
            if (payload.eventType == PostgresChangeEvent.delete) {
              final id = '${payload.oldRecord['driver_id'] ?? ''}';
              if (id.isNotEmpty) onRemove(id);
              return;
            }

            if (payload.newRecord.isEmpty) return;
            final driver = OnlineDriverMapModel.fromMap(payload.newRecord);
            final stale = driver.lastLocationAt == null ||
                DateTime.now().difference(driver.lastLocationAt!).inMinutes >= 15;
            if (!driver.isOnline || stale) {
              onRemove(driver.driverId);
            } else {
              onChange(driver);
            }
          },
        )
        .subscribe();
    return channel;
  }

  Future<Map<String, dynamic>> getMyActiveRide() async {
    final response = await _client.rpc('get_my_active_ride_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> requestRide({
    required String pickupAddress,
    required double pickupLat,
    required double pickupLng,
    required String destinationAddress,
    required double destinationLat,
    required double destinationLng,
    String paymentMethod = 'cash',
    String paymentTiming = 'postpaid',
    String paymentChannel = 'physical',
    String vehicleCategory = 'x_compact',
    double? estimatedDistanceKm,
    int? estimatedDurationMin,
    DateTime? scheduledFor,
    String? passengerName,
    String? passengerPhone,
  }) async {
    return _invoke('request_ride', {
      'pickup_address': pickupAddress,
      'pickup_lat': pickupLat,
      'pickup_lng': pickupLng,
      'destination_address': destinationAddress,
      'destination_lat': destinationLat,
      'destination_lng': destinationLng,
      'payment_method': paymentMethod,
      'payment_timing': paymentTiming,
      'payment_channel': paymentChannel,
      'city': AppEnv.serviceCity,
      'vehicle_category': vehicleCategory,
      'estimated_distance_km': estimatedDistanceKm,
      'estimated_duration_min': estimatedDurationMin,
      if (scheduledFor != null)
        'scheduled_for': scheduledFor.toUtc().toIso8601String(),
      if (passengerName?.trim().isNotEmpty == true)
        'passenger_name': passengerName!.trim(),
      if (passengerPhone?.trim().isNotEmpty == true)
        'passenger_phone': passengerPhone!.trim(),
    });
  }

  Future<List<SavedPassengerModel>> savedPassengers() async {
    final response = await _client.rpc('list_my_ride_passengers_rpc');
    return ((response ?? const []) as List)
        .map((item) => SavedPassengerModel.fromMap(
              Map<String, dynamic>.from(item as Map),
            ))
        .where((item) => item.id.isNotEmpty && item.name.isNotEmpty)
        .toList();
  }

  Future<SavedPassengerModel> savePassenger({
    required String name,
    required String phone,
  }) async {
    final response = await _client.rpc(
      'save_my_ride_passenger_rpc',
      params: {'p_name': name.trim(), 'p_phone': phone.trim()},
    );
    return SavedPassengerModel.fromMap(
      Map<String, dynamic>.from((response ?? {}) as Map),
    );
  }

  Future<void> deletePassenger(String id) async {
    await _client.rpc(
      'delete_my_ride_passenger_rpc',
      params: {'p_passenger_id': id},
    );
  }

  Future<Map<String, dynamic>> respondScheduledRide({
    required String rideRequestId,
    required bool keep,
  }) {
    return _invoke('respond_scheduled_ride', {
      'ride_request_id': rideRequestId,
      'keep': keep,
    });
  }

  Future<List<RideRequestModel>> scheduledRides() async {
    final response = await _client.rpc('list_my_scheduled_rides_rpc');
    return ((response ?? const []) as List)
        .map((item) => RideRequestModel.fromMap(
              Map<String, dynamic>.from(item as Map),
            ))
        .toList();
  }

  Future<Map<String, dynamic>> retrySearchDriversForActiveRide() async {
    final response = await _client.rpc('retry_search_drivers_for_my_active_ride_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> expireMyActiveRide() async {
    return _invoke('expire_ride', const {});
  }

  Future<Map<String, dynamic>> rideOptions({
    required double pickupLat,
    required double pickupLng,
    required double destinationLat,
    required double destinationLng,
    required double distanceKm,
    required int durationMin,
  }) async {
    final response = await _client.rpc('calculate_ride_options_rpc', params: {
      'p_pickup_lat': pickupLat,
      'p_pickup_lng': pickupLng,
      'p_destination_lat': destinationLat,
      'p_destination_lng': destinationLng,
      'p_city': AppEnv.serviceCity,
      'p_distance_km': distanceKm,
      'p_duration_min': durationMin,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> operationConfig({
    double? lat,
    double? lng,
  }) async {
    final response = await _client.rpc('get_public_operation_config_rpc', params: {
      'p_lat': lat,
      'p_lng': lng,
      'p_city': AppEnv.serviceCity,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  RealtimeChannel subscribeFareChanges({required void Function() onChange}) {
    final channel = _client.channel('client_fare_single_source');
    for (final table in const [
      'fare_category_settings',
      'vehicle_categories',
      'service_regions',
      'service_region_categories',
      'platform_operation_settings',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => onChange(),
      );
    }
    channel.subscribe();
    return channel;
  }

  Future<Map<String, dynamic>> cancelRide({
    String? rideRequestId,
    String? rideId,
    String reason = 'Cancelado pelo cliente',
  }) async {
    final response = await _client.rpc('cancel_ride_rpc', params: {
      'p_ride_request_id': rideRequestId,
      'p_ride_id': rideId,
      'p_reason': reason,
    });
    return Map<String, dynamic>.from(response as Map);
  }


  Future<Map<String, dynamic>> cancellationOptions({
    String? rideRequestId,
    String? rideId,
  }) async {
    final response = await _client.rpc('get_cancel_options_rpc', params: {
      'p_ride_request_id': rideRequestId,
      'p_ride_id': rideId,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> cancelRideSecure({
    String? rideRequestId,
    String? rideId,
    required String reasonCode,
    String? reasonText,
  }) async {
    return _invoke('cancel_ride', {
      'ride_request_id': rideRequestId,
      'ride_id': rideId,
      'reason_code': reasonCode,
      'reason_text': reasonText,
    });
  }

  Future<List<RideModel>> history() async {
    try {
      final response = await _client.rpc('get_my_ride_history_rpc');
      final map = Map<String, dynamic>.from((response ?? {}) as Map);
      final items = map['items'];
      if (items is List) {
        return items
            .map((item) => RideModel.fromMap(Map<String, dynamic>.from(item as Map)))
            .toList();
      }
    } catch (_) {
      // Fallback para projetos sem a migration 008 aplicada.
    }

    final rows = await _client
        .from('rides')
        .select()
        .order('created_at', ascending: false)
        .limit(30);

    return (rows as List)
        .map((item) => RideModel.fromMap(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  Future<List<Map<String, dynamic>>> rideTimeline(String rideId) async {
    final response = await _client.rpc('get_ride_timeline_rpc', params: {
      'p_ride_id': rideId,
    });
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    final items = map['items'];
    if (items is List) {
      return items.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> rideDetail(String rideId) async {
    final response = await _client.rpc('get_my_ride_detail_rpc', params: {'p_ride_id': rideId});
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<List<Map<String, dynamic>>> paymentMethods() async {
    final response = await _client.rpc('list_my_payment_methods_rpc');
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    final items = map['items'];
    if (items is List) {
      final parsed = items
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      final seenBuiltInTypes = <String>{};
      final methods = parsed.where((item) {
        final type = '${item['type'] ?? ''}'.toLowerCase();
        if (type == 'card') return true;
        return seenBuiltInTypes.add(type);
      }).toList();
      Map<String, dynamic>? defaultMethod;
      for (final method in methods) {
        if (method['is_default'] == true) {
          defaultMethod = method;
          break;
        }
      }
      defaultPaymentMethodNotifier.value = defaultMethod;
      return methods;
    }
    return <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> addPaymentMethod({
    required String type,
    required String label,
    bool isDefault = false,
  }) async {
    final response = await _client.rpc('upsert_payment_method_rpc', params: {
      'p_type': type,
      'p_label': label,
      'p_is_default': isDefault,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> paymentStatus({
    String? rideId,
    String? rideRequestId,
  }) async {
    final response = rideRequestId != null && rideRequestId.isNotEmpty
        ? await _client.rpc('get_request_payment_rpc', params: {
            'p_ride_request_id': rideRequestId,
          })
        : await _client.rpc('get_ride_payment_rpc', params: {
            'p_ride_id': rideId,
          });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }


  Future<Map<String, dynamic>> updateRideRoute({
    required String changeType,
    String? pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String? destinationAddress,
    double? destinationLat,
    double? destinationLng,
  }) {
    return _invoke('update_ride_route', {
      'change_type': changeType,
      if (pickupAddress != null) 'pickup_address': pickupAddress,
      if (pickupLat != null) 'pickup_lat': pickupLat,
      if (pickupLng != null) 'pickup_lng': pickupLng,
      if (destinationAddress != null) 'destination_address': destinationAddress,
      if (destinationLat != null) 'destination_lat': destinationLat,
      if (destinationLng != null) 'destination_lng': destinationLng,
    });
  }

  Future<Map<String, dynamic>> cancelRideRouteChange(String routeChangeId) {
    return _invoke('update_ride_route', {
      'action': 'cancel',
      'route_change_id': routeChangeId,
    });
  }

  Future<Map<String, dynamic>> rideRouteChange(String routeChangeId) async {
    final response = await _client.rpc(
      'get_my_ride_route_change_rpc',
      params: {'p_route_change_id': routeChangeId},
    );
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> createPaymentCheckout({
    String? rideId,
    String? rideRequestId,
    String? routeChangeId,
    required String method,
  }) {
    return _invoke('create_payment_checkout', {
      'ride_id': rideId,
      'ride_request_id': rideRequestId,
      'route_change_id': routeChangeId,
      'method': method,
    });
  }

  Future<Map<String, dynamic>> paymentConfig({
    String? rideId,
    String? rideRequestId,
    String? routeChangeId,
    required String method,
  }) {
    return _invoke(method == 'pix' ? 'pix_payment_gateway' : 'create_payment_checkout', {
      'action': 'payment_config',
      'ride_id': rideId,
      'ride_request_id': rideRequestId,
      'route_change_id': routeChangeId,
      'method': method,
    });
  }

  Future<Map<String, dynamic>> changePendingPayment({
    required String rideRequestId,
    required String method,
    required String timing,
    required String channel,
  }) {
    return _invoke('create_payment_checkout', {
      'action': 'change_payment_method',
      'ride_request_id': rideRequestId,
      'new_method': method,
      'new_timing': timing,
      'new_channel': channel,
    });
  }

  Future<Map<String, dynamic>> createPixPayment({
    String? rideId,
    String? rideRequestId,
    String? routeChangeId,
  }) {
    return _invoke('pix_payment_gateway', {
      'action': 'create_pix',
      'ride_id': rideId,
      'ride_request_id': rideRequestId,
      'route_change_id': routeChangeId,
      'method': 'pix',
    });
  }

  Future<Map<String, dynamic>> createStripePaymentSheet({
    String? rideId,
    String? rideRequestId,
    String? routeChangeId,
  }) {
    return _invoke('create_payment_checkout', {
      'action': 'create_stripe_payment_sheet',
      'ride_id': rideId,
      'ride_request_id': rideRequestId,
      'route_change_id': routeChangeId,
      'method': 'card',
    });
  }

  Future<Map<String, dynamic>> syncOnlinePayment({
    String? rideId,
    String? rideRequestId,
    String? routeChangeId,
    required String method,
  }) {
    return _invoke(method == 'pix' ? 'pix_payment_gateway' : 'create_payment_checkout', {
      'action': 'sync',
      'ride_id': rideId,
      'ride_request_id': rideRequestId,
      'route_change_id': routeChangeId,
      'method': method,
    });
  }

  Future<Map<String, dynamic>> abandonUnpaidPrepayment(
    String rideRequestId, {
    String method = 'card',
  }) {
    final requestId = rideRequestId.trim();
    if (requestId.isEmpty) {
      return Future.value(<String, dynamic>{'abandoned': false});
    }
    final normalizedMethod = method.trim().toLowerCase();
    return _invoke(
      normalizedMethod == 'pix'
          ? 'pix_payment_gateway'
          : 'create_payment_checkout',
      {
        'action': 'abandon_unpaid_prepayment',
        'ride_request_id': requestId,
        'method': normalizedMethod,
      },
    );
  }

  Future<Map<String, dynamic>> setDefaultPaymentMethod(
    String paymentMethodId,
  ) async {
    final response = await _client.rpc(
      'set_default_payment_method_rpc',
      params: {'p_payment_method_id': paymentMethodId},
    );
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> deletePaymentMethod(
    String paymentMethodId,
  ) {
    return _invoke('create_payment_checkout', {
      'action': 'delete_payment_method',
      'payment_method_id': paymentMethodId,
    });
  }

  Future<void> deleteSavedCard(String paymentMethodId) async {
    await deletePaymentMethod(paymentMethodId);
  }

  Future<Map<String, dynamic>> dismissCompletedPayment(String rideId) async {
    final response = await _client.rpc(
      'dismiss_completed_payment_rpc',
      params: {'p_ride_id': rideId},
    );
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  RealtimeChannel subscribePayment({
    String? rideId,
    String? rideRequestId,
    required void Function(Map<String, dynamic> transaction) onChange,
  }) {
    final target = rideRequestId?.isNotEmpty == true ? rideRequestId! : rideId!;
    final column = rideRequestId?.isNotEmpty == true ? 'ride_request_id' : 'ride_id';
    final channel = _client.channel('client_payment_$target');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'payment_transactions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: column,
            value: target,
          ),
          callback: (payload) {
            final record = payload.newRecord.isNotEmpty
                ? payload.newRecord
                : payload.oldRecord;
            onChange(Map<String, dynamic>.from(record));
          },
        )
        .subscribe();
    return channel;
  }

  Future<Map<String, dynamic>> submitRating({
    required String rideId,
    required int rating,
    String? comment,
  }) async {
    final response = await _client.rpc('submit_ride_rating_rpc', params: {
      'p_ride_id': rideId,
      'p_rating': rating,
      'p_comment': comment,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> createSupportTicket({
    required String subject,
    required String message,
    String? rideId,
    String category = 'general',
    String priority = 'normal',
  }) async {
    final response = await _client.rpc('create_support_ticket_rpc', params: {
      'p_subject': subject,
      'p_message': message,
      'p_ride_id': rideId,
      'p_category': category,
      'p_priority': priority,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<List<Map<String, dynamic>>> supportTickets() async {
    final response = await _client.rpc('list_my_support_tickets_rpc');
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    final items = map['items'];
    if (items is List) {
      return items.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<DriverLocationModel?> latestDriverPublicLocation(
    String driverId,
  ) async {
    final rows = await _client
        .from('driver_public_locations')
        .select('lat,lng,bearing,last_location_at')
        .eq('driver_id', driverId)
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      final map = Map<String, dynamic>.from(rows.first as Map);
      map['recorded_at'] = map['last_location_at'];
      return DriverLocationModel.fromMap(map);
    }
    return null;
  }

  RealtimeChannel subscribeDriverPublicLocation({
    required String driverId,
    required void Function(DriverLocationModel location) onChange,
  }) {
    final channel = _client.channel('client_driver_public_location_$driverId');

    void handleRecord(Map<String, dynamic> record) {
      if (record.isEmpty) return;
      final map = Map<String, dynamic>.from(record);
      map['recorded_at'] = map['last_location_at'];
      onChange(DriverLocationModel.fromMap(map));
    }

    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'driver_public_locations',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'driver_id',
        value: driverId,
      ),
      callback: (payload) => handleRecord(payload.newRecord),
    );
    channel.onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'driver_public_locations',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'driver_id',
        value: driverId,
      ),
      callback: (payload) => handleRecord(payload.newRecord),
    );
    channel.subscribe();

    return channel;
  }

  Future<RideNavigationRouteModel?> latestRideNavigationRoute(
    String rideId,
  ) async {
    final rows = await _client
        .from('ride_navigation_routes')
        .select()
        .eq('ride_id', rideId)
        .limit(1);
    if (rows is List && rows.isNotEmpty) {
      return RideNavigationRouteModel.fromMap(
        Map<String, dynamic>.from(rows.first as Map),
      );
    }
    return null;
  }

  RealtimeChannel subscribeRideNavigationRoute({
    required String rideId,
    required void Function(RideNavigationRouteModel route) onChange,
  }) {
    final channel = _client.channel('client_ride_navigation_route_$rideId');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ride_navigation_routes',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ride_id',
            value: rideId,
          ),
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onChange(
                RideNavigationRouteModel.fromMap(payload.newRecord),
              );
            }
          },
        )
        .subscribe();
    return channel;
  }

  Future<DriverLocationModel?> latestRideLocation(String rideId) async {
    final rows = await _client
        .from('ride_locations')
        .select('lat,lng,bearing,speed_mps,accuracy_m,recorded_at,created_at')
        .eq('ride_id', rideId)
        .order('recorded_at', ascending: false, nullsFirst: false)
        .order('created_at', ascending: false)
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      return DriverLocationModel.fromMap(
        Map<String, dynamic>.from(rows.first as Map),
      );
    }
    return null;
  }

  RealtimeChannel subscribeRideLocations({
    required String rideId,
    required void Function(DriverLocationModel location) onChange,
  }) {
    final channel = _client.channel('client_ride_locations_$rideId');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'ride_locations',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ride_id',
            value: rideId,
          ),
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onChange(DriverLocationModel.fromMap(payload.newRecord));
            }
          },
        )
        .subscribe();
    return channel;
  }

  RealtimeChannel subscribeRideRequest({
    required String rideRequestId,
    required void Function(RideRequestModel rideRequest) onChange,
  }) {
    final channel = _client.channel('client_ride_request_$rideRequestId');

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'ride_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: rideRequestId,
          ),
          callback: (payload) {
            onChange(RideRequestModel.fromMap(payload.newRecord));
          },
        )
        .subscribe();

    return channel;
  }

  RealtimeChannel subscribeRideByRequest({
    required String rideRequestId,
    required void Function(RideModel ride) onChange,
  }) {
    final channel = _client.channel('client_ride_$rideRequestId');

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rides',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ride_request_id',
            value: rideRequestId,
          ),
          callback: (payload) {
            final data = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
            onChange(RideModel.fromMap(data));
          },
        )
        .subscribe();

    return channel;
  }
}

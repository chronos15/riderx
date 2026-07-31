import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/ride_model.dart';
import 'supabase_service.dart';

class RideService {
  final SupabaseClient _client = SupabaseService.client;

  Future<Map<String, dynamic>> _invoke(String functionName, Map<String, dynamic> body) async {
    final response = await _client.functions.invoke(functionName, body: body);
    final envelope = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{'error': response.data?.toString()};
    if (response.status < 200 || response.status >= 300 || envelope['error'] != null) {
      throw Exception(envelope['error']?.toString() ?? 'Falha na função $functionName.');
    }
    return Map<String, dynamic>.from((envelope['data'] ?? {}) as Map);
  }

  Future<Map<String, dynamic>> pendingOffersResult() async {
    try {
      final response = await _client.rpc('refresh_driver_dynamic_offers_rpc');
      return Map<String, dynamic>.from((response ?? {}) as Map);
    } catch (e) {
      final rows = await _client
          .from('ride_offers')
          .select('*, ride_requests(*)')
          .eq('status', 'pending')
          .order('sent_at', ascending: false)
          .limit(10);

      return {
        'offers': (rows as List).map((item) => Map<String, dynamic>.from(item as Map)).toList(),
        'created_offers_count': 0,
        'pending_offers_count': rows.length,
        'message': 'Busca direta executada. Aplique a migration 007 para o matching completo.',
        'error': e.toString(),
      };
    }
  }

  Future<List<Map<String, dynamic>>> pendingOffers() async {
    final result = await pendingOffersResult();
    final offers = result['offers'];
    if (offers is List) {
      return offers.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> driverActiveRide() async {
    final response = await _client.rpc('get_driver_active_ride_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> matchingDiagnostics() async {
    final response = await _client.rpc('matching_diagnostics_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }


  Future<Map<String, dynamic>> snoozeRideOffer(String rideOfferId) async {
    final response = await _client.rpc('snooze_driver_offer_dynamic_rpc', params: {
      'p_ride_offer_id': rideOfferId,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> presentRideOffer(String rideOfferId) async {
    final response = await _client.rpc('present_driver_offer_rpc', params: {
      'p_ride_offer_id': rideOfferId,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> operationConfig({double? lat, double? lng}) async {
    final response = await _client.rpc('get_public_operation_config_rpc', params: {
      'p_lat': lat,
      'p_lng': lng,
      'p_city': null,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  RealtimeChannel subscribeOperationConfig({required void Function() onChange}) {
    final channel = _client.channel('driver_operation_config');
    for (final table in const ['platform_operation_settings', 'service_regions', 'service_region_categories']) {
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

  Future<Map<String, dynamic>> offerById(String rideOfferId) async {
    final row = await _client
        .from('ride_offers')
        .select('*, ride_requests(*)')
        .eq('id', rideOfferId)
        .maybeSingle();
    return row == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> acceptRide({
    required String rideRequestId,
    String? rideOfferId,
  }) async {
    return _invoke('accept_ride', {
      'ride_request_id': rideRequestId,
      if (rideOfferId != null && rideOfferId.isNotEmpty)
        'ride_offer_id': rideOfferId,
    });
  }

  Future<Map<String, dynamic>> rejectRide(String rideRequestId) async {
    final response = await _client.rpc('reject_ride_offer_rpc', params: {
      'p_ride_request_id': rideRequestId,
    });
    return Map<String, dynamic>.from(response as Map);
  }

  Future<Map<String, dynamic>> updateLocation({
    required double lat,
    required double lng,
    double? bearing,
    double? speedMps,
    double? accuracyMeters,
    DateTime? recordedAt,
    String source = 'geolocator',
  }) async {
    final response = await _client.rpc('update_driver_location_rpc', params: {
      'p_lat': lat,
      'p_lng': lng,
      'p_bearing': bearing,
      'p_speed_mps': speedMps,
      'p_accuracy_m': accuracyMeters,
      'p_recorded_at': recordedAt?.toUtc().toIso8601String(),
      'p_source': source,
    });
    return Map<String, dynamic>.from(response as Map);
  }

  Future<RideModel> markDriverArrived(String rideId) async {
    final map = await _invoke('mark_driver_arrived', {'ride_id': rideId});
    return RideModel.fromMap(Map<String, dynamic>.from(map['ride'] as Map));
  }

  Future<RideModel> startRide(String rideId, {required String boardingCode}) async {
    final map = await _invoke('start_ride', {'ride_id': rideId, 'boarding_code': boardingCode});
    return RideModel.fromMap(Map<String, dynamic>.from(map['ride'] as Map));
  }

  Future<RideModel> finishRide(
    String rideId, {
    num? distanceKm,
    int? durationMin,
    required double finishLat,
    required double finishLng,
    required String finishReasonCode,
    String? finishReasonText,
  }) async {
    final map = await _invoke('finish_ride', {
      'ride_id': rideId,
      'distance_km': distanceKm,
      'duration_min': durationMin,
      'finish_lat': finishLat,
      'finish_lng': finishLng,
      'finish_reason_code': finishReasonCode,
      'finish_reason_text': finishReasonText,
    });
    return RideModel.fromMap(Map<String, dynamic>.from(map['ride'] as Map));
  }

  Future<RideModel> confirmCashPayment(String rideId) async {
    final map = await _invoke('confirm_cash_payment', {'ride_id': rideId});
    return RideModel.fromMap(Map<String, dynamic>.from(map['ride'] as Map));
  }

  Future<RideModel> confirmDriverPayment(
    String rideId, {
    String? receiptReference,
    String? confirmationNote,
  }) async {
    final map = await _invoke('confirm_driver_payment', {
      'ride_id': rideId,
      'receipt_reference': receiptReference,
      'confirmation_note': confirmationNote,
    });
    return RideModel.fromMap(
      Map<String, dynamic>.from(map['ride'] as Map),
    );
  }

  Future<Map<String, dynamic>> cancellationOptions(String rideId) async {
    final response = await _client.rpc('get_cancel_options_rpc', params: {
      'p_ride_request_id': null,
      'p_ride_id': rideId,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> cancelRideSecure({
    required String rideId,
    required String reasonCode,
    String? reasonText,
  }) async {
    return _invoke('cancel_ride', {
      'ride_request_id': null,
      'ride_id': rideId,
      'reason_code': reasonCode,
      'reason_text': reasonText,
    });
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

  Future<List<RideModel>> history() async {
    final rows = await _client
        .from('rides')
        .select()
        .order('created_at', ascending: false)
        .limit(30);

    return (rows as List)
        .map((item) => RideModel.fromMap(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  Future<Map<String, dynamic>> earningsSummary() async {
    final response = await _client.rpc('get_driver_earnings_summary_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> ratingsSummary() async {
    final response = await _client.rpc('get_driver_ratings_rpc');
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> createSupportTicket({
    required String subject,
    required String message,
    String? rideId,
    String category = 'driver',
  }) async {
    final response = await _client.rpc('create_support_ticket_rpc', params: {
      'p_subject': subject,
      'p_message': message,
      'p_ride_id': rideId,
      'p_category': category,
      'p_priority': 'normal',
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }


  RealtimeChannel subscribeActiveRide({
    required String rideId,
    required void Function(RideModel ride) onChange,
  }) {
    final channel = _client.channel('driver_active_ride_$rideId');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'rides',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: rideId,
          ),
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onChange(RideModel.fromMap(payload.newRecord));
            }
          },
        )
        .subscribe();
    return channel;
  }

  RealtimeChannel subscribeOffers({required void Function(Map<String, dynamic> offer) onChange}) {
    final channel = _client.channel('driver_pending_offers_${_client.auth.currentUser?.id ?? 'anon'}');

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ride_offers',
          callback: (payload) {
            final data = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
            onChange(data);
          },
        )
        .subscribe();

    return channel;
  }
}

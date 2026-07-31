import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_service.dart';

class SafetyService {
  final SupabaseClient _client = SupabaseService.client;

  Future<Map<String, dynamic>> cancelOptions({String? rideRequestId, String? rideId}) async {
    final response = await _client.rpc('get_cancel_options_rpc', params: {
      'p_ride_request_id': rideRequestId,
      'p_ride_id': rideId,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> cancelRide({
    String? rideRequestId,
    String? rideId,
    required String reasonCode,
    String? reasonText,
  }) async {
    final response = await _client.rpc('cancel_ride_secure_rpc', params: {
      'p_ride_request_id': rideRequestId,
      'p_ride_id': rideId,
      'p_reason_code': reasonCode,
      'p_reason_text': reasonText,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<List<Map<String, dynamic>>> trustedContacts() async {
    final response = await _client.rpc('list_trusted_contacts_rpc');
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    final items = map['items'];
    return items is List
        ? items.map((item) => Map<String, dynamic>.from(item as Map)).toList()
        : <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> saveTrustedContact({
    String? id,
    required String name,
    required String phone,
    String? relationship,
    bool isPrimary = false,
  }) async {
    final response = await _client.rpc('upsert_trusted_contact_rpc', params: {
      'p_id': id,
      'p_name': name,
      'p_phone': phone,
      'p_relationship': relationship,
      'p_is_primary': isPrimary,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<void> deleteTrustedContact(String id) async {
    await _client.rpc('delete_trusted_contact_rpc', params: {'p_id': id});
  }

  Future<Map<String, dynamic>> createShareToken(String rideId) async {
    final response = await _client.rpc('create_ride_share_token_rpc', params: {'p_ride_id': rideId});
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<void> revokeShareToken(String token) async {
    await _client.rpc('revoke_ride_share_token_rpc', params: {'p_token': token});
  }

  Future<Map<String, dynamic>> createIncident({
    required String rideId,
    required String incidentType,
    required String description,
    String severity = 'high',
    double? lat,
    double? lng,
  }) async {
    final response = await _client.rpc('create_safety_incident_rpc', params: {
      'p_ride_id': rideId,
      'p_incident_type': incidentType,
      'p_description': description,
      'p_severity': severity,
      'p_lat': lat,
      'p_lng': lng,
    });
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<List<Map<String, dynamic>>> incidents({String? rideId}) async {
    final response = await _client.rpc('list_my_safety_incidents_rpc', params: {'p_ride_id': rideId});
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    final items = map['items'];
    return items is List
        ? items.map((item) => Map<String, dynamic>.from(item as Map)).toList()
        : <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> sharedRide(String token) async {
    final response = await _client.rpc('get_shared_ride_rpc', params: {'p_token': token});
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }
}

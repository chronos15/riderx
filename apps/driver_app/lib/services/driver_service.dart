import 'dart:async';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/driver_document_model.dart';
import '../models/vehicle_model.dart';
import 'supabase_service.dart';

class DriverService {
  final SupabaseClient _client = SupabaseService.client;

  String get _userId {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw Exception('Sessão expirada. Entre novamente.');
    return id;
  }

  Future<Map<String, dynamic>?> currentDriver() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;

    final row = await _client
        .from('drivers')
        .select()
        .eq('user_id', userId)
        .maybeSingle()
        .timeout(const Duration(seconds: 10));

    return row == null ? null : Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> ensureCurrentDriver() async {
    final existing = await currentDriver();
    if (existing != null) return existing;

    try {
      final response = await _client
          .rpc('ensure_driver_profile_rpc')
          .timeout(const Duration(seconds: 12));
      final map = Map<String, dynamic>.from((response ?? {}) as Map);
      final driver = map['driver'];
      if (driver is Map) return Map<String, dynamic>.from(driver);
    } on PostgrestException catch (error) {
      final message = error.message.toLowerCase();
      if (!message.contains('ensure_driver_profile_rpc') &&
          !message.contains('function') &&
          error.code != 'PGRST202') {
        rethrow;
      }
    }

    final user = _client.auth.currentUser;
    if (user == null) throw Exception('Sessão expirada. Entre novamente.');

    final profile = await _client
        .from('profiles')
        .select('id, role')
        .eq('id', user.id)
        .maybeSingle()
        .timeout(const Duration(seconds: 8));
    if (profile == null) {
      throw Exception(
        'Perfil não encontrado. Aplique as migrations do Supabase.',
      );
    }
    if (profile['role']?.toString() != 'driver') {
      throw Exception(
        'Não foi possível preparar o perfil de motorista. '
        'Aplique a migration 039 no Supabase e tente novamente.',
      );
    }

    // Compatibilidade com bancos antigos nos quais o perfil já nasceu como
    // driver, mas a RPC ainda não havia sido publicada. O trigger do banco
    // força este cadastro a permanecer pendente e offline.
    final inserted = await _client
        .from('drivers')
        .insert({
          'user_id': user.id,
          'approval_status': 'pending',
          'is_online': false,
        })
        .select()
        .single()
        .timeout(const Duration(seconds: 10));

    return Map<String, dynamic>.from(inserted);
  }

  Future<Map<String, dynamic>> approveForTestMode() async {
    final response = await _client
        .rpc('dev_approve_current_driver_rpc')
        .timeout(const Duration(seconds: 12));
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> paymentCapabilities() async {
    final response = await _client
        .rpc('get_driver_payment_capabilities_rpc')
        .timeout(const Duration(seconds: 12));
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> savePaymentCapabilities({
    required List<Map<String, dynamic>> capabilities,
    String? physicalPixKey,
    String? cardMachineLabel,
    bool payoutPixEnabled = false,
    String? payoutPixKey,
    String? payoutPixKeyType,
  }) async {
    final response = await _client
        .rpc('save_driver_payment_capabilities_rpc', params: {
          'p_capabilities': capabilities,
          'p_physical_pix_key': physicalPixKey,
          'p_card_machine_label': cardMachineLabel,
          'p_payout_pix_enabled': payoutPixEnabled,
          'p_payout_pix_key': payoutPixKey,
          'p_payout_pix_key_type': payoutPixKeyType,
        })
        .timeout(const Duration(seconds: 15));
    if (payoutPixEnabled && (payoutPixKey ?? '').trim().isNotEmpty) {
      try {
        await _client.functions.invoke(
          'driver_payout',
          body: {'action': 'process_my_pending'},
        ).timeout(const Duration(seconds: 35));
      } catch (_) {
        // O processamento também será retomado no próximo evento financeiro.
      }
    }
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<Map<String, dynamic>> _invokeConnect(String action) async {
    try {
      final response = await _client.functions
          .invoke('stripe_connect', body: {'action': action})
          .timeout(const Duration(seconds: 35));
      final envelope = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{'error': response.data?.toString()};
      if (response.status < 200 ||
          response.status >= 300 ||
          envelope['error'] != null) {
        throw Exception('${envelope['error'] ?? 'Falha ao configurar os recebimentos.'}');
      }
      return Map<String, dynamic>.from((envelope['data'] ?? {}) as Map);
    } on TimeoutException {
      throw Exception('A Stripe demorou para responder. Tente novamente.');
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] != null) {
        throw Exception('${details['error']}');
      }
      throw Exception(details?.toString() ?? error.reasonPhrase ?? 'Falha na Stripe.');
    }
  }

  Future<Map<String, dynamic>> connectStatus() => _invokeConnect('status');

  Future<Map<String, dynamic>> connectOnboardingLink() =>
      _invokeConnect('onboarding_link');

  Future<Map<String, dynamic>> connectDashboardLink() =>
      _invokeConnect('dashboard_link');

  Future<Map<String, dynamic>> driverTransfers() async {
    final response = await _client
        .rpc('get_my_driver_transfers_rpc')
        .timeout(const Duration(seconds: 15));
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<List<VehicleModel>> vehicles() async {
    final driver = await ensureCurrentDriver();
    final rows = await _client
        .from('vehicles')
        .select()
        .eq('driver_id', driver['id'])
        .order('is_primary', ascending: false)
        .order('created_at')
        .timeout(const Duration(seconds: 12));

    return (rows as List)
        .map((item) => VehicleModel.fromMap(
              Map<String, dynamic>.from(item as Map),
            ))
        .toList();
  }

  Future<VehicleModel> saveVehicle({
    String? id,
    required String vehicleType,
    required String brand,
    required String model,
    required int year,
    required String color,
    required String plate,
    required String category,
    bool isPrimary = false,
    String? notes,
  }) async {
    final driver = await ensureCurrentDriver();
    final driverId = driver['id']?.toString();
    if (driverId == null || driverId.isEmpty) {
      throw Exception('Cadastro de motorista inválido.');
    }

    final existingVehicles = await vehicles();
    final shouldBePrimary = isPrimary || existingVehicles.isEmpty;

    if (shouldBePrimary) {
      await _client
          .from('vehicles')
          .update({'is_primary': false})
          .eq('driver_id', driverId)
          .timeout(const Duration(seconds: 10));
    }

    final payload = <String, dynamic>{
      'driver_id': driverId,
      'vehicle_type': vehicleType,
      'brand': brand.trim(),
      'model': model.trim(),
      'year': year,
      'color': color.trim(),
      'plate': plate.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase(),
      'category': category,
      'is_primary': shouldBePrimary,
      'notes': notes?.trim(),
      'status': 'pending',
    }..removeWhere((_, value) => value == null);

    final Map<String, dynamic> row;
    if (id == null) {
      final response = await _client
          .from('vehicles')
          .insert(payload)
          .select()
          .single()
          .timeout(const Duration(seconds: 12));
      row = Map<String, dynamic>.from(response);
    } else {
      final response = await _client
          .from('vehicles')
          .update(payload)
          .eq('id', id)
          .eq('driver_id', driverId)
          .select()
          .single()
          .timeout(const Duration(seconds: 12));
      row = Map<String, dynamic>.from(response);
    }

    return VehicleModel.fromMap(row);
  }

  Future<VehicleModel> setPrimaryVehicle(String vehicleId) async {
    final driver = await ensureCurrentDriver();
    final driverId = driver['id'].toString();

    await _client
        .from('vehicles')
        .update({'is_primary': false})
        .eq('driver_id', driverId)
        .timeout(const Duration(seconds: 10));

    final row = await _client
        .from('vehicles')
        .update({'is_primary': true})
        .eq('driver_id', driverId)
        .eq('id', vehicleId)
        .select()
        .single()
        .timeout(const Duration(seconds: 10));

    return VehicleModel.fromMap(Map<String, dynamic>.from(row));
  }

  Future<void> deleteVehicle(String vehicleId) async {
    final driver = await ensureCurrentDriver();
    final driverId = driver['id'].toString();
    await _client
        .from('vehicles')
        .delete()
        .eq('driver_id', driverId)
        .eq('id', vehicleId)
        .timeout(const Duration(seconds: 12));
  }

  Future<VehicleModel> uploadVehiclePhoto({
    required VehicleModel vehicle,
    required Uint8List bytes,
    required String filename,
  }) async {
    final extension = _extension(filename, fallback: 'jpg');
    final path = '$_userId/vehicles/${vehicle.id}/photo.$extension';
    await _client.storage.from('driver-vehicles').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: _contentType(extension),
          ),
        );

    final row = await _client
        .from('vehicles')
        .update({'photo_url': path, 'status': 'pending'})
        .eq('id', vehicle.id)
        .select()
        .single();
    return VehicleModel.fromMap(Map<String, dynamic>.from(row));
  }

  Future<List<DriverDocumentModel>> documents() async {
    final driver = await ensureCurrentDriver();
    final rows = await _client
        .from('driver_documents')
        .select()
        .eq('driver_id', driver['id'])
        .order('created_at')
        .timeout(const Duration(seconds: 12));

    return (rows as List)
        .map((item) => DriverDocumentModel.fromMap(
              Map<String, dynamic>.from(item as Map),
            ))
        .toList();
  }

  Future<DriverDocumentModel> uploadDocument({
    required String documentType,
    required Uint8List bytes,
    required String filename,
  }) async {
    final driver = await ensureCurrentDriver();
    final driverId = driver['id'].toString();
    final extension = _extension(filename, fallback: 'jpg');
    final path = '$_userId/$driverId/$documentType/document.$extension';

    await _client.storage.from('driver-documents').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: _contentType(extension),
          ),
        );

    final row = await _client
        .from('driver_documents')
        .upsert(
          {
            'driver_id': driverId,
            'document_type': documentType,
            'file_url': path,
            'status': 'pending',
            'rejection_reason': null,
          },
          onConflict: 'driver_id,document_type',
        )
        .select()
        .single()
        .timeout(const Duration(seconds: 12));

    return DriverDocumentModel.fromMap(Map<String, dynamic>.from(row));
  }

  Future<DriverDocumentModel> acceptTerms() async {
    final response = await _client
        .rpc('accept_driver_terms_rpc')
        .timeout(const Duration(seconds: 12));
    final map = Map<String, dynamic>.from((response ?? {}) as Map);
    return DriverDocumentModel.fromMap(
      Map<String, dynamic>.from(map['document'] as Map),
    );
  }

  Future<Map<String, dynamic>> submitForReview() async {
    final response = await _client
        .rpc('submit_driver_for_review_rpc')
        .timeout(const Duration(seconds: 15));
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<String?> signedFileUrl({
    required String bucket,
    required String? path,
    int expiresIn = 900,
  }) async {
    if (path == null || path.trim().isEmpty) return null;
    return _client.storage
        .from(bucket)
        .createSignedUrl(path, expiresIn)
        .timeout(const Duration(seconds: 10));
  }

  Future<void> updatePersonalData({
    required String name,
    required String phone,
    required String documentNumber,
    DateTime? birthDate,
  }) async {
    final document = documentNumber.replaceAll(RegExp(r'[^0-9]'), '').trim();
    final response = await _client.rpc(
      'update_my_driver_personal_data_rpc',
      params: {
        'p_name': name.trim(),
        'p_phone': phone.trim(),
        'p_document': document,
        'p_birth_date': birthDate?.toIso8601String().split('T').first,
      },
    ).timeout(const Duration(seconds: 15));

    if (response is! Map) {
      throw Exception('O backend não confirmou a atualização dos dados pessoais.');
    }
  }

  static String _extension(String filename, {required String fallback}) {
    final clean = filename.trim().toLowerCase();
    final index = clean.lastIndexOf('.');
    if (index < 0 || index == clean.length - 1) return fallback;
    final value = clean.substring(index + 1).replaceAll(RegExp('[^a-z0-9]'), '');
    return value.isEmpty ? fallback : value;
  }

  static String _contentType(String extension) {
    switch (extension.toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'pdf':
        return 'application/pdf';
      case 'jpeg':
      case 'jpg':
      default:
        return 'image/jpeg';
    }
  }
}

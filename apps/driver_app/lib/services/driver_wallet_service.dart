import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_service.dart';

class DriverWalletService {
  final SupabaseClient _client = SupabaseService.client;
  final Map<String, String> _topupAttemptKeys = <String, String>{};

  Future<Map<String, dynamic>> _invoke(
    String action, {
    Map<String, dynamic> body = const {},
    Duration timeout = const Duration(seconds: 40),
  }) async {
    try {
      final response = await _client.functions
          .invoke('driver_wallet', body: {'action': action, ...body})
          .timeout(timeout);
      final envelope = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{'error': response.data?.toString()};
      if (response.status < 200 ||
          response.status >= 300 ||
          envelope['error'] != null) {
        throw Exception(_extractError(
          envelope,
          fallback: 'Não foi possível consultar a carteira.',
        ));
      }
      return envelope['data'] is Map
          ? Map<String, dynamic>.from(envelope['data'] as Map)
          : <String, dynamic>{};
    } on TimeoutException {
      throw Exception('A regularização demorou para responder. Tente novamente.');
    } on FunctionException catch (error) {
      throw Exception(_extractError(
        error.details,
        fallback: error.reasonPhrase ?? 'Não foi possível acessar a carteira.',
      ));
    }
  }

  String _extractError(Object? value, {required String fallback}) {
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final direct = [
        map['error'],
        map['message'],
        map['error_description'],
        map['details'],
        map['hint'],
      ];
      for (final candidate in direct) {
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
        if (candidate is Map) {
          final nested = _extractError(candidate, fallback: '');
          if (nested.isNotEmpty) return nested;
        }
      }
    }
    final text = value?.toString().trim() ?? '';
    if (text.isNotEmpty && text != '{}' && text != '[object Object]') {
      return text;
    }
    return fallback;
  }

  Future<Map<String, dynamic>> summary() => _invoke('summary');

  Future<Map<String, dynamic>> setRecoveryMode(bool enabled) =>
      _invoke(enabled ? 'activate_recovery' : 'deactivate_recovery');

  Future<Map<String, dynamic>> createTopup({
    required String method,
    required num amount,
  }) async {
    final normalizedAmount = amount.toStringAsFixed(2);
    final attemptScope = '$method:$normalizedAmount';
    final idempotencyKey = _topupAttemptKeys.putIfAbsent(
      attemptScope,
      () => '${DateTime.now().microsecondsSinceEpoch}-$method-$normalizedAmount',
    );
    final result = await _invoke(
      'create_topup',
      body: {
        'method': method,
        'amount': amount,
        'idempotency_key': idempotencyKey,
      },
      timeout: const Duration(seconds: 55),
    );
    _topupAttemptKeys.remove(attemptScope);
    return result;
  }

  Future<Map<String, dynamic>> refreshTopup(String topupId) =>
      _invoke('refresh_topup', body: {'topup_id': topupId});
}

import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/tax_document_utils.dart';
import '../models/profile_model.dart';
import 'supabase_service.dart';

class ProfileService {
  Future<ProfileModel?> getCurrentProfile() async {
    final user = SupabaseService.client.auth.currentUser;
    if (user == null) return null;

    final data = await _withTimeout(
      SupabaseService.client
          .from('profiles')
          .select()
          .eq('id', user.id)
          .maybeSingle(),
    );

    if (data == null) return null;
    return ProfileModel.fromMap(data);
  }

  Future<void> updateCurrentProfile({String? name, String? phone}) async {
    final user = SupabaseService.client.auth.currentUser;
    if (user == null) throw Exception('Sessão expirada. Entre novamente.');

    final payload = <String, dynamic>{
      if (name != null) 'name': name.trim(),
      if (phone != null) 'phone': phone.trim(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    await _withTimeout(
      SupabaseService.client
          .from('profiles')
          .update(payload)
          .eq('id', user.id),
    );
  }

  Future<void> setTaxDocumentOnce(String document) async {
    final normalized = TaxDocumentUtils.digits(document);
    if (!TaxDocumentUtils.isValid(normalized)) {
      throw Exception('Informe um CPF ou CNPJ válido.');
    }
    await _withTimeout(
      SupabaseService.client.rpc(
        'set_my_tax_document_rpc',
        params: {'p_document': normalized},
      ),
    );
  }

  Future<T> _withTimeout<T>(Future<T> operation) async {
    try {
      return await operation.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw Exception(
        'A operação demorou mais do que o esperado. Verifique sua conexão e tente novamente.',
      );
    }
  }

  Future<void> updateEmail(String email) async {
    final value = email.trim();
    if (value.isEmpty) throw Exception('Informe um e-mail válido.');
    await SupabaseService.client.auth.updateUser(
      UserAttributes(email: value),
    );
  }

  Future<void> updatePassword(String password) async {
    if (password.length < 6) {
      throw Exception('A senha deve ter pelo menos 6 caracteres.');
    }
    await SupabaseService.client.auth.updateUser(
      UserAttributes(password: password),
    );
  }
}

import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/tax_document_utils.dart';
import 'supabase_service.dart';
import 'notification_service.dart';

class AuthService {
  final SupabaseClient _client = SupabaseService.client;

  User? get currentUser => _client.auth.currentUser;

  Future<AuthResponse> signIn(String email, String password) {
    return _client.auth.signInWithPassword(email: email, password: password);
  }

  Future<AuthResponse> signUp({
    required String name,
    required String email,
    required String phone,
    required String taxDocument,
    required String password,
    String role = 'client',
  }) {
    final normalizedDocument = TaxDocumentUtils.digits(taxDocument);
    if (!TaxDocumentUtils.isValid(normalizedDocument)) {
      throw Exception('Informe um CPF ou CNPJ válido.');
    }
    return _client.auth.signUp(
      email: email,
      password: password,
      data: {
        'name': name.trim(),
        'phone': phone.trim(),
        'tax_document': normalizedDocument,
        'tax_document_type': TaxDocumentUtils.type(normalizedDocument),
        'role': role,
      },
    );
  }

  Future<void> resetPassword(String email) {
    return _client.auth.resetPasswordForEmail(email);
  }

  Future<void> signOut() async {
    await NotificationService.instance.unregisterBeforeSignOut();
    await _client.auth.signOut();
  }
}

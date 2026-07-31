import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/app_env.dart';

class SupabaseService {
  static SupabaseClient get client => Supabase.instance.client;

  static Future<void> initialize() async {
    AppEnv.validateSupabase();
    await Supabase.initialize(
      url: AppEnv.supabaseUrl,
      anonKey: AppEnv.supabaseAnonKey,
    );
  }
}

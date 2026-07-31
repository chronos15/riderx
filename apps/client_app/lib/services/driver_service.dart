import 'supabase_service.dart';

class DriverService {
  Future<void> placeholder() async {
    await SupabaseService.client.from('drivers').select().limit(1);
  }
}

import '../models/profile_model.dart';
import 'supabase_service.dart';

class ProfileService {
  Future<ProfileModel?> getCurrentProfile() async {
    final user = SupabaseService.client.auth.currentUser;
    if (user == null) return null;

    final data = await SupabaseService.client
        .from('profiles')
        .select()
        .eq('id', user.id)
        .maybeSingle();

    if (data == null) return null;
    return ProfileModel.fromMap(data);
  }
}

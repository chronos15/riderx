import 'package:flutter/material.dart';
import '../models/profile_model.dart';
import '../services/profile_service.dart';

class ProfileController extends ChangeNotifier {
  final ProfileService _service = ProfileService();
  ProfileModel? profile;
  bool loading = false;

  Future<void> load() async {
    loading = true;
    notifyListeners();
    profile = await _service.getCurrentProfile();
    loading = false;
    notifyListeners();
  }
}

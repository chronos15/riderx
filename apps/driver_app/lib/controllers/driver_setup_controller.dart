import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/driver_document_model.dart';
import '../models/vehicle_model.dart';
import '../services/driver_service.dart';

class DriverSetupController extends ChangeNotifier {
  final DriverService _service = DriverService();

  bool loading = false;
  bool saving = false;
  String? error;
  String? successMessage;
  Map<String, dynamic>? driver;
  List<VehicleModel> vehicles = const [];
  List<DriverDocumentModel> documents = const [];

  static const requiredDocumentTypes = <String>[
    'cnh_front',
    'cnh_back',
    'profile_photo',
    'vehicle_document',
    'terms',
  ];

  VehicleModel? get primaryVehicle {
    for (final vehicle in vehicles) {
      if (vehicle.isPrimary) return vehicle;
    }
    return vehicles.isEmpty ? null : vehicles.first;
  }

  DriverDocumentModel? documentFor(String type) {
    for (final document in documents) {
      if (document.documentType == type) return document;
    }
    return null;
  }

  bool get allRequirementsUploaded =>
      vehicles.isNotEmpty &&
      requiredDocumentTypes.every((type) => documentFor(type) != null);

  bool get allRequirementsApproved =>
      vehicles.any((item) => item.status == 'approved') &&
      requiredDocumentTypes.every((type) => documentFor(type)?.approved == true);

  int get missingCount {
    var count = vehicles.isEmpty ? 1 : 0;
    for (final type in requiredDocumentTypes) {
      if (documentFor(type) == null) count++;
    }
    return count;
  }

  int get pendingCount {
    var count = vehicles.where((item) => item.status == 'pending').length;
    count += documents.where((item) => item.status == 'pending').length;
    return count;
  }

  Future<void> load({bool silent = false}) async {
    if (!silent) {
      loading = true;
      error = null;
      notifyListeners();
    }

    try {
      driver = await _service.ensureCurrentDriver();
      final results = await Future.wait([
        _service.vehicles(),
        _service.documents(),
      ]).timeout(const Duration(seconds: 20));
      vehicles = results[0] as List<VehicleModel>;
      documents = results[1] as List<DriverDocumentModel>;
    } catch (e) {
      error = _message(e);
    } finally {
      if (!silent) loading = false;
      notifyListeners();
    }
  }

  Future<bool> saveVehicle({
    String? id,
    required String vehicleType,
    required String brand,
    required String model,
    required int year,
    required String color,
    required String plate,
    required String category,
    required bool isPrimary,
    String? notes,
    Uint8List? photoBytes,
    String? photoFilename,
  }) async {
    saving = true;
    error = null;
    successMessage = null;
    notifyListeners();

    try {
      var vehicle = await _service.saveVehicle(
        id: id,
        vehicleType: vehicleType,
        brand: brand,
        model: model,
        year: year,
        color: color,
        plate: plate,
        category: category,
        isPrimary: isPrimary,
        notes: notes,
      );
      if (photoBytes != null && photoFilename != null) {
        vehicle = await _service.uploadVehiclePhoto(
          vehicle: vehicle,
          bytes: photoBytes,
          filename: photoFilename,
        );
      }
      await load(silent: true);
      successMessage = id == null
          ? 'Veículo cadastrado e enviado para análise.'
          : 'Veículo atualizado e enviado novamente para análise.';
      return true;
    } catch (e) {
      error = _message(e);
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<bool> deleteVehicle(VehicleModel vehicle) async {
    saving = true;
    error = null;
    notifyListeners();
    try {
      await _service.deleteVehicle(vehicle.id);
      await load(silent: true);
      successMessage = 'Veículo removido.';
      return true;
    } catch (e) {
      error = _message(e);
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<void> setPrimary(VehicleModel vehicle) async {
    saving = true;
    error = null;
    notifyListeners();
    try {
      await _service.setPrimaryVehicle(vehicle.id);
      await load(silent: true);
    } catch (e) {
      error = _message(e);
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<bool> pickAndUploadDocument(String documentType) async {
    error = null;
    successMessage = null;
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
      withData: true,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return false;

    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null) {
      error = 'Não foi possível ler o arquivo selecionado.';
      notifyListeners();
      return false;
    }
    if (file.size > 10 * 1024 * 1024) {
      error = 'O arquivo deve ter no máximo 10 MB.';
      notifyListeners();
      return false;
    }

    saving = true;
    notifyListeners();
    try {
      await _service.uploadDocument(
        documentType: documentType,
        bytes: bytes,
        filename: file.name,
      );
      await load(silent: true);
      successMessage = 'Documento enviado para análise.';
      return true;
    } catch (e) {
      error = _message(e);
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<bool> acceptTerms() async {
    saving = true;
    error = null;
    notifyListeners();
    try {
      await _service.acceptTerms();
      await load(silent: true);
      successMessage = 'Termos aceitos.';
      return true;
    } catch (e) {
      error = _message(e);
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<bool> submitForReview() async {
    saving = true;
    error = null;
    successMessage = null;
    notifyListeners();
    try {
      final response = await _service.submitForReview();
      final ok = response['ok'] == true;
      if (!ok) {
        final missing = response['missing'] is List
            ? (response['missing'] as List).join(', ')
            : '';
        error = missing.isEmpty
            ? response['message']?.toString() ?? 'Existem pendências.'
            : 'Complete os itens pendentes: $missing.';
        return false;
      }
      driver = Map<String, dynamic>.from(response['driver'] as Map);
      successMessage = 'Cadastro enviado. Você será avisado após a análise.';
      return true;
    } catch (e) {
      error = _message(e);
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<String?> signedDocumentUrl(DriverDocumentModel document) =>
      _service.signedFileUrl(
        bucket: 'driver-documents',
        path: document.fileUrl,
      );

  Future<String?> signedVehiclePhotoUrl(VehicleModel vehicle) =>
      _service.signedFileUrl(
        bucket: 'driver-vehicles',
        path: vehicle.photoUrl,
      );

  void clearMessages() {
    error = null;
    successMessage = null;
    notifyListeners();
  }

  static String _message(Object error) => error
      .toString()
      .replaceFirst('Exception:', '')
      .replaceFirst('PostgrestException(message:', '')
      .trim();
}

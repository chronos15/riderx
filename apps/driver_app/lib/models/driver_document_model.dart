class DriverDocumentModel {
  final String id;
  final String driverId;
  final String documentType;
  final String? fileUrl;
  final String status;
  final String? rejectionReason;
  final DateTime? updatedAt;

  const DriverDocumentModel({
    required this.id,
    required this.driverId,
    required this.documentType,
    this.fileUrl,
    required this.status,
    this.rejectionReason,
    this.updatedAt,
  });

  factory DriverDocumentModel.fromMap(Map<String, dynamic> map) {
    return DriverDocumentModel(
      id: map['id']?.toString() ?? '',
      driverId: map['driver_id']?.toString() ?? '',
      documentType: map['document_type']?.toString() ?? '',
      fileUrl: map['file_url']?.toString(),
      status: map['status']?.toString() ?? 'pending',
      rejectionReason: map['rejection_reason']?.toString(),
      updatedAt: DateTime.tryParse('${map['updated_at'] ?? ''}'),
    );
  }

  bool get hasFile => fileUrl != null && fileUrl!.trim().isNotEmpty;
  bool get approved => status == 'approved';
  bool get rejected => status == 'rejected';
}

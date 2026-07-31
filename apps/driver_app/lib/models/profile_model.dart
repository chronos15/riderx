class ProfileModel {
  final String id;
  final String? name;
  final String? phone;
  final String? avatarUrl;
  final String? taxDocument;
  final String? taxDocumentType;
  final String role;
  final String status;

  ProfileModel({
    required this.id,
    this.name,
    this.phone,
    this.avatarUrl,
    this.taxDocument,
    this.taxDocumentType,
    required this.role,
    required this.status,
  });

  factory ProfileModel.fromMap(Map<String, dynamic> map) {
    return ProfileModel(
      id: map['id'],
      name: map['name'],
      phone: map['phone'],
      avatarUrl: map['avatar_url'],
      taxDocument: map['tax_document']?.toString(),
      taxDocumentType: map['tax_document_type']?.toString(),
      role: map['role'] ?? 'client',
      status: map['status'] ?? 'active',
    );
  }
}

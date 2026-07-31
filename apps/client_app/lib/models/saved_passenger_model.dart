class SavedPassengerModel {
  final String id;
  final String name;
  final String phone;
  final DateTime? createdAt;

  const SavedPassengerModel({
    required this.id,
    required this.name,
    required this.phone,
    this.createdAt,
  });

  factory SavedPassengerModel.fromMap(Map<String, dynamic> map) {
    return SavedPassengerModel(
      id: '${map['id'] ?? ''}',
      name: '${map['name'] ?? ''}'.trim(),
      phone: '${map['phone'] ?? ''}'.trim(),
      createdAt: DateTime.tryParse('${map['created_at'] ?? ''}')?.toLocal(),
    );
  }
}

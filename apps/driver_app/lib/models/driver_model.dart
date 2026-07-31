class DriverModel {
  final String id;
  final String userId;
  final String approvalStatus;
  final bool isOnline;
  final double rating;
  final int totalTrips;

  DriverModel({
    required this.id,
    required this.userId,
    required this.approvalStatus,
    required this.isOnline,
    required this.rating,
    required this.totalTrips,
  });

  factory DriverModel.fromMap(Map<String, dynamic> map) {
    return DriverModel(
      id: map['id'],
      userId: map['user_id'],
      approvalStatus: map['approval_status'] ?? 'pending',
      isOnline: map['is_online'] ?? false,
      rating: (map['rating'] ?? 0).toDouble(),
      totalTrips: map['total_trips'] ?? 0,
    );
  }
}

class WorkerLocation {
  WorkerLocation({
    required this.userId,
    required this.email,
    required this.latitude,
    required this.longitude,
    required this.isTracking,
    required this.updatedAt,
  });

  final String userId;
  final String email;
  final double latitude;
  final double longitude;
  final bool isTracking;
  final DateTime updatedAt;

  factory WorkerLocation.fromMap(Map<String, dynamic> map) {
    return WorkerLocation(
      userId: map['user_id']?.toString() ?? '',
      email: map['email']?.toString() ?? 'sin-correo',
      latitude: (map['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (map['longitude'] as num?)?.toDouble() ?? 0,
      isTracking: map['is_tracking'] as bool? ?? false,
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

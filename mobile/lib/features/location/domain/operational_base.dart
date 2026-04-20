/// Configuracion singleton de la "base" (geocerca) definida por el administrador.
class OperationalBase {
  const OperationalBase({
    required this.name,
    required this.enabled,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    this.updatedAt,
  });

  final String name;
  final bool enabled;
  final double? latitude;
  final double? longitude;
  final double radiusMeters;

  /// Ultima escritura en Supabase (si viene en la fila).
  final DateTime? updatedAt;

  bool get isConfigured =>
      enabled &&
      latitude != null &&
      longitude != null &&
      radiusMeters > 0;

  factory OperationalBase.fromMap(Map<String, dynamic> m) {
    final rawName = m['name']?.toString().trim() ?? '';
    final rawUpdated = m['updated_at'];
    DateTime? updatedAt;
    if (rawUpdated != null) {
      updatedAt = DateTime.tryParse(rawUpdated.toString())?.toUtc();
    }
    return OperationalBase(
      name: rawName.isNotEmpty ? rawName : 'Base operativa',
      enabled: m['enabled'] as bool? ?? false,
      latitude: (m['latitude'] as num?)?.toDouble(),
      longitude: (m['longitude'] as num?)?.toDouble(),
      radiusMeters: (m['radius_meters'] as num?)?.toDouble() ?? 150,
      updatedAt: updatedAt,
    );
  }
}

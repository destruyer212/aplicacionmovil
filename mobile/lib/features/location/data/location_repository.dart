import 'dart:math' as math;

import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/features/location/domain/operational_base.dart';
import 'package:mobile/features/location/domain/worker_location.dart';

class LocationRepository {
  Future<Map<String, String>> fetchProfileFirstNamesByUserIds(
    List<String> userIds,
  ) async {
    if (userIds.isEmpty) return const {};

    final rows = await SupabaseService.client
        .from('profiles')
        .select('id,full_name')
        .inFilter('id', userIds);

    final result = <String, String>{};
    for (final raw in (rows as List<dynamic>)) {
      if (raw is! Map<String, dynamic>) continue;
      final id = raw['id']?.toString();
      final fullName = raw['full_name']?.toString().trim();
      if (id == null || id.isEmpty || fullName == null || fullName.isEmpty) {
        continue;
      }
      final firstName = fullName.split(RegExp(r'\s+')).first.trim();
      if (firstName.isNotEmpty) {
        result[id] = firstName;
      }
    }
    return result;
  }

  /// Telefonos en `profiles.phone` (si RLS lo permite para el admin).
  Future<Map<String, String>> fetchProfilePhonesByUserIds(
    List<String> userIds,
  ) async {
    if (userIds.isEmpty) return const {};

    final rows = await SupabaseService.client
        .from('profiles')
        .select('id,phone')
        .inFilter('id', userIds);

    final result = <String, String>{};
    for (final raw in (rows as List<dynamic>)) {
      if (raw is! Map<String, dynamic>) continue;
      final id = raw['id']?.toString();
      final phone = raw['phone']?.toString().trim();
      if (id == null ||
          id.isEmpty ||
          phone == null ||
          phone.isEmpty) {
        continue;
      }
      result[id] = phone;
    }
    return result;
  }

  Future<List<WorkerLocation>> fetchWorkerLocations() async {
    final rows = await SupabaseService.client
        .from('worker_locations')
        // Traemos solo columnas usadas por UI/reportes para reducir payload.
        .select('user_id,email,latitude,longitude,is_tracking,updated_at')
        .order('updated_at', ascending: false);
    return (rows as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(WorkerLocation.fromMap)
        .toList();
  }

  Stream<List<WorkerLocation>> watchWorkerLocations() {
    return SupabaseService.client
        .from('worker_locations')
        .stream(primaryKey: ['user_id'])
        .order('updated_at', ascending: false)
        .map(
          (rows) => rows.map(WorkerLocation.fromMap).toList(),
        )
        // Evita repintados si el snapshot no cambió realmente.
        .distinct(_sameSnapshot);
  }

  bool _sameSnapshot(List<WorkerLocation> a, List<WorkerLocation> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.userId != right.userId) return false;
      if (left.email != right.email) return false;
      if (left.isTracking != right.isTracking) return false;
      if (left.updatedAt.millisecondsSinceEpoch !=
          right.updatedAt.millisecondsSinceEpoch) {
        return false;
      }
      if (left.latitude != right.latitude || left.longitude != right.longitude) {
        return false;
      }
    }
    return true;
  }

  Stream<List<WorkerLocation>> watchWorkerLocationsResilient() async* {
    var retryDelay = const Duration(seconds: 2);

    while (true) {
      try {
        yield* watchWorkerLocations();
        return;
      } catch (_) {
        try {
          final fallback = await fetchWorkerLocations();
          yield fallback;
        } catch (_) {
          // Si tambien falla la lectura puntual, seguimos reintentando.
        }

        await Future<void>.delayed(retryDelay);
        final nextMs = (retryDelay.inMilliseconds * 1.7).round();
        retryDelay = Duration(
          milliseconds: math.min(nextMs, 30000),
        );
      }
    }
  }

  Future<void> upsertMyLocation({
    required String userId,
    required String email,
    required double latitude,
    required double longitude,
    required bool isTracking,
  }) async {
    await SupabaseService.client.from('worker_locations').upsert(
      {
        'user_id': userId,
        'email': email,
        'latitude': latitude,
        'longitude': longitude,
        'is_tracking': isTracking,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'user_id',
    );
  }

  Future<void> setTrackingDisabled({
    required String userId,
  }) async {
    await SupabaseService.client.from('worker_locations').upsert(
      {
        'user_id': userId,
        'is_tracking': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'user_id',
    );
  }

  /// Lectura para admin (mapa) y trabajador (geocerca en segundo plano).
  Future<OperationalBase?> fetchOperationalBase() async {
    final row = await SupabaseService.client
        .from('operational_base')
        .select()
        .eq('id', 1)
        .maybeSingle();
    if (row == null) return null;
    return OperationalBase.fromMap(Map<String, dynamic>.from(row as Map));
  }

  /// Solo admins (RLS); centro y radio de la geocerca visible en el mapa.
  Future<void> upsertOperationalBase({
    required String name,
    required bool enabled,
    double? latitude,
    double? longitude,
    required double radiusMeters,
  }) async {
    await SupabaseService.client.from('operational_base').upsert(
      {
        'id': 1,
        'name': name,
        'enabled': enabled,
        'latitude': latitude,
        'longitude': longitude,
        'radius_meters': radiusMeters,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'id',
    );
  }
}

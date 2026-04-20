import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart'
    show AndroidConfiguration, AndroidForegroundType, FlutterBackgroundService, IosConfiguration, ServiceInstance;
import 'package:geolocator/geolocator.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/features/location/data/location_repository.dart';
import 'package:mobile/features/location/domain/operational_base.dart';

class BackgroundTrackingService {
  BackgroundTrackingService._();

  static const int updateIntervalSeconds = 10;
  static const Duration updateInterval = Duration(
    seconds: updateIntervalSeconds,
  );
  static const _notificationId = 1324;
  static final FlutterBackgroundService _service = FlutterBackgroundService();
  static bool _configured = false;

  static Future<void> configure() async {
    if (_configured) return;

    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: _onStart,
        autoStart: false,
        autoStartOnBoot: true,
        isForegroundMode: true,
        initialNotificationTitle: 'Seguimiento activo',
        initialNotificationContent:
            'Compartiendo ubicacion cada $updateIntervalSeconds segundos',
        foregroundServiceNotificationId: _notificationId,
        foregroundServiceTypes: const [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: _onStart,
      ),
    );

    _configured = true;
  }

  static Future<bool> start({
    required String userId,
    required String email,
  }) async {
    await configure();

    var isRunning = await _service.isRunning();
    if (!isRunning) {
      await _service.startService();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      isRunning = await _service.isRunning();
    }

    if (!isRunning) return false;

    _service.invoke(
      'start_tracking',
      <String, dynamic>{
        'userId': userId,
        'email': email,
      },
    );
    return true;
  }

  static Future<void> stop() async {
    await configure();
    _service.invoke('stop_tracking');
  }
}

@pragma('vm:entry-point')
void _onStart(ServiceInstance service) {
  DartPluginRegistrant.ensureInitialized();
  final repository = LocationRepository();
  Timer? timer;
  bool sending = false;
  String? currentUserId;
  String? currentEmail;

  /// Punto de referencia para detectar si el trabajador sigue en la misma zona.
  double? anchorLat;
  double? anchorLng;
  DateTime? firstStillUtc;
  bool stationaryAlertSent = false;

  const stationaryRadiusMeters = 50.0;
  const stationaryAlertMinutes = 20;

  bool? lastInsideGeofence;
  OperationalBase? cachedOperationalBase;
  DateTime? operationalBaseFetchedAt;

  Future<OperationalBase?> fetchOperationalBaseCached() async {
    final now = DateTime.now().toUtc();
    if (cachedOperationalBase != null &&
        operationalBaseFetchedAt != null &&
        now.difference(operationalBaseFetchedAt!) < const Duration(seconds: 45)) {
      return cachedOperationalBase;
    }
    try {
      final b = await repository.fetchOperationalBase();
      cachedOperationalBase = b;
      operationalBaseFetchedAt = now;
      return b;
    } catch (_) {
      return cachedOperationalBase;
    }
  }

  void resetGeofenceState() {
    lastInsideGeofence = null;
    cachedOperationalBase = null;
    operationalBaseFetchedAt = null;
  }

  Future<void> maybeNotifyGeofence({required Position position}) async {
    if (currentEmail == null || currentEmail!.isEmpty) return;
    final label = currentEmail!.split('@').first.trim();
    if (label.isEmpty) return;

    final cfg = await fetchOperationalBaseCached();
    if (cfg == null || !cfg.isConfigured) {
      lastInsideGeofence = null;
      return;
    }

    final dist = Geolocator.distanceBetween(
      cfg.latitude!,
      cfg.longitude!,
      position.latitude,
      position.longitude,
    );
    final inside = dist <= cfg.radiusMeters;

    if (lastInsideGeofence == null) {
      lastInsideGeofence = inside;
      return;
    }

    if (lastInsideGeofence == inside) return;

    lastInsideGeofence = inside;
    final event = inside ? 'geofence_enter' : 'geofence_exit';
    try {
      await SupabaseService.client.functions.invoke(
        'notify-admin-disconnect',
        body: <String, dynamic>{
          'worker_name': label,
          'event': event,
          'base_name': cfg.name,
        },
      );
    } catch (_) {
      // No interrumpir el seguimiento si falla el push.
    }
  }

  Future<void> maybeNotifyStationaryImmobility({
    required Position position,
  }) async {
    if (currentEmail == null || currentEmail!.isEmpty) return;
    final label = currentEmail!.split('@').first.trim();
    if (label.isEmpty) return;

    if (anchorLat == null || anchorLng == null) {
      anchorLat = position.latitude;
      anchorLng = position.longitude;
      firstStillUtc = null;
      stationaryAlertSent = false;
      return;
    }

    final moved = Geolocator.distanceBetween(
      anchorLat!,
      anchorLng!,
      position.latitude,
      position.longitude,
    );

    if (moved <= stationaryRadiusMeters) {
      firstStillUtc ??= DateTime.now().toUtc();
      final elapsed = DateTime.now().toUtc().difference(firstStillUtc!);
      if (elapsed >= Duration(minutes: stationaryAlertMinutes) &&
          !stationaryAlertSent) {
        stationaryAlertSent = true;
        try {
          await SupabaseService.client.functions.invoke(
            'notify-admin-disconnect',
            body: <String, dynamic>{
              'worker_name': label,
              'event': 'stationary',
            },
          );
        } catch (_) {
          // No interrumpir el seguimiento si falla el push.
        }
      }
    } else {
      anchorLat = position.latitude;
      anchorLng = position.longitude;
      firstStillUtc = null;
      stationaryAlertSent = false;
    }
  }

  Future<void> sendLocation() async {
    if (sending || currentUserId == null || currentEmail == null) return;

    sending = true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        service.invoke('tracking_error', {'message': 'GPS desactivado'});
        return;
      }

      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        service.invoke(
          'tracking_error',
          {'message': 'Permiso de ubicacion no concedido'},
        );
        return;
      }

      if (!SupabaseService.canUseAuth) {
        await SupabaseService.initialize();
      }
      if (!SupabaseService.canUseAuth) {
        service.invoke(
          'tracking_error',
          {'message': 'Supabase no inicializado en segundo plano'},
        );
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 45),
        ),
      );

      await repository.upsertMyLocation(
        userId: currentUserId!,
        email: currentEmail!,
        latitude: position.latitude,
        longitude: position.longitude,
        isTracking: true,
      );

      await maybeNotifyGeofence(position: position);
      await maybeNotifyStationaryImmobility(position: position);

      service.invoke(
        'tracking_update',
        <String, dynamic>{
          'latitude': position.latitude,
          'longitude': position.longitude,
          'updatedAt': DateTime.now().toIso8601String(),
        },
      );
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Error background tracking: $error');
        debugPrint('$stackTrace');
      }
      service.invoke(
        'tracking_error',
        {'message': 'No se pudo enviar ubicacion en segundo plano'},
      );
    } finally {
      sending = false;
    }
  }

  Future<void> stopTracking() async {
    timer?.cancel();
    timer = null;
    anchorLat = null;
    anchorLng = null;
    firstStillUtc = null;
    stationaryAlertSent = false;
    resetGeofenceState();

    if (currentUserId != null) {
      try {
        await repository.setTrackingDisabled(userId: currentUserId!);
      } catch (_) {
        // Si falla no detenemos el servicio abruptamente.
      }
    }

    service.stopSelf();
  }

  service.on('start_tracking').listen((event) {
    final userId = event?['userId']?.toString();
    final email = event?['email']?.toString();
    if (userId == null || userId.isEmpty || email == null || email.isEmpty) {
      service.invoke(
        'tracking_error',
        {'message': 'Faltan datos de sesion para seguimiento'},
      );
      return;
    }

    currentUserId = userId;
    currentEmail = email;
    anchorLat = null;
    anchorLng = null;
    firstStillUtc = null;
    stationaryAlertSent = false;
    resetGeofenceState();

    timer?.cancel();
    sendLocation();
    timer = Timer.periodic(
      BackgroundTrackingService.updateInterval,
      (_) => sendLocation(),
    );
  });

  service.on('stop_tracking').listen((_) async {
    await stopTracking();
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile/core/permissions/location_permission_helper.dart';
import 'package:mobile/core/permissions/tracking_survival_helper.dart';
import 'package:mobile/core/services/background_tracking_service.dart';
import 'package:mobile/core/services/worker_tracking_prefs.dart';
import 'package:mobile/core/services/push_notification_service.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/features/location/data/location_repository.dart';
import 'package:mobile/features/worker/presentation/worker_diagnostics_screen.dart';

class WorkerHomeScreen extends StatefulWidget {
  const WorkerHomeScreen({
    super.key,
    required this.userId,
    required this.username,
  });

  final String userId;
  final String username;

  @override
  State<WorkerHomeScreen> createState() => _WorkerHomeScreenState();
}

class _WorkerHomeScreenState extends State<WorkerHomeScreen>
    with WidgetsBindingObserver {
  final _locationRepository = LocationRepository();
  final _backgroundService = FlutterBackgroundService();
  bool _trackingEnabled = false;
  bool _sending = false;
  double? _lastLatitude;
  double? _lastLongitude;
  DateTime? _lastSentAt;
  String? _statusMessage;
  StreamSubscription<Map<String, dynamic>?>? _trackingUpdatesSubscription;
  StreamSubscription<Map<String, dynamic>?>? _trackingErrorsSubscription;

  /// Solo `true` tras un envio exitoso en esta pantalla (evita duplicar al reintentar).
  bool _appOpenNotifiedOkThisSession = false;

  /// Ultimo [app_open] con exito (por usuario); para cooldown al volver del background.
  static final Map<String, DateTime> _lastAppOpenPushUtc = {};

  static const _appOpenResumeCooldown = Duration(minutes: 12);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _promptInitialPermissionIfNeeded();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadServiceState();
      if (mounted) await _maybeResumeTrackingIfNeeded();
      Future<void>.delayed(const Duration(milliseconds: 1100), () {
        if (mounted) _trySendAppOpenPush(isResume: false);
      });
    });
    _trackingUpdatesSubscription = _backgroundService
        .on('tracking_update')
        .listen((event) {
          if (!mounted || event == null) return;
          final lat = (event['latitude'] as num?)?.toDouble();
          final lng = (event['longitude'] as num?)?.toDouble();
          final updatedAtRaw = event['updatedAt']?.toString();
          setState(() {
            _lastLatitude = lat ?? _lastLatitude;
            _lastLongitude = lng ?? _lastLongitude;
            _lastSentAt = DateTime.tryParse(updatedAtRaw ?? '') ?? DateTime.now();
            _statusMessage = null;
          });
        });

    _trackingErrorsSubscription = _backgroundService
        .on('tracking_error')
        .listen((event) {
          final message = event?['message']?.toString();
          if (message == null || message.isEmpty) return;
          _showInfo(message);
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _trySendAppOpenPush(isResume: true);
    }
  }

  String get _workerLabelForPush =>
      widget.username.split('@').first.trim().isNotEmpty
          ? widget.username.split('@').first.trim()
          : 'Trabajador';

  /// Notifica a los admins por push (FCM) que el trabajador entro / volvio a la app.
  Future<void> _trySendAppOpenPush({required bool isResume}) async {
    if (!SupabaseService.canUseAuth) return;

    if (isResume) {
      final last = _lastAppOpenPushUtc[widget.userId];
      if (last != null &&
          DateTime.now().toUtc().difference(last) < _appOpenResumeCooldown) {
        return;
      }
    } else {
      if (_appOpenNotifiedOkThisSession) return;
    }

    const maxAttempts = 4;
    var lastOutcome = NotifyAdminsOutcome.requestFailed;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!mounted) return;
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
      }
      lastOutcome = await PushNotificationService.notifyAdminsWorkerEvent(
        workerName: _workerLabelForPush,
        event: 'app_open',
      );
      if (lastOutcome == NotifyAdminsOutcome.success) {
        _appOpenNotifiedOkThisSession = true;
        _lastAppOpenPushUtc[widget.userId] = DateTime.now().toUtc();
        return;
      }
    }
    if (mounted && !isResume) {
      switch (lastOutcome) {
        case NotifyAdminsOutcome.success:
          break;
        case NotifyAdminsOutcome.noAdminTokens:
          _showInfo(
            'No se pudo avisar al administrador por notificacion. '
            'Un administrador debe abrir Fleet Control (modo admin) al menos una vez '
            'en su telefono para registrar el dispositivo.',
          );
        case NotifyAdminsOutcome.fcmAllFailed:
          _showInfo(
            'Tu posicion puede verse en el mapa, pero la notificacion push al '
            'administrador fallo (Firebase). Revisa en Supabase que las '
            'variables FIREBASE_* de la funcion coincidan con el mismo proyecto '
            'que la app, y los logs de notify-admin-disconnect.',
          );
        case NotifyAdminsOutcome.requestFailed:
          _showInfo(
            'No se pudo enviar el aviso al administrador (error de red o servidor). '
            'Intenta de nuevo; el mapa puede seguir mostrandote en linea.',
          );
      }
    }
  }

  Future<void> _promptInitialPermissionIfNeeded() async {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await ensureLocationPermissionExplained(context);
    });
  }

  Future<void> _loadServiceState() async {
    final running = await _backgroundService.isRunning();
    if (!mounted) return;
    setState(() {
      _trackingEnabled = running;
    });
  }

  /// Si el sistema mato el proceso pero el trabajador tenia el seguimiento activo, reintentamos.
  Future<void> _maybeResumeTrackingIfNeeded() async {
    final desired = await WorkerTrackingPrefs.isDesired(widget.userId);
    if (!desired) return;
    final running = await _backgroundService.isRunning();
    if (running) {
      if (mounted) setState(() => _trackingEnabled = true);
      return;
    }
    final ok = await _startTracking(quiet: true);
    if (!mounted) return;
    if (ok) {
      setState(() => _trackingEnabled = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _trackingUpdatesSubscription?.cancel();
    _trackingErrorsSubscription?.cancel();
    super.dispose();
  }

  Future<void> _onTrackingToggle(bool value) async {
    if (value) {
      final canStart = await _startTracking();
      if (!mounted) return;
      setState(() {
        _trackingEnabled = canStart;
      });
      return;
    }

    await _stopTracking();
    if (!mounted) return;
    setState(() {
      _trackingEnabled = false;
    });
  }

  Future<bool> _startTracking({bool quiet = false}) async {
    if (!SupabaseService.canUseAuth) {
      if (!quiet) {
        _showInfo('Supabase no configurado. Activalo para enviar GPS real.');
      }
      return false;
    }

    if (!context.mounted) return false;
    final allowed = await ensureLocationPermissionExplained(
      context,
      requireBackground: true,
    );
    if (!context.mounted) return false;
    if (!allowed) {
      if (!quiet) {
        _showInfo(
          'Sin permiso de ubicacion no podemos compartir tu posicion.',
        );
      }
      return false;
    }

    if (!context.mounted) return false;
    await ensureAndroidTrackingSurvivalPrerequisites(
      context, // ignore: use_build_context_synchronously
    );
    if (!context.mounted) return false;

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (!quiet) {
        _showInfo('Activa el GPS (ubicacion) del telefono en la barra de estado o ajustes.');
      }
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (!quiet) _showInfo('Permiso de ubicacion denegado.');
      return false;
    }

    final started = await BackgroundTrackingService.start(
      userId: widget.userId,
      email: widget.username,
    );
    if (!started) {
      if (!quiet) {
        _showInfo('No se pudo iniciar el servicio en segundo plano.');
      }
      return false;
    }

    await WorkerTrackingPrefs.setDesired(widget.userId, true);

    if (!quiet) {
      final outcome = await PushNotificationService.notifyAdminsWorkerEvent(
        workerName: _workerLabelForPush,
        event: 'tracking_on',
      );
      switch (outcome) {
        case NotifyAdminsOutcome.success:
          _showInfo(
            'Seguimiento activo en segundo plano. El administrador recibio un aviso.',
          );
        case NotifyAdminsOutcome.noAdminTokens:
          _showInfo(
            'Seguimiento activo en segundo plano. No hay dispositivo de admin '
            'registrado para push: un administrador debe abrir Fleet Control '
            '(modo admin) en su telefono. El envio de ubicacion sigue activo.',
          );
        case NotifyAdminsOutcome.fcmAllFailed:
          _showInfo(
            'Seguimiento activo en segundo plano. Hay token de admin guardado '
            'pero Firebase no entrego la notificacion: revisa credenciales FCM '
            'en Supabase (funcion notify-admin-disconnect). El GPS sigue activo.',
          );
        case NotifyAdminsOutcome.requestFailed:
          _showInfo(
            'Seguimiento activo en segundo plano. No se pudo contactar el servidor '
            'de avisos. El envio de ubicacion sigue activo.',
          );
      }
    }
    return true;
  }

  Future<void> _stopTracking() async {
    await BackgroundTrackingService.stop();
    await WorkerTrackingPrefs.setDesired(widget.userId, false);
    if (!SupabaseService.canUseAuth) return;
    try {
      await _locationRepository.setTrackingDisabled(userId: widget.userId);
      await PushNotificationService.notifyAdminsWorkerDisconnected(
        workerName: _workerLabelForPush,
      );
    } catch (_) {
      _showInfo('No se pudo actualizar estado de seguimiento.');
    }
  }

  Future<void> _sendNow() async {
    if (_sending) return;

    setState(() {
      _sending = true;
      _statusMessage = null;
    });

    try {
      final allowed = await ensureLocationPermissionExplained(
        context,
        requireBackground: _trackingEnabled,
      );
      if (!allowed) {
        _showInfo(
          'Permiso de ubicacion requerido. Activalo para enviar tu posicion.',
        );
        return;
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _showInfo('Activa el GPS del telefono para enviar ubicacion.');
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          // Alta precision bloquea mas tiempo al GPS; "medium" suele bastar y se siente mas fluido.
          accuracy: LocationAccuracy.medium,
        ),
      );
      await _locationRepository.upsertMyLocation(
        userId: widget.userId,
        email: widget.username,
        latitude: position.latitude,
        longitude: position.longitude,
        isTracking: true,
      );

      if (!mounted) return;
      setState(() {
        _lastLatitude = position.latitude;
        _lastLongitude = position.longitude;
        _lastSentAt = DateTime.now();
      });
    } on PermissionDeniedException {
      _showInfo(
        'Permiso de ubicacion denegado. Presiona el boton de nuevo para otorgarlo.',
      );
    } catch (error) {
      final raw = error.toString().toLowerCase();
      if (raw.contains('denied') || raw.contains('permission')) {
        _showInfo(
          'Permiso de ubicacion denegado. Activalo para enviar tu posicion.',
        );
      } else {
        _showInfo('Error al enviar ubicacion. Intenta nuevamente.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
        });
      }
    }
  }

  void _showInfo(String message) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
    });
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lat = _lastLatitude?.toStringAsFixed(6) ?? '--';
    final lng = _lastLongitude?.toStringAsFixed(6) ?? '--';
    final sentAt = _lastSentAt?.toLocal().toString() ?? '--';

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            expandedHeight: 160,
            pinned: true,
            backgroundColor: AppColors.navy,
            foregroundColor: AppColors.onDark,
            flexibleSpace: FlexibleSpaceBar(
              title: Text(
                'Mi ubicacion',
                style: TextStyle(
                  color: AppColors.onDark,
                  fontWeight: FontWeight.w700,
                  shadows: [
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.navy,
                      AppColors.navyLight,
                      Color(0xFF0D47A1),
                    ],
                  ),
                ),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 52),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.my_location_rounded,
                            color: AppColors.accent,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.onDark,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Modo campo · comparte solo cuando actives seguimiento',
                                style: TextStyle(
                                  color: AppColors.onDark.withValues(alpha: 0.75),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.all(20),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Card(
                  elevation: 2,
                  shadowColor: Colors.black12,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.satellite_alt_rounded,
                              color: AppColors.accentDeep,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Seguimiento en tiempo real',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.navy,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Tu posicion se envia al administrador de forma segura.',
                          style: TextStyle(
                            color: Colors.grey.shade700,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _trackingEnabled ? 'Activo' : 'Inactivo',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            _trackingEnabled
                                ? 'Enviando ubicacion cada ${BackgroundTrackingService.updateIntervalSeconds} s en segundo plano'
                                : 'No se comparte ubicacion',
                          ),
                          value: _trackingEnabled,
                          activeThumbColor: AppColors.accent,
                          activeTrackColor: AppColors.accent.withValues(alpha: 0.35),
                          onChanged: _onTrackingToggle,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed:
                                (_trackingEnabled && !_sending) ? _sendNow : null,
                            icon: const Icon(Icons.gps_fixed_rounded),
                            label: Text(
                              _sending ? 'Enviando...' : 'Enviar ubicacion ahora',
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const WorkerDiagnosticsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.health_and_safety_rounded),
                            label: const Text('Diagnostico'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ultima posicion',
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppColors.navy,
                              ),
                        ),
                        const SizedBox(height: 12),
                        _InfoRow(icon: Icons.explore_outlined, label: 'Latitud', value: lat),
                        const SizedBox(height: 8),
                        _InfoRow(icon: Icons.explore_outlined, label: 'Longitud', value: lng),
                        const SizedBox(height: 8),
                        _InfoRow(
                          icon: Icons.schedule_rounded,
                          label: 'Ultimo envio',
                          value: sentAt,
                        ),
                        if (_statusMessage != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _statusMessage!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: Colors.grey.shade600),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                  letterSpacing: 0.3,
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.navy,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

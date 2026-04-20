import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:permission_handler/permission_handler.dart';

class WorkerDiagnosticsScreen extends StatefulWidget {
  const WorkerDiagnosticsScreen({super.key});

  @override
  State<WorkerDiagnosticsScreen> createState() => _WorkerDiagnosticsScreenState();
}

class _WorkerDiagnosticsScreenState extends State<WorkerDiagnosticsScreen> {
  bool _loading = true;
  String _locationService = '...';
  String _geoPermission = '...';
  String _bgPermission = '...';
  String _batteryOptimization = '...';
  String _serviceRunning = '...';
  String _lastCheck = '--';

  @override
  void initState() {
    super.initState();
    _refreshDiagnostics();
  }

  Future<void> _refreshDiagnostics() async {
    setState(() => _loading = true);
    try {
      final gpsEnabled = await Geolocator.isLocationServiceEnabled();
      final geoPermission = await Geolocator.checkPermission();
      final backgroundPermission = await Permission.locationAlways.status;
      final isServiceRunning = await FlutterBackgroundService().isRunning();

      String batteryStatus = 'No aplica';
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final status = await Permission.ignoreBatteryOptimizations.status;
        batteryStatus = _permissionStatusLabel(status);
      }

      if (!mounted) return;
      setState(() {
        _locationService = gpsEnabled ? 'Activo' : 'Apagado';
        _geoPermission = _geolocatorPermissionLabel(geoPermission);
        _bgPermission = _permissionStatusLabel(backgroundPermission);
        _batteryOptimization = batteryStatus;
        _serviceRunning = isServiceRunning ? 'Activo' : 'Detenido';
        _lastCheck = TimeOfDay.now().format(context);
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  String _geolocatorPermissionLabel(LocationPermission p) {
    switch (p) {
      case LocationPermission.always:
        return 'Siempre';
      case LocationPermission.whileInUse:
        return 'Solo en uso';
      case LocationPermission.denied:
        return 'Denegado';
      case LocationPermission.deniedForever:
        return 'Denegado permanente';
      case LocationPermission.unableToDetermine:
        return 'No determinado';
    }
  }

  String _permissionStatusLabel(PermissionStatus status) {
    if (status.isGranted) return 'Concedido';
    if (status.isPermanentlyDenied) return 'Denegado permanente';
    if (status.isDenied) return 'Denegado';
    if (status.isRestricted) return 'Restringido';
    if (status.isLimited) return 'Limitado';
    if (status.isProvisional) return 'Provisional';
    return status.toString();
  }

  Future<void> _requestBatteryOptimizationExclusion() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await Permission.ignoreBatteryOptimizations.request();
    await _refreshDiagnostics();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostico de seguimiento'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _loading ? null : _refreshDiagnostics,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _loading ? Icons.sync : Icons.health_and_safety_rounded,
                        color: AppColors.accentDeep,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _loading ? 'Verificando...' : 'Estado actual',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.navy,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ultima verificacion: $_lastCheck',
                    style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _DiagItem(
            label: 'GPS del telefono',
            value: _locationService,
            good: _locationService == 'Activo',
          ),
          _DiagItem(
            label: 'Permiso ubicacion',
            value: _geoPermission,
            good: _geoPermission == 'Siempre' || _geoPermission == 'Solo en uso',
          ),
          _DiagItem(
            label: 'Permiso segundo plano',
            value: _bgPermission,
            good: _bgPermission == 'Concedido',
          ),
          _DiagItem(
            label: 'Servicio en segundo plano',
            value: _serviceRunning,
            good: _serviceRunning == 'Activo',
          ),
          _DiagItem(
            label: 'Exclusion ahorro bateria (Android)',
            value: _batteryOptimization,
            good: _batteryOptimization == 'Concedido' ||
                _batteryOptimization == 'No aplica',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: openAppSettings,
            icon: const Icon(Icons.settings_rounded),
            label: const Text('Abrir ajustes de la app'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _requestBatteryOptimizationExclusion,
            icon: const Icon(Icons.battery_saver_rounded),
            label: const Text('Quitar ahorro de bateria (Android)'),
          ),
          const SizedBox(height: 10),
          Text(
            'Recomendado para seguimiento estable: GPS activo, permiso "Siempre", '
            'y app sin restriccion de bateria.',
            style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _DiagItem extends StatelessWidget {
  const _DiagItem({
    required this.label,
    required this.value,
    required this.good,
  });

  final String label;
  final String value;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final color = good ? const Color(0xFF0F9D58) : const Color(0xFFC62828);
    return Card(
      child: ListTile(
        leading: Icon(
          good ? Icons.check_circle_rounded : Icons.error_rounded,
          color: color,
        ),
        title: Text(label),
        trailing: Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w700, color: color),
        ),
      ),
    );
  }
}

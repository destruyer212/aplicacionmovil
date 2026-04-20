import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

/// Pide permiso de ubicacion con explicacion dentro de la app, luego el dialogo del sistema.
/// En web usa solo [Geolocator] (sin permission_handler).
Future<bool> ensureLocationPermissionExplained(
  BuildContext context, {
  bool requireBackground = false,
}) async {
  if (kIsWeb) {
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    return p == LocationPermission.whileInUse || p == LocationPermission.always;
  }

  final before = await Permission.location.status;
  if (before.isGranted && !requireBackground) return true;
  if (before.isGranted && requireBackground) {
    final alwaysBefore = await Permission.locationAlways.status;
    if (alwaysBefore.isGranted) return true;
  }

  if (!context.mounted) return false;

  if (before.isPermanentlyDenied) {
    await _dialogOpenSettings(context);
    return false;
  }

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      return AlertDialog(
        icon: const Icon(Icons.location_on_rounded, size: 40),
        title: const Text('Permiso de ubicacion'),
        content: const SingleChildScrollView(
          child: Text(
            'Para que el administrador vea tu posicion en el mapa mientras trabajas, '
            'necesitamos acceso a la ubicacion del telefono.\n\n'
            'Solo se usa cuando activas el seguimiento. Puedes desactivarlo en cualquier momento.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Ahora no'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Continuar'),
          ),
        ],
      );
    },
  );

  if (accepted != true) return false;
  if (!context.mounted) return false;

  final result = await Permission.location.request();
  if (result.isGranted && !requireBackground) return true;

  if (result.isGranted && requireBackground) {
    final always = await Permission.locationAlways.request();
    if (always.isGranted) return true;
    if (always.isPermanentlyDenied && context.mounted) {
      await _dialogOpenSettings(context);
    }
    return false;
  }

  if (result.isPermanentlyDenied && context.mounted) {
    await _dialogOpenSettings(context);
  }

  return false;
}

Future<void> _dialogOpenSettings(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: const Text('Ubicacion desactivada'),
        content: const Text(
          'El permiso de ubicacion esta bloqueado o denegado siempre. '
          'Activalo en Ajustes del telefono para usar el seguimiento.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
          FilledButton(
            onPressed: () {
              openAppSettings();
              Navigator.of(ctx).pop();
            },
            child: const Text('Abrir ajustes'),
          ),
        ],
      );
    },
  );
}

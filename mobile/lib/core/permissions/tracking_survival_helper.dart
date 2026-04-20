import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// Pasos extra en Android para que el seguimiento GPS no lo mate el sistema
/// (optimizacion de bateria, notificaciones del servicio en primer plano).
Future<void> ensureAndroidTrackingSurvivalPrerequisites(
  BuildContext context,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

  final notif = await Permission.notification.status;
  if (!notif.isGranted) {
    await Permission.notification.request();
  }
  if (!context.mounted) return;

  final battery = await Permission.ignoreBatteryOptimizations.status;
  if (battery.isGranted) return;
  if (!context.mounted) return;

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      return AlertDialog(
        icon: const Icon(Icons.battery_saver_outlined, size: 40),
        title: const Text('Seguimiento sin interrupciones'),
        content: const SingleChildScrollView(
          child: Text(
            'En muchos telefonos Android el sistema limita las apps en segundo plano para ahorrar bateria. '
            'Si no permitis esta excepcion, el seguimiento puede cortarse al minimizar la app o apagar la pantalla.\n\n'
            'En la siguiente pantalla, elegi "Permitir" o desactiva la optimizacion para Fleet Control.',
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

  if (accepted == true && context.mounted) {
    await Permission.ignoreBatteryOptimizations.request();
  }
}

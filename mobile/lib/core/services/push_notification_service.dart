import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:mobile/core/services/local_notification_service.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/firebase_options.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // En background el sistema ya muestra notificacion cuando el payload incluye "notification".
}

/// Resultado de [PushNotificationService.notifyAdminsWorkerEvent].
enum NotifyAdminsOutcome {
  /// Al menos un envio FCM se completo bien.
  success,

  /// No hay filas en `admin_device_tokens` (ningun admin registro su telefono).
  noAdminTokens,

  /// Hay token(s) guardados pero FCM no entrego a ninguno (credenciales, proyecto, token invalido).
  fcmAllFailed,

  /// HTTP distinto de 200, `error` en JSON, o excepcion al invocar la funcion.
  requestFailed,
}

class PushNotificationService {
  PushNotificationService._();

  static bool _initialized = false;
  static bool _adminTokenRefreshListenerAttached = false;
  static bool get _configuredByDefines =>
      _firebaseApiKey.isNotEmpty &&
      _firebaseAppId.isNotEmpty &&
      _firebaseSenderId.isNotEmpty &&
      _firebaseProjectId.isNotEmpty;

  static const _firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _firebaseSenderId =
      String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const _firebaseProjectId =
      String.fromEnvironment('FIREBASE_PROJECT_ID');

  static Future<void> initialize() async {
    if (_initialized) return;

    if (Firebase.apps.isEmpty) {
      if (_configuredByDefines) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: _firebaseApiKey,
            appId: _firebaseAppId,
            messagingSenderId: _firebaseSenderId,
            projectId: _firebaseProjectId,
          ),
        );
      } else {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    FirebaseMessaging.onMessage.listen((message) async {
      final title = message.notification?.title;
      final body = message.notification?.body;
      if (title == null && body == null) return;
      await LocalNotificationService.showGeneric(
        title: title ?? 'Alerta',
        body: body ?? '',
      );
    });

    _initialized = true;
  }

  static Future<void> registerAdminDeviceToken() async {
    if (!SupabaseService.canUseAuth) return;

    await initialize();

    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission(alert: true, badge: true, sound: true);
    final token = await messaging.getToken();
    final user = SupabaseService.client.auth.currentUser;
    if (token == null || user == null) return;

    await SupabaseService.client.from('admin_device_tokens').upsert(
      {
        'user_id': user.id,
        'fcm_token': token,
        'platform': defaultTargetPlatform.name,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'fcm_token',
    );

    if (!_adminTokenRefreshListenerAttached) {
      _adminTokenRefreshListenerAttached = true;
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        final u = SupabaseService.client.auth.currentUser;
        if (u == null) return;
        try {
          await SupabaseService.client.from('admin_device_tokens').upsert(
            {
              'user_id': u.id,
              'fcm_token': newToken,
              'platform': defaultTargetPlatform.name,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            onConflict: 'fcm_token',
          );
        } catch (_) {}
      });
    }
  }

  /// `event`: `disconnect` | `app_open` | `tracking_on` | `stationary`
  /// (debe coincidir con la Edge Function).
  ///
  /// La funcion devuelve `{ sent: 0 }` si no hay tokens, o
  /// `{ sent, failed, total_tokens }` si hubo intentos FCM.
  static Future<NotifyAdminsOutcome> notifyAdminsWorkerEvent({
    required String workerName,
    required String event,
  }) async {
    if (!SupabaseService.canUseAuth) return NotifyAdminsOutcome.requestFailed;
    try {
      final res = await SupabaseService.client.functions.invoke(
        'notify-admin-disconnect',
        body: <String, dynamic>{
          'worker_name': workerName,
          'event': event,
        },
      );
      final data = res.data;
      if (res.status != 200) {
        if (kDebugMode) {
          debugPrint(
            'notify-admin-disconnect: HTTP ${res.status} data=$data',
          );
        }
        return NotifyAdminsOutcome.requestFailed;
      }
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final err = map['error'];
        if (err != null && err.toString().isNotEmpty) {
          if (kDebugMode) {
            debugPrint('notify-admin-disconnect: error en cuerpo: $err');
          }
          return NotifyAdminsOutcome.requestFailed;
        }
        final sent = map['sent'];
        final sentN = sent is num ? sent.toInt() : 0;
        if (sentN > 0) {
          return NotifyAdminsOutcome.success;
        }
        // sent == 0: distinguir tabla vacia vs FCM que fallo para todos.
        final totalRaw = map['total_tokens'];
        final totalN = totalRaw is num ? totalRaw.toInt() : 0;
        if (totalN > 0) {
          if (kDebugMode) {
            debugPrint(
              'notify-admin-disconnect: sent=0 pero hay $totalN token(s). '
              'Revisar credenciales FCM en la Edge Function / Firebase.',
            );
          }
          return NotifyAdminsOutcome.fcmAllFailed;
        }
        if (kDebugMode) {
          debugPrint(
            'notify-admin-disconnect: ningun token de admin (sent: 0).',
          );
        }
        return NotifyAdminsOutcome.noAdminTokens;
      }
      return NotifyAdminsOutcome.requestFailed;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('notify-admin-disconnect: excepcion: $e\n$st');
      }
      return NotifyAdminsOutcome.requestFailed;
    }
  }

  static Future<void> notifyAdminsWorkerDisconnected({
    required String workerName,
  }) async {
    await notifyAdminsWorkerEvent(
      workerName: workerName,
      event: 'disconnect',
    );
  }

  /// Mas de ~20 min en el mismo radio (servicio en segundo plano).
  static Future<void> notifyAdminsWorkerStationary({
    required String workerName,
  }) async {
    await notifyAdminsWorkerEvent(
      workerName: workerName,
      event: 'stationary',
    );
  }
}

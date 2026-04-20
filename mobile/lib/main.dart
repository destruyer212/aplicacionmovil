import 'package:flutter/material.dart';
import 'package:mobile/app.dart';
import 'package:mobile/core/services/background_tracking_service.dart';
import 'package:mobile/core/services/local_notification_service.dart';
import 'package:mobile/core/services/push_notification_service.dart';
import 'package:mobile/core/services/supabase_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SupabaseService.initialize();
  await BackgroundTrackingService.configure();
  await LocalNotificationService.initialize();
  await PushNotificationService.initialize();
  runApp(const TrackingApp());
}

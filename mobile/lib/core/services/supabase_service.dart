import 'package:flutter/foundation.dart';
import 'package:mobile/core/config/supabase_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseService {
  static bool _initialized = false;

  static Future<void> initialize() async {
    if (_initialized) return;
    if (!SupabaseConfig.isConfigured) {
      debugPrint(
        'Supabase no configurado. Ejecuta con --dart-define SUPABASE_URL y --dart-define SUPABASE_PUBLISHABLE_KEY (o SUPABASE_ANON_KEY).',
      );
      return;
    }

    await Supabase.initialize(
      url: SupabaseConfig.effectiveUrl,
      anonKey: SupabaseConfig.clientKey,
    );
    _initialized = true;
  }

  static bool get canUseAuth => _initialized;

  static SupabaseClient get client {
    if (!_initialized) {
      throw StateError(
        'Supabase no inicializado. Revisa SupabaseService.initialize().',
      );
    }
    return Supabase.instance.client;
  }
}

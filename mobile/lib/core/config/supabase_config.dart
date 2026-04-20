/// Credenciales de Supabase.
///
/// En desarrollo puedes sobreescribir con:
/// `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...`
///
/// Los [defaultValue] evitan que un APK release quede sin URL/clave si olvidas
/// los dart-define (error "No host specified in URI").
class SupabaseConfig {
  static const String _defaultUrl =
      'https://whmezumhemyqezfokhlv.supabase.co';
  static const String _defaultPublishableKey =
      'sb_publishable_d766UxM1QB5nHg6J021BLQ_bOQJCuZn';

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: _defaultUrl,
  );

  static const String anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: _defaultPublishableKey,
  );

  /// Clave publica para el cliente (anon o publishable de Supabase).
  static String get clientKey {
    final p = publishableKey.trim();
    if (p.isNotEmpty) return p;
    final a = anonKey.trim();
    if (a.isNotEmpty) return a;
    return _defaultPublishableKey;
  }

  static String get effectiveUrl {
    final u = url.trim();
    final parsed = Uri.tryParse(u);
    if (u.isNotEmpty &&
        parsed != null &&
        parsed.hasScheme &&
        parsed.host.isNotEmpty) {
      return u;
    }
    return _defaultUrl;
  }

  static bool get isConfigured {
    final uri = Uri.tryParse(effectiveUrl);
    final hostOk = uri != null &&
        uri.hasScheme &&
        uri.host.isNotEmpty;
    final keyOk = clientKey.trim().isNotEmpty;
    return hostOk && keyOk;
  }
}

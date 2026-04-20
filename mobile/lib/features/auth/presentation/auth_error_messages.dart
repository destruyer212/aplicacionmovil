/// Convierte errores tecnicos de red/Supabase en mensajes claros para el usuario.
String friendlyAuthErrorMessage(Object error) {
  final raw = error.toString();
  final s = raw.toLowerCase();

  if (s.contains('no host specified') ||
      s.contains('invalid argument(s): no host')) {
    return 'La app no tiene bien configurada la URL del servidor. '
        'Reinstala el APK actualizado o compila con SUPABASE_URL en dart-define.';
  }

  if (s.contains('socketfailed') ||
      s.contains('failed host lookup') ||
      s.contains('host lookup') ||
      s.contains('no address associated') ||
      s.contains('network is unreachable') ||
      s.contains('connection refused') ||
      s.contains('connection timed out') ||
      s.contains('connection reset') ||
      s.contains('errno = 7') ||
      s.contains('errno = 101') ||
      s.contains('no internet')) {
    return 'Sin conexion a Internet o el telefono no puede contactar al servidor '
        '(DNS o red bloqueada). Activa datos moviles o Wi-Fi, prueba otra red '
        'e intenta de nuevo.';
  }

  if (s.contains('invalid login credentials') ||
      s.contains('invalid_credentials')) {
    return 'Correo o contrasena incorrectos.';
  }

  final cleaned = raw.replaceFirst('Exception: ', '');
  if (cleaned.length > 200) {
    return '${cleaned.substring(0, 197)}...';
  }
  return cleaned;
}

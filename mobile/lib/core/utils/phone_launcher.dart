import 'package:url_launcher/url_launcher.dart';

/// Abre el marcador del sistema con [tel:](https://developer.mozilla.org/docs/Web/HTML/Element/a).
Future<bool> launchPhoneDialer(String rawPhone) async {
  final trimmed = rawPhone.trim();
  if (trimmed.isEmpty) return false;
  final cleaned = trimmed.replaceAll(RegExp(r'[^\d+]'), '');
  if (cleaned.isEmpty) return false;
  final uri = Uri.parse('tel:$cleaned');
  if (!await canLaunchUrl(uri)) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

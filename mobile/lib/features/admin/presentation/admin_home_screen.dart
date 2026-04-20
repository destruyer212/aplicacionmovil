import 'package:flutter/material.dart';
import 'package:mobile/features/admin/presentation/admin_dashboard_shell.dart';

/// Punto de entrada del administrador: panel corporativo con mapa, reportes y centro de control.
class AdminHomeScreen extends StatelessWidget {
  const AdminHomeScreen({super.key, required this.username});

  final String username;

  @override
  Widget build(BuildContext context) {
    return AdminDashboardShell(username: username);
  }
}

import 'package:flutter/material.dart';
import 'package:mobile/core/services/push_notification_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/features/admin/presentation/admin_center_tab.dart';
import 'package:mobile/features/admin/presentation/admin_operations_tab.dart';
import 'package:mobile/features/admin/presentation/admin_reports_tab.dart';
import 'package:mobile/features/admin/presentation/admin_team_management_tab.dart';

/// Panel principal del administrador: navegación entre operaciones en vivo, reportes y centro corporativo.
class AdminDashboardShell extends StatefulWidget {
  const AdminDashboardShell({super.key, required this.username});

  final String username;

  @override
  State<AdminDashboardShell> createState() => _AdminDashboardShellState();
}

class _AdminDashboardShellState extends State<AdminDashboardShell>
    with WidgetsBindingObserver {
  int _index = 0;
  final ValueNotifier<String?> _mapFocusWorkerId = ValueNotifier<String?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PushNotificationService.registerAdminDeviceToken();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mapFocusWorkerId.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      PushNotificationService.registerAdminDeviceToken();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: IndexedStack(
        index: _index,
        children: [
          AdminOperationsTab(
            key: const ValueKey('ops_tab'),
            username: widget.username,
            isActive: _index == 0,
            focusWorkerRequest: _mapFocusWorkerId,
          ),
          AdminReportsTab(
            key: const ValueKey('reports_tab'),
            username: widget.username,
            isActive: _index == 1,
            onOpenWorkerOnMap: (userId) {
              _mapFocusWorkerId.value = userId;
              setState(() => _index = 0);
            },
          ),
          AdminTeamManagementTab(
            key: const ValueKey('team_tab'),
            username: widget.username,
            isActive: _index == 2,
          ),
          AdminCenterTab(
            key: const ValueKey('center_tab'),
            username: widget.username,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 70,
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        indicatorColor: AppColors.accent.withValues(alpha: 0.35),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map_rounded),
            label: 'Operaciones',
          ),
          NavigationDestination(
            icon: Icon(Icons.analytics_outlined),
            selectedIcon: Icon(Icons.analytics_rounded),
            label: 'Reportes',
          ),
          NavigationDestination(
            icon: Icon(Icons.manage_accounts_outlined),
            selectedIcon: Icon(Icons.manage_accounts_rounded),
            label: 'Gestion',
          ),
          NavigationDestination(
            icon: Icon(Icons.apartment_outlined),
            selectedIcon: Icon(Icons.apartment_rounded),
            label: 'Centro',
          ),
        ],
      ),
    );
  }
}

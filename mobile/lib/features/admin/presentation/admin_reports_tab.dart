import 'dart:math' as math;
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/core/utils/phone_launcher.dart';
import 'package:mobile/features/admin/data/worker_admin_repository.dart';
import 'package:mobile/features/location/data/location_repository.dart';
import 'package:mobile/features/location/domain/worker_location.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Reportes operativos: resumen, actividad, directorio de equipo y alertas.
class AdminReportsTab extends StatefulWidget {
  const AdminReportsTab({
    super.key,
    required this.username,
    this.isActive = true,
    this.onOpenWorkerOnMap,
  });

  final String username;
  final bool isActive;

  /// Centra el mapa en Operaciones sobre el trabajador indicado.
  final void Function(String userId)? onOpenWorkerOnMap;

  @override
  State<AdminReportsTab> createState() => _AdminReportsTabState();
}

class _AdminReportsTabState extends State<AdminReportsTab>
    with SingleTickerProviderStateMixin {
  final _repository = LocationRepository();
  final _workerAdminRepository = WorkerAdminRepository();
  final Map<String, String> _firstNameByUserId = <String, String>{};
  final Map<String, String> _phoneByUserId = <String, String>{};
  final TextEditingController _searchController = TextEditingController();

  late TabController _tabController;
  int _periodDays = 7;
  int? _registeredWorkersCount;
  bool _loadingRegisteredWorkers = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    if (widget.isActive) {
      _refreshRegisteredWorkersCount();
    }
  }

  @override
  void didUpdateWidget(covariant AdminReportsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _refreshRegisteredWorkersCount();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  DateTime _dateOnlyLocal(DateTime d) =>
      DateTime(d.year, d.month, d.day);

  bool _isOnline(WorkerLocation item) {
    final seconds =
        DateTime.now().difference(item.updatedAt.toLocal()).inSeconds;
    return item.isTracking && seconds <= 60;
  }

  /// Sin señal en vivo: tracking apagado o sin ping reciente.
  bool _isStaleOrOff(WorkerLocation item) => !_isOnline(item);

  Map<DateTime, int> _activityByDay(
    List<WorkerLocation> workers,
    int days,
  ) {
    final today = _dateOnlyLocal(DateTime.now());
    final start = today.subtract(Duration(days: days - 1));
    final map = <DateTime, int>{};
    for (var i = 0; i < days; i++) {
      map[start.add(Duration(days: i))] = 0;
    }
    for (final w in workers) {
      final d = _dateOnlyLocal(w.updatedAt.toLocal());
      if (map.containsKey(d)) {
        map[d] = (map[d] ?? 0) + 1;
      }
    }
    return map;
  }

  /// Comparación de contactos por rango calendario (ultimo `updated_at`).
  (int current, int previous) _compareContactPeriods(
    List<WorkerLocation> workers,
    int days,
  ) {
    final today = _dateOnlyLocal(DateTime.now());
    final currentStart = today.subtract(Duration(days: days - 1));
    final prevEnd = currentStart.subtract(const Duration(days: 1));
    final prevStart = prevEnd.subtract(Duration(days: days - 1));

    var c = 0;
    var p = 0;
    for (final w in workers) {
      final d = _dateOnlyLocal(w.updatedAt.toLocal());
      if (!d.isBefore(currentStart) && !d.isAfter(today)) {
        c++;
      } else if (!d.isBefore(prevStart) && !d.isAfter(prevEnd)) {
        p++;
      }
    }
    return (c, p);
  }

  int _trackingCount(List<WorkerLocation> workers) =>
      workers.where((w) => w.isTracking).length;

  String _displayWorkerName(WorkerLocation worker) {
    final fromProfile = _firstNameByUserId[worker.userId];
    if (fromProfile != null && fromProfile.isNotEmpty) return fromProfile;
    final fallback = worker.email.split('@').first.trim();
    if (fallback.isNotEmpty) return fallback;
    return 'Trabajador';
  }

  String _phoneLine(String userId) {
    final p = _phoneByUserId[userId];
    if (p != null && p.isNotEmpty) return p;
    return '';
  }

  Future<void> _loadProfileNames(List<WorkerLocation> workers) async {
    final missingIds = workers
        .map((w) => w.userId)
        .where((id) => id.isNotEmpty && !_firstNameByUserId.containsKey(id))
        .toSet()
        .toList();
    if (missingIds.isEmpty) return;

    try {
      final names =
          await _repository.fetchProfileFirstNamesByUserIds(missingIds);
      if (!mounted || names.isEmpty) return;
      setState(() {
        _firstNameByUserId.addAll(names);
      });
    } catch (_) {}
  }

  Future<void> _loadProfilePhones(List<WorkerLocation> workers) async {
    final missingIds = workers
        .map((w) => w.userId)
        .where((id) => id.isNotEmpty && !_phoneByUserId.containsKey(id))
        .toSet()
        .toList();
    if (missingIds.isEmpty) return;

    try {
      final phones =
          await _repository.fetchProfilePhonesByUserIds(missingIds);
      if (!mounted || phones.isEmpty) return;
      setState(() {
        _phoneByUserId.addAll(phones);
      });
    } catch (_) {}
  }

  Future<void> _refreshRegisteredWorkersCount() async {
    if (_loadingRegisteredWorkers) return;
    _loadingRegisteredWorkers = true;
    try {
      final list = await _workerAdminRepository.listWorkers();
      if (!mounted) return;
      setState(() {
        _registeredWorkersCount = list.length;
      });
    } catch (_) {
      // Fallback al conteo por ubicaciones si la funcion no esta disponible.
    } finally {
      _loadingRegisteredWorkers = false;
    }
  }

  Future<void> _exportExcel(List<WorkerLocation> workers) async {
    final workbook = Excel.createExcel();
    final defaultSheetName = workbook.getDefaultSheet();
    final sheetName = defaultSheetName ?? 'Sheet1';
    if (defaultSheetName != 'Reporte') {
      workbook.rename(sheetName, 'Reporte');
    }
    final reportSheet = workbook['Reporte'];

    reportSheet.appendRow(<CellValue>[
      TextCellValue('Nombre'),
      TextCellValue('Correo'),
      TextCellValue('Telefono'),
      TextCellValue('Latitud'),
      TextCellValue('Longitud'),
      TextCellValue('Seguimiento'),
      TextCellValue('Ultimo contacto UTC'),
    ]);

    for (final w in workers) {
      final phone = _phoneLine(w.userId);
      reportSheet.appendRow(<CellValue>[
        TextCellValue(_displayWorkerName(w)),
        TextCellValue(w.email),
        TextCellValue(phone),
        DoubleCellValue(w.latitude),
        DoubleCellValue(w.longitude),
        TextCellValue(w.isTracking ? 'Activo' : 'Detenido'),
        TextCellValue(w.updatedAt.toUtc().toIso8601String()),
      ]);
    }

    final bytes = workbook.encode();
    if (bytes == null || bytes.isEmpty) {
      throw Exception('No se pudo generar el archivo Excel.');
    }

    final dir = await getTemporaryDirectory();
    final ts = DateTime.now().toIso8601String().replaceAll(':', '-');
    final file = File('${dir.path}/fleet_report_$ts.xlsx');
    await file.writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(file.path)],
      subject: 'Fleet Control · reporte Excel',
      text: 'Reporte exportado en formato Excel (.xlsx)',
    );
  }

  List<WorkerLocation> _alertCandidates(List<WorkerLocation> workers) {
    final list = workers.where(_isStaleOrOff).toList();
    list.sort((a, b) {
      final ta = a.updatedAt.toLocal();
      final tb = b.updatedAt.toLocal();
      return ta.compareTo(tb);
    });
    return list;
  }

  void _showWorkerSheet(WorkerLocation w) {
    final local = w.updatedAt.toLocal();
    final phone = _phoneLine(w.userId);
    final hasPhone = phone.isNotEmpty;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _displayWorkerName(w),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.navy,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                w.email,
                style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Text(
                'Telefono',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    Icons.phone_rounded,
                    size: 20,
                    color: hasPhone ? AppColors.navy : Colors.grey.shade500,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hasPhone ? phone : 'No registrado en perfil',
                      style: TextStyle(
                        fontWeight: hasPhone ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 16,
                        color: hasPhone ? AppColors.navy : Colors.grey.shade600,
                      ),
                    ),
                  ),
                  if (hasPhone) ...[
                    IconButton(
                      tooltip: 'Copiar telefono',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: phone));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Telefono copiado'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  ],
                ],
              ),
              if (hasPhone) ...[
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final ok = await launchPhoneDialer(phone);
                    if (!ctx.mounted) return;
                    if (!ok) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text('No se pudo abrir el marcador'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.call_rounded),
                  label: const Text('Llamar'),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Ultimo contacto: ${local.day}/${local.month}/${local.year} '
                '${local.hour.toString().padLeft(2, '0')}:'
                '${local.minute.toString().padLeft(2, '0')}',
                style: TextStyle(color: Colors.grey.shade800, fontSize: 13),
              ),
              Text(
                'Coordenadas: ${w.latitude.toStringAsFixed(5)}, '
                '${w.longitude.toStringAsFixed(5)}',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
              ),
              const SizedBox(height: 16),
              if (widget.onOpenWorkerOnMap != null)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    widget.onOpenWorkerOnMap!(w.userId);
                  },
                  icon: const Icon(Icons.map_rounded),
                  label: const Text('Ver en mapa (Operaciones)'),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!SupabaseService.canUseAuth) {
      return _buildPlaceholder(
        context,
        title: 'Sin conexion a datos',
        subtitle: 'Configura Supabase para ver reportes.',
      );
    }

    return StreamBuilder<List<WorkerLocation>>(
      stream: _repository.watchWorkerLocationsResilient(),
      builder: (context, snapshot) {
        final workers = snapshot.data ?? const <WorkerLocation>[];
        _loadProfileNames(workers);
        _loadProfilePhones(workers);

        final online = workers.where(_isOnline).length;
        final tracking = _trackingCount(workers);
        final stale = workers.where(_isStaleOrOff).length;
        final totalWorkers = _registeredWorkersCount ?? workers.length;
        final byDay = _activityByDay(workers, _periodDays);
        final sortedDays = byDay.keys.toList()..sort();
        final maxVal = byDay.values.isEmpty
            ? 0
            : byDay.values.reduce(math.max);
        final (periodNow, periodPrev) =
            _compareContactPeriods(workers, _periodDays);
        final diff = periodNow - periodPrev;

        final searchQ = _searchController.text.trim().toLowerCase();
        var teamList = List<WorkerLocation>.from(workers);
        teamList.sort((a, b) {
          final na = _displayWorkerName(a).toLowerCase();
          final nb = _displayWorkerName(b).toLowerCase();
          return na.compareTo(nb);
        });
        if (searchQ.isNotEmpty) {
          teamList = teamList.where((w) {
            final name = _displayWorkerName(w).toLowerCase();
            final mail = w.email.toLowerCase();
            final ph = _phoneLine(w.userId).toLowerCase();
            return name.contains(searchQ) ||
                mail.contains(searchQ) ||
                ph.contains(searchQ);
          }).toList();
        }

        final alerts = _alertCandidates(workers);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: AppColors.navy,
              elevation: 2,
              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Reportes',
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                    color: AppColors.onDark,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(
                        widget.username,
                        style: TextStyle(
                          color: AppColors.onDark.withValues(alpha: 0.85),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      indicatorColor: AppColors.accent,
                      labelColor: AppColors.onDark,
                      unselectedLabelColor:
                          AppColors.onDark.withValues(alpha: 0.65),
                      tabs: const [
                        Tab(text: 'Resumen'),
                        Tab(text: 'Actividad'),
                        Tab(text: 'Equipo'),
                        Tab(text: 'Alertas'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildResumenTab(
                    context: context,
                    totalWorkers: totalWorkers,
                    workers: workers,
                    online: online,
                    tracking: tracking,
                    stale: stale,
                    periodNow: periodNow,
                    periodPrev: periodPrev,
                    diff: diff,
                    onExport: workers.isEmpty ? null : () => _exportExcel(workers),
                  ),
                  _buildActividadTab(
                    context: context,
                    workers: workers,
                    byDay: byDay,
                    sortedDays: sortedDays,
                    maxVal: maxVal,
                  ),
                  _buildEquipoTab(
                    context: context,
                    teamList: teamList,
                  ),
                  _buildAlertasTab(
                    context: context,
                    alerts: alerts,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildResumenTab({
    required BuildContext context,
    required int totalWorkers,
    required List<WorkerLocation> workers,
    required int online,
    required int tracking,
    required int stale,
    required int periodNow,
    required int periodPrev,
    required int diff,
    required VoidCallback? onExport,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        Text(
          'Indicadores segun ultimo contacto en Supabase.',
          style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
        ),
        const SizedBox(height: 12),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 7, label: Text('7 dias')),
            ButtonSegment(value: 14, label: Text('14 dias')),
            ButtonSegment(value: 30, label: Text('30 dias')),
          ],
          selected: {_periodDays},
          onSelectionChanged: (s) {
            setState(() => _periodDays = s.first);
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _ReportStatCard(
                icon: Icons.groups_rounded,
                label: 'Personal',
                value: '$totalWorkers',
                color: const Color(0xFF1565C0),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ReportStatCard(
                icon: Icons.satellite_alt_rounded,
                label: 'En vivo',
                value: '$online',
                color: const Color(0xFF0F9D58),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _ReportStatCard(
                icon: Icons.location_searching_rounded,
                label: 'Seguimiento ON',
                value: '$tracking',
                color: AppColors.accentDeep,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ReportStatCard(
                icon: Icons.signal_cellular_off_rounded,
                label: 'Sin señal / off',
                value: '$stale',
                color: const Color(0xFFC62828),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.compare_arrows_rounded, color: AppColors.navy),
                    const SizedBox(width: 8),
                    Text(
                      'Contactos en el periodo',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Trabajadores cuyo ultimo contacto cae en los ultimos '
                  '$_periodDays dias vs los $_periodDays dias anteriores.',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _MiniKpi(
                        label: 'Ventana actual',
                        value: '$periodNow',
                      ),
                    ),
                    Expanded(
                      child: _MiniKpi(
                        label: 'Ventana anterior',
                        value: '$periodPrev',
                      ),
                    ),
                    Expanded(
                      child: _MiniKpi(
                        label: 'Diferencia',
                        value: diff >= 0 ? '+$diff' : '$diff',
                        highlight: diff != 0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (onExport != null)
          FilledButton.tonalIcon(
            onPressed: onExport,
            icon: const Icon(Icons.share_rounded),
            label: const Text('Exportar Excel (.xlsx)'),
          ),
      ],
    );
  }

  Widget _buildActividadTab({
    required BuildContext context,
    required List<WorkerLocation> workers,
    required Map<DateTime, int> byDay,
    required List<DateTime> sortedDays,
    required int maxVal,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 7, label: Text('7 dias')),
            ButtonSegment(value: 14, label: Text('14 dias')),
            ButtonSegment(value: 30, label: Text('30 dias')),
          ],
          selected: {_periodDays},
          onSelectionChanged: (s) {
            setState(() => _periodDays = s.first);
          },
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.calendar_view_week_rounded,
                      color: AppColors.navy,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Actividad por dia (ultimo contacto)',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Cada trabajador cuenta un solo dia: el de su ultima actualizacion.',
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 140,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: sortedDays.map((day) {
                      final count = byDay[day] ?? 0;
                      final h = maxVal == 0 ? 0.0 : (count / maxVal) * 110;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                '$count',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.navy,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: math.max(4, h),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      AppColors.accent.withValues(alpha: 0.35),
                                      AppColors.accent,
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${day.day}/${day.month}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Detalle por trabajador',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
              ),
        ),
        const SizedBox(height: 10),
        if (workers.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Aun no hay posiciones registradas.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
          )
        else
          ...workers.map((w) {
            final on = _isOnline(w);
            final d = w.updatedAt.toLocal();
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: InkWell(
                  onTap: () => _showWorkerSheet(w),
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: on
                          ? const Color(0xFFE7F8EE)
                          : const Color(0xFFF1F3F5),
                      child: Icon(
                        on ? Icons.near_me : Icons.person_off_outlined,
                        color: on
                            ? const Color(0xFF0F9D58)
                            : Colors.grey.shade600,
                      ),
                    ),
                    title: Text(
                      _displayWorkerName(w),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${w.email}\n'
                      'Ultimo contacto: ${d.day}/${d.month}/${d.year} '
                      '${d.hour.toString().padLeft(2, '0')}:'
                      '${d.minute.toString().padLeft(2, '0')}',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 12,
                      ),
                    ),
                    isThreeLine: true,
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        w.isTracking ? 'Seguimiento' : 'Detenido',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accentDeep,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildEquipoTab({
    required BuildContext context,
    required List<WorkerLocation> teamList,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        TextField(
          controller: _searchController,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Buscar por nombre, correo o telefono',
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Directorio del personal con ubicacion registrada.',
          style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
        ),
        const SizedBox(height: 12),
        if (teamList.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Sin resultados.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
          )
        else
          ...teamList.map((w) {
            final on = _isOnline(w);
            final phone = _phoneLine(w.userId);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  onTap: () => _showWorkerSheet(w),
                  leading: CircleAvatar(
                    backgroundColor: on
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFF1F3F5),
                    child: Icon(
                      Icons.two_wheeler_rounded,
                      color: on
                          ? const Color(0xFF2E7D32)
                          : Colors.grey.shade600,
                    ),
                  ),
                  title: Text(
                    _displayWorkerName(w),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${w.email}\n'
                    'Tel: ${phone.isNotEmpty ? phone : "No registrado"}',
                    style: TextStyle(
                      color: Colors.grey.shade700,
                      fontSize: 12,
                    ),
                  ),
                  isThreeLine: true,
                  trailing: phone.isNotEmpty
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Llamar',
                              onPressed: () async {
                                final ok = await launchPhoneDialer(phone);
                                if (!context.mounted) return;
                                if (!ok) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'No se pudo abrir el marcador',
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: Icon(
                                Icons.call_rounded,
                                color: AppColors.accentDeep,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.grey.shade500,
                            ),
                          ],
                        )
                      : Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.grey.shade500,
                        ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildAlertasTab({
    required BuildContext context,
    required List<WorkerLocation> alerts,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        Text(
          'Personal sin señal en vivo o con seguimiento detenido. '
          'Ideal para priorizar llamadas o revision en mapa.',
          style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
        ),
        const SizedBox(height: 16),
        if (alerts.isEmpty)
          Card(
            color: const Color(0xFFE8F5E9),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded,
                      color: Colors.green.shade800, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Todo en orden: no hay alertas con los criterios actuales.',
                      style: TextStyle(
                        color: Colors.grey.shade900,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ...alerts.map((w) {
            final on = _isOnline(w);
            final d = w.updatedAt.toLocal();
            final reason = !w.isTracking
                ? 'Seguimiento detenido'
                : (!on ? 'Sin señal en vivo (>60s)' : 'Revisar');
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                elevation: 0,
                color: const Color(0xFFFFF3E0),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.orange.shade200),
                ),
                child: InkWell(
                  onTap: () => _showWorkerSheet(w),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: Colors.orange.shade800),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _displayWorkerName(w),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                reason,
                                style: TextStyle(
                                  color: Colors.grey.shade800,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Ultimo contacto: ${d.day}/${d.month} '
                                '${d.hour.toString().padLeft(2, '0')}:'
                                '${d.minute.toString().padLeft(2, '0')}',
                                style: TextStyle(
                                  color: Colors.grey.shade700,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: widget.onOpenWorkerOnMap == null
                              ? null
                              : () => widget.onOpenWorkerOnMap!(w.userId),
                          child: const Text('Mapa'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildPlaceholder(
    BuildContext context, {
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off, size: 48, color: Colors.grey.shade600),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniKpi extends StatelessWidget {
  const _MiniKpi({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: highlight ? const Color(0xFF1565C0) : AppColors.navy,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportStatCard extends StatelessWidget {
  const _ReportStatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 10),
            Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade800,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: AppColors.navy,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

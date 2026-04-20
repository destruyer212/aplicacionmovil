import 'package:flutter/material.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/features/location/data/location_repository.dart';
import 'package:mobile/features/location/domain/operational_base.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Centro de control corporativo: identidad Fleet Control, datos de la instalacion y cierre de sesion.
class AdminCenterTab extends StatefulWidget {
  const AdminCenterTab({super.key, required this.username});

  final String username;

  @override
  State<AdminCenterTab> createState() => _AdminCenterTabState();
}

class _AdminCenterTabState extends State<AdminCenterTab> {
  final _locationRepository = LocationRepository();

  PackageInfo? _info;
  OperationalBase? _operationalBase;
  bool _operationalBaseLoading = true;
  String? _operationalBaseError;

  @override
  void initState() {
    super.initState();
    _loadInfo();
    _loadOperationalBase();
  }

  Future<void> _loadInfo() async {
    final i = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() => _info = i);
  }

  Future<void> _loadOperationalBase() async {
    setState(() {
      _operationalBaseLoading = true;
      _operationalBaseError = null;
    });
    try {
      final b = await _locationRepository.fetchOperationalBase();
      if (!mounted) return;
      setState(() {
        _operationalBase = b;
        _operationalBaseLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _operationalBaseError = e.toString();
        _operationalBaseLoading = false;
      });
    }
  }

  String _formatLocalDateTime(DateTime? utc) {
    if (utc == null) return '—';
    final l = utc.toLocal();
    final d = l.day.toString().padLeft(2, '0');
    final m = l.month.toString().padLeft(2, '0');
    final y = l.year;
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $hh:$mm';
  }

  /// Cambia solo el nombre; el punto y el radio siguen definidos en Operaciones.
  Future<void> _showEditOperationalBaseNameDialog(OperationalBase base) async {
    final controller = TextEditingController(text: base.name);
    try {
      final result = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('Nombre de la base'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'El centro del mapa y el radio no cambian; solo se actualiza '
                    'como se muestra el nombre en el mapa y en las alertas.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade700,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(
                      labelText: 'Nombre',
                      border: OutlineInputBorder(),
                    ),
                    textCapitalization: TextCapitalization.sentences,
                    autofocus: true,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () {
                  final t = controller.text.trim();
                  Navigator.pop(
                    dialogContext,
                    t.isEmpty ? 'Base operativa' : t,
                  );
                },
                child: const Text('Guardar'),
              ),
            ],
          );
        },
      );

      if (result == null || !mounted) return;

      try {
        await _locationRepository.upsertOperationalBase(
          name: result,
          enabled: base.enabled,
          latitude: base.latitude,
          longitude: base.longitude,
          radiusMeters: base.radiusMeters,
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar: $e')),
        );
        return;
      }

      if (!mounted) return;
      await _loadOperationalBase();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Nombre actualizado: $result'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _signOut() async {
    if (SupabaseService.canUseAuth) {
      await SupabaseService.client.auth.signOut();
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final version = _info == null
        ? '...'
        : '${_info!.version}+${_info!.buildNumber}';

    return RefreshIndicator(
      onRefresh: () async {
        await _loadOperationalBase();
        await _loadInfo();
      },
      color: AppColors.accent,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
        SliverAppBar.large(
          automaticallyImplyLeading: false,
          pinned: true,
          backgroundColor: AppColors.navy,
          foregroundColor: AppColors.onDark,
          expandedHeight: 132,
          flexibleSpace: FlexibleSpaceBar(
            titlePadding: const EdgeInsets.only(left: 16, bottom: 14),
            title: Text(
              'Centro de control',
              style: TextStyle(
                color: AppColors.onDark,
                fontWeight: FontWeight.w800,
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
            background: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.navy,
                    AppColors.navyLight,
                    Color(0xFF1A3A5C),
                  ],
                ),
              ),
              child: Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Opacity(
                    opacity: 0.35,
                    child: Icon(
                      Icons.apartment_rounded,
                      size: 88,
                      color: AppColors.onDark,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.all(20),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Card(
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fleet Control',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: AppColors.navy,
                              letterSpacing: -0.5,
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Plataforma interna de supervision de campo y ubicaciones.',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.flag_rounded,
                          color: Color(0xFF2E7D32),
                        ),
                        title: const Text('Base operativa'),
                        subtitle: const Text(
                          'Punto y radio guardados para alertas de entrada/salida',
                          style: TextStyle(fontSize: 12),
                        ),
                        trailing: IconButton(
                          tooltip: 'Actualizar',
                          onPressed: _operationalBaseLoading
                              ? null
                              : _loadOperationalBase,
                          icon: _operationalBaseLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded),
                        ),
                      ),
                      const Divider(height: 1),
                      if (_operationalBaseLoading)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Center(
                            child: CircularProgressIndicator(),
                          ),
                        )
                      else if (_operationalBaseError != null)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'No se pudo cargar: $_operationalBaseError',
                            style: TextStyle(color: Colors.red.shade800),
                          ),
                        )
                      else if (_operationalBase == null)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'Sin datos de base. Configurala en Operaciones '
                            '(boton verde del mapa).',
                          ),
                        )
                      else
                        _OperationalBaseSummary(
                          base: _operationalBase!,
                          formatDate: _formatLocalDateTime,
                          onEditNameOnly: () =>
                              _showEditOperationalBaseNameDialog(
                                _operationalBase!,
                              ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(
                        Icons.badge_outlined,
                        color: AppColors.navy,
                      ),
                      title: const Text('Administrador'),
                      subtitle: Text(
                        widget.username,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(
                        Icons.info_outline_rounded,
                        color: AppColors.navy,
                      ),
                      title: const Text('Version de la aplicacion'),
                      subtitle: Text(version),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        SupabaseService.canUseAuth
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_off_outlined,
                        color: AppColors.navy,
                      ),
                      title: const Text('Conexion Supabase'),
                      subtitle: Text(
                        SupabaseService.canUseAuth
                            ? 'Conectado'
                            : 'No configurado en este build',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Acciones',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.navy,
                    ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _signOut,
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Cerrar sesion'),
              ),
              const SizedBox(height: 12),
              Text(
                'El cierre de sesion te devuelve a la pantalla de acceso.',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
            ]),
          ),
        ),
      ],
      ),
    );
  }
}

class _OperationalBaseSummary extends StatelessWidget {
  const _OperationalBaseSummary({
    required this.base,
    required this.formatDate,
    required this.onEditNameOnly,
  });

  final OperationalBase base;
  final String Function(DateTime?) formatDate;
  final VoidCallback onEditNameOnly;

  @override
  Widget build(BuildContext context) {
    final hasPoint = base.latitude != null && base.longitude != null;
    final estado = base.isConfigured
        ? 'Activa (geocerca en uso)'
        : hasPoint
            ? 'Desactivada (coordenadas guardadas)'
            : 'Sin punto guardado';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _summaryRow('Estado', estado),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 132,
                  child: Text(
                    'Nombre',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade800,
                      fontSize: 13,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    base.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Editar solo el nombre',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEditNameOnly,
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 20,
                    color: Colors.blueGrey.shade700,
                  ),
                ),
              ],
            ),
          ),
          if (hasPoint) ...[
            _summaryRow(
              'Latitud',
              base.latitude!.toStringAsFixed(6),
            ),
            _summaryRow(
              'Longitud',
              base.longitude!.toStringAsFixed(6),
            ),
          ] else
            _summaryRow('Coordenadas', '— (configura en el mapa)'),
          _summaryRow(
            'Radio',
            '${base.radiusMeters.round()} m '
            '(diametro ~ ${(base.radiusMeters * 2).round()} m)',
          ),
          _summaryRow(
            'Ultima actualizacion',
            formatDate(base.updatedAt),
          ),
          const SizedBox(height: 8),
          Text(
            'En Operaciones veras el punto en el mapa: circulo y banderin '
            'azules si la base esta activa; grises si esta desactivada pero '
            'siguen guardadas las coordenadas.',
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey.shade700,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade800,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

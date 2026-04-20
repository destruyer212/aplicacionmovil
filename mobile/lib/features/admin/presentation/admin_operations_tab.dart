import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:mobile/core/services/local_notification_service.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/core/utils/phone_launcher.dart';
import 'package:mobile/features/admin/data/worker_admin_repository.dart';
import 'package:mobile/features/location/data/location_repository.dart';
import 'package:mobile/features/location/domain/operational_base.dart';
import 'package:mobile/features/location/domain/worker_location.dart';

/// Ancho minimo para mostrar lista lateral (tablet / landscape).
const double _kSidePanelBreakpoint = 720;

class AdminOperationsTab extends StatefulWidget {
  const AdminOperationsTab({
    super.key,
    required this.username,
    this.isActive = true,
    this.focusWorkerRequest,
  });

  final String username;
  final bool isActive;

  /// Al asignar un [user_id], en el siguiente frame con datos el mapa centrara ese marcador.
  final ValueNotifier<String?>? focusWorkerRequest;

  @override
  State<AdminOperationsTab> createState() => _AdminOperationsTabState();
}

class _AdminOperationsTabState extends State<AdminOperationsTab> {
  static const _sheetMinSize = 0.18;
  static const _sheetMaxSize = 0.84;
  static const _sheetInitialCompact = 0.31;
  static const _sheetInitialRegular = 0.28;

  final _locationRepository = LocationRepository();
  final _workerAdminRepository = WorkerAdminRepository();
  final MapController _mapController = MapController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  static const LatLng _defaultCenter = LatLng(-12.0464, -77.0428);
  List<WorkerLocation> _lastWorkers = [];
  List<WorkerLocation> _lastGoodWorkers = [];
  bool _didInitialFit = false;
  bool _didMapWarmUp = false;

  /// Evita encolar varios [addPostFrameCallback] si el stream emite muchas veces seguidas.
  bool _postFrameFitScheduled = false;

  /// Ultima lista pendiente de encuadrar (el post-frame usa esto, no datos obsoletos del closure).
  List<WorkerLocation> _workersPendingFit = [];
  final Map<String, bool> _lastOnlineByWorkerId = <String, bool>{};
  final Map<String, String> _firstNameByUserId = <String, String>{};
  final Map<String, String> _phoneByUserId = <String, String>{};
  bool _statusExpanded = false;
  int? _registeredWorkersCount;
  bool _loadingRegisteredWorkers = false;
  OperationalBase? _operationalBase;

  /// Vista previa en el mapa mientras se edita la base (nombre/radio) en el panel inferior.
  bool _basePreviewActive = false;
  LatLng? _basePreviewCenter;
  double? _basePreviewRadiusMeters;

  /// Panel de texto de la base (FAB compacto; al tocar se despliega).
  bool _operationalBaseStatusExpanded = false;

  bool _isOnline(WorkerLocation item) {
    final seconds = DateTime.now()
        .difference(item.updatedAt.toLocal())
        .inSeconds;
    return item.isTracking && seconds <= 60;
  }

  int _onlineCount(List<WorkerLocation> workers) => workers.where(_isOnline).length;

  Color _statusColor(bool online) {
    return online ? const Color(0xFF0F9D58) : const Color(0xFF9E9E9E);
  }

  Color _statusBackground(bool online) {
    return online ? const Color(0xFFE7F8EE) : const Color(0xFFF1F3F5);
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _displayWorkerName(WorkerLocation worker) {
    final fromProfile = _firstNameByUserId[worker.userId];
    if (fromProfile != null && fromProfile.isNotEmpty) return fromProfile;
    final fallback = worker.email.split('@').first.trim();
    if (fallback.isNotEmpty) return fallback;
    return 'Trabajador';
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
          await _locationRepository.fetchProfileFirstNamesByUserIds(missingIds);
      if (!mounted || names.isEmpty) return;
      setState(() {
        _firstNameByUserId.addAll(names);
      });
    } catch (_) {
      // Si profiles no esta disponible (RLS/esquema), mantenemos fallback por correo.
    }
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
          await _locationRepository.fetchProfilePhonesByUserIds(missingIds);
      if (!mounted || phones.isEmpty) return;
      setState(() {
        _phoneByUserId.addAll(phones);
      });
    } catch (_) {}
  }

  String _phoneLine(String userId) {
    final p = _phoneByUserId[userId];
    if (p != null && p.trim().isNotEmpty) return p.trim();
    return '';
  }

  void _handleDisconnectedNotifications(List<WorkerLocation> workers) {
    final currentIds = workers.map((w) => w.userId).toSet();

    for (final worker in workers) {
      final isOnlineNow = _isOnline(worker);
      final previous = _lastOnlineByWorkerId[worker.userId];
      if (previous == true && !isOnlineNow) {
        final workerLabel = _displayWorkerName(worker);
        LocalNotificationService.showWorkerDisconnected(
          workerLabel: workerLabel,
        );
      }
      _lastOnlineByWorkerId[worker.userId] = isOnlineNow;
    }

    _lastOnlineByWorkerId.removeWhere((workerId, _) => !currentIds.contains(workerId));
  }

  void _clearBasePreview() {
    if (!mounted) return;
    setState(() {
      _basePreviewActive = false;
      _basePreviewCenter = null;
      _basePreviewRadiusMeters = null;
    });
  }

  /// Ajusta zoom para que quepa el circulo de vista previa (aprox.).
  void _fitCameraToBasePreview() {
    if (_basePreviewCenter == null || _basePreviewRadiusMeters == null) return;
    final c = _basePreviewCenter!;
    final rM = _basePreviewRadiusMeters!;
    final latDelta = rM / 111320;
    final cosLat = math.cos(c.latitude * math.pi / 180);
    final lngDelta = cosLat.abs() < 1e-6 ? latDelta : latDelta / cosLat;
    final bounds = LatLngBounds(
      LatLng(c.latitude - latDelta, c.longitude - lngDelta),
      LatLng(c.latitude + latDelta, c.longitude + lngDelta),
    );
    try {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(56),
        ),
      );
    } catch (_) {
      _mapController.move(c, 14);
    }
  }

  Future<void> _loadOperationalBase() async {
    try {
      final base = await _locationRepository.fetchOperationalBase();
      if (!mounted) return;
      setState(() => _operationalBase = base);
    } catch (_) {
      if (!mounted) return;
      setState(() => _operationalBase = null);
    }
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
      // Si la funcion no esta disponible, mantenemos fallback por ubicaciones.
    } finally {
      _loadingRegisteredWorkers = false;
    }
  }

  EdgeInsets _mapFitPadding(BuildContext context, {required bool sidePanel}) {
    final mq = MediaQuery.of(context);
    final bottom = mq.padding.bottom + mq.viewPadding.bottom;
    final top = mq.padding.top;
    // En telefono dejamos margen para barra superior + panel inferior.
    if (!sidePanel) {
      return EdgeInsets.fromLTRB(
        32,
        top + 100,
        32,
        bottom + mq.size.height * 0.28,
      );
    }
    return EdgeInsets.fromLTRB(40, top + 88, 40, 32);
  }

  /// Zoom inicial: un poco más cercano para leer calles y POI en OSM.
  double _initialZoom({required bool compact, required bool hasWorkers}) {
    if (!hasWorkers) return compact ? 12 : 13;
    return compact ? 13 : 15;
  }

  void _fitAllMarkers(
    BuildContext context,
    List<WorkerLocation> workers, {
    required bool sidePanel,
  }) {
    if (workers.isEmpty) return;
    if (workers.length == 1) {
      final w = workers.first;
      // Zoom 15: mejor lectura de nombres de calles y establecimientos (teselas OSM).
      _mapController.move(LatLng(w.latitude, w.longitude), 15);
      return;
    }
    double minLat = workers.first.latitude;
    double maxLat = workers.first.latitude;
    double minLng = workers.first.longitude;
    double maxLng = workers.first.longitude;
    for (final w in workers) {
      minLat = minLat < w.latitude ? minLat : w.latitude;
      maxLat = maxLat > w.latitude ? maxLat : w.latitude;
      minLng = minLng < w.longitude ? minLng : w.longitude;
      maxLng = maxLng > w.longitude ? maxLng : w.longitude;
    }
    final bounds = LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: _mapFitPadding(context, sidePanel: sidePanel),
      ),
    );
  }

  void _refreshMapAfterFocus() {
    try {
      final camera = _mapController.camera;
      final center = camera.center;
      final zoom = camera.zoom;
      // Forzamos un micro-cambio de zoom para que FlutterMap vuelva a pedir tiles
      // aun cuando el centro/zoom final sea igual al actual.
      _mapController.move(center, zoom + 0.01);
      _mapController.move(center, zoom);
    } catch (_) {
      // Si el mapa aun no esta listo en este frame, evitamos romper la UI.
    }
  }

  void _focusTeamAndRefresh({
    required BuildContext context,
    required List<WorkerLocation> workers,
    required bool sidePanel,
  }) {
    _fitAllMarkers(context, workers, sidePanel: sidePanel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshMapAfterFocus();
    });
  }

  void _applyPendingMapFocus(
    List<WorkerLocation> workers,
  ) {
    final req = widget.focusWorkerRequest?.value;
    if (req == null || req.isEmpty) return;
    WorkerLocation? match;
    for (final w in workers) {
      if (w.userId == req) {
        match = w;
        break;
      }
    }
    if (match == null) return;
    final target = match;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.focusWorkerRequest?.value != req) return;
      try {
        _mapController.move(LatLng(target.latitude, target.longitude), 15);
        _refreshMapAfterFocus();
      } catch (_) {
        // Mapa aun no listo.
      }
      widget.focusWorkerRequest?.value = null;
    });
  }

  void _onSheetHandleDrag(
    DragUpdateDetails details,
    BuildContext context,
  ) {
    final delta = details.primaryDelta ?? 0;
    final height = MediaQuery.of(context).size.height;
    if (height <= 0) return;

    final normalized = delta / height;
    final next = (_sheetController.size - normalized).clamp(
      _sheetMinSize,
      _sheetMaxSize,
    );
    _sheetController.jumpTo(next);
  }

  /// Marcador en el centro de la geocerca (vista previa naranja o base guardada azul).
  List<Marker> _baseCenterMarkers({required bool compact}) {
    late final LatLng point;
    late final bool isPreview;
    late final String label;

    if (_basePreviewActive &&
        _basePreviewCenter != null &&
        _basePreviewRadiusMeters != null) {
      point = _basePreviewCenter!;
      isPreview = true;
      label = 'Vista previa';
    } else if (_operationalBase != null &&
        _operationalBase!.latitude != null &&
        _operationalBase!.longitude != null) {
      point = LatLng(
        _operationalBase!.latitude!,
        _operationalBase!.longitude!,
      );
      isPreview = false;
      final inactive = !_operationalBase!.enabled;
      label = inactive
          ? '${_operationalBase!.name} · desactivada'
          : _operationalBase!.name;
    } else {
      return const [];
    }

    final pinW = compact ? 46.0 : 54.0;
    final savedInactive =
        !isPreview &&
        _operationalBase != null &&
        _operationalBase!.latitude != null &&
        !_operationalBase!.enabled;
    return [
      Marker(
        key: ValueKey<String>(
          'base_center_${isPreview ? 'preview' : savedInactive ? 'off' : 'on'}',
        ),
        point: point,
        width: pinW + 36,
        height: pinW + 40,
        alignment: Alignment.bottomCenter,
        child: _BaseCenterPin(
          label: label,
          isPreview: isPreview,
          inactiveSaved: savedInactive,
          compact: compact,
        ),
      ),
    ];
  }

  List<Marker> _markers(List<WorkerLocation> workers, {required bool compact}) {
    final pinSize = compact ? 48.0 : 56.0;
    return workers.map((item) {
      final online = _isOnline(item);
      return Marker(
        key: ValueKey<String>(item.userId),
        point: LatLng(item.latitude, item.longitude),
        width: pinSize + 24,
        height: pinSize + 28,
        alignment: Alignment.bottomCenter,
        child: _MapPin(
          label: _displayWorkerName(item),
          online: online,
          compact: compact,
        ),
      );
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      _refreshRegisteredWorkersCount();
      _loadOperationalBase();
    }
  }

  @override
  void didUpdateWidget(covariant AdminOperationsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _refreshRegisteredWorkersCount();
      _loadOperationalBase();
    }
    if (!widget.isActive && oldWidget.isActive) {
      setState(() => _operationalBaseStatusExpanded = false);
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!SupabaseService.canUseAuth) {
      return Scaffold(
        backgroundColor: AppColors.surface,
        appBar: AppBar(title: const Text('Panel operaciones')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off,
                      size: 48,
                      color: Colors.grey.shade600,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Supabase no configurado',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Ejecuta con SUPABASE_URL y SUPABASE_PUBLISHABLE_KEY.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.navy,
      body: StreamBuilder<List<WorkerLocation>>(
        // Siempre suscrito: si se pausa al cambiar de pestaña, Realtime no recibe
        // actualizaciones y el mapa queda desactualizado hasta reiniciar la app.
        stream: _locationRepository.watchWorkerLocationsResilient(),
        builder: (context, snapshot) {
          final workersFromStream = snapshot.data ?? const <WorkerLocation>[];
          if (snapshot.hasData) {
            _lastGoodWorkers = List<WorkerLocation>.from(workersFromStream);
          }

          final workers = snapshot.hasData
              ? workersFromStream
              : List<WorkerLocation>.from(_lastGoodWorkers);
          // Solo mostramos banner si no hay datos para evitar "falsos errores"
          // transitorios de Realtime cuando la pantalla sigue actualizada.
          final hasRealtimeError = snapshot.hasError && workers.isEmpty;
          _loadProfileNames(workers);
          _loadProfilePhones(workers);
          _handleDisconnectedNotifications(workers);
          _applyPendingMapFocus(workers);

          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final useSidePanel = width >= _kSidePanelBreakpoint;
              final isCompactPhone = width < 400;

              final needInitialOrResizeFit =
                  snapshot.hasData &&
                  workers.isNotEmpty &&
                  (workers.length != _lastWorkers.length || !_didInitialFit);
              if (needInitialOrResizeFit) {
                _workersPendingFit = List<WorkerLocation>.from(workers);
                if (!_postFrameFitScheduled) {
                  _postFrameFitScheduled = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _postFrameFitScheduled = false;
                    if (!mounted) return;
                    final pending = _workersPendingFit;
                    if (pending.isEmpty) return;
                    _fitAllMarkers(context, pending, sidePanel: useSidePanel);
                    setState(() {
                      _lastWorkers = List<WorkerLocation>.from(pending);
                      _didInitialFit = true;
                    });
                  });
                }
              }

              final mapStack = Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: FlutterMap(
                        mapController: _mapController,
                        options: MapOptions(
                          initialCenter: workers.isEmpty
                              ? _defaultCenter
                              : LatLng(
                                  workers.first.latitude,
                                  workers.first.longitude,
                                ),
                          initialZoom: _initialZoom(
                            compact: isCompactPhone,
                            hasWorkers: workers.isNotEmpty,
                          ),
                          minZoom: 3,
                          maxZoom: 19,
                          interactionOptions: const InteractionOptions(
                            flags: InteractiveFlag.all,
                          ),
                        ),
                        children: [
                          TileLayer(
                            // Estilo estándar OSM: más nombres de comercios, edificios y POI
                            // que CARTO Voyager (mejor para orientarse junto a los trabajadores).
                            urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'mobile',
                            maxNativeZoom: 19,
                            keepBuffer: 1,
                            panBuffer: 0,
                            retinaMode: false,
                            tileDisplay: const TileDisplay.instantaneous(),
                          ),
                          SimpleAttributionWidget(
                            source: const Text(
                              '© OpenStreetMap contributors',
                            ),
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.85,
                            ),
                            alignment: Alignment.bottomRight,
                          ),
                          if (_basePreviewActive &&
                              _basePreviewCenter != null &&
                              _basePreviewRadiusMeters != null)
                            CircleLayer(
                              circles: [
                                CircleMarker(
                                  point: _basePreviewCenter!,
                                  radius: _basePreviewRadiusMeters!,
                                  useRadiusInMeter: true,
                                  color: const Color(0x40FF9800),
                                  borderStrokeWidth: 2.5,
                                  borderColor: const Color(0xFFFF9800),
                                ),
                              ],
                            )
                          else if (_operationalBase != null &&
                              _operationalBase!.latitude != null &&
                              _operationalBase!.longitude != null &&
                              _operationalBase!.isConfigured)
                            CircleLayer(
                              circles: [
                                CircleMarker(
                                  point: LatLng(
                                    _operationalBase!.latitude!,
                                    _operationalBase!.longitude!,
                                  ),
                                  radius: _operationalBase!.radiusMeters,
                                  useRadiusInMeter: true,
                                  color: const Color(0x331A73E8),
                                  borderStrokeWidth: 2,
                                  borderColor: const Color(0xFF1A73E8),
                                ),
                              ],
                            )
                          else if (_operationalBase != null &&
                              _operationalBase!.latitude != null &&
                              _operationalBase!.longitude != null &&
                              !_operationalBase!.enabled)
                            CircleLayer(
                              circles: [
                                CircleMarker(
                                  point: LatLng(
                                    _operationalBase!.latitude!,
                                    _operationalBase!.longitude!,
                                  ),
                                  radius: _operationalBase!.radiusMeters,
                                  useRadiusInMeter: true,
                                  color: const Color(0x339E9E9E),
                                  borderStrokeWidth: 2,
                                  borderColor: const Color(0xFF757575),
                                ),
                              ],
                            ),
                          MarkerLayer(
                            markers: [
                              ..._markers(workers, compact: isCompactPhone),
                              ..._baseCenterMarkers(compact: isCompactPhone),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  _buildTopBar(
                    context: context,
                    isCompactPhone: isCompactPhone,
                  ),
                  _buildFloatingMapButtons(
                    context: context,
                    workers: workers,
                    useSidePanel: useSidePanel,
                  ),
                  _buildTopRightStatus(
                    workers: workers,
                  ),
                  if (_operationalBase != null)
                    _buildOperationalBaseBanner(),
                  if (hasRealtimeError)
                    const _RealtimeIssueBanner(
                      message:
                          'Conexion inestable con tiempo real. Reintentando...',
                    ),
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData)
                    const Positioned.fill(
                      child: ColoredBox(
                        color: Color(0x660A1628),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: AppColors.accent,
                          ),
                        ),
                      ),
                    ),
                ],
              );

              if (!_didMapWarmUp) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || _didMapWarmUp) return;
                  _didMapWarmUp = true;
                  _refreshMapAfterFocus();
                });
              }

              if (useSidePanel) {
                final panelW = math.min(420.0, width * 0.38);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: mapStack),
                    Semantics(
                      label: 'Lista de personal y estado en tiempo real',
                      child: SizedBox(
                        width: panelW,
                        child: _buildListPanel(
                          context: context,
                          workers: workers,
                          totalWorkers: _registeredWorkersCount ?? workers.length,
                          scrollController: null,
                          useSidePanel: true,
                        ),
                      ),
                    ),
                  ],
                );
              }

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(child: mapStack),
                  DraggableScrollableSheet(
                    controller: _sheetController,
                    initialChildSize: isCompactPhone
                        ? _sheetInitialCompact
                        : _sheetInitialRegular,
                    minChildSize: _sheetMinSize,
                    maxChildSize: _sheetMaxSize,
                    snap: true,
                    // Incluir 0.27 en pantallas estrechas: si no coincide con snap, el panel “salta” y parecen toques fantasmas.
                    snapSizes: isCompactPhone
                        ? [_sheetInitialRegular, _sheetInitialCompact, 0.45, 0.68]
                        : [_sheetInitialRegular, 0.45, 0.68],
                    builder: (context, scrollController) {
                      return SafeArea(
                        top: false,
                        child: _buildListPanel(
                          context: context,
                          workers: workers,
                          totalWorkers: _registeredWorkersCount ?? workers.length,
                          scrollController: scrollController,
                          useSidePanel: false,
                          onHandleDragUpdate: (d) => _onSheetHandleDrag(d, context),
                        ),
                      );
                    },
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildTopBar({
    required BuildContext context,
    required bool isCompactPhone,
  }) {
    return const SizedBox.shrink();
  }

  Widget _buildFloatingMapButtons({
    required BuildContext context,
    required List<WorkerLocation> workers,
    required bool useSidePanel,
  }) {
    final mq = MediaQuery.of(context);
    final bottomInset = mq.padding.bottom + mq.viewPadding.bottom;
    final bottomOffset = useSidePanel ? 24.0 : (bottomInset + mq.size.height * 0.31);

    return Positioned(
      right: 16,
      bottom: bottomOffset,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Semantics(
              button: true,
              label: 'Definir base operativa en el mapa',
              child: FloatingActionButton.small(
                heroTag: 'operational_base_fab',
                backgroundColor: const Color(0xFF2E7D32),
                foregroundColor: Colors.white,
                elevation: 8,
                onPressed: () => _showOperationalBaseEditor(context),
                child: const Icon(Icons.warehouse_rounded),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: 'Centrar mapa en todo el equipo',
              child: FloatingActionButton.small(
                heroTag: 'map_focus_fab',
                backgroundColor: const Color(0xFF1A73E8),
                foregroundColor: Colors.white,
                elevation: 8,
                onPressed: workers.isEmpty
                    ? null
                    : () => _focusTeamAndRefresh(
                          context: context,
                          workers: workers,
                          sidePanel: useSidePanel,
                        ),
                child: const Icon(Icons.my_location_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showOperationalBaseEditor(BuildContext context) async {
    final current = _operationalBase;
    LatLng center;
    try {
      center = _mapController.camera.center;
    } catch (_) {
      center = _defaultCenter;
    }
    final initialRadius = (current?.radiusMeters ?? 150).clamp(50.0, 2000.0);

    setState(() {
      _basePreviewActive = true;
      _basePreviewCenter = center;
      _basePreviewRadiusMeters = initialRadius;
    });

    final nameController = TextEditingController(
      text: current?.name ?? 'Base operativa',
    );
    var radius = initialRadius;
    var enabled = current?.enabled ?? false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
            ),
            child: StatefulBuilder(
              builder: (ctx, setSheetState) {
                final theme = Theme.of(ctx);
                final diamM = (radius * 2).round();
                final diamKm = radius * 2 / 1000;

                return Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(16),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 12,
                        offset: const Offset(0, -2),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.outlineVariant,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          Text(
                            'Base operativa',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'El circulo naranja muestra la cobertura aproximada. '
                            'Pan y zoom en el mapa, luego pulsa «Usar centro del mapa» '
                            'si moviste la vista.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: nameController,
                            decoration: const InputDecoration(
                              labelText: 'Nombre de la base',
                              border: OutlineInputBorder(),
                            ),
                            textCapitalization: TextCapitalization.sentences,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    try {
                                      final c = _mapController.camera.center;
                                      setState(() => _basePreviewCenter = c);
                                    } catch (_) {}
                                  },
                                  icon: const Icon(Icons.center_focus_strong, size: 18),
                                  label: const Text('Usar centro del mapa'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filledTonal(
                                tooltip: 'Encuadrar cobertura en el mapa',
                                onPressed: _fitCameraToBasePreview,
                                icon: const Icon(Icons.fit_screen),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Activar geocerca',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              Switch(
                                value: enabled,
                                onChanged: (v) =>
                                    setSheetState(() => enabled = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Radio: ${radius.round()} m  ·  diametro ~ $diamM m '
                            '(${diamKm.toStringAsFixed(2)} km)',
                            style: theme.textTheme.bodySmall,
                          ),
                          Slider(
                            min: 50,
                            max: 2000,
                            divisions: 39,
                            label: '${radius.round()} m',
                            value: radius,
                            onChanged: (v) {
                              setSheetState(() => radius = v);
                              setState(() => _basePreviewRadiusMeters = v);
                            },
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(sheetContext).pop(),
                                child: const Text('Cancelar'),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () async {
                                  final name = nameController.text.trim().isEmpty
                                      ? 'Base operativa'
                                      : nameController.text.trim();
                                  try {
                                    await _locationRepository.upsertOperationalBase(
                                      name: name,
                                      enabled: false,
                                      latitude: current?.latitude,
                                      longitude: current?.longitude,
                                      radiusMeters: radius,
                                    );
                                  } catch (e) {
                                    if (!sheetContext.mounted) return;
                                    ScaffoldMessenger.of(sheetContext).showSnackBar(
                                      SnackBar(
                                        content: Text('No se pudo guardar: $e'),
                                      ),
                                    );
                                    return;
                                  }
                                  if (!mounted || !sheetContext.mounted) return;
                                  Navigator.of(sheetContext).pop();
                                  await _loadOperationalBase();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: const Text(
                                        'Base desactivada. Los datos siguen en '
                                        'Centro › Base operativa.',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                      backgroundColor: const Color(0xFF6D4C00),
                                    ),
                                  );
                                },
                                child: const Text('Desactivar'),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () async {
                                  final name = nameController.text.trim().isEmpty
                                      ? 'Base operativa'
                                      : nameController.text.trim();
                                  LatLng cam;
                                  try {
                                    cam = _mapController.camera.center;
                                  } catch (_) {
                                    cam = _defaultCenter;
                                  }
                                  final centerLatLng =
                                      _basePreviewCenter ?? cam;
                                  try {
                                    await _locationRepository.upsertOperationalBase(
                                      name: name,
                                      enabled: enabled,
                                      latitude: enabled
                                          ? centerLatLng.latitude
                                          : (current?.latitude ??
                                              centerLatLng.latitude),
                                      longitude: enabled
                                          ? centerLatLng.longitude
                                          : (current?.longitude ??
                                              centerLatLng.longitude),
                                      radiusMeters: radius,
                                    );
                                  } catch (e) {
                                    if (!sheetContext.mounted) return;
                                    ScaffoldMessenger.of(sheetContext).showSnackBar(
                                      SnackBar(
                                        content: Text('No se pudo guardar: $e'),
                                      ),
                                    );
                                    return;
                                  }
                                  if (!mounted || !sheetContext.mounted) return;
                                  Navigator.of(sheetContext).pop();
                                  await _loadOperationalBase();
                                  if (!context.mounted) return;
                                  final msg = enabled
                                      ? 'Base operativa guardada. El circulo azul y '
                                          'el banderin en el mapa confirman el area.'
                                      : 'Cambios guardados (geocerca desactivada). '
                                          'Revisa el punto en Centro.';
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(msg),
                                      behavior: SnackBarBehavior.floating,
                                      backgroundColor: const Color(0xFF2E7D32),
                                    ),
                                  );
                                },
                                child: const Text('Guardar'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
    } finally {
      nameController.dispose();
      _clearBasePreview();
    }
  }

  /// Estado de la base: FAB compacto; al pulsar se despliega el detalle (ahorra espacio en el mapa).
  Widget _buildOperationalBaseBanner() {
    final base = _operationalBase!;
    final hasPoint =
        base.latitude != null && base.longitude != null;
    late final Color bg;
    late final Color fg;
    late final Color fabBg;
    late final IconData icon;
    late final String title;
    late final String subtitle;

    if (base.isConfigured) {
      bg = const Color(0xFFE8F5E9);
      fabBg = const Color(0xFF2E7D32);
      fg = const Color(0xFF1B5E20);
      icon = Icons.flag_rounded;
      title = 'Base operativa guardada';
      subtitle =
          '${base.name} · radio ${base.radiusMeters.round()} m · activa';
    } else if (hasPoint) {
      bg = const Color(0xFFFFF8E1);
      fabBg = const Color(0xFFF57C00);
      fg = const Color(0xFF6D4C00);
      icon = Icons.flag_outlined;
      title = 'Base guardada (desactivada)';
      subtitle =
          '${base.name} · ${base.radiusMeters.round()} m · punto guardado';
    } else {
      bg = const Color(0xFFECEFF1);
      fabBg = const Color(0xFF546E7A);
      fg = const Color(0xFF455A64);
      icon = Icons.map_outlined;
      title = 'Sin punto guardado';
      subtitle =
          'Pulsa el boton verde del mapa para elegir centro y guardar';
    }

    return Positioned(
      left: 8,
      top: 6,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = math.min(
              320.0,
              MediaQuery.sizeOf(context).width - 120,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSize(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: _operationalBaseStatusExpanded
                      ? ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxW),
                          child: Material(
                            color: bg,
                            elevation: 6,
                            shadowColor: Colors.black38,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 6, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(icon, color: fg, size: 20),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          title,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: fg,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        ),
                                        tooltip: 'Ocultar',
                                        onPressed: () => setState(
                                          () => _operationalBaseStatusExpanded =
                                              false,
                                        ),
                                        icon: Icon(
                                          Icons.expand_less_rounded,
                                          color: fg,
                                          size: 22,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 28),
                                    child: Text(
                                      subtitle,
                                      style: TextStyle(
                                        color: fg.withValues(alpha: 0.92),
                                        fontSize: 11.5,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : const SizedBox(width: 0, height: 0),
                ),
                if (_operationalBaseStatusExpanded)
                  const SizedBox(height: 8),
                Semantics(
                  button: true,
                  label: _operationalBaseStatusExpanded
                      ? 'Ocultar estado de la base operativa'
                      : 'Ver estado de la base operativa',
                  child: FloatingActionButton.small(
                    heroTag: 'base_status_toggle_fab',
                    backgroundColor: fabBg,
                    foregroundColor: Colors.white,
                    elevation: 6,
                    onPressed: () => setState(
                      () => _operationalBaseStatusExpanded =
                          !_operationalBaseStatusExpanded,
                    ),
                    child: Icon(icon, size: 22),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopRightStatus({
    required List<WorkerLocation> workers,
  }) {
    return Positioned(
      right: 12,
      top: 10,
      child: SafeArea(
        bottom: false,
        child: _FloatingStatusSummary(
          onlineCount: _onlineCount(workers),
          offlineCount: workers.length - _onlineCount(workers),
          expanded: _statusExpanded,
          onTap: () {
            setState(() {
              _statusExpanded = !_statusExpanded;
            });
          },
        ),
      ),
    );
  }

  Widget _buildListPanel({
    required BuildContext context,
    required List<WorkerLocation> workers,
    required int totalWorkers,
    required ScrollController? scrollController,
    required bool useSidePanel,
    ValueChanged<DragUpdateDetails>? onHandleDragUpdate,
  }) {
    final padH = useSidePanel ? 16.0 : 16.0;
    final sortedWorkers = List<WorkerLocation>.from(workers)
      ..sort((a, b) {
        final aOnline = _isOnline(a);
        final bOnline = _isOnline(b);
        if (aOnline != bOnline) return aOnline ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    final onlineCount = _onlineCount(workers);
    final offlineCount = workers.length - onlineCount;

    return Material(
      color: Colors.white,
      elevation: useSidePanel ? 8 : 18,
      shadowColor: Colors.black38,
      borderRadius: useSidePanel
          ? const BorderRadius.horizontal(left: Radius.circular(20))
          : const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Area de agarre amplia (accesible en dedo)
          if (!useSidePanel) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: onHandleDragUpdate,
              child: Semantics(
                label:
                    'Panel arrastrable, desliza hacia arriba para ver mas personal',
                child: Container(
                  height: 42,
                  width: double.infinity,
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 54,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade400,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ] else
            const SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.fromLTRB(padH + 2, 6, padH + 2, 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF7FAFF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x1A0A1628)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.two_wheeler_rounded,
                    color: AppColors.accentDeep,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Ruta',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppColors.navy,
                        ),
                  ),
                  const Spacer(),
                  _TinyCounter(
                    label: '$onlineCount vivo',
                    color: const Color(0xFF0F9D58),
                    background: const Color(0xFFE7F8EE),
                  ),
                  const SizedBox(width: 6),
                  _TinyCounter(
                    label: '$offlineCount off',
                    color: const Color(0xFF6B7280),
                    background: const Color(0xFFF1F3F5),
                  ),
                  const SizedBox(width: 6),
                  _TinyCounter(
                    label: '$totalWorkers',
                    color: AppColors.accentDeep,
                    background: AppColors.accent.withValues(alpha: 0.18),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: sortedWorkers.isEmpty
                ? ListView(
                    controller: scrollController,
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.all(24),
                    children: [
                      Icon(Icons.radar, size: 56, color: Colors.grey.shade400),
                      const SizedBox(height: 16),
                      Text(
                        'Sin posiciones aun',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: Colors.grey.shade700),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Cuando un trabajador active seguimiento, aparecera aqui y en el mapa.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 14,
                          height: 1.35,
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(padH, 0, padH, 20),
                    physics: const ClampingScrollPhysics(),
                    itemCount: sortedWorkers.length,
                    separatorBuilder: (_, index) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = sortedWorkers[index];
                      final online = _isOnline(item);
                      final phoneLine = _phoneLine(item.userId);
                      return Semantics(
                        button: true,
                        label:
                            '${item.email}${phoneLine.isNotEmpty ? ", telefono $phoneLine" : ""}, ${online ? "en vivo" : "sin senal reciente"}, toca para centrar en mapa',
                        child: Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          elevation: 2,
                          shadowColor: Colors.black12,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              _mapController.move(
                                LatLng(item.latitude, item.longitude),
                                15,
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CircleAvatar(
                                    radius: 24,
                                    backgroundColor: _statusBackground(online),
                                    child: Icon(
                                      online
                                          ? Icons.two_wheeler_rounded
                                          : Icons.moped_outlined,
                                      color: _statusColor(online),
                                      size: 26,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _displayWorkerName(item),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                            height: 1.2,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.email,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.grey.shade600,
                                            height: 1.2,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Icon(
                                              Icons.phone_rounded,
                                              size: 14,
                                              color: Colors.grey.shade600,
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                phoneLine.isNotEmpty
                                                    ? phoneLine
                                                    : 'Telefono no registrado',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: phoneLine.isNotEmpty
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  color: phoneLine.isNotEmpty
                                                      ? AppColors.navy
                                                      : Colors.grey.shade500,
                                                  height: 1.25,
                                                ),
                                              ),
                                            ),
                                            if (phoneLine.isNotEmpty)
                                              IconButton(
                                                tooltip: 'Llamar',
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 36,
                                                  minHeight: 36,
                                                ),
                                                onPressed: () async {
                                                  final ok = await launchPhoneDialer(
                                                    phoneLine,
                                                  );
                                                  if (!context.mounted) return;
                                                  if (!ok) {
                                                    ScaffoldMessenger.of(context)
                                                        .showSnackBar(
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
                                                  size: 20,
                                                  color: AppColors.accentDeep,
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            Container(
                                              width: 8,
                                              height: 8,
                                              decoration: BoxDecoration(
                                                color: _statusColor(online),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              online
                                                  ? 'Conexion estable'
                                                  : 'Sin reporte reciente',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: _statusColor(online),
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${item.latitude.toStringAsFixed(5)}, ${item.longitude.toStringAsFixed(5)}',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: Colors.grey.shade800,
                                            height: 1.25,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Actualizado: ${_formatDate(item.updatedAt)}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.grey.shade600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _statusBackground(online),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      online ? 'VIVO' : 'OFF',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: _statusColor(online),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _FloatingStatusSummary extends StatelessWidget {
  const _FloatingStatusSummary({
    required this.onlineCount,
    required this.offlineCount,
    required this.expanded,
    required this.onTap,
  });

  final int onlineCount;
  final int offlineCount;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? 10 : 8,
          vertical: expanded ? 8 : 6,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: expanded ? 0.92 : 0.78),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [
            BoxShadow(
              color: Color(0x29000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: expanded
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MetricChip(
                    icon: Icons.radio_button_checked_rounded,
                    label: '$onlineCount en vivo',
                    background: const Color(0xFFE7F8EE),
                    foreground: const Color(0xFF0F9D58),
                  ),
                  const SizedBox(width: 8),
                  _MetricChip(
                    icon: Icons.pause_circle_outline_rounded,
                    label: '$offlineCount sin senal',
                    background: const Color(0xFFF1F3F5),
                    foreground: const Color(0xFF6B7280),
                  ),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MiniMetricDot(
                    icon: Icons.radio_button_checked_rounded,
                    value: onlineCount,
                    color: const Color(0xFF0F9D58),
                    background: const Color(0xFFE7F8EE),
                  ),
                  const SizedBox(width: 6),
                  _MiniMetricDot(
                    icon: Icons.pause_circle_outline_rounded,
                    value: offlineCount,
                    color: const Color(0xFF6B7280),
                    background: const Color(0xFFF1F3F5),
                  ),
                ],
              ),
      ),
    );
  }
}

class _MiniMetricDot extends StatelessWidget {
  const _MiniMetricDot({
    required this.icon,
    required this.value,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final int value;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            '$value',
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _TinyCounter extends StatelessWidget {
  const _TinyCounter({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: foreground),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _BaseCenterPin extends StatelessWidget {
  const _BaseCenterPin({
    required this.label,
    required this.isPreview,
    required this.compact,
    this.inactiveSaved = false,
  });

  final String label;
  final bool isPreview;
  final bool compact;

  /// Base guardada pero geocerca desactivada (gris, distinto del azul activo).
  final bool inactiveSaved;

  @override
  Widget build(BuildContext context) {
    final Color ring;
    final Color iconBg;
    if (isPreview) {
      ring = const Color(0xFFFF9800);
      iconBg = const Color(0xFFFFF3E0);
    } else if (inactiveSaved) {
      ring = const Color(0xFF757575);
      iconBg = const Color(0xFFEEEEEE);
    } else {
      ring = const Color(0xFF1A73E8);
      iconBg = const Color(0xFFE8F0FE);
    }
    final labelSize = compact ? 10.5 : 11.5;
    final dot = compact ? 40.0 : 46.0;
    final iconS = compact ? 22.0 : 26.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.navy,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ring.withValues(alpha: 0.85), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.warehouse_rounded,
                size: compact ? 14 : 15,
                color: ring,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: labelSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Container(
          width: dot,
          height: dot,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: iconBg,
            boxShadow: [
              BoxShadow(
                color: ring.withValues(alpha: 0.55),
                blurRadius: 12,
                spreadRadius: 1,
              ),
            ],
            border: Border.all(color: ring, width: 3),
          ),
          child: Icon(
            Icons.place_rounded,
            color: ring,
            size: iconS,
          ),
        ),
      ],
    );
  }
}

class _MapPin extends StatelessWidget {
  const _MapPin({
    required this.label,
    required this.online,
    required this.compact,
  });

  final String label;
  final bool online;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ring = online ? AppColors.accent : Colors.grey;
    final labelSize = compact ? 11.0 : 12.0;
    final dot = compact ? 38.0 : 44.0;
    final iconS = compact ? 24.0 : 28.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.navy,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: labelSize,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Container(
          width: dot,
          height: dot,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: ring.withValues(alpha: 0.55),
                blurRadius: 12,
                spreadRadius: 1,
              ),
            ],
            border: Border.all(color: ring, width: 3),
          ),
          child: Icon(
            Icons.two_wheeler_rounded,
            color: online ? AppColors.accentDeep : Colors.grey.shade600,
            size: iconS,
          ),
        ),
      ],
    );
  }
}

class _RealtimeIssueBanner extends StatelessWidget {
  const _RealtimeIssueBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 12,
      right: 12,
      top: 104,
      child: SafeArea(
        child: Material(
          color: const Color(0xFFFDF3D8),
          elevation: 8,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.wifi_off_rounded, color: Color(0xFF8A6118)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: Color(0xFF6B4D14),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

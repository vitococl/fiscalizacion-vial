import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../domain/models/hazard_category.dart';
import '../../../../domain/models/hazard_models.dart';
import '../../../../domain/models/pin_color_group.dart';
import '../../../core/widgets/hazard_pin_widget.dart';
import '../../settings/views/settings_sheet.dart';
import '../view_models/hazards_view_model.dart';
import 'hazard_detail_card.dart';
import 'hazards_list_sheet.dart';
import 'verification_sheet.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.viewModel});

  final HazardsViewModel viewModel;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();
  bool _mapReady = false;
  bool _showFiltersPanel = true;

  @override
  void initState() {
    super.initState();
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _mapController.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (_mapReady &&
        widget.viewModel.needsInitialCameraFit &&
        widget.viewModel.operationalBounds != null) {
      widget.viewModel.markInitialCameraFitDone();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitOperationalPolygon();
      });
    }
  }

  void _fitOperationalPolygon() {
    final bounds = widget.viewModel.operationalBounds;
    if (bounds == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Aún no hay coordenadas cargadas para ajustar el polígono.',
          ),
        ),
      );
      return;
    }

    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(36, 150, 56, 120),
        maxZoom: 16.5,
      ),
    );
  }

  void _zoomToHazard(MapHazardItem item, {double targetZoom = 18.0}) {
    widget.viewModel.selectItem(item);
    _mapController.move(item.position, targetZoom);
  }

  void _stepZoom(double delta) {
    final camera = _mapController.camera;
    final nextZoom = (camera.zoom + delta).clamp(3.0, 19.5);
    _mapController.move(camera.center, nextZoom);
  }

  Future<void> _openVerificationSheet(MapHazardItem item) async {
    final result = await showModalBottomSheet<VerificationSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => VerificationSheet(
        item: item,
        defaultVehicleId: widget.viewModel.settings?.vehicleId ?? 'MOVIL-01',
      ),
    );

    if (result == null || !mounted) return;

    await widget.viewModel.submitVerification(
      target: item,
      status: result.status,
      severity: result.severity,
      notes: result.notes,
      vehicleId: result.vehicleId,
      photoBase64: result.photoBase64,
    );

    if (!mounted) return;
    final msg = switch (result.status) {
      VerificationStatus.existing =>
        'Verificado como Existente (Pin Verde) en el feed del Partner.',
      VerificationStatus.discarded => 'Marcado como Descartado (Pin Morado · ocultará reportes iguales por 24 h).',
      VerificationStatus.resolved =>
        'Peligro marcado como Reparado / Resuelto.',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openSettingsSheet() async {
    final current = widget.viewModel.settings;
    if (current == null) return;

    final updated = await showModalBottomSheet<AppFeedSettings>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => SettingsSheet(
        currentSettings: current,
        isPartnerOnline: widget.viewModel.isPartnerBackendOnline,
        pendingOfflineCount: widget.viewModel.pendingOfflineCount,
      ),
    );

    if (updated != null && mounted) {
      await widget.viewModel.saveNewSettings(updated);
    }
  }

  Future<void> _openListSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => HazardsListSheet(
        items: widget.viewModel.filteredItems,
        onSelectHazard: (item) => _zoomToHazard(item, targetZoom: 17.8),
      ),
    );
  }

  String _formatUpdateClock(DateTime? dt) {
    if (dt == null) return '--:--';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        final orderedItems = vm.mapOrderedFilteredItems;
        final showPoly = vm.settings?.showPolygonOutline ?? true;
        final polyPts = vm.polygonPoints;

        return Scaffold(
          body: Stack(
            children: [
              // 1. Mapa base oficial Waze con norte siempre arriba (sin rotación)
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: const LatLng(
                    -33.4650,
                    -70.7300,
                  ), // Santiago poniente por defecto hasta primer fit
                  initialZoom: 12.0,
                  minZoom: 3.0,
                  maxZoom: 19.5,
                  initialRotation: 0.0,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                  onMapReady: () {
                    _mapReady = true;
                    _onViewModelChanged();
                  },
                  onTap: (_, _) => vm.selectItem(null),
                ),
                children: [
                  TileLayer(
                    urlTemplate: vm.tileUrlTemplate,
                    subdomains: const ['1', '2', '3', '4'],
                    maxNativeZoom: 18,
                    userAgentPackageName:
                        'cl.partner.fiscalizacion.waze_fiscalizacion',
                  ),
                  if (showPoly && polyPts.length >= 3)
                    PolygonLayer(
                      polygons: [
                        Polygon(
                          points: polyPts,
                          color: const Color(0xFF0288D1)
                              .withValues(alpha: 0.08),
                          borderColor: const Color(0xFF01579B)
                              .withValues(alpha: 0.65),
                          borderStrokeWidth: 2.2,
                          pattern: StrokePattern.dashed(
                            segments: const [10, 6],
                          ),
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      for (final item in orderedItems)
                        Marker(
                          key: ValueKey(item.id),
                          point: item.position,
                          width: 46,
                          height: 54,
                          alignment: Alignment.topCenter,
                          child: HazardPinWidget(
                            item: item,
                            isSelected: vm.selectedItem?.id == item.id,
                            onTap: () => _zoomToHazard(
                              item,
                              targetZoom: _mapController.camera.zoom < 16.0
                                  ? 17.0
                                  : _mapController.camera.zoom,
                            ),
                          ),
                        ),
                    ],
                  ),
                  RichAttributionWidget(
                    alignment: AttributionAlignment.bottomLeft,
                    attributions: [
                      TextSourceAttribution(
                        'Waze Live Map',
                        onTap: () => launchUrl(
                          Uri.parse('https://www.waze.com/livemap'),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // 2. Barra superior de estado y paneles de filtrado por color y peligro
              SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(16),
                        color: Colors.white.withValues(alpha: 0.96),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.shield_rounded,
                                color: Color(0xFF0277BD),
                                size: 22,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Fiscalización Vial · ${orderedItems.length} visibles',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    Text(
                                      vm.isWazeStale
                                          ? 'Datos sin actualizar · última lectura ${_formatUpdateClock(vm.lastSuccessfulUpdate)}'
                                          : 'En vivo · act. ${_formatUpdateClock(vm.lastSuccessfulUpdate)} · ${vm.settings?.vehicleId ?? "MOVIL"}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: vm.isWazeStale
                                            ? const Color(0xFFD84315)
                                            : Colors.grey.shade700,
                                        fontWeight: vm.isWazeStale
                                            ? FontWeight.w700
                                            : FontWeight.normal,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: _showFiltersPanel
                                    ? 'Ocultar filtros'
                                    : 'Mostrar filtros',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => setState(
                                  () => _showFiltersPanel = !_showFiltersPanel,
                                ),
                                icon: Icon(
                                  _showFiltersPanel
                                      ? Icons.filter_alt_off_rounded
                                      : Icons.filter_alt_rounded,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Actualizar ahora',
                                visualDensity: VisualDensity.compact,
                                onPressed: vm.isRefreshing
                                    ? null
                                    : () => vm.refreshFeeds(),
                                icon: vm.isRefreshing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                        ),
                                      )
                                    : const Icon(Icons.refresh_rounded),
                              ),
                              IconButton(
                                tooltip: 'Configurar feeds',
                                visualDensity: VisualDensity.compact,
                                onPressed: _openSettingsSheet,
                                icon: const Icon(Icons.settings_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (vm.isWazeStale && vm.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 2,
                        ),
                        child: Material(
                          color: const Color(0xFFFFF3E0),
                          borderRadius: BorderRadius.circular(10),
                          elevation: 2,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  size: 17,
                                  color: Color(0xFFE65100),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Mostrando últimos datos válidos (${vm.errorMessage})',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFFBF360C),
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (_showFiltersPanel) ...[
                      _ColorFilterStrip(viewModel: vm),
                      const SizedBox(height: 4),
                      _CategoryFilterStrip(viewModel: vm),
                    ],
                  ],
                ),
              ),

              // 3. Controles flotantes del mapa (Norte fijo, Ver polígono completo, Zoom +/-, Lista)
              Positioned(
                right: 12,
                bottom: vm.selectedItem != null ? 245 : 28,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Indicador Norte Siempre Arriba
                    Tooltip(
                      message: 'Norte siempre arriba (rotación bloqueada)',
                      child: Material(
                        elevation: 3,
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.navigation_rounded,
                                size: 16,
                                color: Color(0xFFD32F2F),
                              ),
                              Text(
                                'N',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FloatingActionButton.small(
                      heroTag: 'btn_fit_polygon',
                      tooltip: 'Zoom out a todo el polígono',
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF01579B),
                      onPressed: _fitOperationalPolygon,
                      child: const Icon(Icons.zoom_out_map_rounded),
                    ),
                    const SizedBox(height: 6),
                    FloatingActionButton.small(
                      heroTag: 'btn_zoom_in',
                      tooltip: 'Acercar (Zoom in)',
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      onPressed: () => _stepZoom(1.0),
                      child: const Icon(Icons.add_rounded),
                    ),
                    const SizedBox(height: 6),
                    FloatingActionButton.small(
                      heroTag: 'btn_zoom_out',
                      tooltip: 'Alejar (Zoom out)',
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      onPressed: () => _stepZoom(-1.0),
                      child: const Icon(Icons.remove_rounded),
                    ),
                    const SizedBox(height: 8),
                    FloatingActionButton.small(
                      heroTag: 'btn_list',
                      tooltip: 'Ver listado de peligros filtrados',
                      backgroundColor: const Color(0xFF0277BD),
                      foregroundColor: Colors.white,
                      onPressed: _openListSheet,
                      child: const Icon(Icons.format_list_bulleted_rounded),
                    ),
                  ],
                ),
              ),

              // 4. Ficha inferior de detalle / navegación Waze / verificación en terreno
              if (vm.selectedItem != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(
                    top: false,
                    child: HazardDetailCard(
                      item: vm.selectedItem!,
                      onClose: () => vm.selectItem(null),
                      onZoomToEvent: () =>
                          _zoomToHazard(vm.selectedItem!, targetZoom: 18.2),
                      onNavigateWithWaze: () async {
                        final ok = await vm.navigateWithWaze(
                          vm.selectedItem!.position,
                        );
                        if (!ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'No se pudo abrir Waze en este dispositivo.',
                              ),
                            ),
                          );
                        }
                      },
                      onVerifyTap: () =>
                          _openVerificationSheet(vm.selectedItem!),
                    ),
                  ),
                ),

              if (vm.isLoading)
                Container(
                  color: Colors.black.withValues(alpha: 0.25),
                  child: const Center(
                    child: Card(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text('Cargando feeds de Waze y Partner...'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ColorFilterStrip extends StatelessWidget {
  const _ColorFilterStrip({required this.viewModel});

  final HazardsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final allSelected =
        viewModel.selectedColors.length == PinColorGroup.values.length;

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          if (!allSelected)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                backgroundColor: Colors.white,
                label: const Text(
                  'Todos colores',
                  style: TextStyle(fontSize: 11.5),
                ),
                onPressed: viewModel.selectAllColors,
              ),
            ),
          for (final group in PinColorGroup.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: viewModel.selectedColors.contains(group),
                backgroundColor: Colors.white.withValues(alpha: 0.92),
                selectedColor: Colors.white,
                side: BorderSide(
                  color: viewModel.selectedColors.contains(group)
                      ? group.representativeColor
                      : Colors.grey.shade300,
                  width: viewModel.selectedColors.contains(group) ? 2.0 : 1.0,
                ),
                avatar: CircleAvatar(
                  backgroundColor: group.representativeColor,
                  radius: 7,
                ),
                label: Text(
                  '${group.shortLabel} (${viewModel.countForColor(group)})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: viewModel.selectedColors.contains(group)
                        ? FontWeight.w700
                        : FontWeight.normal,
                    color: viewModel.selectedColors.contains(group)
                        ? Colors.black87
                        : Colors.grey.shade600,
                  ),
                ),
                onSelected: (_) => viewModel.toggleColorGroup(group),
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryFilterStrip extends StatelessWidget {
  const _CategoryFilterStrip({required this.viewModel});

  final HazardsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final allSelected =
        viewModel.selectedCategories.length == HazardCategory.values.length;

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          if (!allSelected)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                backgroundColor: Colors.white,
                label: const Text(
                  'Todos peligros',
                  style: TextStyle(fontSize: 11.5),
                ),
                onPressed: viewModel.selectAllCategories,
              ),
            ),
          for (final cat in HazardCategory.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: viewModel.selectedCategories.contains(cat),
                backgroundColor: Colors.white.withValues(alpha: 0.92),
                selectedColor: const Color(0xFFE1F5FE),
                side: BorderSide(
                  color: viewModel.selectedCategories.contains(cat)
                      ? const Color(0xFF0288D1)
                      : Colors.grey.shade300,
                  width: viewModel.selectedCategories.contains(cat) ? 1.8 : 1.0,
                ),
                avatar: Icon(
                  cat.icon,
                  size: 15,
                  color: viewModel.selectedCategories.contains(cat)
                      ? const Color(0xFF01579B)
                      : Colors.grey.shade600,
                ),
                label: Text(
                  '${cat.label} (${viewModel.countForCategory(cat)})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: viewModel.selectedCategories.contains(cat)
                        ? FontWeight.w700
                        : FontWeight.normal,
                    color: viewModel.selectedCategories.contains(cat)
                        ? const Color(0xFF01579B)
                        : Colors.grey.shade600,
                  ),
                ),
                onSelected: (_) => viewModel.toggleCategory(cat),
              ),
            ),
        ],
      ),
    );
  }
}

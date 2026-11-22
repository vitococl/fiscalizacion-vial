import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../domain/models/hazard_models.dart';
import '../../domain/use_cases/merge_feeds_use_case.dart';
import '../../domain/use_cases/polygon_calculator.dart';
import '../services/partner_feed_service.dart';
import '../services/waze_feed_service.dart';

class HazardsSnapshot {
  const HazardsSnapshot({
    required this.items,
    required this.polygonPoints,
    required this.operationalBounds,
    required this.isWazeStale,
    required this.isPartnerBackendOnline,
    required this.pendingOfflineCount,
    this.lastSuccessfulUpdate,
    this.errorMessage,
  });

  final List<MapHazardItem> items;
  final List<LatLng> polygonPoints;
  final LatLngBounds? operationalBounds;
  final bool isWazeStale;
  final bool isPartnerBackendOnline;
  final int pendingOfflineCount;
  final DateTime? lastSuccessfulUpdate;
  final String? errorMessage;
}

class HazardsRepository {
  HazardsRepository({
    required WazeFeedService wazeService,
    required PartnerFeedService partnerService,
    MergeFeedsUseCase? mergeUseCase,
  }) : _mergeUseCase = mergeUseCase ?? const MergeFeedsUseCase() {
    _wazeService = wazeService;
    _partnerService = partnerService;
  }

  late final WazeFeedService _wazeService;
  late final PartnerFeedService _partnerService;
  final MergeFeedsUseCase _mergeUseCase;

  // Caché en memoria del último buen estado (regla de resiliencia de Waze Partner API)
  List<WazeHazardAlert> _lastGoodWazeAlerts = const [];
  List<LatLng> _lastGoodFootprint = const [];
  List<PartnerVerifiedEvent> _lastPartnerEvents = const [];
  DateTime? _lastSuccessfulWazeTime;

  Future<HazardsSnapshot> refreshAll(AppFeedSettings settings) async {
    // 1. Intentar sincronizar verificaciones offline pendientes si hay conexión
    await _partnerService.syncPendingVerifications(
      partnerApiBaseUrl: settings.partnerApiBaseUrl,
    );

    // 2. Consultar feed del partner (o caché local de respaldo)
    final (partnerEvents, partnerOnline) = await _partnerService
        .fetchPartnerEvents(partnerFeedUrl: settings.partnerFeedUrl);
    _lastPartnerEvents = partnerEvents;

    // 3. Consultar feed en vivo de Waze Partner Hub
    var wazeStale = false;
    String? errorMsg;

    try {
      final wazePayload = await _wazeService.fetchFeed(
        wazeFeedUrl: settings.wazeFeedUrl,
        partnerApiBaseUrl: settings.partnerApiBaseUrl,
      );
      _lastGoodWazeAlerts = wazePayload.alerts;
      _lastGoodFootprint = wazePayload.footprintPoints;
      wazeStale = wazePayload.upstreamStale;
      if (!wazeStale) {
        _lastSuccessfulWazeTime = DateTime.now();
      }
    } catch (e) {
      // Regla de seguridad Waze: conservar últimos datos válidos y marcar indicador stale
      wazeStale = true;
      errorMsg = e.toString().replaceFirst('Exception: ', '');
    }

    return _buildSnapshot(
      wazeStale: wazeStale,
      partnerOnline: partnerOnline,
      errorMessage: errorMsg,
    );
  }

  Future<HazardsSnapshot> recordVerification({
    required AppFeedSettings settings,
    required PartnerVerifiedEvent draft,
  }) async {
    final saved = await _partnerService.submitVerification(
      partnerApiBaseUrl: settings.partnerApiBaseUrl,
      draft: draft,
    );

    final updatedList = _lastPartnerEvents
        .where(
          (e) =>
              e.id != saved.id &&
              e.id != draft.id &&
              !(saved.wazeUuid != null &&
                  saved.wazeUuid!.isNotEmpty &&
                  e.wazeUuid == saved.wazeUuid),
        )
        .toList();

    if (saved.status != VerificationStatus.resolved) {
      updatedList.insert(0, saved);
    }
    _lastPartnerEvents = updatedList;

    return _buildSnapshot(
      wazeStale: false,
      partnerOnline: !saved.pendingSync,
      errorMessage: null,
    );
  }

  Future<HazardsSnapshot> _buildSnapshot({
    required bool wazeStale,
    required bool partnerOnline,
    required String? errorMessage,
  }) async {
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    final mergedItems = _mergeUseCase.execute(
      wazeAlerts: _lastGoodWazeAlerts,
      partnerEvents: _lastPartnerEvents,
      nowMillis: nowMillis,
    );

    final allAreaPoints = <LatLng>[
      ..._lastGoodFootprint,
      ..._lastGoodWazeAlerts.map((a) => a.position),
      ..._lastPartnerEvents.map((p) => p.position),
    ];

    final polygon = PolygonCalculator.computeConvexHull(allAreaPoints);
    final bounds = PolygonCalculator.computeBounds(allAreaPoints);

    final localAll = await _partnerService.loadLocalCache();
    final pendingCount = localAll.where((e) => e.pendingSync).length;

    return HazardsSnapshot(
      items: mergedItems,
      polygonPoints: polygon,
      operationalBounds: bounds,
      isWazeStale: wazeStale,
      isPartnerBackendOnline: partnerOnline,
      pendingOfflineCount: pendingCount,
      lastSuccessfulUpdate: _lastSuccessfulWazeTime,
      errorMessage: errorMessage,
    );
  }
}

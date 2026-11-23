import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../domain/models/hazard_models.dart';
import '../../domain/models/pin_color_group.dart';
import '../../domain/use_cases/polygon_calculator.dart';
import '../services/consolidated_api_service.dart';

class HazardsSnapshot {
  const HazardsSnapshot({
    required this.items,
    required this.polygonPoints,
    required this.operationalBounds,
    required this.serverRegion,
    required this.isStaleOrOffline,
    required this.isBackendOnline,
    required this.pendingOfflineCount,
    this.lastSuccessfulUpdate,
    this.errorMessage,
  });

  final List<MapHazardItem> items;
  final List<LatLng> polygonPoints;
  final LatLngBounds? operationalBounds;
  final String serverRegion;
  final bool isStaleOrOffline;
  final bool isBackendOnline;
  final int pendingOfflineCount;
  final DateTime? lastSuccessfulUpdate;
  final String? errorMessage;
}

class HazardsRepository {
  HazardsRepository({required this.apiService});

  final ConsolidatedApiService apiService;

  List<MapHazardItem> _lastBaseItems = const [];
  List<LatLng> _lastPolygon = const [];
  String _lastServerRegion = 'row';
  DateTime? _lastSuccessTime;

  static double haversineMeters(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * (math.pi / 180.0);
    final dLng = (b.longitude - a.longitude) * (math.pi / 180.0);
    final h =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * (math.pi / 180.0)) *
            math.cos(b.latitude * (math.pi / 180.0)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  Future<HazardsSnapshot> refreshAll(AppFeedSettings settings) async {
    // 1. Intentar vaciar la cola offline primero si volvió la señal
    await apiService.flushPendingQueue(
      baseUrl: settings.partnerApiBaseUrl,
      apiToken: settings.apiToken,
    );

    var backendOnline = false;
    var stale = false;
    String? errorMsg;

    try {
      final payload = await apiService.fetchConsolidatedFeed(
        baseUrl: settings.partnerApiBaseUrl,
        apiToken: settings.apiToken,
      );
      _lastBaseItems = payload.items;
      _lastPolygon = payload.polygon;
      _lastServerRegion = payload.serverRegion;
      backendOnline = true;
      stale = payload.wazeStale;
      errorMsg = payload.wazeError;
      if (!stale) {
        _lastSuccessTime = DateTime.now();
      }
    } catch (e) {
      backendOnline = false;
      stale = true;
      errorMsg = e.toString().replaceFirst('Exception: ', '');

      // Cargar caché consolidada en disco si la memoria aún está vacía
      if (_lastBaseItems.isEmpty) {
        final cached = await apiService.loadCachedConsolidatedFeed();
        if (cached != null) {
          _lastBaseItems = cached.items;
          _lastPolygon = cached.polygon;
          _lastServerRegion = cached.serverRegion;
        }
      }
    }

    return _composeWithOfflineQueue(
      backendOnline: backendOnline,
      staleOrOffline: stale || !backendOnline,
      errorMessage: errorMsg,
    );
  }

  /// Envía un cambio de estado o un hallazgo propio nuevo a `POST /api/events`.
  /// Si falla por falta de cobertura móvil, encola localmente y actualiza la vista de inmediato.
  Future<(HazardsSnapshot snapshot, String resultingItemId, bool queuedOffline)>
  submitMutation({
    required AppFeedSettings settings,
    required EventMutationDraft draft,
  }) async {
    try {
      final savedItem = await apiService.postEventMutation(
        baseUrl: settings.partnerApiBaseUrl,
        apiToken: settings.apiToken,
        draft: draft,
      );
      final refreshed = await refreshAll(settings);
      return (refreshed, savedItem.id, false);
    } on UnauthorizedApiException {
      rethrow;
    } catch (_) {
      await apiService.enqueueOfflineMutation(draft);
      final optimisticId = draft.existingPartnerId != null
          ? (draft.existingPartnerId!.startsWith('partner_')
                ? draft.existingPartnerId!
                : 'partner_${draft.existingPartnerId!}')
          : 'partner_${draft.localMutationId}';

      final snap = await _composeWithOfflineQueue(
        backendOnline: false,
        staleOrOffline: true,
        errorMessage: 'Sin señal: guardado en cola local para sincronizar',
      );
      return (snap, optimisticId, true);
    }
  }

  /// Superpone las mutaciones en cola offline sobre la última foto consolidada,
  /// absorbiendo localmente reportes cercanos de Waze según el radio de cada categoría.
  Future<HazardsSnapshot> _composeWithOfflineQueue({
    required bool backendOnline,
    required bool staleOrOffline,
    required String? errorMessage,
  }) async {
    final queue = await apiService.loadPendingQueue();
    if (queue.isEmpty) {
      final allPts = <LatLng>[
        ..._lastPolygon,
        ..._lastBaseItems.map((e) => e.position),
      ];
      return HazardsSnapshot(
        items: _lastBaseItems,
        polygonPoints: _lastPolygon.isNotEmpty
            ? _lastPolygon
            : PolygonCalculator.computeConvexHull(allPts),
        operationalBounds: PolygonCalculator.computeBounds(allPts),
        serverRegion: _lastServerRegion,
        isStaleOrOffline: staleOrOffline,
        isBackendOnline: backendOnline,
        pendingOfflineCount: 0,
        lastSuccessfulUpdate: _lastSuccessTime,
        errorMessage: errorMessage,
      );
    }

    final working = _lastBaseItems.toList();

    for (final mut in queue) {
      final radius = mut.category.matchingRadiusMeters;
      var absorbed = 0;

      working.removeWhere((existing) {
        if (mut.existingPartnerId != null &&
            (existing.id == mut.existingPartnerId ||
                existing.id == 'partner_${mut.existingPartnerId}')) {
          return true;
        }
        if (mut.wazeUuid != null &&
            mut.wazeUuid!.isNotEmpty &&
            existing.wazeUuid == mut.wazeUuid) {
          absorbed++;
          return true;
        }
        if (existing.category == mut.category &&
            haversineMeters(existing.position, mut.position) <= radius) {
          if (existing.isWazeLive) absorbed++;
          return true;
        }
        return false;
      });

      final group = switch (mut.status) {
        VerificationStatus.validated => PinColorGroup.validated,
        VerificationStatus.discarded => PinColorGroup.discarded,
        VerificationStatus.solved => PinColorGroup.solved,
      };
      final itemId = mut.existingPartnerId != null
          ? (mut.existingPartnerId!.startsWith('partner_')
                ? mut.existingPartnerId!
                : 'partner_${mut.existingPartnerId!}')
          : 'partner_${mut.localMutationId}';

      working.insert(
        0,
        MapHazardItem(
          id: itemId,
          source: HazardSource.partnerVerified,
          sourceOrigin: mut.sourceOrigin,
          wazeUuid: mut.wazeUuid,
          category: mut.category,
          subtype: mut.subtype,
          colorGroup: group,
          pinColor: group.representativeColor,
          iconColor: group.foregroundColor,
          position: mut.position,
          status: mut.status,
          severity: mut.severity,
          magvar: mut.magvar,
          nearbyReportsCount: math.max(1, absorbed),
          street: mut.street,
          city: mut.city,
          notes: mut.notes,
          vehicleId: mut.vehicleId,
          photoBase64: mut.photoBase64,
          timestampMillis: mut.verifiedAtMillis,
          pendingSync: true,
        ),
      );
    }

    final allPts = <LatLng>[..._lastPolygon, ...working.map((e) => e.position)];

    return HazardsSnapshot(
      items: working,
      polygonPoints: _lastPolygon.isNotEmpty
          ? _lastPolygon
          : PolygonCalculator.computeConvexHull(allPts),
      operationalBounds: PolygonCalculator.computeBounds(allPts),
      serverRegion: _lastServerRegion,
      isStaleOrOffline: staleOrOffline,
      isBackendOnline: backendOnline,
      pendingOfflineCount: queue.length,
      lastSuccessfulUpdate: _lastSuccessTime,
      errorMessage: errorMessage,
    );
  }
}

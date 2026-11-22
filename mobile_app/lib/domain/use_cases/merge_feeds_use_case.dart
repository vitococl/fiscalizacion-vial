import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/hazard_models.dart';

/// Combina los reportes en vivo de Waze con el feed verificado del Partner:
///
/// 1. Coincidencia: mismo `wazeUuid` O cercanía geográfica `<= 50 m` del mismo
///    tipo (`HazardCategory`).
/// 2. Si coincide con un evento verificado como `Existente` (verde), se ignora
///    el reporte en vivo de Waze (solo se muestra el pin verde del partner).
/// 3. Si coincide con un evento verificado como `Descartado` (morado):
///    - Si han pasado MENOS de 24 horas desde que fue descartado, se ignora el
///      reporte de Waze y permanece el pin morado.
///    - Si vuelve a aparecer en Waze DESPUÉS de 24 horas de haber sido
///      descartado, se vuelve a mostrar el nuevo reporte en vivo de Waze
///      (reemplazando visualmente el descarte vencido en ese punto y marcando el
///      antecedente) para que pueda ser fiscalizado nuevamente.
class MergeFeedsUseCase {
  const MergeFeedsUseCase({
    this.proximityThresholdMeters = 50.0,
    this.discardCooldownMillis = 24 * 60 * 60 * 1000,
  });

  final double proximityThresholdMeters;
  final int discardCooldownMillis;

  static double haversineMeters(LatLng a, LatLng b) {
    const earthRadiusMeters = 6371000.0;
    final dLat = _degToRad(b.latitude - a.latitude);
    final dLng = _degToRad(b.longitude - a.longitude);
    final sinDLat = math.sin(dLat / 2);
    final sinDLng = math.sin(dLng / 2);
    final h =
        sinDLat * sinDLat +
        math.cos(_degToRad(a.latitude)) *
            math.cos(_degToRad(b.latitude)) *
            sinDLng *
            sinDLng;
    return 2 * earthRadiusMeters * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  static double _degToRad(double deg) => deg * (math.pi / 180.0);

  bool matchesAlertAndPartner(
    WazeHazardAlert alert,
    PartnerVerifiedEvent partner,
  ) {
    if (partner.wazeUuid != null &&
        partner.wazeUuid!.isNotEmpty &&
        partner.wazeUuid == alert.uuid) {
      return true;
    }
    if (partner.category != alert.category) {
      return false;
    }
    final dist = haversineMeters(alert.position, partner.position);
    return dist <= proximityThresholdMeters;
  }

  List<MapHazardItem> execute({
    required List<WazeHazardAlert> wazeAlerts,
    required List<PartnerVerifiedEvent> partnerEvents,
    required int nowMillis,
  }) {
    final activePartner = partnerEvents
        .where((e) => e.status != VerificationStatus.resolved)
        .toList();

    final supersededDiscardedIds = <String>{};
    final visibleWazeItems = <MapHazardItem>[];
    final seenWazeUuids = <String>{};

    for (final alert in wazeAlerts) {
      if (!seenWazeUuids.add(alert.uuid)) continue;

      final matches = activePartner
          .where((p) => matchesAlertAndPartner(alert, p))
          .toList();

      // Si coincide con algún evento verificado como EXISTENTE -> ignorar el de Waze
      final matchesExisting = matches.any(
        (p) => p.status == VerificationStatus.existing,
      );
      if (matchesExisting) {
        continue;
      }

      // Revisar coincidencias con eventos DESCARTADOS (morados)
      final discardedMatches = matches
          .where((p) => p.status == VerificationStatus.discarded)
          .toList();

      if (discardedMatches.isNotEmpty) {
        discardedMatches.sort(
          (a, b) => b.verifiedAtMillis.compareTo(a.verifiedAtMillis),
        );
        final latestDiscarded = discardedMatches.first;
        final elapsedSinceDiscard =
            nowMillis - latestDiscarded.verifiedAtMillis;

        if (elapsedSinceDiscard < discardCooldownMillis) {
          // Descartado hace menos de 24 horas -> ignorar reporte en vivo de Waze
          continue;
        }

        // Pasaron >= 24 horas desde el descarte y vuelve a reportarse en Waze:
        // Mostrar nuevamente el reporte de Waze y evitar superponer el morado antiguo encima
        for (final oldDiscarded in discardedMatches) {
          supersededDiscardedIds.add(oldDiscarded.id);
        }
        visibleWazeItems.add(
          MapHazardItem.fromWaze(
            alert,
            reappearedAfterDiscard: true,
            previousDiscardMillis: latestDiscarded.verifiedAtMillis,
          ),
        );
        continue;
      }

      visibleWazeItems.add(MapHazardItem.fromWaze(alert));
    }

    final partnerItems = activePartner
        .where((p) => !supersededDiscardedIds.contains(p.id))
        .map(MapHazardItem.fromPartner)
        .toList();

    final combined = <MapHazardItem>[...partnerItems, ...visibleWazeItems];

    // Orden para listado humano: reportes Waze de mayor confiabilidad primero,
    // luego existentes verificados, luego descartados; en empate, más reciente primero.
    combined.sort((a, b) {
      final rankA = _sortRank(a);
      final rankB = _sortRank(b);
      if (rankA != rankB) return rankA.compareTo(rankB);
      return b.timestampMillis.compareTo(a.timestampMillis);
    });

    return combined;
  }

  int _sortRank(MapHazardItem item) {
    if (item.isWazeLive) {
      // Mayor confiabilidad primero (10 -> rank 0, 5 -> rank 5)
      return 10 - (item.wazeAlert?.reliability ?? 5);
    }
    if (item.partnerEvent?.status == VerificationStatus.existing) {
      return 20;
    }
    return 30;
  }
}

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/hazard_models.dart';

/// Combina los reportes en vivo de Waze con el feed verificado del Partner:
///
/// 1. Coincidencia: mismo `wazeUuid` O cercanía geográfica `<= 50 m` del mismo
///    tipo (`HazardCategory`).
/// 2. Si coincide con un evento en estado `Validado`, se ignora el reporte en
///    vivo de Waze y se muestra únicamente el registro del Partner.
/// 3. Si coincide con un evento en estado `Descartado` o `Solucionado`:
///    - Si han pasado MENOS de 24 horas desde esa verificación, se ignora el
///      reporte de Waze y permanece visible el evento `Descartado` o `Solucionado`.
///    - Si vuelve a reportarse en Waze DESPUÉS de 24 horas de haberse marcado
///      como `Descartado` o `Solucionado`, se vuelve a mostrar el nuevo reporte
///      en vivo de Waze indicando su antecedente para nueva fiscalización.
class MergeFeedsUseCase {
  const MergeFeedsUseCase({
    this.proximityThresholdMeters = 50.0,
    this.cooldownMillis = 24 * 60 * 60 * 1000,
  });

  final double proximityThresholdMeters;
  final int cooldownMillis;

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
    final supersededPartnerIds = <String>{};
    final visibleWazeItems = <MapHazardItem>[];
    final seenWazeUuids = <String>{};

    for (final alert in wazeAlerts) {
      if (!seenWazeUuids.add(alert.uuid)) continue;

      final matches = partnerEvents
          .where((p) => matchesAlertAndPartner(alert, p))
          .toList();

      // Si coincide con algún evento VALIDADO -> ignorar el de Waze
      final matchesValidated = matches.any(
        (p) => p.status == VerificationStatus.validated,
      );
      if (matchesValidated) {
        continue;
      }

      // Revisar coincidencias con eventos DESCARTADOS o SOLUCIONADOS
      final cooldownMatches = matches
          .where(
            (p) =>
                p.status == VerificationStatus.discarded ||
                p.status == VerificationStatus.solved,
          )
          .toList();

      if (cooldownMatches.isNotEmpty) {
        cooldownMatches.sort(
          (a, b) => b.verifiedAtMillis.compareTo(a.verifiedAtMillis),
        );
        final latest = cooldownMatches.first;
        final elapsed = nowMillis - latest.verifiedAtMillis;

        if (elapsed < cooldownMillis) {
          // Menos de 24 horas desde Descartado o Solucionado -> ignorar reporte de Waze
          continue;
        }

        // Pasaron >= 24 horas y vuelve a reportarse en Waze:
        // Mostrar nuevamente el reporte de Waze e indicar antecedente
        for (final old in cooldownMatches) {
          supersededPartnerIds.add(old.id);
        }
        visibleWazeItems.add(
          MapHazardItem.fromWaze(
            alert,
            reappearedAfterStatus: latest.status,
            previousStatusMillis: latest.verifiedAtMillis,
          ),
        );
        continue;
      }

      visibleWazeItems.add(MapHazardItem.fromWaze(alert));
    }

    final partnerItems = partnerEvents
        .where((p) => !supersededPartnerIds.contains(p.id))
        .map(MapHazardItem.fromPartner)
        .toList();

    final combined = <MapHazardItem>[...partnerItems, ...visibleWazeItems];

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
      return 10 - (item.wazeAlert?.reliability ?? 5);
    }
    return switch (item.partnerEvent?.status) {
      VerificationStatus.validated => 20,
      VerificationStatus.solved => 25,
      VerificationStatus.discarded || null => 30,
    };
  }
}

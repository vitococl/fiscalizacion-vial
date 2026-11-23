import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'hazard_category.dart';
import 'pin_color_group.dart';

enum VerificationStatus {
  validated('validated', 'Validado'),
  discarded('discarded', 'Descartado'),
  solved('solved', 'Solucionado');

  const VerificationStatus(this.id, this.label);
  final String id;
  final String label;

  static VerificationStatus fromId(String raw) {
    final normalized = raw.trim().toLowerCase();
    if (normalized == 'validated' || normalized == 'existing') {
      return VerificationStatus.validated;
    }
    if (normalized == 'discarded') {
      return VerificationStatus.discarded;
    }
    if (normalized == 'solved' || normalized == 'resolved') {
      return VerificationStatus.solved;
    }
    return VerificationStatus.validated;
  }
}

enum SeverityLevel {
  none('none', 'Sin severidad', Color(0xFF78909C)),
  low('low', 'Baja', Color(0xFF26A69A)),
  medium('medium', 'Media', Color(0xFFF9A825)),
  high('high', 'Alta', Color(0xFFEF6C00)),
  critical('critical', 'Crítica', Color(0xFFC62828));

  const SeverityLevel(this.id, this.label, this.badgeColor);
  final String id;
  final String label;
  final Color badgeColor;

  static SeverityLevel fromId(String raw) {
    for (final s in SeverityLevel.values) {
      if (s.id == raw) return s;
    }
    return SeverityLevel.medium;
  }
}

enum WazeTileRegion {
  auto('auto', 'Automático (según backend)'),
  row('row', 'Resto del Mundo / Latinoamérica (ROW)'),
  il('il', 'Israel (IL)'),
  us('us', 'Norteamérica (US / NA)');

  const WazeTileRegion(this.id, this.label);
  final String id;
  final String label;

  static WazeTileRegion fromId(String raw) {
    for (final r in WazeTileRegion.values) {
      if (r.id == raw) return r;
    }
    return WazeTileRegion.auto;
  }

  String resolveTileUrlTemplate({String serverRegion = 'row'}) {
    final effective = this == WazeTileRegion.auto
        ? WazeTileRegion.fromId(serverRegion)
        : this;
    return switch (effective) {
      WazeTileRegion.il =>
        'https://il-livemap-tiles{s}.waze.com/tiles/{z}/{x}/{y}.png',
      WazeTileRegion.us =>
        'https://livemap-tiles{s}.waze.com/tiles/{z}/{x}/{y}.png',
      WazeTileRegion.row || WazeTileRegion.auto =>
        'https://worldtiles{s}.waze.com/tiles/{z}/{x}/{y}.png',
    };
  }
}

enum HazardSource { wazeLive, partnerVerified }

/// Entidad consolidada recibida desde `/api/consolidated-feed` o actualizada
/// de forma optimista en la cola offline cuando no hay señal.
class MapHazardItem {
  const MapHazardItem({
    required this.id,
    required this.source,
    required this.sourceOrigin,
    required this.category,
    required this.subtype,
    required this.colorGroup,
    required this.pinColor,
    required this.iconColor,
    required this.position,
    required this.street,
    required this.city,
    required this.timestampMillis,
    this.wazeUuid,
    this.status,
    this.severity = SeverityLevel.none,
    this.reliability,
    this.confidence,
    this.reportRating,
    this.thumbsUp,
    this.reportDescription = '',
    this.magvar,
    this.nearbyReportsCount = 1,
    this.notes = '',
    this.vehicleId = '',
    this.photoBase64,
    this.reappearedAfterStatus,
    this.previousStatusMillis,
    this.pendingSync = false,
  });

  final String id;
  final HazardSource source;
  final String sourceOrigin; // 'waze' | 'inspector' | 'desk'
  final String? wazeUuid;
  final HazardCategory category;
  final String subtype;
  final PinColorGroup colorGroup;
  final Color pinColor;
  final Color iconColor;
  final LatLng position;
  final VerificationStatus? status;
  final SeverityLevel severity;
  final int? reliability;
  final int? confidence;
  final int? reportRating;
  final int? thumbsUp;
  final String reportDescription;
  final int? magvar;
  final int nearbyReportsCount;
  final String street;
  final String city;
  final String notes;
  final String vehicleId;
  final String? photoBase64;
  final VerificationStatus? reappearedAfterStatus;
  final int? previousStatusMillis;
  final int timestampMillis;
  final bool pendingSync;

  bool get isWazeLive => source == HazardSource.wazeLive;
  bool get isPartnerVerified => source == HazardSource.partnerVerified;
  bool get hasReappeared => reappearedAfterStatus != null;

  String get displayTitle => street.isNotEmpty ? street : category.fullLabel;

  String get displaySubtitle {
    if (city.isNotEmpty && street.isNotEmpty) {
      return '${category.label} · $city';
    }
    if (city.isNotEmpty) return city;
    return category.fullLabel;
  }

  /// Devuelve rumbo cardinal legible a partir de `magvar` (`0..359°`).
  String? get cardinalHeadingLabel {
    final deg = magvar;
    if (deg == null) return null;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'];
    final idx = (((deg % 360) + 360) % 360 / 45.0).round() % 8;
    return '${dirs[idx]} ($deg°)';
  }

  factory MapHazardItem.fromConsolidatedJson(Map<String, dynamic> json) {
    final loc = json['location'];
    final lat =
        (json['lat'] as num?)?.toDouble() ??
        (loc is Map ? (loc['y'] as num?)?.toDouble() : null);
    final lng =
        (json['lng'] as num?)?.toDouble() ??
        (loc is Map ? (loc['x'] as num?)?.toDouble() : null);

    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      throw const FormatException('Evento consolidado sin coordenadas válidas');
    }

    final rawSource = (json['source'] ?? 'waze').toString().toLowerCase();
    final isPartner = rawSource == 'partner' || json['status'] != null;
    final cat = HazardCategory.fromId((json['category'] ?? '').toString());
    final rawWazeUuid = json['wazeUuid']?.toString().trim();
    final rawPhoto = json['photoBase64']?.toString();
    final rawReappeared = json['reappearedAfterStatus']?.toString();

    if (isPartner) {
      final st = VerificationStatus.fromId(
        (json['status'] ?? json['stateGroup'] ?? 'validated').toString(),
      );
      final group = switch (st) {
        VerificationStatus.validated => PinColorGroup.validated,
        VerificationStatus.discarded => PinColorGroup.discarded,
        VerificationStatus.solved => PinColorGroup.solved,
      };
      final rawId = (json['id'] ?? '').toString();
      return MapHazardItem(
        id: rawId.startsWith('partner_') ? rawId : 'partner_$rawId',
        source: HazardSource.partnerVerified,
        sourceOrigin: (json['sourceOrigin'] ?? 'partner').toString(),
        wazeUuid: (rawWazeUuid != null && rawWazeUuid.isNotEmpty)
            ? rawWazeUuid
            : null,
        category: cat,
        subtype: (json['subtype'] ?? '').toString(),
        colorGroup: group,
        pinColor: group.representativeColor,
        iconColor: group.foregroundColor,
        position: LatLng(lat, lng),
        status: st,
        severity: SeverityLevel.fromId((json['severity'] ?? 'none').toString()),
        magvar: (json['magvar'] as num?)?.toInt(),
        nearbyReportsCount: ((json['nearbyReportsCount'] as num?)?.toInt() ?? 1)
            .clamp(1, 999),
        street: (json['street'] ?? '').toString().trim(),
        city: (json['city'] ?? '').toString().trim(),
        notes: (json['notes'] ?? '').toString().trim(),
        vehicleId: (json['vehicleId'] ?? '').toString().trim(),
        photoBase64: (rawPhoto != null && rawPhoto.isNotEmpty)
            ? rawPhoto
            : null,
        timestampMillis:
            (json['timestampMillis'] as num?)?.toInt() ??
            (json['verifiedAtMillis'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        pendingSync: json['pendingSync'] == true,
      );
    }

    final rel = ((json['reliability'] as num?)?.toInt() ?? 5).clamp(0, 10);
    final group = PinColorGroup.fromWazeReliability(rel);
    final pinColor = PinColorGroup.wazeReliabilityGradientColor(rel);

    return MapHazardItem(
      id: (json['id'] ?? 'waze_${rawWazeUuid ?? ""}').toString(),
      source: HazardSource.wazeLive,
      sourceOrigin: 'waze',
      wazeUuid: rawWazeUuid,
      category: cat,
      subtype: (json['subtype'] ?? '').toString(),
      colorGroup: group,
      pinColor: pinColor,
      iconColor: group.foregroundColor,
      position: LatLng(lat, lng),
      reliability: rel,
      confidence: (json['confidence'] as num?)?.toInt() ?? 0,
      reportRating: (json['reportRating'] as num?)?.toInt() ?? 0,
      thumbsUp: (json['thumbsUp'] as num?)?.toInt() ?? 0,
      reportDescription: (json['reportDescription'] ?? '').toString().trim(),
      magvar: (json['magvar'] as num?)?.toInt(),
      nearbyReportsCount: ((json['nearbyReportsCount'] as num?)?.toInt() ?? 1)
          .clamp(1, 999),
      street: (json['street'] ?? '').toString().trim(),
      city: (json['city'] ?? '').toString().trim(),
      reappearedAfterStatus: (rawReappeared != null && rawReappeared.isNotEmpty)
          ? VerificationStatus.fromId(rawReappeared)
          : null,
      previousStatusMillis: (json['previousStatusMillis'] as num?)?.toInt(),
      timestampMillis:
          (json['timestampMillis'] as num?)?.toInt() ??
          (json['reportedAtMillis'] as num?)?.toInt() ??
          0,
    );
  }

  Map<String, dynamic> toConsolidatedJson() {
    return {
      'id': id,
      'source': isPartnerVerified ? 'partner' : 'waze',
      'sourceOrigin': sourceOrigin,
      'stateGroup': colorGroup.id,
      'wazeUuid': wazeUuid,
      'category': category.id,
      'subtype': subtype,
      'status': status?.id,
      'severity': severity.id,
      'reliability': reliability,
      'confidence': confidence,
      'reportRating': reportRating,
      'thumbsUp': thumbsUp,
      'reportDescription': reportDescription,
      'lat': position.latitude,
      'lng': position.longitude,
      'magvar': magvar,
      'nearbyReportsCount': nearbyReportsCount,
      'street': street,
      'city': city,
      'notes': notes,
      'vehicleId': vehicleId,
      'photoBase64': photoBase64,
      'reappearedAfterStatus': reappearedAfterStatus?.id,
      'previousStatusMillis': previousStatusMillis,
      'timestampMillis': timestampMillis,
      'pendingSync': pendingSync,
    };
  }
}

/// Mutación enviada a `POST /api/events` o encolada localmente cuando no hay señal.
class EventMutationDraft {
  const EventMutationDraft({
    required this.localMutationId,
    required this.sourceOrigin,
    required this.category,
    required this.subtype,
    required this.status,
    required this.severity,
    required this.position,
    required this.street,
    required this.city,
    required this.notes,
    required this.vehicleId,
    required this.verifiedAtMillis,
    this.existingPartnerId,
    this.wazeUuid,
    this.magvar,
    this.photoBase64,
  });

  final String localMutationId;
  final String? existingPartnerId;
  final String? wazeUuid;
  final String sourceOrigin; // 'waze' | 'inspector'
  final HazardCategory category;
  final String subtype;
  final VerificationStatus status;
  final SeverityLevel severity;
  final LatLng position;
  final int? magvar;
  final String street;
  final String city;
  final String notes;
  final String vehicleId;
  final String? photoBase64;
  final int verifiedAtMillis;

  factory EventMutationDraft.fromJson(Map<String, dynamic> json) {
    return EventMutationDraft(
      localMutationId: (json['localMutationId'] ?? '').toString(),
      existingPartnerId: json['id']?.toString(),
      wazeUuid: json['wazeUuid']?.toString(),
      sourceOrigin: (json['sourceOrigin'] ?? 'inspector').toString(),
      category: HazardCategory.fromId((json['category'] ?? '').toString()),
      subtype: (json['subtype'] ?? '').toString(),
      status: VerificationStatus.fromId(
        (json['status'] ?? 'validated').toString(),
      ),
      severity: SeverityLevel.fromId((json['severity'] ?? 'none').toString()),
      position: LatLng(
        (json['lat'] as num).toDouble(),
        (json['lng'] as num).toDouble(),
      ),
      magvar: (json['magvar'] as num?)?.toInt(),
      street: (json['street'] ?? '').toString(),
      city: (json['city'] ?? '').toString(),
      notes: (json['notes'] ?? '').toString(),
      vehicleId: (json['vehicleId'] ?? '').toString(),
      photoBase64: json['photoBase64']?.toString(),
      verifiedAtMillis:
          (json['verifiedAtMillis'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'localMutationId': localMutationId,
      if (existingPartnerId != null) 'id': existingPartnerId,
      if (wazeUuid != null) 'wazeUuid': wazeUuid,
      'sourceOrigin': sourceOrigin,
      'category': category.id,
      'subtype': subtype,
      'status': status.id,
      'severity': severity.id,
      'lat': position.latitude,
      'lng': position.longitude,
      if (magvar != null) 'magvar': magvar,
      'street': street,
      'city': city,
      'notes': notes,
      'vehicleId': vehicleId,
      if (photoBase64 != null) 'photoBase64': photoBase64,
      'verifiedAtMillis': verifiedAtMillis,
    };
  }
}

/// Configuración simplificada apuntando a la única API consolidada del Partner.
class AppFeedSettings {
  const AppFeedSettings({
    required this.partnerApiBaseUrl,
    required this.apiToken,
    required this.tileRegion,
    required this.vehicleId,
    required this.showPolygonOutline,
    this.autoRefreshMinutes = 1,
  });

  final String partnerApiBaseUrl;
  final String apiToken;
  final WazeTileRegion tileRegion;
  final String vehicleId;
  final bool showPolygonOutline;
  final int autoRefreshMinutes;

  AppFeedSettings copyWith({
    String? partnerApiBaseUrl,
    String? apiToken,
    WazeTileRegion? tileRegion,
    String? vehicleId,
    bool? showPolygonOutline,
    int? autoRefreshMinutes,
  }) {
    return AppFeedSettings(
      partnerApiBaseUrl: partnerApiBaseUrl ?? this.partnerApiBaseUrl,
      apiToken: apiToken ?? this.apiToken,
      tileRegion: tileRegion ?? this.tileRegion,
      vehicleId: vehicleId ?? this.vehicleId,
      showPolygonOutline: showPolygonOutline ?? this.showPolygonOutline,
      autoRefreshMinutes: autoRefreshMinutes ?? this.autoRefreshMinutes,
    );
  }
}

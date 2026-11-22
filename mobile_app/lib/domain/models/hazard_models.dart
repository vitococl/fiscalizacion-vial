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
  auto('auto', 'Automático (según feed)'),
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

  String resolveTileUrlTemplate(String wazeFeedUrl) {
    final effective = this == WazeTileRegion.auto
        ? _detectFromUrl(wazeFeedUrl)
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

  static WazeTileRegion _detectFromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('il-partnerhub')) return WazeTileRegion.il;
    if (lower.contains('na-partnerhub')) return WazeTileRegion.us;
    return WazeTileRegion.row;
  }
}

/// Alerta relevante normalizada proveniente del feed en vivo de Waze Partner Hub.
class WazeHazardAlert {
  const WazeHazardAlert({
    required this.uuid,
    required this.category,
    required this.rawType,
    required this.rawSubtype,
    required this.position,
    required this.pubMillis,
    required this.reliability,
    required this.confidence,
    required this.reportRating,
    required this.thumbsUp,
    required this.street,
    required this.city,
    required this.country,
    required this.reportDescription,
  });

  final String uuid;
  final HazardCategory category;
  final String rawType;
  final String rawSubtype;
  final LatLng
  position; // [y = lat, x = lng] convertido una sola vez al parsear
  final int pubMillis;
  final int reliability; // 0..10
  final int confidence; // 0..10
  final int reportRating; // 0..5
  final int thumbsUp;
  final String street;
  final String city;
  final String country;
  final String reportDescription;

  static WazeHazardAlert? tryFromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] ?? '').toString();
    final rawSubtype = (json['subtype'] ?? '').toString();
    final category = HazardCategory.classifyWazeAlert(
      type: rawType,
      subtype: rawSubtype,
    );
    if (category == null) return null;

    final uuid = (json['uuid'] ?? '').toString().trim();
    if (uuid.isEmpty) return null;

    final loc = json['location'];
    if (loc is! Map) return null;
    final lng = (loc['x'] as num?)?.toDouble();
    final lat = (loc['y'] as num?)?.toDouble();
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return null;
    }

    return WazeHazardAlert(
      uuid: uuid,
      category: category,
      rawType: rawType,
      rawSubtype: rawSubtype,
      position: LatLng(lat, lng),
      pubMillis: (json['pubMillis'] as num?)?.toInt() ?? 0,
      reliability: ((json['reliability'] as num?)?.toInt() ?? 5).clamp(0, 10),
      confidence: ((json['confidence'] as num?)?.toInt() ?? 0).clamp(0, 10),
      reportRating: ((json['reportRating'] as num?)?.toInt() ?? 0).clamp(0, 5),
      thumbsUp: (json['nThumbsUp'] as num?)?.toInt() ?? 0,
      street: (json['street'] ?? '').toString().trim(),
      city: (json['city'] ?? '').toString().trim(),
      country: (json['country'] ?? '').toString().trim(),
      reportDescription: (json['reportDescription'] ?? '').toString().trim(),
    );
  }
}

/// Evento verificado por un móvil fiscalizador proveniente del feed propio del Partner.
class PartnerVerifiedEvent {
  const PartnerVerifiedEvent({
    required this.id,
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
    required this.updatedAtMillis,
    this.wazeUuid,
    this.photoBase64,
    this.reportedAtMillis,
    this.pendingSync = false,
  });

  final String id;
  final String? wazeUuid;
  final HazardCategory category;
  final String subtype;
  final VerificationStatus status;
  final SeverityLevel severity;
  final LatLng position;
  final String street;
  final String city;
  final String notes;
  final String vehicleId;
  final String? photoBase64;
  final int? reportedAtMillis;
  final int verifiedAtMillis;
  final int updatedAtMillis;
  final bool pendingSync;

  PartnerVerifiedEvent copyWith({
    String? id,
    String? wazeUuid,
    HazardCategory? category,
    String? subtype,
    VerificationStatus? status,
    SeverityLevel? severity,
    LatLng? position,
    String? street,
    String? city,
    String? notes,
    String? vehicleId,
    String? photoBase64,
    int? reportedAtMillis,
    int? verifiedAtMillis,
    int? updatedAtMillis,
    bool? pendingSync,
  }) {
    return PartnerVerifiedEvent(
      id: id ?? this.id,
      wazeUuid: wazeUuid ?? this.wazeUuid,
      category: category ?? this.category,
      subtype: subtype ?? this.subtype,
      status: status ?? this.status,
      severity: severity ?? this.severity,
      position: position ?? this.position,
      street: street ?? this.street,
      city: city ?? this.city,
      notes: notes ?? this.notes,
      vehicleId: vehicleId ?? this.vehicleId,
      photoBase64: photoBase64 ?? this.photoBase64,
      reportedAtMillis: reportedAtMillis ?? this.reportedAtMillis,
      verifiedAtMillis: verifiedAtMillis ?? this.verifiedAtMillis,
      updatedAtMillis: updatedAtMillis ?? this.updatedAtMillis,
      pendingSync: pendingSync ?? this.pendingSync,
    );
  }

  factory PartnerVerifiedEvent.fromJson(Map<String, dynamic> json) {
    final loc = json['location'];
    final lat =
        (json['lat'] as num?)?.toDouble() ??
        (loc is Map ? (loc['y'] as num?)?.toDouble() : null);
    final lng =
        (json['lng'] as num?)?.toDouble() ??
        (loc is Map ? (loc['x'] as num?)?.toDouble() : null);

    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      throw const FormatException(
        'PartnerVerifiedEvent sin coordenadas válidas',
      );
    }

    final rawWazeUuid = json['wazeUuid']?.toString().trim();
    final rawPhoto = json['photoBase64']?.toString();

    return PartnerVerifiedEvent(
      id: (json['id'] ?? '').toString(),
      wazeUuid: (rawWazeUuid != null && rawWazeUuid.isNotEmpty)
          ? rawWazeUuid
          : null,
      category: HazardCategory.fromId((json['category'] ?? '').toString()),
      subtype: (json['subtype'] ?? '').toString(),
      status: VerificationStatus.fromId(
        (json['status'] ?? 'validated').toString(),
      ),
      severity: SeverityLevel.fromId((json['severity'] ?? 'medium').toString()),
      position: LatLng(lat, lng),
      street: (json['street'] ?? '').toString().trim(),
      city: (json['city'] ?? '').toString().trim(),
      notes: (json['notes'] ?? '').toString().trim(),
      vehicleId: (json['vehicleId'] ?? '').toString().trim(),
      photoBase64: (rawPhoto != null && rawPhoto.isNotEmpty) ? rawPhoto : null,
      reportedAtMillis: (json['reportedAtMillis'] as num?)?.toInt(),
      verifiedAtMillis:
          (json['verifiedAtMillis'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      updatedAtMillis:
          (json['updatedAtMillis'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      pendingSync: json['pendingSync'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'wazeUuid': wazeUuid,
      'category': category.id,
      'subtype': subtype,
      'status': status.id,
      'severity': severity.id,
      'location': {'x': position.longitude, 'y': position.latitude},
      'lat': position.latitude,
      'lng': position.longitude,
      'street': street,
      'city': city,
      'notes': notes,
      'vehicleId': vehicleId,
      'photoBase64': photoBase64,
      'reportedAtMillis': reportedAtMillis,
      'verifiedAtMillis': verifiedAtMillis,
      'updatedAtMillis': updatedAtMillis,
      'pendingSync': pendingSync,
    };
  }
}

enum HazardSource { wazeLive, partnerVerified }

/// Entidad unificada para renderizar pines en el mapa y listar eventos filtrados.
class MapHazardItem {
  const MapHazardItem({
    required this.id,
    required this.source,
    required this.category,
    required this.colorGroup,
    required this.pinColor,
    required this.iconColor,
    required this.position,
    required this.street,
    required this.city,
    required this.timestampMillis,
    this.wazeAlert,
    this.partnerEvent,
    this.reappearedAfterStatus,
    this.previousStatusMillis,
  });

  final String id;
  final HazardSource source;
  final HazardCategory category;
  final PinColorGroup colorGroup;
  final Color pinColor;
  final Color iconColor;
  final LatLng position;
  final String street;
  final String city;
  final int timestampMillis;
  final WazeHazardAlert? wazeAlert;
  final PartnerVerifiedEvent? partnerEvent;
  final VerificationStatus? reappearedAfterStatus;
  final int? previousStatusMillis;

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

  factory MapHazardItem.fromWaze(
    WazeHazardAlert alert, {
    VerificationStatus? reappearedAfterStatus,
    int? previousStatusMillis,
  }) {
    final group = PinColorGroup.fromWazeReliability(alert.reliability);
    final pinColor = PinColorGroup.wazeReliabilityGradientColor(
      alert.reliability,
    );
    return MapHazardItem(
      id: 'waze_${alert.uuid}',
      source: HazardSource.wazeLive,
      category: alert.category,
      colorGroup: group,
      pinColor: pinColor,
      iconColor: group.foregroundColor,
      position: alert.position,
      street: alert.street,
      city: alert.city,
      timestampMillis: alert.pubMillis,
      wazeAlert: alert,
      reappearedAfterStatus: reappearedAfterStatus,
      previousStatusMillis: previousStatusMillis,
    );
  }

  factory MapHazardItem.fromPartner(PartnerVerifiedEvent event) {
    final group = switch (event.status) {
      VerificationStatus.validated => PinColorGroup.validated,
      VerificationStatus.discarded => PinColorGroup.discarded,
      VerificationStatus.solved => PinColorGroup.solved,
    };
    return MapHazardItem(
      id: 'partner_${event.id}',
      source: HazardSource.partnerVerified,
      category: event.category,
      colorGroup: group,
      pinColor: group.representativeColor,
      iconColor: group.foregroundColor,
      position: event.position,
      street: event.street,
      city: event.city,
      timestampMillis: event.verifiedAtMillis,
      partnerEvent: event,
    );
  }
}

/// Configuración persistida en la app móvil (ambos feeds configurables).
class AppFeedSettings {
  const AppFeedSettings({
    required this.wazeFeedUrl,
    required this.partnerFeedUrl,
    required this.partnerApiBaseUrl,
    required this.tileRegion,
    required this.vehicleId,
    required this.showPolygonOutline,
  });

  final String wazeFeedUrl;
  final String partnerFeedUrl;
  final String partnerApiBaseUrl;
  final WazeTileRegion tileRegion;
  final String vehicleId;
  final bool showPolygonOutline;

  AppFeedSettings copyWith({
    String? wazeFeedUrl,
    String? partnerFeedUrl,
    String? partnerApiBaseUrl,
    WazeTileRegion? tileRegion,
    String? vehicleId,
    bool? showPolygonOutline,
  }) {
    return AppFeedSettings(
      wazeFeedUrl: wazeFeedUrl ?? this.wazeFeedUrl,
      partnerFeedUrl: partnerFeedUrl ?? this.partnerFeedUrl,
      partnerApiBaseUrl: partnerApiBaseUrl ?? this.partnerApiBaseUrl,
      tileRegion: tileRegion ?? this.tileRegion,
      vehicleId: vehicleId ?? this.vehicleId,
      showPolygonOutline: showPolygonOutline ?? this.showPolygonOutline,
    );
  }
}

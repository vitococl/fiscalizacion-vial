import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../domain/models/hazard_models.dart';

class WazeFeedPayload {
  const WazeFeedPayload({
    required this.alerts,
    required this.footprintPoints,
    required this.upstreamStale,
  });

  final List<WazeHazardAlert> alerts;
  final List<LatLng> footprintPoints;
  final bool upstreamStale;
}

/// Función top-level ejecutada en un Isolate secundario mediante `compute()`.
WazeFeedPayload parseWazeFeedBody(String rawBody) {
  final dynamic decoded = jsonDecode(rawBody);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Respuesta JSON de Waze inválida');
  }

  // Colecciones vacías pueden venir omitidas según la especificación de Waze
  final rawAlerts = (decoded['alerts'] as List<dynamic>?) ?? const <dynamic>[];
  final rawJams = (decoded['jams'] as List<dynamic>?) ?? const <dynamic>[];

  final alerts = <WazeHazardAlert>[];
  final footprint = <LatLng>[];

  for (final item in rawAlerts) {
    if (item is Map<String, dynamic>) {
      final loc = item['location'];
      if (loc is Map) {
        final lng = (loc['x'] as num?)?.toDouble();
        final lat = (loc['y'] as num?)?.toDouble();
        if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
          footprint.add(LatLng(lat, lng));
        }
      }
      final parsed = WazeHazardAlert.tryFromJson(item);
      if (parsed != null) {
        alerts.add(parsed);
      }
    }
  }

  // Aprovechar también puntos de líneas de tráfico del feed para perfilar mejor el polígono del partner
  for (final jam in rawJams) {
    if (jam is Map<String, dynamic>) {
      final line = jam['line'];
      if (line is List) {
        for (final pt in line) {
          if (pt is Map) {
            final lng = (pt['x'] as num?)?.toDouble();
            final lat = (pt['y'] as num?)?.toDouble();
            if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
              footprint.add(LatLng(lat, lng));
            }
          }
        }
      }
    }
  }

  final meta = decoded['_meta'];
  final upstreamStale = meta is Map && meta['stale'] == true;

  return WazeFeedPayload(
    alerts: alerts,
    footprintPoints: footprint,
    upstreamStale: upstreamStale,
  );
}

class WazeFeedService {
  WazeFeedService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 10);

  Future<WazeFeedPayload> fetchFeed({
    required String wazeFeedUrl,
    required String partnerApiBaseUrl,
  }) async {
    final trimmed = wazeFeedUrl.trim();
    if (trimmed.isEmpty) {
      throw Exception('La URL del feed de Waze está vacía.');
    }

    // En navegadores web, Waze no envía encabezados CORS: enrutar vía proxy del partner
    Uri targetUri;
    if (kIsWeb && trimmed.toLowerCase().contains('waze.com/')) {
      final base = partnerApiBaseUrl.endsWith('/')
          ? partnerApiBaseUrl.substring(0, partnerApiBaseUrl.length - 1)
          : partnerApiBaseUrl;
      targetUri = Uri.parse(
        '$base/api/waze-feed?url=${Uri.encodeComponent(trimmed)}',
      );
    } else {
      targetUri = Uri.parse(trimmed);
    }

    final response = await _client
        .get(targetUri, headers: const {'Accept': 'application/json'})
        .timeout(_timeout);

    if (response.statusCode != 200) {
      throw Exception(
        'Error HTTP ${response.statusCode} al consultar feed de Waze',
      );
    }

    final utf8Body = utf8.decode(response.bodyBytes);
    final headerStale =
        response.headers['x-data-stale']?.toLowerCase() == 'true';
    final payload = await compute(parseWazeFeedBody, utf8Body);

    if (headerStale && !payload.upstreamStale) {
      return WazeFeedPayload(
        alerts: payload.alerts,
        footprintPoints: payload.footprintPoints,
        upstreamStale: true,
      );
    }
    return payload;
  }
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/hazard_models.dart';

class UnauthorizedApiException implements Exception {
  const UnauthorizedApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ConsolidatedFeedPayload {
  const ConsolidatedFeedPayload({
    required this.items,
    required this.polygon,
    required this.serverRegion,
    required this.wazeStale,
    this.wazeError,
  });

  final List<MapHazardItem> items;
  final List<LatLng> polygon;
  final String serverRegion;
  final bool wazeStale;
  final String? wazeError;
}

/// Top-level Isolate parser para `/api/consolidated-feed`.
ConsolidatedFeedPayload parseConsolidatedFeedBody(String rawBody) {
  final dynamic decoded = jsonDecode(rawBody);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Respuesta JSON consolidada inválida');
  }

  final rawEvents = (decoded['events'] as List<dynamic>?) ?? const <dynamic>[];
  final items = <MapHazardItem>[];
  for (final e in rawEvents) {
    if (e is Map<String, dynamic>) {
      try {
        items.add(MapHazardItem.fromConsolidatedJson(e));
      } catch (_) {
        // Ignorar entradas malformadas individuales
      }
    }
  }

  final rawPoly = (decoded['polygon'] as List<dynamic>?) ?? const <dynamic>[];
  final polygon = <LatLng>[];
  for (final pt in rawPoly) {
    if (pt is List && pt.length >= 2) {
      final lat = (pt[0] as num?)?.toDouble();
      final lng = (pt[1] as num?)?.toDouble();
      if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
        polygon.add(LatLng(lat, lng));
      }
    }
  }

  return ConsolidatedFeedPayload(
    items: items,
    polygon: polygon,
    serverRegion: (decoded['tileRegion'] ?? 'row').toString(),
    wazeStale: decoded['wazeStale'] == true,
    wazeError: decoded['wazeError']?.toString(),
  );
}

class ConsolidatedApiService {
  ConsolidatedApiService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 10);
  static const _kFeedCacheKey = 'consolidated.feed_cache_v2';
  static const _kQueueKey = 'consolidated.offline_queue_v2';

  String _cleanBase(String url) {
    final t = url.trim();
    return t.endsWith('/') ? t.substring(0, t.length - 1) : t;
  }

  Map<String, String> _buildHeaders({
    required String apiToken,
    bool jsonBody = false,
  }) {
    final trimmed = apiToken.trim();
    return {
      'Accept': 'application/json',
      if (jsonBody) 'Content-Type': 'application/json; charset=UTF-8',
      if (trimmed.isNotEmpty) ...{
        'Authorization': 'Bearer $trimmed',
        'X-Api-Token': trimmed,
      },
    };
  }

  Future<ConsolidatedFeedPayload> fetchConsolidatedFeed({
    required String baseUrl,
    required String apiToken,
  }) async {
    final uri = Uri.parse('${_cleanBase(baseUrl)}/api/consolidated-feed');
    final response = await _client
        .get(uri, headers: _buildHeaders(apiToken: apiToken))
        .timeout(_timeout);

    if (response.statusCode == 401) {
      throw const UnauthorizedApiException(
        'Token API faltante o inválido (401). Configúralo en ⚙️.',
      );
    }

    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode} desde API del Partner');
    }

    final utf8Body = utf8.decode(response.bodyBytes);
    try {
      await saveRawFeedCache(utf8Body);
    } catch (_) {
      // No interrumpir lectura en vivo si el almacenamiento local falla
    }
    return compute(parseConsolidatedFeedBody, utf8Body);
  }

  Future<ConsolidatedFeedPayload?> loadCachedConsolidatedFeed() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFeedCacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return await compute(parseConsolidatedFeedBody, raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveRawFeedCache(String rawJson) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFeedCacheKey, rawJson);
  }

  /// Envía una mutación al servidor (`POST /api/events`).
  Future<MapHazardItem> postEventMutation({
    required String baseUrl,
    required String apiToken,
    required EventMutationDraft draft,
  }) async {
    final uri = Uri.parse('${_cleanBase(baseUrl)}/api/events');
    final response = await _client
        .post(
          uri,
          headers: _buildHeaders(apiToken: apiToken, jsonBody: true),
          body: jsonEncode(draft.toJson()),
        )
        .timeout(_timeout);

    if (response.statusCode == 401) {
      throw const UnauthorizedApiException(
        'Token API faltante o inválido (401). Configúralo en ⚙️.',
      );
    }

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception('Error HTTP ${response.statusCode}');
    }

    final decoded =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final evJson = (decoded['event'] as Map<String, dynamic>?) ?? decoded;
    return MapHazardItem.fromConsolidatedJson(evJson);
  }

  Future<List<EventMutationDraft>> loadPendingQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kQueueKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(EventMutationDraft.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> enqueueOfflineMutation(EventMutationDraft draft) async {
    final queue = (await loadPendingQueue()).toList();
    queue.removeWhere(
      (q) =>
          q.localMutationId == draft.localMutationId ||
          (draft.existingPartnerId != null &&
              q.existingPartnerId == draft.existingPartnerId) ||
          (draft.wazeUuid != null &&
              draft.wazeUuid!.isNotEmpty &&
              q.wazeUuid == draft.wazeUuid),
    );
    queue.add(draft);
    await _savePendingQueue(queue);
  }

  Future<int> flushPendingQueue({
    required String baseUrl,
    required String apiToken,
  }) async {
    final queue = await loadPendingQueue();
    if (queue.isEmpty) return 0;

    final remaining = <EventMutationDraft>[];
    var synced = 0;

    for (final item in queue) {
      try {
        await postEventMutation(
          baseUrl: baseUrl,
          apiToken: apiToken,
          draft: item,
        );
        synced++;
      } catch (_) {
        remaining.add(item);
      }
    }

    await _savePendingQueue(remaining);
    return synced;
  }

  Future<void> _savePendingQueue(List<EventMutationDraft> queue) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kQueueKey,
      jsonEncode(queue.map((e) => e.toJson()).toList()),
    );
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/hazard_models.dart';

class PartnerFeedService {
  PartnerFeedService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 10);
  static const _kLocalCacheKey = 'partner.verifications_cache_v1';

  /// Obtiene los eventos verificados del feed propio del Partner y los combina
  /// con cualquier verificación registrada en terreno pendiente de sincronizar.
  Future<(List<PartnerVerifiedEvent>, bool isRemoteReachable)>
  fetchPartnerEvents({required String partnerFeedUrl}) async {
    final localCached = await loadLocalCache();
    final pendingLocal = localCached.where((e) => e.pendingSync).toList();

    final trimmed = partnerFeedUrl.trim();
    if (trimmed.isEmpty) {
      return (
        localCached
            .where((e) => e.status != VerificationStatus.resolved)
            .toList(),
        false,
      );
    }

    try {
      final response = await _client
          .get(
            Uri.parse(trimmed),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(_timeout);

      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final utf8Body = utf8.decode(response.bodyBytes);
      final dynamic decoded = jsonDecode(utf8Body);

      final List<dynamic> rawList;
      if (decoded is Map<String, dynamic>) {
        rawList =
            (decoded['events'] as List<dynamic>?) ??
            (decoded['alerts'] as List<dynamic>?) ??
            const <dynamic>[];
      } else if (decoded is List<dynamic>) {
        rawList = decoded;
      } else {
        throw const FormatException('Formato inesperado en feed del partner');
      }

      final remoteEvents = <PartnerVerifiedEvent>[];
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          try {
            remoteEvents.add(PartnerVerifiedEvent.fromJson(item));
          } catch (_) {
            // Ignorar entradas malformadas individuales
          }
        }
      }

      // Conservar cambios locales aún pendientes de envío por encima de remotos
      final mergedById = <String, PartnerVerifiedEvent>{
        for (final r in remoteEvents) r.id: r,
        for (final p in pendingLocal) p.id: p,
      };
      final result = mergedById.values.toList();
      await saveLocalCache(result);

      return (
        result.where((e) => e.status != VerificationStatus.resolved).toList(),
        true,
      );
    } catch (_) {
      return (
        localCached
            .where((e) => e.status != VerificationStatus.resolved)
            .toList(),
        false,
      );
    }
  }

  /// Registra o actualiza una verificación en el repositorio del Partner.
  /// Si el servidor no está disponible en terreno, persiste localmente con `pendingSync: true`.
  Future<PartnerVerifiedEvent> submitVerification({
    required String partnerApiBaseUrl,
    required PartnerVerifiedEvent draft,
  }) async {
    final cleanBase = partnerApiBaseUrl.endsWith('/')
        ? partnerApiBaseUrl.substring(0, partnerApiBaseUrl.length - 1)
        : partnerApiBaseUrl;

    try {
      final response = await _client
          .post(
            Uri.parse('$cleanBase/api/verifications'),
            headers: const {
              'Content-Type': 'application/json; charset=UTF-8',
              'Accept': 'application/json',
            },
            body: jsonEncode(draft.toJson()),
          )
          .timeout(_timeout);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        final eventJson =
            (decoded['event'] as Map<String, dynamic>?) ?? decoded;
        final saved = PartnerVerifiedEvent.fromJson(eventJson)
            .copyWith(pendingSync: false);
        await _upsertInLocalCache(saved, oldDraftId: draft.id);
        return saved;
      }
      throw Exception('Error HTTP ${response.statusCode}');
    } catch (_) {
      final offlineSaved = draft.copyWith(pendingSync: true);
      await _upsertInLocalCache(offlineSaved);
      return offlineSaved;
    }
  }

  /// Sincroniza con el backend todas las verificaciones que hayan quedado en cola offline.
  Future<int> syncPendingVerifications({
    required String partnerApiBaseUrl,
  }) async {
    final cache = await loadLocalCache();
    final pending = cache.where((e) => e.pendingSync).toList();
    if (pending.isEmpty) return 0;

    var syncedCount = 0;
    for (final item in pending) {
      final saved = await submitVerification(
        partnerApiBaseUrl: partnerApiBaseUrl,
        draft: item.copyWith(pendingSync: false),
      );
      if (!saved.pendingSync) {
        syncedCount++;
      }
    }
    return syncedCount;
  }

  Future<List<PartnerVerifiedEvent>> loadLocalCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLocalCacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(PartnerVerifiedEvent.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveLocalCache(List<PartnerVerifiedEvent> events) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(events.map((e) => e.toJson()).toList());
    await prefs.setString(_kLocalCacheKey, encoded);
  }

  Future<void> _upsertInLocalCache(
    PartnerVerifiedEvent event, {
    String? oldDraftId,
  }) async {
    final current = (await loadLocalCache()).toList();
    current.removeWhere(
      (e) =>
          e.id == event.id ||
          (oldDraftId != null && e.id == oldDraftId) ||
          (event.wazeUuid != null &&
              event.wazeUuid!.isNotEmpty &&
              e.wazeUuid == event.wazeUuid),
    );
    current.insert(0, event);
    await saveLocalCache(current);
  }
}

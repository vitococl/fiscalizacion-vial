import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/hazard_models.dart';

class SettingsService {
  static const _kWazeFeedUrl = 'settings.waze_feed_url';
  static const _kPartnerFeedUrl = 'settings.partner_feed_url';
  static const _kPartnerApiBaseUrl = 'settings.partner_api_base_url';
  static const _kTileRegion = 'settings.tile_region';
  static const _kVehicleId = 'settings.vehicle_id';
  static const _kShowPolygon = 'settings.show_polygon';

  static const _envBackendUrl = String.fromEnvironment('DEFAULT_BACKEND_URL');

  static String get defaultBackendBaseUrl {
    if (_envBackendUrl.isNotEmpty) {
      return _stripTrailingSlash(_envBackendUrl);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:3000';
    }
    return 'http://localhost:3000';
  }

  Future<AppFeedSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final base = prefs.getString(_kPartnerApiBaseUrl)?.trim();
    final effectiveBase = (base != null && base.isNotEmpty)
        ? _stripTrailingSlash(base)
        : defaultBackendBaseUrl;

    final wazeUrl = prefs.getString(_kWazeFeedUrl)?.trim();
    final partnerUrl = prefs.getString(_kPartnerFeedUrl)?.trim();

    return AppFeedSettings(
      wazeFeedUrl: (wazeUrl != null && wazeUrl.isNotEmpty)
          ? wazeUrl
          : '$effectiveBase/api/waze-feed',
      partnerFeedUrl: (partnerUrl != null && partnerUrl.isNotEmpty)
          ? partnerUrl
          : '$effectiveBase/api/partner-feed',
      partnerApiBaseUrl: effectiveBase,
      tileRegion: WazeTileRegion.fromId(
        prefs.getString(_kTileRegion) ?? 'auto',
      ),
      vehicleId: prefs.getString(_kVehicleId)?.trim().isNotEmpty == true
          ? prefs.getString(_kVehicleId)!.trim()
          : 'MOVIL-01',
      showPolygonOutline: prefs.getBool(_kShowPolygon) ?? true,
    );
  }

  Future<void> saveSettings(AppFeedSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanBase = _stripTrailingSlash(settings.partnerApiBaseUrl.trim());
    await prefs.setString(_kWazeFeedUrl, settings.wazeFeedUrl.trim());
    await prefs.setString(_kPartnerFeedUrl, settings.partnerFeedUrl.trim());
    await prefs.setString(_kPartnerApiBaseUrl, cleanBase);
    await prefs.setString(_kTileRegion, settings.tileRegion.id);
    await prefs.setString(_kVehicleId, settings.vehicleId.trim());
    await prefs.setBool(_kShowPolygon, settings.showPolygonOutline);
  }

  static String _stripTrailingSlash(String input) {
    return input.endsWith('/') ? input.substring(0, input.length - 1) : input;
  }
}

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/hazard_models.dart';

class SettingsService {
  static const _kPartnerApiBaseUrl = 'settings.partner_api_base_url';
  static const _kApiToken = 'settings.api_token';
  static const _kTileRegion = 'settings.tile_region';
  static const _kVehicleId = 'settings.vehicle_id';
  static const _kShowPolygon = 'settings.show_polygon';
  static const _kAutoRefreshMinutes = 'settings.auto_refresh_minutes';

  static const _envBackendUrl = String.fromEnvironment('DEFAULT_BACKEND_URL');
  static const _envApiToken = String.fromEnvironment('DEFAULT_API_TOKEN');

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

    final savedToken = prefs.getString(_kApiToken);
    final effectiveToken = savedToken != null
        ? savedToken.trim()
        : _envApiToken.trim();

    final mins = (prefs.getInt(_kAutoRefreshMinutes) ?? 1).clamp(1, 120);

    return AppFeedSettings(
      partnerApiBaseUrl: effectiveBase,
      apiToken: effectiveToken,
      tileRegion: WazeTileRegion.fromId(
        prefs.getString(_kTileRegion) ?? 'auto',
      ),
      vehicleId: prefs.getString(_kVehicleId)?.trim().isNotEmpty == true
          ? prefs.getString(_kVehicleId)!.trim()
          : 'MOVIL-01',
      showPolygonOutline: prefs.getBool(_kShowPolygon) ?? true,
      autoRefreshMinutes: mins,
    );
  }

  Future<void> saveSettings(AppFeedSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanBase = _stripTrailingSlash(settings.partnerApiBaseUrl.trim());
    await prefs.setString(_kPartnerApiBaseUrl, cleanBase);
    await prefs.setString(_kApiToken, settings.apiToken.trim());
    await prefs.setString(_kTileRegion, settings.tileRegion.id);
    await prefs.setString(_kVehicleId, settings.vehicleId.trim());
    await prefs.setBool(_kShowPolygon, settings.showPolygonOutline);
    await prefs.setInt(
      _kAutoRefreshMinutes,
      settings.autoRefreshMinutes.clamp(1, 120),
    );
  }

  static String _stripTrailingSlash(String input) {
    return input.endsWith('/') ? input.substring(0, input.length - 1) : input;
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../data/repositories/hazards_repository.dart';
import '../../../../data/services/settings_service.dart';
import '../../../../domain/models/hazard_category.dart';
import '../../../../domain/models/hazard_models.dart';
import '../../../../domain/models/pin_color_group.dart';

class HazardsViewModel extends ChangeNotifier {
  HazardsViewModel({required this.repository, required this.settingsService});

  final HazardsRepository repository;
  final SettingsService settingsService;

  static const _pollInterval = Duration(seconds: 60);
  Timer? _pollTimer;

  AppFeedSettings? _settings;
  AppFeedSettings? get settings => _settings;

  List<MapHazardItem> _allItems = const [];
  List<MapHazardItem> get allItems => _allItems;

  List<LatLng> _polygonPoints = const [];
  List<LatLng> get polygonPoints => _polygonPoints;

  LatLngBounds? _operationalBounds;
  LatLngBounds? get operationalBounds => _operationalBounds;

  bool _isLoading = true;
  bool get isLoading => _isLoading;

  bool _isRefreshing = false;
  bool get isRefreshing => _isRefreshing;

  bool _isWazeStale = false;
  bool get isWazeStale => _isWazeStale;

  bool _isPartnerBackendOnline = false;
  bool get isPartnerBackendOnline => _isPartnerBackendOnline;

  int _pendingOfflineCount = 0;
  int get pendingOfflineCount => _pendingOfflineCount;

  DateTime? _lastSuccessfulUpdate;
  DateTime? get lastSuccessfulUpdate => _lastSuccessfulUpdate;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  final Set<HazardCategory> _selectedCategories = {...HazardCategory.values};
  Set<HazardCategory> get selectedCategories =>
      Set.unmodifiable(_selectedCategories);

  final Set<PinColorGroup> _selectedColors = {...PinColorGroup.values};
  Set<PinColorGroup> get selectedColors => Set.unmodifiable(_selectedColors);

  MapHazardItem? _selectedItem;
  MapHazardItem? get selectedItem => _selectedItem;

  bool _needsInitialCameraFit = true;
  bool get needsInitialCameraFit => _needsInitialCameraFit;

  String get tileUrlTemplate {
    final s = _settings;
    if (s == null) {
      return 'https://worldtiles{s}.waze.com/tiles/{z}/{x}/{y}.png';
    }
    return s.tileRegion.resolveTileUrlTemplate(s.wazeFeedUrl);
  }

  List<MapHazardItem> get filteredItems {
    return _allItems
        .where(
          (item) =>
              _selectedCategories.contains(item.category) &&
              _selectedColors.contains(item.colorGroup),
        )
        .toList();
  }

  /// Orden de dibujo en el mapa: morados primero, luego verdes, luego amarillo -> naranja -> rojo
  /// y el elemento seleccionado siempre arriba del todo.
  List<MapHazardItem> get mapOrderedFilteredItems {
    final list = filteredItems.toList();
    list.sort((a, b) {
      if (_selectedItem?.id == a.id) return 1;
      if (_selectedItem?.id == b.id) return -1;
      return _zOrderWeight(a).compareTo(_zOrderWeight(b));
    });
    return list;
  }

  int _zOrderWeight(MapHazardItem item) {
    return switch (item.colorGroup) {
      PinColorGroup.verifiedDiscardedPurple => 1,
      PinColorGroup.verifiedExistingGreen => 2,
      PinColorGroup.wazeLowYellow => 3,
      PinColorGroup.wazeMedOrange => 4,
      PinColorGroup.wazeHighRed => 5,
    };
  }

  int countForColor(PinColorGroup colorGroup) {
    var total = 0;
    for (final item in _allItems) {
      if (item.colorGroup == colorGroup &&
          _selectedCategories.contains(item.category)) {
        total++;
      }
    }
    return total;
  }

  int countForCategory(HazardCategory category) {
    var total = 0;
    for (final item in _allItems) {
      if (item.category == category &&
          _selectedColors.contains(item.colorGroup)) {
        total++;
      }
    }
    return total;
  }

  Future<void> initialize() async {
    _isLoading = true;
    notifyListeners();

    _settings = await settingsService.loadSettings();
    await refreshFeeds(isBackgroundPoll: false);

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      refreshFeeds(isBackgroundPoll: true);
    });
  }

  void markInitialCameraFitDone() {
    _needsInitialCameraFit = false;
  }

  Future<void> refreshFeeds({bool isBackgroundPoll = false}) async {
    final currentSettings = _settings;
    if (currentSettings == null) return;

    if (!isBackgroundPoll) {
      _isRefreshing = true;
      notifyListeners();
    }

    try {
      final snapshot = await repository.refreshAll(currentSettings);
      _applySnapshot(snapshot);
    } finally {
      _isLoading = false;
      _isRefreshing = false;
      notifyListeners();
    }
  }

  void _applySnapshot(HazardsSnapshot snapshot) {
    _allItems = snapshot.items;
    _polygonPoints = snapshot.polygonPoints;
    _operationalBounds = snapshot.operationalBounds;
    _isWazeStale = snapshot.isWazeStale;
    _isPartnerBackendOnline = snapshot.isPartnerBackendOnline;
    _pendingOfflineCount = snapshot.pendingOfflineCount;
    _lastSuccessfulUpdate = snapshot.lastSuccessfulUpdate;
    _errorMessage = snapshot.errorMessage;

    if (_selectedItem != null) {
      MapHazardItem? updatedMatch;
      for (final item in _allItems) {
        if (item.id == _selectedItem!.id) {
          updatedMatch = item;
          break;
        }
      }
      _selectedItem = updatedMatch;
    }
  }

  void toggleCategory(HazardCategory category) {
    if (_selectedCategories.contains(category)) {
      if (_selectedCategories.length > 1) {
        _selectedCategories.remove(category);
      }
    } else {
      _selectedCategories.add(category);
    }
    _clearSelectionIfFilteredOut();
    notifyListeners();
  }

  void selectAllCategories() {
    _selectedCategories.addAll(HazardCategory.values);
    notifyListeners();
  }

  void toggleColorGroup(PinColorGroup group) {
    if (_selectedColors.contains(group)) {
      if (_selectedColors.length > 1) {
        _selectedColors.remove(group);
      }
    } else {
      _selectedColors.add(group);
    }
    _clearSelectionIfFilteredOut();
    notifyListeners();
  }

  void selectAllColors() {
    _selectedColors.addAll(PinColorGroup.values);
    notifyListeners();
  }

  void _clearSelectionIfFilteredOut() {
    final sel = _selectedItem;
    if (sel == null) return;
    if (!_selectedCategories.contains(sel.category) ||
        !_selectedColors.contains(sel.colorGroup)) {
      _selectedItem = null;
    }
  }

  void selectItem(MapHazardItem? item) {
    _selectedItem = item;
    notifyListeners();
  }

  Future<PartnerVerifiedEvent?> submitVerification({
    required MapHazardItem target,
    required VerificationStatus status,
    required SeverityLevel severity,
    required String notes,
    required String vehicleId,
    String? photoBase64,
  }) async {
    final currentSettings = _settings;
    if (currentSettings == null) return null;

    final trimmedVehicle = vehicleId.trim();
    if (trimmedVehicle.isNotEmpty &&
        trimmedVehicle != currentSettings.vehicleId) {
      final updatedSettings = currentSettings.copyWith(
        vehicleId: trimmedVehicle,
      );
      _settings = updatedSettings;
      await settingsService.saveSettings(updatedSettings);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final draft = PartnerVerifiedEvent(
      id:
          target.partnerEvent?.id ??
          'local_${target.wazeAlert?.uuid ?? now.toString()}',
      wazeUuid: target.wazeAlert?.uuid ?? target.partnerEvent?.wazeUuid,
      category: target.category,
      subtype:
          target.wazeAlert?.rawSubtype ?? target.partnerEvent?.subtype ?? '',
      status: status,
      severity: status == VerificationStatus.discarded
          ? SeverityLevel.none
          : severity,
      position: target.position,
      street: target.street,
      city: target.city,
      notes: notes.trim(),
      vehicleId: trimmedVehicle,
      photoBase64: photoBase64 ?? target.partnerEvent?.photoBase64,
      reportedAtMillis:
          target.wazeAlert?.pubMillis ?? target.partnerEvent?.reportedAtMillis,
      verifiedAtMillis: now,
      updatedAtMillis: now,
    );

    _isRefreshing = true;
    notifyListeners();

    try {
      final snapshot = await repository.recordVerification(
        settings: _settings!,
        draft: draft,
      );
      _applySnapshot(snapshot);

      // Seleccionar automáticamente el nuevo pin verificado si sigue visible en filtros
      if (status != VerificationStatus.resolved) {
        for (final item in _allItems) {
          if (item.isPartnerVerified &&
              (item.partnerEvent?.wazeUuid == draft.wazeUuid ||
                  item.partnerEvent?.id == draft.id ||
                  (item.position.latitude - draft.position.latitude).abs() <
                      0.0002)) {
            if (_selectedCategories.contains(item.category) &&
                _selectedColors.contains(item.colorGroup)) {
              _selectedItem = item;
            }
            break;
          }
        }
      } else {
        _selectedItem = null;
      }

      return draft;
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  Future<void> saveNewSettings(AppFeedSettings updated) async {
    final urlsChanged =
        _settings?.wazeFeedUrl != updated.wazeFeedUrl ||
        _settings?.partnerFeedUrl != updated.partnerFeedUrl;
    _settings = updated;
    await settingsService.saveSettings(updated);
    if (urlsChanged) {
      _needsInitialCameraFit = true;
    }
    await refreshFeeds(isBackgroundPoll: false);
  }

  /// Abre la app de Waze directamente con navegación hacia las coordenadas del evento.
  Future<bool> navigateWithWaze(LatLng destination) async {
    final lat = destination.latitude.toStringAsFixed(6);
    final lng = destination.longitude.toStringAsFixed(6);

    final nativeWazeUri = Uri.parse('waze://?ll=$lat,$lng&navigate=yes');
    final universalWazeUri = Uri.parse(
      'https://waze.com/ul?ll=$lat,$lng&navigate=yes',
    );

    if (!kIsWeb) {
      try {
        final launchedNative = await launchUrl(
          nativeWazeUri,
          mode: LaunchMode.externalApplication,
        );
        if (launchedNative) return true;
      } catch (_) {
        // Continuar a enlace universal HTTPS de Waze
      }
    }

    return launchUrl(universalWazeUri, mode: LaunchMode.externalApplication);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }
}

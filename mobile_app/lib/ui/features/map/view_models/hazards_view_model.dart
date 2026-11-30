import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../data/repositories/hazards_repository.dart';
import '../../../../data/services/location_service.dart';
import '../../../../data/services/settings_service.dart';
import '../../../../domain/models/hazard_category.dart';
import '../../../../domain/models/hazard_models.dart';
import '../../../../domain/models/pin_color_group.dart';

class HazardsViewModel extends ChangeNotifier {
  HazardsViewModel({
    required this.repository,
    required this.settingsService,
    required this.locationService,
  });

  final HazardsRepository repository;
  final SettingsService settingsService;
  final LocationService locationService;

  static const _lifecycleChannel = MethodChannel(
    'cl.partner.fiscalizacion/app_lifecycle',
  );
  static const _backgroundAutoCloseDuration = Duration(minutes: 10);

  Timer? _pollTimer;
  Timer? _backgroundCloseTimer;
  DateTime? _backgroundEnteredAt;
  StreamSubscription<VehicleLocationSnapshot>? _locationSub;

  AppFeedSettings? _settings;
  AppFeedSettings? get settings => _settings;

  List<MapHazardItem> _allItems = const [];
  List<MapHazardItem> get allItems => _allItems;

  List<LatLng> _polygonPoints = const [];
  List<LatLng> get polygonPoints => _polygonPoints;

  LatLngBounds? _operationalBounds;
  LatLngBounds? get operationalBounds => _operationalBounds;

  String _serverRegion = 'row';

  bool _isLoading = true;
  bool get isLoading => _isLoading;

  bool _isRefreshing = false;
  bool get isRefreshing => _isRefreshing;

  bool _isStaleOrOffline = false;
  bool get isStaleOrOffline => _isStaleOrOffline;

  bool _isBackendOnline = false;
  bool get isBackendOnline => _isBackendOnline;

  int _pendingOfflineCount = 0;
  int get pendingOfflineCount => _pendingOfflineCount;

  DateTime? _lastSuccessfulUpdate;
  DateTime? get lastSuccessfulUpdate => _lastSuccessfulUpdate;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  LatLng? _vehiclePosition;
  LatLng? get vehiclePosition => _vehiclePosition;

  double? _vehicleHeading;
  double? get vehicleHeading => _vehicleHeading;

  final Set<HazardCategory> _selectedCategories = {...HazardCategory.values};
  Set<HazardCategory> get selectedCategories =>
      Set.unmodifiable(_selectedCategories);

  /// Por defecto (A4): mostrar trabajo activo (reportes Waze + Validado),
  /// dejando Descartado y Solucionado desactivados inicialmente.
  final Set<PinColorGroup> _selectedColors = {
    PinColorGroup.wazeHigh,
    PinColorGroup.wazeMedium,
    PinColorGroup.wazeLow,
    PinColorGroup.validated,
  };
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
    return s.tileRegion.resolveTileUrlTemplate(serverRegion: _serverRegion);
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
      PinColorGroup.discarded => 1,
      PinColorGroup.solved => 2,
      PinColorGroup.validated => 3,
      PinColorGroup.wazeLow => 4,
      PinColorGroup.wazeMedium => 5,
      PinColorGroup.wazeHigh => 6,
    };
  }

  double? distanceFromVehicleMeters(LatLng target) {
    final vp = _vehiclePosition;
    if (vp == null) return null;
    return HazardsRepository.haversineMeters(vp, target);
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
    _initVehicleTracking();
    _rescheduleAutoRefresh();
  }

  void _rescheduleAutoRefresh() {
    _pollTimer?.cancel();
    final mins = (_settings?.autoRefreshMinutes ?? 1).clamp(1, 120);
    _pollTimer = Timer.periodic(Duration(minutes: mins), (_) {
      refreshFeeds(isBackgroundPoll: true);
    });
  }

  Future<void> _initVehicleTracking() async {
    final initial = await locationService.getCurrentLocation(
      requestPermissionIfNeeded: true,
    );
    if (initial != null) {
      _vehiclePosition = initial.position;
      _vehicleHeading = initial.heading;
      notifyListeners();
    }

    await _locationSub?.cancel();
    _locationSub = locationService.watchLocation().listen((snap) {
      _vehiclePosition = snap.position;
      _vehicleHeading = snap.heading;
      notifyListeners();
    }, onError: (_) {});
  }

  Future<LatLng?> refreshVehicleLocation() async {
    final snap = await locationService.getCurrentLocation(
      requestPermissionIfNeeded: true,
    );
    if (snap != null) {
      _vehiclePosition = snap.position;
      _vehicleHeading = snap.heading;
      notifyListeners();
      return snap.position;
    }
    return _vehiclePosition;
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
    _serverRegion = snapshot.serverRegion;
    _isStaleOrOffline = snapshot.isStaleOrOffline;
    _isBackendOnline = snapshot.isBackendOnline;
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

  /// Registra el cambio de estado de un evento existente o un nuevo hallazgo propio del móvil (3.3).
  Future<bool> submitEvent({
    MapHazardItem? existingTarget,
    required LatLng position,
    required HazardCategory category,
    required VerificationStatus status,
    required SeverityLevel severity,
    required String street,
    required String city,
    required String notes,
    required String vehicleId,
    String? photoBase64,
  }) async {
    final currentSettings = _settings;
    if (currentSettings == null) return false;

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
    final magvar =
        existingTarget?.magvar ??
        (_vehicleHeading != null ? _vehicleHeading!.round() % 360 : null);

    final draft = EventMutationDraft(
      localMutationId: 'local_$now',
      existingPartnerId: existingTarget?.isPartnerVerified == true
          ? existingTarget!.id
          : null,
      wazeUuid: existingTarget?.wazeUuid,
      sourceOrigin: existingTarget != null
          ? existingTarget.sourceOrigin
          : 'inspector',
      category: category,
      subtype: existingTarget?.subtype ?? '',
      status: status,
      severity: status == VerificationStatus.validated
          ? severity
          : SeverityLevel.none,
      position: position,
      magvar: magvar,
      street: street.trim(),
      city: city.trim(),
      notes: notes.trim(),
      vehicleId: trimmedVehicle,
      photoBase64: photoBase64 ?? existingTarget?.photoBase64,
      verifiedAtMillis: now,
    );

    _isRefreshing = true;
    notifyListeners();

    try {
      final (snapshot, resultingId, queuedOffline) = await repository
          .submitMutation(settings: _settings!, draft: draft);
      _applySnapshot(snapshot);

      MapHazardItem? nextSelection;
      for (final item in _allItems) {
        if (item.id == resultingId || item.id == 'partner_$resultingId') {
          if (_selectedCategories.contains(item.category) &&
              _selectedColors.contains(item.colorGroup)) {
            nextSelection = item;
          }
          break;
        }
      }
      _selectedItem = nextSelection;
      return queuedOffline;
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  Future<void> saveNewSettings(AppFeedSettings updated) async {
    final urlChanged =
        _settings?.partnerApiBaseUrl != updated.partnerApiBaseUrl;
    _settings = updated;
    await settingsService.saveSettings(updated);
    _rescheduleAutoRefresh();
    if (urlChanged) {
      _needsInitialCameraFit = true;
    }
    await refreshFeeds(isBackgroundPoll: false);
  }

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

  /// Pausa GPS y refrescos periódicos al pasar a segundo plano y programa auto-cierre a los 10 min.
  void onEnterBackground() {
    if (_backgroundEnteredAt != null) return;
    _backgroundEnteredAt = DateTime.now();
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_locationSub != null && !_locationSub!.isPaused) {
      _locationSub!.pause();
    }
    _backgroundCloseTimer?.cancel();
    _backgroundCloseTimer = Timer(_backgroundAutoCloseDuration, () {
      closeApplication();
    });
  }

  /// Reanuda GPS y refrescos cuando la app vuelve a primer plano antes de los 10 min.
  void onEnterForeground() {
    final enteredAt = _backgroundEnteredAt;
    _backgroundEnteredAt = null;
    _backgroundCloseTimer?.cancel();
    _backgroundCloseTimer = null;

    if (_locationSub != null && _locationSub!.isPaused) {
      _locationSub!.resume();
    }
    _rescheduleAutoRefresh();

    if (enteredAt != null &&
        DateTime.now().difference(enteredAt) >= const Duration(seconds: 30)) {
      refreshFeeds(isBackgroundPoll: true);
    }
  }

  /// Libera recursos activos y solicita al sistema cerrar por completo la aplicación.
  Future<void> closeApplication() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _backgroundCloseTimer?.cancel();
    _backgroundCloseTimer = null;
    await _locationSub?.cancel();
    _locationSub = null;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _lifecycleChannel.invokeMethod<void>('closeApp');
        return;
      } catch (_) {
        // Respaldo estándar si el canal nativo falla
      }
    }
    await SystemNavigator.pop();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _backgroundCloseTimer?.cancel();
    _locationSub?.cancel();
    super.dispose();
  }
}

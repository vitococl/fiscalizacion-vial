import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

class VehicleLocationSnapshot {
  const VehicleLocationSnapshot({required this.position, this.heading});

  final LatLng position;
  final double? heading;
}

class LocationService {
  Future<VehicleLocationSnapshot?> getCurrentLocation({
    bool requestPermissionIfNeeded = true,
  }) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied &&
          requestPermissionIfNeeded) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 6),
        ),
      );
      return VehicleLocationSnapshot(
        position: LatLng(pos.latitude, pos.longitude),
        heading: pos.heading.isFinite && pos.heading >= 0 ? pos.heading : null,
      );
    } catch (_) {
      return null;
    }
  }

  Stream<VehicleLocationSnapshot> watchLocation() {
    const settings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10,
    );
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (pos) => VehicleLocationSnapshot(
        position: LatLng(pos.latitude, pos.longitude),
        heading: pos.heading.isFinite && pos.heading >= 0 ? pos.heading : null,
      ),
    );
  }
}

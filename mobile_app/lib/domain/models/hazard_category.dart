import 'package:flutter/material.dart';

/// Categorías de peligros viales de carácter permanente / supervisión municipal.
enum HazardCategory {
  pothole(
    id: 'pothole',
    label: 'Bache',
    fullLabel: 'Bache / Daño en calzada',
    icon: Icons.layers_clear_rounded,
    matchingRadiusMeters: 50.0,
  ),
  trafficLight(
    id: 'traffic_light',
    label: 'Semáforo',
    fullLabel: 'Falla de semáforo',
    icon: Icons.traffic_rounded,
    matchingRadiusMeters: 90.0,
  ),
  missingSign(
    id: 'missing_sign',
    label: 'Señal faltante',
    fullLabel: 'Señalética faltante o dañada',
    icon: Icons.signpost_rounded,
    matchingRadiusMeters: 50.0,
  ),
  construction(
    id: 'construction',
    label: 'Construcción',
    fullLabel: 'Construcción / Obras viales',
    icon: Icons.construction_rounded,
    matchingRadiusMeters: 70.0,
  ),
  laneClosed(
    id: 'lane_closed',
    label: 'Pista cerrada',
    fullLabel: 'Pista o calzada bloqueada',
    icon: Icons.remove_road_rounded,
    matchingRadiusMeters: 70.0,
  ),
  objectOnRoad(
    id: 'object_on_road',
    label: 'Obstáculo',
    fullLabel: 'Objeto o derrame en la vía',
    icon: Icons.report_problem_rounded,
    matchingRadiusMeters: 50.0,
  ),
  generalHazard(
    id: 'general_hazard',
    label: 'Otro peligro',
    fullLabel: 'Peligro vial en calzada o berma',
    icon: Icons.warning_amber_rounded,
    matchingRadiusMeters: 50.0,
  );

  const HazardCategory({
    required this.id,
    required this.label,
    required this.fullLabel,
    required this.icon,
    required this.matchingRadiusMeters,
  });

  final String id;
  final String label;
  final String fullLabel;
  final IconData icon;
  final double matchingRadiusMeters;

  static HazardCategory fromId(String raw) {
    for (final cat in HazardCategory.values) {
      if (cat.id == raw) return cat;
    }
    return HazardCategory.generalHazard;
  }
}

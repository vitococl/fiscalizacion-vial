import 'package:flutter/material.dart';

/// Categorías de peligros viales de carácter permanente / supervisión municipal.
///
/// Excluye deliberadamente incidentes de emergencia (accidentes, vehículos
/// detenidos, controles policiales), congestión vehicular y fenómenos
/// meteorológicos pasajeros.
enum HazardCategory {
  pothole(
    id: 'pothole',
    label: 'Bache',
    fullLabel: 'Bache / Daño en calzada',
    icon: Icons.layers_clear_rounded,
  ),
  trafficLight(
    id: 'traffic_light',
    label: 'Semáforo',
    fullLabel: 'Falla de semáforo',
    icon: Icons.traffic_rounded,
  ),
  missingSign(
    id: 'missing_sign',
    label: 'Señal faltante',
    fullLabel: 'Señalética faltante o dañada',
    icon: Icons.signpost_rounded,
  ),
  construction(
    id: 'construction',
    label: 'Construcción',
    fullLabel: 'Construcción / Obras viales',
    icon: Icons.construction_rounded,
  ),
  laneClosed(
    id: 'lane_closed',
    label: 'Pista cerrada',
    fullLabel: 'Pista o calzada bloqueada',
    icon: Icons.remove_road_rounded,
  ),
  objectOnRoad(
    id: 'object_on_road',
    label: 'Obstáculo',
    fullLabel: 'Objeto o derrame en la vía',
    icon: Icons.report_problem_rounded,
  ),
  generalHazard(
    id: 'general_hazard',
    label: 'Otro peligro',
    fullLabel: 'Peligro vial en calzada o berma',
    icon: Icons.warning_amber_rounded,
  );

  const HazardCategory({
    required this.id,
    required this.label,
    required this.fullLabel,
    required this.icon,
  });

  final String id;
  final String label;
  final String fullLabel;
  final IconData icon;

  static HazardCategory fromId(String raw) {
    for (final cat in HazardCategory.values) {
      if (cat.id == raw) return cat;
    }
    return HazardCategory.generalHazard;
  }

  /// Clasifica una alerta cruda del feed de Waze Partner Hub.
  ///
  /// Retorna `null` si el evento NO corresponde a infraestructura o peligro
  /// vial de supervisión municipal (ej. accidentes, vehículos detenidos,
  /// clima, policía o atascos).
  static HazardCategory? classifyWazeAlert({
    required String type,
    required String subtype,
  }) {
    final normType = type.trim().toUpperCase();
    final normSub = subtype.trim().toUpperCase();

    // Excluir explícitamente emergencias, tráfico, chat y clima
    if (normType == 'ACCIDENT' ||
        normType == 'POLICE' ||
        normType == 'JAM' ||
        normType == 'CHIT_CHAT' ||
        normType == 'WEATHERHAZARD') {
      return null;
    }

    if (normSub.startsWith('HAZARD_WEATHER')) {
      return null;
    }

    // Excluir vehículos detenidos y animales/atropellos transitorios
    if (normSub == 'HAZARD_ON_ROAD_CAR_STOPPED' ||
        normSub == 'HAZARD_ON_SHOULDER_CAR_STOPPED' ||
        normSub == 'HAZARD_ON_SHOULDER_ANIMALS' ||
        normSub == 'HAZARD_ON_ROAD_ROAD_KILL' ||
        normSub == 'HAZARD_ON_ROAD_ICE') {
      return null;
    }

    // Construcción directa o corte por construcción/peligro
    if (normType == 'CONSTRUCTION' ||
        normSub == 'HAZARD_ON_ROAD_CONSTRUCTION' ||
        normSub == 'ROAD_CLOSED_CONSTRUCTION') {
      return HazardCategory.construction;
    }

    if (normType == 'ROAD_CLOSED') {
      if (normSub == 'ROAD_CLOSED_HAZARD') {
        return HazardCategory.laneClosed;
      }
      // Cortes genéricos o por eventos temporales no son reportes HAZARD municipales
      return null;
    }

    if (normType != 'HAZARD') {
      return null;
    }

    return switch (normSub) {
      'HAZARD_ON_ROAD_POT_HOLE' => HazardCategory.pothole,
      'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT' => HazardCategory.trafficLight,
      'HAZARD_ON_SHOULDER_MISSING_SIGN' => HazardCategory.missingSign,
      'HAZARD_ON_ROAD_LANE_CLOSED' => HazardCategory.laneClosed,
      'HAZARD_ON_ROAD_OBJECT' ||
      'HAZARD_ON_ROAD_OIL' => HazardCategory.objectOnRoad,
      '' ||
      'HAZARD_ON_ROAD' ||
      'HAZARD_ON_SHOULDER' => HazardCategory.generalHazard,
      _ => HazardCategory.generalHazard,
    };
  }
}

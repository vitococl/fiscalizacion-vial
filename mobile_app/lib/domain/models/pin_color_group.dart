import 'package:flutter/material.dart';

/// Clasificación visual y de filtrado por estado / nivel de certeza:
/// - Certeza baja -> Certeza media -> Certeza alta: Confiabilidad estimada por Waze
/// - Validado (morado): Peligro confirmado en terreno
/// - Descartado (azul): Reporte descartado en terreno
/// - Solucionado (verde): Peligro reparado o solucionado
enum PinColorGroup {
  wazeLow(
    id: 'waze_low',
    shortLabel: 'Certeza baja',
    description: 'Reporte Waze · Certeza baja (≤6)',
    representativeColor: Color(0xFFFDD835),
    foregroundColor: Color(0xFF1F1F1F),
  ),
  wazeMedium(
    id: 'waze_medium',
    shortLabel: 'Certeza media',
    description: 'Reporte Waze · Certeza media (7–8)',
    representativeColor: Color(0xFFFB8C00),
    foregroundColor: Colors.white,
  ),
  wazeHigh(
    id: 'waze_high',
    shortLabel: 'Certeza alta',
    description: 'Reporte Waze · Mayor certeza (9–10)',
    representativeColor: Color(0xFFE53935),
    foregroundColor: Colors.white,
  ),
  validated(
    id: 'validated',
    shortLabel: 'Validado',
    description: 'Validado en terreno',
    representativeColor: Color(0xFF7B1FA2), // Morado
    foregroundColor: Colors.white,
  ),
  discarded(
    id: 'discarded',
    shortLabel: 'Descartado',
    description: 'Descartado en terreno',
    representativeColor: Color(0xFF1565C0), // Azul
    foregroundColor: Colors.white,
  ),
  solved(
    id: 'solved',
    shortLabel: 'Solucionado',
    description: 'Solucionado en terreno',
    representativeColor: Color(0xFF2E7D32), // Verde
    foregroundColor: Colors.white,
  );

  const PinColorGroup({
    required this.id,
    required this.shortLabel,
    required this.description,
    required this.representativeColor,
    required this.foregroundColor,
  });

  final String id;
  final String shortLabel;
  final String description;
  final Color representativeColor;
  final Color foregroundColor;

  /// Determina el estado de certeza según la confiabilidad de Waze (`0` a `10`).
  static PinColorGroup fromWazeReliability(int reliability) {
    if (reliability >= 9) {
      return PinColorGroup.wazeHigh;
    }
    if (reliability >= 7) {
      return PinColorGroup.wazeMedium;
    }
    return PinColorGroup.wazeLow;
  }

  /// Calcula un tono gradual exacto desde amarillo (`<=5`) pasando por naranja
  /// hasta rojo intenso (`10`) para reflejar visualmente la confiabilidad de Waze.
  static Color wazeReliabilityGradientColor(int reliability) {
    final clamped = reliability.clamp(5, 10);
    final t = (clamped - 5) / 5.0;
    if (t <= 0.5) {
      return Color.lerp(
        const Color(0xFFFDD835),
        const Color(0xFFFB8C00),
        t * 2.0,
      )!;
    }
    return Color.lerp(
      const Color(0xFFFB8C00),
      const Color(0xFFD32F2F),
      (t - 0.5) * 2.0,
    )!;
  }
}

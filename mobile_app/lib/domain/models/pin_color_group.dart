import 'package:flutter/material.dart';

/// Clasificación de colores para los pines del mapa y filtrado visual:
/// - Amarillo -> Naranja -> Rojo: Confiabilidad estimada por Waze (rojo = mayor certeza)
/// - Verde: Verificado como existente en el feed del partner
/// - Morado: Verificado pero descartado en el feed del partner
enum PinColorGroup {
  wazeLowYellow(
    id: 'yellow',
    shortLabel: 'Amarillo',
    description: 'Waze · Certeza baja (≤6)',
    representativeColor: Color(0xFFFDD835),
    foregroundColor: Color(0xFF1F1F1F),
  ),
  wazeMedOrange(
    id: 'orange',
    shortLabel: 'Naranja',
    description: 'Waze · Certeza media (7–8)',
    representativeColor: Color(0xFFFB8C00),
    foregroundColor: Colors.white,
  ),
  wazeHighRed(
    id: 'red',
    shortLabel: 'Rojo',
    description: 'Waze · Mayor certeza (9–10)',
    representativeColor: Color(0xFFE53935),
    foregroundColor: Colors.white,
  ),
  verifiedExistingGreen(
    id: 'green',
    shortLabel: 'Verde',
    description: 'Verificado existente',
    representativeColor: Color(0xFF2E7D32),
    foregroundColor: Colors.white,
  ),
  verifiedDiscardedPurple(
    id: 'purple',
    shortLabel: 'Morado',
    description: 'Verificado descartado',
    representativeColor: Color(0xFF7B1FA2),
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

  /// Determina el grupo de color según la confiabilidad de Waze (`0` a `10`).
  static PinColorGroup fromWazeReliability(int reliability) {
    if (reliability >= 9) {
      return PinColorGroup.wazeHighRed;
    }
    if (reliability >= 7) {
      return PinColorGroup.wazeMedOrange;
    }
    return PinColorGroup.wazeLowYellow;
  }

  /// Calcula un tono gradual exacto desde amarillo (`<=5`) pasando por ámbar/naranja
  /// hasta rojo intenso (`10`) para reflejar visualmente la confiabilidad de Waze.
  static Color wazeReliabilityGradientColor(int reliability) {
    final clamped = reliability.clamp(5, 10);
    final t = (clamped - 5) / 5.0; // 0.0 en rel<=5, 1.0 en rel=10
    if (t <= 0.5) {
      return Color.lerp(
        const Color(0xFFFDD835), // Amarillo vivo
        const Color(0xFFFB8C00), // Naranja intenso
        t * 2.0,
      )!;
    }
    return Color.lerp(
      const Color(0xFFFB8C00), // Naranja intenso
      const Color(0xFFD32F2F), // Rojo certeza máxima
      (t - 0.5) * 2.0,
    )!;
  }
}

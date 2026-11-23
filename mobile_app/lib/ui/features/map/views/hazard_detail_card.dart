import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../domain/models/hazard_models.dart';

class HazardDetailCard extends StatelessWidget {
  const HazardDetailCard({
    super.key,
    required this.item,
    required this.distanceFromVehicleMeters,
    required this.onClose,
    required this.onZoomToEvent,
    required this.onNavigateWithWaze,
    required this.onVerifyTap,
  });

  final MapHazardItem item;
  final double? distanceFromVehicleMeters;
  final VoidCallback onClose;
  final VoidCallback onZoomToEvent;
  final VoidCallback onNavigateWithWaze;
  final VoidCallback onVerifyTap;

  String _formatElapsed(int epochMillis) {
    if (epochMillis <= 0) return 'Reciente';
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(epochMillis),
    );
    if (diff.inMinutes < 1) return 'Hace instantes';
    if (diff.inMinutes < 60) return 'Hace ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Hace ${diff.inHours} h';
    return 'Hace ${diff.inDays} d';
  }

  String _formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    return '${(meters / 1000.0).toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final coordsText =
        '${item.position.latitude.toStringAsFixed(5)}, ${item.position.longitude.toStringAsFixed(5)}';
    final headingText = item.cardinalHeadingLabel;
    final dist = distanceFromVehicleMeters;

    return Card(
      elevation: 8,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: item.pinColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    item.category.icon,
                    color: item.iconColor,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: item.pinColor.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: item.pinColor.withValues(alpha: 0.65),
                              ),
                            ),
                            child: Text(
                              item.isWazeLive
                                  ? '${item.colorGroup.shortLabel} (${item.reliability ?? 5}/10)'
                                  : (item.status?.label ??
                                        item.colorGroup.shortLabel),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (item.status == VerificationStatus.validated &&
                              item.severity != SeverityLevel.none)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: item.severity.badgeColor.withValues(
                                  alpha: 0.16,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Severidad ${item.severity.label}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: item.severity.badgeColor,
                                ),
                              ),
                            ),
                          if (item.nearbyReportsCount > 1)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE0F2FE),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '×${item.nearbyReportsCount} reportes cercanos',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0369A1),
                                ),
                              ),
                            ),
                          if (item.pendingSync)
                            const Tooltip(
                              message: 'En cola local, pendiente de envío al servidor',
                              child: Icon(
                                Icons.cloud_upload_outlined,
                                size: 16,
                                color: Colors.orange,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.displayTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${item.displaySubtitle} · ${_formatElapsed(item.timestampMillis)}'
                        '${dist != null ? ' · a ${_formatDistance(dist)}' : ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (item.reappearedAfterStatus != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFECEFF1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.replay_circle_filled_rounded,
                      size: 16,
                      color: Color(0xFF37474F),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Reportado nuevamente en Waze >24 h después de marcarse como ${item.reappearedAfterStatus!.label}.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF263238),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (headingText != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.rotate(
                        angle: (item.magvar ?? 0) * (math.pi / 180.0),
                        child: const Icon(
                          Icons.navigation_rounded,
                          size: 15,
                          color: Color(0xFF0277BD),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Sentido $headingText',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                Text(
                  'Coord: $coordsText',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            if (item.isWazeLive) ...[
              const SizedBox(height: 2),
              Text(
                'Confianza: ${item.confidence ?? 0}/10 · Valoración: ${item.reportRating ?? 0}/5 · 👍 ${item.thumbsUp ?? 0}'
                '${item.reportDescription.isNotEmpty ? '\nDetalle Waze: "${item.reportDescription}"' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else ...[
              const SizedBox(height: 2),
              Text(
                'Registrado por: ${item.vehicleId.isNotEmpty ? item.vehicleId : "N/D"}'
                '${item.notes.isNotEmpty ? '\nObservación: ${item.notes}' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (item.photoBase64 != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 84,
                    width: double.infinity,
                    child: Image.memory(
                      base64Decode(item.photoBase64!),
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: onZoomToEvent,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.zoom_in_map_rounded, size: 18),
                  label: const Text('Zoom'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onNavigateWithWaze,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE1F5FE),
                      foregroundColor: const Color(0xFF01579B),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.navigation_rounded, size: 18),
                    label: const Text(
                      'Ir con Waze',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onVerifyTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF1E88E5),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.fact_check_rounded, size: 18),
                    label: Text(
                      item.isWazeLive ? 'Verificar' : 'Cambiar estado',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

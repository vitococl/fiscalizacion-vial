import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../../data/repositories/hazards_repository.dart';
import '../../../../domain/models/hazard_models.dart';

class HazardsListSheet extends StatefulWidget {
  const HazardsListSheet({
    super.key,
    required this.items,
    required this.vehiclePosition,
    required this.onSelectHazard,
  });

  final List<MapHazardItem> items;
  final LatLng? vehiclePosition;
  final ValueChanged<MapHazardItem> onSelectHazard;

  @override
  State<HazardsListSheet> createState() => _HazardsListSheetState();
}

class _HazardsListSheetState extends State<HazardsListSheet> {
  String _query = '';
  late bool _sortByDistance;

  @override
  void initState() {
    super.initState();
    _sortByDistance = widget.vehiclePosition != null;
  }

  String _formatDistance(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000.0).toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.items.toList()
        : widget.items.where((item) {
            return item.displayTitle.toLowerCase().contains(q) ||
                item.city.toLowerCase().contains(q) ||
                item.category.fullLabel.toLowerCase().contains(q);
          }).toList();

    final vp = widget.vehiclePosition;
    if (_sortByDistance && vp != null) {
      filtered.sort((a, b) {
        final dA = HazardsRepository.haversineMeters(vp, a.position);
        final dB = HazardsRepository.haversineMeters(vp, b.position);
        return dA.compareTo(dB);
      });
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade400,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Eventos Visibles (${filtered.length})',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (vp != null)
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      selected: _sortByDistance,
                      avatar: const Icon(Icons.near_me_rounded, size: 15),
                      label: Text(
                        _sortByDistance ? 'Más cercanos' : 'Por prioridad',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onSelected: (v) => setState(() => _sortByDistance = v),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (val) => setState(() => _query = val),
                decoration: InputDecoration(
                  hintText: 'Buscar por calle, comuna o tipo de peligro...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(
                      child: Text(
                        'No hay eventos que coincidan con los filtros actuales.',
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final dist = vp != null
                            ? HazardsRepository.haversineMeters(
                                vp,
                                item.position,
                              )
                            : null;
                        final stateDesc = item.isWazeLive
                            ? '${item.colorGroup.shortLabel} (${item.reliability ?? 5}/10)'
                            : (item.status?.label ??
                                  item.colorGroup.shortLabel);

                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: item.pinColor,
                            foregroundColor: item.iconColor,
                            child: Icon(item.category.icon, size: 20),
                          ),
                          title: Text(
                            item.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${item.displaySubtitle} · $stateDesc'
                            '${item.nearbyReportsCount > 1 ? ' · ×${item.nearbyReportsCount}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: dist != null
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      _formatDistance(dist),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                        color: Color(0xFF0277BD),
                                      ),
                                    ),
                                    const Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                    ),
                                  ],
                                )
                              : const Icon(Icons.my_location_rounded),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onSelectHazard(item);
                          },
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

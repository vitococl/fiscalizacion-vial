import 'package:flutter/material.dart';

import '../../../../domain/models/hazard_models.dart';

class HazardsListSheet extends StatefulWidget {
  const HazardsListSheet({
    super.key,
    required this.items,
    required this.onSelectHazard,
  });

  final List<MapHazardItem> items;
  final ValueChanged<MapHazardItem> onSelectHazard;

  @override
  State<HazardsListSheet> createState() => _HazardsListSheetState();
}

class _HazardsListSheetState extends State<HazardsListSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? widget.items
        : widget.items.where((item) {
            return item.displayTitle.toLowerCase().contains(q) ||
                item.city.toLowerCase().contains(q) ||
                item.category.fullLabel.toLowerCase().contains(q);
          }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.68,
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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Eventos Visibles (${visible.length})',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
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
              child: visible.isEmpty
                  ? const Center(
                      child: Text(
                        'No hay eventos que coincidan con los filtros actuales.',
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = visible[index];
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
                            item.isWazeLive
                                ? '${item.displaySubtitle} · Certeza Waze ${item.wazeAlert!.reliability}/10'
                                : '${item.displaySubtitle} · Partner: ${item.partnerEvent!.status.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.my_location_rounded),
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

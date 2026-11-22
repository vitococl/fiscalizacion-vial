import 'package:flutter/material.dart';

import '../../../../data/services/settings_service.dart';
import '../../../../domain/models/hazard_models.dart';

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({
    super.key,
    required this.currentSettings,
    required this.isPartnerOnline,
    required this.pendingOfflineCount,
  });

  final AppFeedSettings currentSettings;
  final bool isPartnerOnline;
  final int pendingOfflineCount;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _wazeUrlCtrl;
  late final TextEditingController _partnerFeedUrlCtrl;
  late final TextEditingController _partnerApiBaseCtrl;
  late final TextEditingController _vehicleCtrl;
  late WazeTileRegion _region;
  late bool _showPolygon;

  @override
  void initState() {
    super.initState();
    _wazeUrlCtrl = TextEditingController(
      text: widget.currentSettings.wazeFeedUrl,
    );
    _partnerFeedUrlCtrl = TextEditingController(
      text: widget.currentSettings.partnerFeedUrl,
    );
    _partnerApiBaseCtrl = TextEditingController(
      text: widget.currentSettings.partnerApiBaseUrl,
    );
    _vehicleCtrl = TextEditingController(
      text: widget.currentSettings.vehicleId,
    );
    _region = widget.currentSettings.tileRegion;
    _showPolygon = widget.currentSettings.showPolygonOutline;
  }

  @override
  void dispose() {
    _wazeUrlCtrl.dispose();
    _partnerFeedUrlCtrl.dispose();
    _partnerApiBaseCtrl.dispose();
    _vehicleCtrl.dispose();
    super.dispose();
  }

  void _applyBackendBaseToFeeds() {
    final rawBase = _partnerApiBaseCtrl.text.trim();
    final cleanBase = rawBase.endsWith('/')
        ? rawBase.substring(0, rawBase.length - 1)
        : rawBase;
    if (cleanBase.isEmpty) return;
    setState(() {
      _wazeUrlCtrl.text = '$cleanBase/api/waze-feed';
      _partnerFeedUrlCtrl.text = '$cleanBase/api/partner-feed';
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      AppFeedSettings(
        wazeFeedUrl: _wazeUrlCtrl.text.trim(),
        partnerFeedUrl: _partnerFeedUrlCtrl.text.trim(),
        partnerApiBaseUrl: _partnerApiBaseCtrl.text.trim(),
        tileRegion: _region,
        vehicleId: _vehicleCtrl.text.trim(),
        showPolygonOutline: _showPolygon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.settings_suggest_rounded, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Configuración de Feeds y Móvil',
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
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: widget.isPartnerOnline
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFFFF8E1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        widget.isPartnerOnline
                            ? Icons.cloud_done_rounded
                            : Icons.cloud_off_rounded,
                        color: widget.isPartnerOnline
                            ? const Color(0xFF2E7D32)
                            : const Color(0xFFEF6C00),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.isPartnerOnline
                              ? 'Repositorio del Partner conectado'
                              : 'Modo autónomo local activo (${widget.pendingOfflineCount} pendientes de sincronizar)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _wazeUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL Feed Waze Partner Hub (JSON)',
                    helperText: 'Puedes usar el proxy del backend (/api/waze-feed) o una URL directa de Partner Hub',
                    helperMaxLines: 2,
                    prefixIcon: Icon(Icons.rss_feed_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Ingresa la URL del feed de Waze';
                    }
                    final uri = Uri.tryParse(v.trim());
                    if (uri == null || !uri.hasScheme) {
                      return 'Ingresa una URL válida (http:// o https://)';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _partnerFeedUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL Feed Propio del Partner (JSON)',
                    helperText: 'Endpoint JSON que expone los peligros verificados existentes y descartados',
                    helperMaxLines: 2,
                    prefixIcon: Icon(Icons.verified_outlined),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Ingresa la URL del feed del partner';
                    }
                    final uri = Uri.tryParse(v.trim());
                    if (uri == null || !uri.hasScheme) {
                      return 'Ingresa una URL válida';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _partnerApiBaseCtrl,
                  decoration: InputDecoration(
                    labelText: 'URL Base Repositorio Partner (POST/PUT)',
                    helperText:
                        'Emulador Android: http://10.0.2.2:3000 · Red local: http://<IP-PC>:3000 (Defecto: ${SettingsService.defaultBackendBaseUrl})',
                    helperMaxLines: 2,
                    prefixIcon: const Icon(Icons.dns_rounded),
                    suffixIcon: IconButton(
                      tooltip:
                          'Autocompletar URLs de feeds desde este servidor',
                      onPressed: _applyBackendBaseToFeeds,
                      icon: const Icon(Icons.auto_fix_high_rounded),
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Ingresa la URL base del servidor del partner';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<WazeTileRegion>(
                  initialValue: _region,
                  decoration: const InputDecoration(
                    labelText: 'Servidor de Cartografía Waze',
                    prefixIcon: Icon(Icons.map_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final r in WazeTileRegion.values)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _region = val);
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _vehicleCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Identificador predeterminado del vehículo',
                    prefixIcon: Icon(Icons.local_shipping_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mostrar contorno del polígono operativo'),
                  subtitle: const Text(
                    'Calculado automáticamente con los puntos de ambos feeds',
                  ),
                  value: _showPolygon,
                  onChanged: (val) => setState(() => _showPolygon = val),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text(
                    'Guardar y Actualizar Feeds',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

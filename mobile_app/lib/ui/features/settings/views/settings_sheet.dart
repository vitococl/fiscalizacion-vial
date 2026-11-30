import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../data/services/settings_service.dart';
import '../../../../domain/models/hazard_models.dart';

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({
    super.key,
    required this.currentSettings,
    required this.isBackendOnline,
    required this.pendingOfflineCount,
  });

  final AppFeedSettings currentSettings;
  final bool isBackendOnline;
  final int pendingOfflineCount;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _partnerApiBaseCtrl;
  late final TextEditingController _apiTokenCtrl;
  late final TextEditingController _vehicleCtrl;
  late final TextEditingController _refreshMinCtrl;
  late WazeTileRegion _region;
  late bool _showPolygon;
  bool _obscureToken = true;
  String _versionLabel = '1.4.0 (5)';

  @override
  void initState() {
    super.initState();
    _partnerApiBaseCtrl = TextEditingController(
      text: widget.currentSettings.partnerApiBaseUrl,
    );
    _apiTokenCtrl = TextEditingController(
      text: widget.currentSettings.apiToken,
    );
    _vehicleCtrl = TextEditingController(
      text: widget.currentSettings.vehicleId,
    );
    _refreshMinCtrl = TextEditingController(
      text: widget.currentSettings.autoRefreshMinutes.toString(),
    );
    _region = widget.currentSettings.tileRegion;
    _showPolygon = widget.currentSettings.showPolygonOutline;
    _loadPackageVersion();
  }

  Future<void> _loadPackageVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _versionLabel = info.buildNumber.isNotEmpty
            ? '${info.version} (${info.buildNumber})'
            : info.version;
      });
    } catch (_) {
      // Mantener etiqueta predeterminada en entornos de prueba
    }
  }

  @override
  void dispose() {
    _partnerApiBaseCtrl.dispose();
    _apiTokenCtrl.dispose();
    _vehicleCtrl.dispose();
    _refreshMinCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final parsedMins = (int.tryParse(_refreshMinCtrl.text.trim()) ?? 1).clamp(
      1,
      120,
    );
    Navigator.of(context).pop(
      AppFeedSettings(
        partnerApiBaseUrl: _partnerApiBaseCtrl.text.trim(),
        apiToken: _apiTokenCtrl.text.trim(),
        tileRegion: _region,
        vehicleId: _vehicleCtrl.text.trim(),
        showPolygonOutline: _showPolygon,
        autoRefreshMinutes: parsedMins,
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
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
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
                        'Configuración de API y Móvil',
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
                    color: widget.isBackendOnline
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFFFF8E1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        widget.isBackendOnline
                            ? Icons.cloud_done_rounded
                            : Icons.cloud_off_rounded,
                        color: widget.isBackendOnline
                            ? const Color(0xFF2E7D32)
                            : const Color(0xFFEF6C00),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.isBackendOnline
                              ? 'Conectado a la API consolidada del Partner (${widget.pendingOfflineCount} en cola)'
                              : 'Sin conexión o token pendiente · Cola offline (${widget.pendingOfflineCount} pendientes)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _partnerApiBaseCtrl,
                  decoration: InputDecoration(
                    labelText: 'URL Base API Consolidada del Partner',
                    hintText: SettingsService.defaultBackendBaseUrl,
                    prefixIcon: const Icon(Icons.dns_rounded),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Ingresa la URL base de la API del Partner';
                    }
                    final uri = Uri.tryParse(v.trim());
                    if (uri == null || !uri.hasScheme) {
                      return 'Ingresa una URL válida (http:// o https://)';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _apiTokenCtrl,
                  obscureText: _obscureToken,
                  decoration: InputDecoration(
                    labelText: 'Token de Seguridad (API_TOKEN)',
                    prefixIcon: const Icon(Icons.key_rounded),
                    suffixIcon: IconButton(
                      tooltip: _obscureToken
                          ? 'Mostrar token'
                          : 'Ocultar token',
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                      icon: Icon(
                        _obscureToken
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                      ),
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _vehicleCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'ID del móvil',
                          prefixIcon: Icon(Icons.local_shipping_rounded),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _refreshMinCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Auto-refresco',
                          suffixText: 'min',
                          prefixIcon: Icon(Icons.timer_outlined),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) {
                          final n = int.tryParse((v ?? '').trim());
                          if (n == null || n < 1 || n > 120) {
                            return '1–120 min';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mostrar contorno del polígono operativo'),
                  value: _showPolygon,
                  onChanged: (val) => setState(() => _showPolygon = val),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text(
                    'Guardar y Sincronizar',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: Image.asset(
                        'assets/icon/app_icon.png',
                        width: 38,
                        height: 38,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Acerca de Fiscalización Vial · v$_versionLabel',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Inspección vial en terreno integrada con Waze Partner Hub.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

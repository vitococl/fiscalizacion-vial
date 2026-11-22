import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../domain/models/hazard_models.dart';

class VerificationSheetResult {
  const VerificationSheetResult({
    required this.status,
    required this.severity,
    required this.notes,
    required this.vehicleId,
    this.photoBase64,
  });

  final VerificationStatus status;
  final SeverityLevel severity;
  final String notes;
  final String vehicleId;
  final String? photoBase64;
}

class VerificationSheet extends StatefulWidget {
  const VerificationSheet({
    super.key,
    required this.item,
    required this.defaultVehicleId,
  });

  final MapHazardItem item;
  final String defaultVehicleId;

  @override
  State<VerificationSheet> createState() => _VerificationSheetState();
}

class _VerificationSheetState extends State<VerificationSheet> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();

  late VerificationStatus _status;
  late SeverityLevel _severity;
  late final TextEditingController _vehicleCtrl;
  late final TextEditingController _notesCtrl;
  String? _photoBase64;
  bool _pickingImage = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.item.partnerEvent;
    _status = existing?.status ?? VerificationStatus.existing;
    _severity = (existing != null && existing.severity != SeverityLevel.none)
        ? existing.severity
        : SeverityLevel.medium;
    _vehicleCtrl = TextEditingController(
      text: (existing != null && existing.vehicleId.isNotEmpty)
          ? existing.vehicleId
          : widget.defaultVehicleId,
    );
    _notesCtrl = TextEditingController(text: existing?.notes ?? '');
    _photoBase64 = existing?.photoBase64;
  }

  @override
  void dispose() {
    _vehicleCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    setState(() => _pickingImage = true);
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 65,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _photoBase64 = base64Encode(bytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No se pudo obtener la foto: $e')));
    } finally {
      if (mounted) {
        setState(() => _pickingImage = false);
      }
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      VerificationSheetResult(
        status: _status,
        severity: _status == VerificationStatus.existing
            ? _severity
            : SeverityLevel.none,
        notes: _notesCtrl.text.trim(),
        vehicleId: _vehicleCtrl.text.trim(),
        photoBase64: _photoBase64,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final canResolve =
        widget.item.isPartnerVerified &&
        widget.item.partnerEvent?.status == VerificationStatus.existing;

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
                const SizedBox(height: 14),
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: widget.item.pinColor,
                      foregroundColor: widget.item.iconColor,
                      child: Icon(widget.item.category.icon),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Registro de Fiscalización en Terreno',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${widget.item.displayTitle} · ${widget.item.displaySubtitle}',
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'Resultado de la inspección',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _StatusChoiceCard(
                        title: 'Existente',
                        subtitle: 'Pin Verde',
                        icon: Icons.check_circle_rounded,
                        activeColor: const Color(0xFF2E7D32),
                        selected: _status == VerificationStatus.existing,
                        onTap: () => setState(
                          () => _status = VerificationStatus.existing,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StatusChoiceCard(
                        title: 'Descartado',
                        subtitle: 'Pin Morado (24h)',
                        icon: Icons.cancel_rounded,
                        activeColor: const Color(0xFF7B1FA2),
                        selected: _status == VerificationStatus.discarded,
                        onTap: () => setState(
                          () => _status = VerificationStatus.discarded,
                        ),
                      ),
                    ),
                  ],
                ),
                if (canResolve) ...[
                  const SizedBox(height: 8),
                  _StatusChoiceCard(
                    title: 'Marcar como Reparado / Resuelto',
                    subtitle: 'Retira el peligro solucionado del feed activo',
                    icon: Icons.task_alt_rounded,
                    activeColor: const Color(0xFF0277BD),
                    selected: _status == VerificationStatus.resolved,
                    onTap: () =>
                        setState(() => _status = VerificationStatus.resolved),
                  ),
                ],
                if (_status == VerificationStatus.existing) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Severidad observada en terreno',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final sev in const [
                        SeverityLevel.low,
                        SeverityLevel.medium,
                        SeverityLevel.high,
                        SeverityLevel.critical,
                      ])
                        ChoiceChip(
                          label: Text(sev.label),
                          selected: _severity == sev,
                          selectedColor: sev.badgeColor.withValues(alpha: 0.22),
                          avatar: CircleAvatar(
                            backgroundColor: sev.badgeColor,
                            radius: 6,
                          ),
                          onSelected: (_) => setState(() => _severity = sev),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                TextFormField(
                  controller: _vehicleCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Identificador del móvil fiscalizador',
                    hintText: 'Ej. MOVIL-01 o patente',
                    prefixIcon: Icon(Icons.directions_car_filled_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Ingresa el identificador del vehículo';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Observación / Nota en terreno (opcional)',
                    hintText: 'Ej. Bache de 50x40 cm en pista derecha, requiere bacheo',
                    prefixIcon: Icon(Icons.notes_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _pickingImage
                          ? null
                          : () => _pickPhoto(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_rounded, size: 18),
                      label: const Text('Cámara'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _pickingImage
                          ? null
                          : () => _pickPhoto(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_rounded, size: 18),
                      label: const Text('Galería'),
                    ),
                    if (_photoBase64 != null) ...[
                      const Spacer(),
                      IconButton(
                        tooltip: 'Quitar foto',
                        onPressed: () => setState(() => _photoBase64 = null),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: Colors.redAccent,
                        ),
                      ),
                    ],
                  ],
                ),
                if (_photoBase64 != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      height: 130,
                      child: Image.memory(
                        base64Decode(_photoBase64!),
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: switch (_status) {
                      VerificationStatus.existing => const Color(0xFF2E7D32),
                      VerificationStatus.discarded => const Color(0xFF7B1FA2),
                      VerificationStatus.resolved => const Color(0xFF0277BD),
                    },
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.save_rounded),
                  label: const Text(
                    'Guardar en Repositorio del Partner',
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

class _StatusChoiceCard extends StatelessWidget {
  const _StatusChoiceCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.activeColor,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color activeColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? activeColor.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? activeColor : Colors.grey.shade400,
            width: selected ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: selected ? activeColor : Colors.grey.shade600,
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? activeColor : null,
                    ),
                  ),
                  Text(subtitle, style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

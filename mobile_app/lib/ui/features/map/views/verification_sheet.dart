import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../../../../domain/models/hazard_category.dart';
import '../../../../domain/models/hazard_models.dart';
import '../../../../domain/models/pin_color_group.dart';

class VerificationSheetResult {
  const VerificationSheetResult({
    required this.category,
    required this.status,
    required this.severity,
    required this.street,
    required this.city,
    required this.notes,
    required this.vehicleId,
    this.photoBase64,
  });

  final HazardCategory category;
  final VerificationStatus status;
  final SeverityLevel severity;
  final String street;
  final String city;
  final String notes;
  final String vehicleId;
  final String? photoBase64;
}

class VerificationSheet extends StatefulWidget {
  const VerificationSheet({
    super.key,
    this.existingItem,
    required this.targetPosition,
    required this.defaultVehicleId,
  });

  /// `null` cuando el fiscalizador crea un nuevo hallazgo propio en terreno (3.3).
  final MapHazardItem? existingItem;
  final LatLng targetPosition;
  final String defaultVehicleId;

  @override
  State<VerificationSheet> createState() => _VerificationSheetState();
}

class _VerificationSheetState extends State<VerificationSheet> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();

  late HazardCategory _category;
  late VerificationStatus _status;
  late SeverityLevel _severity;
  late final TextEditingController _streetCtrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _vehicleCtrl;
  late final TextEditingController _notesCtrl;
  String? _photoBase64;
  bool _pickingImage = false;

  bool get _isNewFieldReport => widget.existingItem == null;

  @override
  void initState() {
    super.initState();
    final item = widget.existingItem;
    _category = item?.category ?? HazardCategory.pothole;
    _status = item?.status ?? VerificationStatus.validated;
    _severity = (item != null && item.severity != SeverityLevel.none)
        ? item.severity
        : SeverityLevel.medium;
    _streetCtrl = TextEditingController(text: item?.street ?? '');
    _cityCtrl = TextEditingController(text: item?.city ?? '');
    _vehicleCtrl = TextEditingController(
      text: (item != null && item.vehicleId.isNotEmpty)
          ? item.vehicleId
          : widget.defaultVehicleId,
    );
    _notesCtrl = TextEditingController(text: item?.notes ?? '');
    _photoBase64 = item?.photoBase64;
  }

  @override
  void dispose() {
    _streetCtrl.dispose();
    _cityCtrl.dispose();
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
        category: _category,
        status: _status,
        severity: _status == VerificationStatus.validated
            ? _severity
            : SeverityLevel.none,
        street: _streetCtrl.text.trim(),
        city: _cityCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        vehicleId: _vehicleCtrl.text.trim(),
        photoBase64: _photoBase64,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final item = widget.existingItem;
    final coordsLabel =
        '${widget.targetPosition.latitude.toStringAsFixed(5)}, ${widget.targetPosition.longitude.toStringAsFixed(5)}';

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
                      backgroundColor:
                          item?.pinColor ??
                          PinColorGroup.validated.representativeColor,
                      foregroundColor: item?.iconColor ?? Colors.white,
                      child: Icon(_category.icon),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isNewFieldReport
                                ? 'Nuevo Hallazgo en Terreno'
                                : 'Fiscalización en Terreno',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            _isNewFieldReport
                                ? 'Ubicación: $coordsLabel'
                                : '${item!.displayTitle} · ${item.displaySubtitle}',
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_isNewFieldReport) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<HazardCategory>(
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Tipo de peligro detectado',
                      prefixIcon: Icon(Icons.category_rounded),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final cat in HazardCategory.values)
                        DropdownMenuItem(
                          value: cat,
                          child: Row(
                            children: [
                              Icon(cat.icon, size: 18),
                              const SizedBox(width: 8),
                              Text(cat.fullLabel),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _category = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _streetCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Calle / Referencia (opcional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _cityCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Comuna (opcional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Estado del evento',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                _StatusChoiceCard(
                  title: 'Validado',
                  subtitle: 'Peligro confirmado en terreno',
                  icon: Icons.verified_rounded,
                  activeColor: PinColorGroup.validated.representativeColor,
                  selected: _status == VerificationStatus.validated,
                  onTap: () =>
                      setState(() => _status = VerificationStatus.validated),
                ),
                if (!_isNewFieldReport) ...[
                  const SizedBox(height: 8),
                  _StatusChoiceCard(
                    title: 'Descartado',
                    subtitle: 'No existe en terreno · ignora iguales por 24 h',
                    icon: Icons.cancel_rounded,
                    activeColor: PinColorGroup.discarded.representativeColor,
                    selected: _status == VerificationStatus.discarded,
                    onTap: () =>
                        setState(() => _status = VerificationStatus.discarded),
                  ),
                ],
                const SizedBox(height: 8),
                _StatusChoiceCard(
                  title: 'Solucionado',
                  subtitle: 'Reparado o despejado · ignora iguales por 24 h',
                  icon: Icons.task_alt_rounded,
                  activeColor: PinColorGroup.solved.representativeColor,
                  selected: _status == VerificationStatus.solved,
                  onTap: () =>
                      setState(() => _status = VerificationStatus.solved),
                ),
                if (_status == VerificationStatus.validated) ...[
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
                      VerificationStatus.validated =>
                        PinColorGroup.validated.representativeColor,
                      VerificationStatus.discarded =>
                        PinColorGroup.discarded.representativeColor,
                      VerificationStatus.solved =>
                        PinColorGroup.solved.representativeColor,
                    },
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.save_rounded),
                  label: Text(
                    'Guardar como ${_status.label}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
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
            const SizedBox(width: 10),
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

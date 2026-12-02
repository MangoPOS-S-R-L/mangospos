// «Cambiar unidad» de un insumo (mig 20261123_0001).
//
// Cambiar la unidad base convierte todo lo que está guardado en ella —
// existencia, costo, recetas, empaques, compras pendientes y conteos
// abiertos— en el servidor y en una sola transacción. Por eso no es un campo
// más del formulario: este diálogo muestra antes qué se va a convertir y con
// qué factor, y lo aplica al confirmar.

import 'package:flutter/material.dart';

import '../../../../core/inventory/unit_change.dart';
import '../../../../core/inventory/unit_conversion.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/friendly_error.dart';
import '../../../../data/repositories/inventory_repository.dart';
import 'unit_dropdown.dart';

/// Abre el diálogo y devuelve lo que hizo el servidor, o null si se canceló.
Future<UnitChangeResult?> showChangeUnitDialog(
  BuildContext context, {
  required InventoryRepository repo,
  required String itemId,
  required String itemName,
  required String currentUnit,
  String? conversionUnit,
  double? conversionFactor,
}) {
  return showDialog<UnitChangeResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeUnitDialog(
      repo: repo,
      itemId: itemId,
      itemName: itemName,
      currentUnit: currentUnit,
      conversionUnit: conversionUnit,
      conversionFactor: conversionFactor,
    ),
  );
}

class ChangeUnitDialog extends StatefulWidget {
  final InventoryRepository repo;
  final String itemId;
  final String itemName;
  final String currentUnit;
  final String? conversionUnit;
  final double? conversionFactor;

  const ChangeUnitDialog({
    super.key,
    required this.repo,
    required this.itemId,
    required this.itemName,
    required this.currentUnit,
    this.conversionUnit,
    this.conversionFactor,
  });

  @override
  State<ChangeUnitDialog> createState() => _ChangeUnitDialogState();
}

class _ChangeUnitDialogState extends State<ChangeUnitDialog> {
  late final List<UnitSection> _sections;
  final _factorCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  String _newUnit = '';
  bool _labelOnly = false;
  UnitChangePreview? _preview;
  String? _previewError;
  bool _saving = false;
  String? _error;

  String get _old => widget.currentUnit.trim().isEmpty
      ? 'unidad'
      : widget.currentUnit.trim();

  @override
  void initState() {
    super.initState();
    _sections = baseUnitSections(current: widget.currentUnit);
    _loadPreview();
  }

  @override
  void dispose() {
    _factorCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPreview() async {
    try {
      final preview = await widget.repo.getUnitChangePreview(widget.itemId);
      if (mounted) setState(() => _preview = preview);
    } catch (e) {
      if (mounted) {
        setState(() => _previewError =
            unitChangeErrorMessage('$e') ?? FriendlyError.from(e));
      }
    }
  }

  bool get _sameUnit => _newUnit.isNotEmpty && sameUnit(_old, _newUnit);

  /// El factor que se va a mandar: 1 si solo se corrige el nombre.
  double? get _factor {
    if (_newUnit.isEmpty) return null;
    if (_labelOnly || _sameUnit) return 1;
    final v = double.tryParse(_factorCtrl.text.trim().replaceAll(',', '.'));
    return (v == null || v <= 0) ? null : v;
  }

  void _onUnitChanged(String? value) {
    if (value == null) return;
    final suggested = suggestUnitFactor(
      from: _old,
      to: value,
      conversionUnit: widget.conversionUnit,
      conversionFactor: widget.conversionFactor,
    );
    setState(() {
      _newUnit = value;
      _error = null;
      _factorCtrl.text = suggested == null ? '' : _fmt(suggested);
    });
  }

  static String _fmt(double v) {
    // Más decimales que formatUnitQty: 1 g = 0.035274 oz.
    var s = v.toStringAsFixed(v.abs() >= 1 ? 4 : 6);
    if (s.contains('.')) {
      while (s.endsWith('0')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  Future<void> _submit() async {
    final factor = _factor;
    if (_newUnit.isEmpty || factor == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.repo.changeItemUnit(
        itemId: widget.itemId,
        newUnit: _newUnit,
        factor: factor,
        reason: _reasonCtrl.text,
      );
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = unitChangeErrorMessage('$e') ?? FriendlyError.from(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final factor = _factor;
    final preview = _preview;
    final blocker = preview?.blockerFor(factor);
    final canSubmit = !_saving &&
        preview != null &&
        _newUnit.isNotEmpty &&
        _newUnit != _old &&
        factor != null &&
        blocker == null;
    final oldLabel = unitShortLabel(_old);
    final newLabel = _newUnit.isEmpty ? '' : unitShortLabel(_newUnit);

    return AlertDialog(
      title: Text('Cambiar unidad de «${widget.itemName}»'),
      content: SizedBox(
        width: MediaQuery.of(context).size.width < 560 ? double.maxFinite : 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hoy está en $oldLabel. Al cambiarla se convierten la '
                'existencia, el costo, las recetas, los empaques, las compras '
                'pendientes y los conteos abiertos: ninguna cantidad física '
                'cambia y cada plato descuenta lo mismo que antes.',
                style: TextStyle(color: AppColors.mutedForeground, fontSize: 13),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Unidad nueva'),
                items: unitDropdownItems(_sections),
                selectedItemBuilder: unitDropdownSelectedBuilder(_sections),
                onChanged: _saving ? null : _onUnitChanged,
              ),
              if (_newUnit.isNotEmpty) ...[
                const SizedBox(height: 12),
                if (_sameUnit)
                  _note(
                    '$oldLabel y $newLabel son la misma unidad escrita de otra '
                    'forma: solo cambia el nombre, ningún número.',
                  )
                else ...[
                  TextField(
                    controller: _factorCtrl,
                    enabled: !_labelOnly && !_saving,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: '¿Cuántos $newLabel trae 1 $oldLabel?',
                      prefixText: '1 $oldLabel = ',
                      suffixText: newLabel,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  CheckboxListTile(
                    value: _labelOnly,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      'Solo corregir el nombre: los números ya están en '
                      '$newLabel',
                    ),
                    subtitle: const Text(
                      'Para una unidad mal puesta («L» que en realidad son '
                      'libras). No convierte nada.',
                    ),
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _labelOnly = v ?? false),
                  ),
                ],
              ],
              const SizedBox(height: 8),
              if (_previewError != null)
                _note(_previewError!, color: AppColors.destructive)
              else if (preview == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                ..._previewLines(preview, factor, oldLabel, newLabel),
              if (blocker != null) ...[
                const SizedBox(height: 8),
                _note(blocker, color: AppColors.destructive),
              ],
              if (_newUnit.isNotEmpty && blocker == null) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _reasonCtrl,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Motivo (opcional, queda en el kardex)',
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                _note(_error!, color: AppColors.destructive),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Cambiar unidad'),
        ),
      ],
    );
  }

  /// Qué se va a convertir, con los números de hoy y los de después.
  List<Widget> _previewLines(
    UnitChangePreview p,
    double? factor,
    String oldLabel,
    String newLabel,
  ) {
    final f = factor;
    final converting = f != null && f != 1 && newLabel.isNotEmpty;
    String after(double qty) =>
        converting ? ' → ${formatUnitQty(qty * f)} $newLabel' : '';
    final lines = <String>[
      if (p.stock.isEmpty)
        'Sin existencia.'
      else
        for (final s in p.stock)
          '${s.warehouse}: ${formatUnitQty(s.quantity)} $oldLabel${after(s.quantity)}',
      if (p.cost > 0)
        'Costo: ${formatUnitQty(p.cost)} por $oldLabel'
            '${converting ? ' → ${formatUnitQty(p.cost / f)} por $newLabel' : ''}',
      if (p.recipeLines > 0) '${p.recipeLines} línea(s) de receta',
      if (p.modifierLines > 0) '${p.modifierLines} línea(s) de modificador',
      if (p.productionRecipes > 0) 'Receta de producción (rendimiento)',
      if (p.presentations > 0) '${p.presentations} presentación(es)',
      if (p.supplierItems > 0) 'Empaque de ${p.supplierItems} suplidor(es)',
      if (p.openPurchaseLines > 0)
        '${p.openPurchaseLines} compra(s) pendiente(s) de recibir (el total no cambia)',
      if (p.openCountLines > 0)
        '${p.openCountLines} conteo(s) abierto(s): lo contado también se convierte',
      if (p.costLayers > 0)
        '${p.costLayers} capa(s) de costo y su costo de venta (el valor no cambia)',
    ];
    return [
      Text(
        'Se convierte',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: AppColors.foreground,
        ),
      ),
      const SizedBox(height: 4),
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text('· $line', style: const TextStyle(fontSize: 13)),
        ),
      if (p.recipeLinesOtherUnit > 0) ...[
        const SizedBox(height: 6),
        _note(
          '${p.recipeLinesOtherUnit} línea(s) de receta ya tenían escrita otra '
          'unidad que la del insumo: se convierten igual, pero revísalas.',
          color: AppColors.warning,
        ),
      ],
      const SizedBox(height: 6),
      Text(
        'El kardex anterior queda en $oldLabel; desde hoy se lee en '
        '${newLabel.isEmpty ? 'la unidad nueva' : newLabel}.',
        style: TextStyle(color: AppColors.mutedForeground, fontSize: 12),
      ),
    ];
  }

  Widget _note(String text, {Color? color}) {
    final c = color ?? AppColors.mutedForeground;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Text(text, style: TextStyle(fontSize: 13, color: AppColors.foreground)),
    );
  }
}

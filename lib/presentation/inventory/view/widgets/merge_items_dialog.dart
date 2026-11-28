// «Fusionar con otro insumo» (mig 20261123_0003, DH P4).
//
// Cuando el mismo insumo existe dos veces, junta las dos fichas en una: la
// existencia, las recetas, los suplidores y las compras pendientes pasan al
// que se queda, y el otro queda inactivo con su historial. Si están en
// unidades distintas, se pide (o se sugiere) cuántas del que queda trae 1 del
// que sale, y el servidor convierte primero.

import 'package:flutter/material.dart';

import '../../../../core/inventory/item_merge.dart';
import '../../../../core/inventory/unit_conversion.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/friendly_error.dart';
import '../../../../data/repositories/inventory_repository.dart';
import '../../../settings/more settings/menus/recipes/view/widgets/searchable_select_field.dart';

typedef MergeCandidate = ({
  String id,
  String name,
  String unit,
  String sku,
  String barcode,
});

/// Abre el diálogo desde la ficha de [itemId] y devuelve lo que hizo el
/// servidor, o null si se canceló.
Future<ItemMergeResult?> showMergeItemsDialog(
  BuildContext context, {
  required InventoryRepository repo,
  required String businessId,
  required String itemId,
  required String itemName,
}) {
  return showDialog<ItemMergeResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => MergeItemsDialog(
      repo: repo,
      businessId: businessId,
      itemId: itemId,
      itemName: itemName,
    ),
  );
}

class MergeItemsDialog extends StatefulWidget {
  final InventoryRepository repo;
  final String businessId;
  final String itemId;
  final String itemName;

  const MergeItemsDialog({
    super.key,
    required this.repo,
    required this.businessId,
    required this.itemId,
    required this.itemName,
  });

  @override
  State<MergeItemsDialog> createState() => _MergeItemsDialogState();
}

class _MergeItemsDialogState extends State<MergeItemsDialog> {
  final _factorCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  List<MergeCandidate>? _candidates;
  MergeCandidate? _other;

  /// true = se queda el insumo de la ficha y el otro sale.
  bool _keepCurrent = true;
  ItemMergePreview? _preview;
  bool _loadingPreview = false;
  int _previewRequest = 0;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCandidates();
  }

  @override
  void dispose() {
    _factorCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCandidates() async {
    try {
      final list = await widget.repo.getMergeCandidates(widget.businessId);
      if (!mounted) return;
      setState(() => _candidates =
          list.where((c) => c.id != widget.itemId).toList(growable: false));
    } catch (e) {
      if (mounted) {
        setState(() {
          _candidates = const [];
          _error = itemMergeErrorMessage('$e') ?? FriendlyError.from(e);
        });
      }
    }
  }

  String? get _keepId => _other == null
      ? null
      : (_keepCurrent ? widget.itemId : _other!.id);
  String? get _dropId => _other == null
      ? null
      : (_keepCurrent ? _other!.id : widget.itemId);

  Future<void> _loadPreview() async {
    final keepId = _keepId;
    final dropId = _dropId;
    if (keepId == null || dropId == null) return;
    final request = ++_previewRequest;
    setState(() {
      _preview = null;
      _loadingPreview = true;
      _error = null;
    });
    try {
      final preview = await widget.repo.getItemMergePreview(
        keepId: keepId,
        dropId: dropId,
      );
      if (!mounted || request != _previewRequest) return;
      final suggested = preview.suggestedFactor;
      setState(() {
        _preview = preview;
        _loadingPreview = false;
        _factorCtrl.text = suggested == null ? '' : _fmt(suggested);
      });
    } catch (e) {
      if (!mounted || request != _previewRequest) return;
      setState(() {
        _loadingPreview = false;
        _error = itemMergeErrorMessage('$e') ?? FriendlyError.from(e);
      });
    }
  }

  static String _fmt(double v) {
    var s = v.toStringAsFixed(v.abs() >= 1 ? 4 : 6);
    if (s.contains('.')) {
      while (s.endsWith('0')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  double? get _factor {
    final p = _preview;
    if (p == null) return null;
    if (p.sameUnit) return 1;
    final v = double.tryParse(_factorCtrl.text.trim().replaceAll(',', '.'));
    return (v == null || v <= 0) ? null : v;
  }

  Future<void> _submit() async {
    final keepId = _keepId;
    final dropId = _dropId;
    final factor = _factor;
    if (keepId == null || dropId == null || factor == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.repo.mergeItems(
        keepId: keepId,
        dropId: dropId,
        factor: factor,
        reason: _reasonCtrl.text,
      );
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = itemMergeErrorMessage('$e') ?? FriendlyError.from(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final candidates = _candidates;
    final preview = _preview;
    final factor = _factor;
    final blocker = preview?.blockerFor(factor);
    final canSubmit = !_saving &&
        preview != null &&
        factor != null &&
        blocker == null;

    return AlertDialog(
      title: Text('Fusionar «${widget.itemName}»'),
      content: SizedBox(
        width: MediaQuery.of(context).size.width < 600 ? double.maxFinite : 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Para cuando el mismo insumo está dos veces. La existencia, '
                'las recetas, los productos, los suplidores y las compras '
                'pendientes pasan al que se queda; el otro queda inactivo con '
                'su historial.',
                style: TextStyle(color: AppColors.mutedForeground, fontSize: 13),
              ),
              const SizedBox(height: 16),
              if (candidates == null)
                const Center(child: CircularProgressIndicator())
              else
                SearchableSelectField<MergeCandidate>(
                  items: candidates,
                  selected: _other,
                  labelText: 'El otro insumo',
                  enabled: !_saving,
                  labelOf: (c) => c.name,
                  subtitleOf: (c) => [
                    unitShortLabel(c.unit),
                    if (c.sku.trim().isNotEmpty) c.sku.trim(),
                    if (c.barcode.trim().isNotEmpty) c.barcode.trim(),
                  ].join(' · '),
                  keywordsOf: (c) => [c.sku, c.barcode],
                  onSelected: (c) {
                    setState(() => _other = c);
                    _loadPreview();
                  },
                ),
              if (_other != null) ...[
                const SizedBox(height: 16),
                Text(
                  '¿Cuál se queda?',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.foreground,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: Text(widget.itemName)),
                    ButtonSegment(value: false, label: Text(_other!.name)),
                  ],
                  selected: {_keepCurrent},
                  showSelectedIcon: false,
                  onSelectionChanged: _saving
                      ? null
                      : (s) {
                          setState(() => _keepCurrent = s.first);
                          _loadPreview();
                        },
                ),
                const SizedBox(height: 12),
                if (_loadingPreview)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (preview != null)
                  ..._previewWidgets(preview, factor),
              ],
              if (blocker != null) ...[
                const SizedBox(height: 8),
                _note(blocker, color: AppColors.destructive),
              ],
              if (preview != null && blocker == null) ...[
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
              : const Text('Fusionar'),
        ),
      ],
    );
  }

  List<Widget> _previewWidgets(ItemMergePreview p, double? factor) {
    final keepUnit = unitShortLabel(p.keep.unit);
    final dropUnit = unitShortLabel(p.drop.unit);
    String inKeep(double qty) {
      if (p.sameUnit) return '${formatUnitQty(qty)} $keepUnit';
      final converted = factor == null
          ? ''
          : ' = ${formatUnitQty(qty * factor)} $keepUnit';
      return '${formatUnitQty(qty)} $dropUnit$converted';
    }

    final lines = <String>[
      if (p.dropStock.isEmpty)
        'Sin existencia que pasar.'
      else
        for (final s in p.dropStock) '${s.warehouse}: ${inKeep(s.quantity)}',
      if (p.recipeLines > 0) '${p.recipeLines} línea(s) de receta',
      if (p.modifierLines > 0) '${p.modifierLines} línea(s) de modificador',
      if (p.productionRecipes > 0) 'Su receta de producción',
      if (p.directProducts > 0)
        '${p.directProducts} producto(s) que lo venden directo',
      if (p.openPurchaseLines > 0)
        '${p.openPurchaseLines} compra(s) pendiente(s) de recibir',
      if (p.supplierItems > 0) '${p.supplierItems} suplidor(es)',
      if (p.presentations > 0) '${p.presentations} presentación(es)',
    ];
    final costAfter = factor == null ? null : p.costAfter(factor);

    return [
      if (!p.sameUnit) ...[
        TextField(
          controller: _factorCtrl,
          enabled: !_saving,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: '¿Cuántos $keepUnit trae 1 $dropUnit?',
            prefixText: '1 $dropUnit = ',
            suffixText: keepUnit,
            helperText: '«${p.drop.name}» está en $dropUnit y «${p.keep.name}» '
                'en $keepUnit: primero se convierte.',
            helperMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
      ],
      Text(
        'Pasa de «${p.drop.name}» a «${p.keep.name}»',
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
      if (costAfter != null && costAfter > 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Costo: ${formatUnitQty(costAfter)} por $keepUnit '
            '(${p.costFromDrop ? 'el de «${p.drop.name}», comprado más reciente' : 'el de «${p.keep.name}»'}).',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      for (final w in p.warnings) ...[
        const SizedBox(height: 6),
        _note(w, color: AppColors.warning),
      ],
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

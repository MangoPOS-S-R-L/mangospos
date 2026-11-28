/// Fusión de insumos duplicados (mig 20261123_0003, DH P4).
///
/// El mismo insumo dado de alta dos veces parte la existencia, las recetas y
/// las compras en dos fichas. `fn_inventory_items_merge` lo junta en el
/// servidor: convierte la unidad del que sale si hace falta, pasa todo al que
/// se queda y desactiva el otro. Aquí vive lo que la app necesita para
/// pedirlo: la vista previa, el factor sugerido y los mensajes.
library;

import 'unit_change.dart';
import 'unit_conversion.dart';

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
String _str(Object? v) => v == null ? '' : '$v'.trim();

/// Uno de los dos insumos de la fusión, como lo ve la vista previa.
class ItemMergeSide {
  final String id;
  final String name;
  final String unit;
  final double cost;
  final double stock;
  final String barcode;
  final String sku;
  final bool isActive;
  final String conversionUnit;
  final double conversionFactor;
  final DateTime? lastPurchaseAt;

  const ItemMergeSide({
    required this.id,
    required this.name,
    required this.unit,
    this.cost = 0,
    this.stock = 0,
    this.barcode = '',
    this.sku = '',
    this.isActive = true,
    this.conversionUnit = '',
    this.conversionFactor = 0,
    this.lastPurchaseAt,
  });

  factory ItemMergeSide.fromMap(Map<String, dynamic> map) => ItemMergeSide(
        id: _str(map['id']),
        name: _str(map['name']),
        unit: _str(map['unit']).isEmpty ? 'unidad' : _str(map['unit']),
        cost: _num(map['cost']),
        stock: _num(map['stock']),
        barcode: _str(map['barcode']),
        sku: _str(map['sku']),
        isActive: map['is_active'] != false,
        conversionUnit: _str(map['conversion_unit']),
        conversionFactor: _num(map['conversion_factor']),
        lastPurchaseAt: DateTime.tryParse(_str(map['last_purchase_at'])),
      );
}

/// `fn_inventory_items_merge_preview`: qué pasa de [drop] a [keep] y qué lo
/// impide.
class ItemMergePreview {
  final ItemMergeSide keep;
  final ItemMergeSide drop;
  final bool sameUnit;

  /// Existencia de [drop] por almacén, en SU unidad.
  final List<({String warehouse, double quantity})> dropStock;
  final int recipeLines;
  final int modifierLines;
  final int productionRecipes;
  final int directProducts;
  final int openPurchaseLines;
  final int supplierItems;
  final int presentations;
  final List<String> blockers;
  final List<String> warnings;

  const ItemMergePreview({
    required this.keep,
    required this.drop,
    required this.sameUnit,
    this.dropStock = const [],
    this.recipeLines = 0,
    this.modifierLines = 0,
    this.productionRecipes = 0,
    this.directProducts = 0,
    this.openPurchaseLines = 0,
    this.supplierItems = 0,
    this.presentations = 0,
    this.blockers = const [],
    this.warnings = const [],
  });

  factory ItemMergePreview.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> side(Object? v) =>
        v is Map ? Map<String, dynamic>.from(v) : const {};
    return ItemMergePreview(
      keep: ItemMergeSide.fromMap(side(map['keep'])),
      drop: ItemMergeSide.fromMap(side(map['drop'])),
      sameUnit: map['same_unit'] == true,
      dropStock: [
        for (final row in (map['drop_stock'] as List? ?? const []))
          if (row is Map)
            (
              warehouse: _str(row['warehouse']),
              quantity: _num(row['quantity']),
            ),
      ],
      recipeLines: _int(map['recipe_lines']),
      modifierLines: _int(map['modifier_lines']),
      productionRecipes: _int(map['production_recipes']),
      directProducts: _int(map['direct_products']),
      openPurchaseLines: _int(map['open_purchase_lines']),
      supplierItems: _int(map['supplier_items']),
      presentations: _int(map['presentations']),
      blockers: [for (final b in (map['blockers'] as List? ?? const [])) '$b'],
      warnings: [for (final w in (map['warnings'] as List? ?? const [])) '$w'],
    );
  }

  /// Cuántas unidades de [keep] trae 1 de [drop], si se sabe sin preguntar.
  double? get suggestedFactor => sameUnit
      ? 1
      : suggestUnitFactor(
          from: drop.unit,
          to: keep.unit,
          conversionUnit: drop.conversionUnit,
          conversionFactor: drop.conversionFactor,
        );

  /// El primer motivo por el que no se puede fusionar con [factor].
  String? blockerFor(double? factor) {
    if (blockers.isNotEmpty) return blockers.first;
    if (!sameUnit && directProducts > 0 && factor != null && factor != 1) {
      return '«${drop.name}» se vende directo como producto (1 '
          '${unitShortLabel(drop.unit)} por venta): con otra unidad cada '
          'venta descontaría otra cantidad.';
    }
    return null;
  }

  /// Si el costo que queda es el de [drop] (convertido): el del que se
  /// compró más recientemente, o el único que tiene costo. Espejo del
  /// servidor.
  bool get costFromDrop {
    if (drop.cost <= 0) return false;
    if (keep.cost <= 0) return true;
    final d = drop.lastPurchaseAt;
    final k = keep.lastPurchaseAt;
    return d != null && (k == null || d.isAfter(k));
  }

  /// Costo por unidad de [keep] después de fusionar con [factor].
  double costAfter(double factor) =>
      costFromDrop && factor > 0 ? drop.cost / factor : keep.cost;
}

/// Lo que hizo `fn_inventory_items_merge`.
class ItemMergeResult {
  final String keepId;
  final String dropId;
  final bool unitConverted;
  final int stockMoves;
  final int recipeLines;
  final int recipeLinesSummed;
  final int modifierLines;
  final int modifierLinesSummed;
  final int productionRecipes;
  final int directProducts;
  final int openPurchaseLines;
  final int supplierItems;
  final int presentations;
  final bool costFromDrop;

  /// La ficha del que se quedó, ya completa.
  final Map<String, dynamic> item;

  const ItemMergeResult({
    required this.keepId,
    required this.dropId,
    this.unitConverted = false,
    this.stockMoves = 0,
    this.recipeLines = 0,
    this.recipeLinesSummed = 0,
    this.modifierLines = 0,
    this.modifierLinesSummed = 0,
    this.productionRecipes = 0,
    this.directProducts = 0,
    this.openPurchaseLines = 0,
    this.supplierItems = 0,
    this.presentations = 0,
    this.costFromDrop = false,
    this.item = const {},
  });

  factory ItemMergeResult.fromMap(Map<String, dynamic> map) => ItemMergeResult(
        keepId: _str(map['keep_id']),
        dropId: _str(map['drop_id']),
        unitConverted: map['unit_converted'] == true,
        stockMoves: _int(map['stock_moves']),
        recipeLines: _int(map['recipe_lines']),
        recipeLinesSummed: _int(map['recipe_lines_summed']),
        modifierLines: _int(map['modifier_lines']),
        modifierLinesSummed: _int(map['modifier_lines_summed']),
        productionRecipes: _int(map['production_recipes']),
        directProducts: _int(map['direct_products']),
        openPurchaseLines: _int(map['open_purchase_lines']),
        supplierItems: _int(map['supplier_items']),
        presentations: _int(map['presentations']),
        costFromDrop: map['cost_from'] == 'drop',
        item: map['item'] is Map
            ? Map<String, dynamic>.from(map['item'] as Map)
            : const {},
      );

  String get keepName => _str(item['name']);

  /// «Fusionado en «Queso»: existencia, 3 línea(s) de receta y 1 compra
  /// pendiente.»
  String get summary {
    final recipes = recipeLines + recipeLinesSummed;
    final modifiers = modifierLines + modifierLinesSummed;
    final parts = <String>[
      if (stockMoves > 0) 'existencia',
      if (recipes > 0) '$recipes línea(s) de receta',
      if (modifiers > 0) '$modifiers de modificador',
      if (productionRecipes > 0) 'receta de producción',
      if (directProducts > 0) '$directProducts producto(s)',
      if (openPurchaseLines > 0) '$openPurchaseLines compra(s) pendiente(s)',
      if (supplierItems > 0) '$supplierItems suplidor(es)',
    ];
    final name = keepName.isEmpty ? 'el insumo' : '«$keepName»';
    if (parts.isEmpty) return 'Fusionado en $name.';
    final what = parts.length == 1
        ? parts.first
        : '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
    return 'Fusionado en $name: pasaron $what.';
  }
}

/// Mensaje para el usuario de un error de la fusión. Los códigos
/// `INVENTORY_*` traen la explicación después de los dos puntos (también los
/// del cambio de unidad, que la fusión usa por dentro).
String? itemMergeErrorMessage(String raw) {
  if (raw.contains('fn_inventory_items_merge') &&
      (raw.contains('PGRST202') ||
          raw.contains('42883') ||
          raw.contains('Could not find the function'))) {
    return 'Este servidor todavía no tiene la fusión de insumos '
        '(falta la actualización 20261123_0003).';
  }
  if (raw.contains('INVENTORY_MERGE_DENIED') ||
      raw.contains('INVENTORY_UNIT_CHANGE_DENIED')) {
    return 'No tienes permiso para editar insumos.';
  }
  if (raw.contains('INVENTORY_ITEM_NOT_FOUND')) {
    return 'Uno de los dos insumos ya no existe o no es de este negocio.';
  }
  return unitChangeErrorMessage(raw);
}

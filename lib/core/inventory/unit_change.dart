/// Cambio de la unidad base de un insumo (mig 20261123_0001).
///
/// Cambiar la unidad NO es editar un campo: el motor de consumo descuenta
/// `recipe_ingredients.quantity` en la unidad ACTUAL del insumo, así que todo
/// lo que guarda cantidades o costos en esa unidad (existencia, recetas,
/// costo, empaques, compras pendientes, conteos abiertos) se convierte junto,
/// en el servidor (`fn_inventory_item_change_unit`). Aquí vive lo que la app
/// necesita para pedirlo: el factor y la vista previa.
library;

import 'unit_conversion.dart';

/// Cuántas unidades NUEVAS hay en 1 unidad VIEJA, si se sabe sin preguntar:
///   · misma clase: lb → oz = 16, g → oz = 0.0353;
///   · por la equivalencia propia del insumo (1 ea = 226.8 g): unidad → g.
/// `1` si es la misma unidad escrita de otra forma («LIBRA» → «lb»).
/// null = no hay forma de saberlo (g → unidad sin equivalencia): se pregunta.
double? suggestUnitFactor({
  required String from,
  required String to,
  String? conversionUnit,
  double? conversionFactor,
}) {
  if (from.trim().isEmpty || to.trim().isEmpty) return null;
  if (sameUnit(from, to)) return 1;
  final direct = convertUnit(1, from, to);
  if (direct != null && direct > 0) return direct;
  final cu = conversionUnit?.trim() ?? '';
  final cf = conversionFactor ?? 0;
  if (cu.isNotEmpty && cf > 0) {
    final viaConversion = convertUnit(cf, cu, to);
    if (viaConversion != null && viaConversion > 0) return viaConversion;
  }
  return null;
}

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// Lo que depende de la unidad del insumo (`fn_inventory_item_unit_dependents`).
class UnitChangePreview {
  final String unit;
  final double cost;
  final List<({String warehouse, double quantity})> stock;
  final int recipeLines;

  /// Líneas cuya etiqueta ya no decía la unidad del insumo (cargas por SQL o
  /// cambios anteriores al candado). Se convierten igual; conviene revisarlas.
  final int recipeLinesOtherUnit;
  final int modifierLines;
  final int productionRecipes;
  final int presentations;
  final int supplierItems;
  final int openPurchaseLines;
  final int openCountLines;

  /// Capas de costo del insumo (promedio/PEPS/UEPS). Se convierten con sus
  /// consumos; el valor no cambia (mig 20261201_0001).
  final int costLayers;

  /// Productos de venta ligados directo: cada venta descuenta «1 unidad
  /// base», así que solo admiten corregir el nombre (factor 1).
  final int directProducts;

  /// Por qué no se puede cambiar ahora (traslado en camino, requisición…).
  final List<String> blockers;

  const UnitChangePreview({
    required this.unit,
    required this.cost,
    this.stock = const [],
    this.recipeLines = 0,
    this.recipeLinesOtherUnit = 0,
    this.modifierLines = 0,
    this.productionRecipes = 0,
    this.presentations = 0,
    this.supplierItems = 0,
    this.openPurchaseLines = 0,
    this.openCountLines = 0,
    this.costLayers = 0,
    this.directProducts = 0,
    this.blockers = const [],
  });

  factory UnitChangePreview.fromMap(Map<String, dynamic> map) {
    final stock = <({String warehouse, double quantity})>[
      for (final row in (map['stock'] as List? ?? const []))
        if (row is Map)
          (
            warehouse: '${row['warehouse'] ?? ''}',
            quantity: _num(row['quantity']),
          ),
    ];
    return UnitChangePreview(
      unit: '${map['unit'] ?? ''}',
      cost: _num(map['cost']),
      stock: stock,
      recipeLines: _int(map['recipe_lines']),
      recipeLinesOtherUnit: _int(map['recipe_lines_other_unit']),
      modifierLines: _int(map['modifier_lines']),
      productionRecipes: _int(map['production_recipes']),
      presentations: _int(map['presentations']),
      supplierItems: _int(map['supplier_items']),
      openPurchaseLines: _int(map['open_purchase_lines']),
      openCountLines: _int(map['open_count_lines']),
      costLayers: _int(map['cost_layers']),
      directProducts: _int(map['direct_products']),
      blockers: [
        for (final b in (map['blockers'] as List? ?? const [])) '$b',
      ],
    );
  }

  /// El bloqueo que depende del factor: un producto ligado directo solo deja
  /// corregir el nombre.
  String? blockerFor(double? factor) {
    if (blockers.isNotEmpty) return blockers.first;
    if (directProducts > 0 && factor != null && factor != 1) {
      return 'Se vende directo como producto (1 ${unitShortLabel(unit)} por '
          'venta): solo se puede corregir el nombre de la unidad.';
    }
    return null;
  }
}

/// Lo que hizo `fn_inventory_item_change_unit`, con la ficha ya convertida.
class UnitChangeResult {
  final String oldUnit;
  final String newUnit;
  final double factor;
  final int stockAdjustments;
  final int recipeLines;
  final int modifierLines;
  final int openPurchaseLines;
  final int openCountLines;

  /// La fila de `inventory_items` después del cambio (unit, cost, min_stock,
  /// max_stock, purchase_unit, pack_size, conversion_*).
  final Map<String, dynamic> item;

  const UnitChangeResult({
    required this.oldUnit,
    required this.newUnit,
    required this.factor,
    required this.item,
    this.stockAdjustments = 0,
    this.recipeLines = 0,
    this.modifierLines = 0,
    this.openPurchaseLines = 0,
    this.openCountLines = 0,
  });

  factory UnitChangeResult.fromMap(Map<String, dynamic> map) => UnitChangeResult(
        oldUnit: '${map['old_unit'] ?? ''}',
        newUnit: '${map['new_unit'] ?? ''}',
        factor: _num(map['factor']),
        stockAdjustments: _int(map['stock_adjustments']),
        recipeLines: _int(map['recipe_lines']),
        modifierLines: _int(map['modifier_lines']),
        openPurchaseLines: _int(map['open_purchase_lines']),
        openCountLines: _int(map['open_count_lines']),
        item: map['item'] is Map
            ? Map<String, dynamic>.from(map['item'] as Map)
            : const {},
      );

  String get unit => '${item['unit'] ?? newUnit}';
  double get cost => _num(item['cost']);
  double get minStock => _num(item['min_stock']);
  double? get maxStock => item['max_stock'] == null ? null : _num(item['max_stock']);
  String get purchaseUnit => '${item['purchase_unit'] ?? ''}'.trim();
  double get packSize {
    final v = _num(item['pack_size']);
    return v > 0 ? v : 1;
  }

  String get conversionUnit => '${item['conversion_unit'] ?? ''}'.trim();
  double get conversionFactor => _num(item['conversion_factor']);

  /// «lb → oz: existencia, costo y 18 líneas de receta convertidas.»
  String get summary {
    final parts = <String>[
      if (stockAdjustments > 0) 'existencia',
      'costo',
      if (recipeLines > 0) '$recipeLines línea(s) de receta',
      if (modifierLines > 0) '$modifierLines de modificador',
      if (openPurchaseLines > 0) '$openPurchaseLines compra(s) pendiente(s)',
      if (openCountLines > 0) '$openCountLines conteo(s) abierto(s)',
    ];
    final what = parts.length == 1
        ? parts.first
        : '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
    return '${unitShortLabel(oldUnit)} → ${unitShortLabel(newUnit)}: '
        '$what convertidos.';
  }
}

/// Mensaje para el usuario de un error del cambio de unidad. Los códigos
/// `INVENTORY_UNIT_*` traen la explicación después de los dos puntos.
String? unitChangeErrorMessage(String raw) {
  if (raw.contains('fn_inventory_item_change_unit') ||
      raw.contains('fn_inventory_item_unit_dependents')) {
    if (raw.contains('PGRST202') || raw.contains('42883') ||
        raw.contains('Could not find the function')) {
      return 'Este servidor todavía no tiene el cambio de unidad '
          '(falta la actualización 20261123_0001).';
    }
  }
  if (raw.contains('INVENTORY_UNIT_CHANGE_DENIED')) {
    return 'No tienes permiso para editar insumos.';
  }
  // `PostgrestException.toString()` sigue con «, code: P0001, details: …»
  // en la misma línea: el texto termina ahí.
  final match = RegExp(r'INVENTORY_[A-Z_]+:\s*(.+?)(?=, code: |, details: |\n|$)')
      .firstMatch(raw);
  if (match != null) {
    return match.group(1)!.replaceAll(RegExp(r'[",}]+$'), '').trim();
  }
  return null;
}

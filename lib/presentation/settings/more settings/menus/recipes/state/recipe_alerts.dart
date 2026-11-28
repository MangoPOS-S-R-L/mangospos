// Alertas de recetas (DH P7): lo que hace que el costo teórico de un plato o
// lo que descuenta cada venta no sea lo que la receta aparenta.
//
// Cada regla sale de cómo descuenta el motor (`consume_inventory_from_order`):
//   · solo descuenta recetas de productos con `is_inventory_tracked`;
//   · descuenta `cantidad × vendidos` en la unidad ACTUAL del insumo, sin
//     leer la unidad escrita en la línea ni el rendimiento.

import 'package:mangopos/core/inventory/unit_catalog.dart'
    show sameUnit, unitShortLabel;

import 'recipes_state.dart';

enum RecipeAlertLevel {
  /// Cada venta descuenta mal, o no descuenta.
  error,

  /// El costo teórico sale mal o hay algo que revisar.
  warning,
}

enum RecipeAlertKind {
  notDeducting,
  unitMismatch,
  missingItem,
  inactiveItem,
  zeroCost,
  zeroQuantity,
  yieldIgnored,
  costAbovePrice,
}

class RecipeAlert {
  final RecipeAlertKind kind;
  final RecipeAlertLevel level;
  final String message;

  const RecipeAlert(this.kind, this.level, this.message);
}

/// Lo que cada venta descuenta de verdad: la receta completa, porque el
/// motor no divide por el rendimiento.
double costPerSale(RecipeSummary recipe) => recipe.totalCost;

/// Alertas de una receta. [product] es su producto del menú (precio y marca
/// de inventario); sin él se omiten las alertas que lo necesitan.
List<RecipeAlert> recipeAlerts(
  RecipeSummary recipe, {
  RecipeMenuProduct? product,
  required String Function(double) money,
}) {
  final out = <RecipeAlert>[];

  if (product != null &&
      product.isInventoryTracked == false &&
      !product.isCombo) {
    out.add(const RecipeAlert(
      RecipeAlertKind.notDeducting,
      RecipeAlertLevel.error,
      'Sus ventas no descuentan esta receta: el producto no está marcado '
      'Inventariable.',
    ));
  }

  for (final line in recipe.ingredients) {
    final name = line.inventoryItemName;
    if (!line.itemFound) {
      out.add(const RecipeAlert(
        RecipeAlertKind.missingItem,
        RecipeAlertLevel.error,
        'Un ingrediente ya no existe en el inventario: quítalo de la receta.',
      ));
      continue;
    }
    if (line.itemUnit.trim().isNotEmpty &&
        line.unit.trim().isNotEmpty &&
        !sameUnit(line.unit, line.itemUnit)) {
      final written = unitShortLabel(line.unit);
      final base = unitShortLabel(line.itemUnit);
      out.add(RecipeAlert(
        RecipeAlertKind.unitMismatch,
        RecipeAlertLevel.error,
        '$name: la cantidad dice $written y se descuenta en $base. Abre la '
        'receta, revisa la cantidad y guárdala: queda convertida a $base.',
      ));
    }
    if (!line.itemIsActive) {
      out.add(RecipeAlert(
        RecipeAlertKind.inactiveItem,
        RecipeAlertLevel.warning,
        '$name está inactivo y cada venta lo sigue descontando.',
      ));
    }
    if (line.quantity <= 0) {
      out.add(RecipeAlert(
        RecipeAlertKind.zeroQuantity,
        RecipeAlertLevel.warning,
        '$name tiene cantidad 0: no descuenta nada.',
      ));
    } else if (line.unitCost <= 0) {
      out.add(RecipeAlert(
        RecipeAlertKind.zeroCost,
        RecipeAlertLevel.warning,
        '$name no tiene costo: el costo del plato sale incompleto.',
      ));
    }
  }

  final y = recipe.yieldQuantity;
  if (y > 0 && (y - 1).abs() > 1e-9) {
    out.add(RecipeAlert(
      RecipeAlertKind.yieldIgnored,
      RecipeAlertLevel.warning,
      'Rinde ${_qty(y)}, pero cada venta descuenta la receta completa. '
      'Escribe las cantidades de UNA porción y deja el rendimiento en 1.',
    ));
  }

  final price = product?.price ?? 0;
  final cost = costPerSale(recipe);
  if (price > 0 && cost >= price) {
    out.add(RecipeAlert(
      RecipeAlertKind.costAbovePrice,
      RecipeAlertLevel.warning,
      'Cuesta ${money(cost)} y se vende a ${money(price)}: revisa las '
      'cantidades y los costos.',
    ));
  }

  // Lo grave primero.
  out.sort((a, b) => a.level.index.compareTo(b.level.index));
  return out;
}

/// Costo de lo que descuenta una venta sobre el precio, en %. null sin
/// precio.
double? foodCostPct(RecipeSummary recipe, RecipeMenuProduct? product) {
  final price = product?.price ?? 0;
  if (price <= 0) return null;
  return costPerSale(recipe) / price * 100;
}

/// Productos activos marcados Inventariable que no descuentan nada al
/// venderse: sin receta, sin insumo ligado y sin ser combo.
List<RecipeMenuProduct> trackedWithoutRecipe(
  List<RecipeMenuProduct> products,
  List<RecipeSummary> recipes,
) {
  final withRecipe = {for (final r in recipes) r.menuItemId};
  return [
    for (final p in products)
      if (p.isActive &&
          p.isInventoryTracked == true &&
          !p.isCombo &&
          p.inventoryItemId == null &&
          !withRecipe.contains(p.id))
        p,
  ];
}

String _qty(double v) {
  var s = v.toStringAsFixed(2);
  if (s.contains('.')) {
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  return s;
}

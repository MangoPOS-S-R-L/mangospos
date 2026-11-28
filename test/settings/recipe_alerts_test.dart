import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/settings/more settings/menus/recipes/state/recipe_alerts.dart';
import 'package:mangopos/presentation/settings/more settings/menus/recipes/state/recipes_state.dart';

String _money(double v) => 'RD\$${v.toStringAsFixed(2)}';

RecipeIngredientEntry _line({
  String name = 'Queso',
  double qty = 0.25,
  String unit = 'lb',
  double cost = 120,
  String itemUnit = 'lb',
  bool active = true,
  bool found = true,
}) {
  return RecipeIngredientEntry(
    id: 'l-$name',
    inventoryItemId: 'i-$name',
    inventoryItemName: name,
    inventoryItemSku: '',
    quantity: qty,
    unit: unit,
    unitCost: cost,
    itemUnit: itemUnit,
    itemIsActive: active,
    itemFound: found,
  );
}

RecipeSummary _recipe(List<RecipeIngredientEntry> lines, {double yieldQty = 1}) {
  return RecipeSummary(
    id: 'r1',
    menuItemId: 'm1',
    menuItemName: 'Sandwich italiano',
    menuItemIsActive: true,
    yieldQuantity: yieldQty,
    instructions: '',
    createdAt: DateTime(2026, 11, 23),
    ingredients: lines,
  );
}

const _tracked = RecipeMenuProduct(
  id: 'm1',
  name: 'Sandwich italiano',
  isActive: true,
  price: 450,
  isInventoryTracked: true,
);

List<RecipeAlertKind> _kinds(RecipeSummary r, {RecipeMenuProduct? p = _tracked}) =>
    recipeAlerts(r, product: p, money: _money).map((a) => a.kind).toList();

void main() {
  test('receta sana: sin alertas', () {
    expect(_kinds(_recipe([_line()])), isEmpty);
  });

  test('producto sin Inventariable: sus ventas no descuentan', () {
    const untracked = RecipeMenuProduct(
      id: 'm1',
      name: 'Sandwich italiano',
      isActive: true,
      price: 450,
      isInventoryTracked: false,
    );
    final alerts = recipeAlerts(_recipe([_line()]), product: untracked, money: _money);
    expect(alerts.first.kind, RecipeAlertKind.notDeducting);
    expect(alerts.first.level, RecipeAlertLevel.error);
  });

  test('marca desconocida (servidor viejo): no alerta', () {
    const unknown = RecipeMenuProduct(id: 'm1', name: 'X', isActive: true);
    expect(_kinds(_recipe([_line()]), p: unknown), isEmpty);
  });

  test('cantidad escrita en oz con el insumo en lb (P1)', () {
    final alerts = recipeAlerts(
      _recipe([_line(name: 'Parmesano', qty: 2, unit: 'oz', itemUnit: 'lb')]),
      product: _tracked,
      money: _money,
    );
    expect(alerts.single.kind, RecipeAlertKind.unitMismatch);
    expect(alerts.single.message, contains('dice oz y se descuenta en lb'));
  });

  test('la misma unidad escrita de otra forma no es error', () {
    expect(_kinds(_recipe([_line(unit: 'LIBRA', itemUnit: 'lb')])), isEmpty);
  });

  test('insumo sin costo, inactivo, borrado o en cero', () {
    expect(_kinds(_recipe([_line(cost: 0)])), [RecipeAlertKind.zeroCost]);
    expect(_kinds(_recipe([_line(active: false)])), [RecipeAlertKind.inactiveItem]);
    expect(_kinds(_recipe([_line(found: false)])), [RecipeAlertKind.missingItem]);
    expect(_kinds(_recipe([_line(qty: 0)])), [RecipeAlertKind.zeroQuantity]);
  });

  test('rendimiento distinto de 1: el motor descuenta la receta completa', () {
    final r = _recipe([_line()], yieldQty: 4);
    expect(_kinds(r), [RecipeAlertKind.yieldIgnored]);
    // El costo por venta es lo que se descuenta, no el ÷4 de la pantalla.
    expect(costPerSale(r), closeTo(30, 1e-9));
  });

  test('cuesta más de lo que se vende', () {
    final r = _recipe([_line(qty: 4)]); // 4 lb × 120 = 480 ≥ 450
    expect(_kinds(r), [RecipeAlertKind.costAbovePrice]);
    expect(foodCostPct(r, _tracked), closeTo(106.67, 0.01));
  });

  test('los errores van antes que los avisos', () {
    final alerts = recipeAlerts(
      _recipe([_line(cost: 0), _line(name: 'Pan', unit: 'g', itemUnit: 'unidad')]),
      product: _tracked,
      money: _money,
    );
    expect(alerts.first.level, RecipeAlertLevel.error);
    expect(alerts.last.level, RecipeAlertLevel.warning);
  });

  test('inventariables sin receta ni insumo ligado', () {
    const products = [
      RecipeMenuProduct(id: 'a', name: 'Con receta', isActive: true, isInventoryTracked: true),
      RecipeMenuProduct(id: 'b', name: 'Sin nada', isActive: true, isInventoryTracked: true),
      RecipeMenuProduct(id: 'c', name: 'Ligado', isActive: true, isInventoryTracked: true, inventoryItemId: 'i'),
      RecipeMenuProduct(id: 'd', name: 'Combo', isActive: true, isInventoryTracked: true, isCombo: true),
      RecipeMenuProduct(id: 'e', name: 'No inventariable', isActive: true, isInventoryTracked: false),
      RecipeMenuProduct(id: 'f', name: 'Inactivo', isActive: false, isInventoryTracked: true),
    ];
    final r = RecipeSummary(
      id: 'r',
      menuItemId: 'a',
      menuItemName: 'Con receta',
      menuItemIsActive: true,
      yieldQuantity: 1,
      instructions: '',
      createdAt: DateTime(2026),
      ingredients: const [],
    );
    expect(trackedWithoutRecipe(products, [r]).map((p) => p.id), ['b']);
  });

  test('fromMap: sin la columna, la marca queda desconocida', () {
    final p = RecipeMenuProduct.fromMap({'id': 'x', 'name': 'X', 'is_active': true});
    expect(p.isInventoryTracked, isNull);
    final q = RecipeMenuProduct.fromMap({
      'id': 'x',
      'name': 'X',
      'price': '450.00',
      'is_inventory_tracked': null,
      'item_type': 'combo',
    });
    expect(q.isInventoryTracked, isFalse);
    expect(q.price, 450);
    expect(q.isCombo, isTrue);
  });
}

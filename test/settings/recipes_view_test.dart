// Pantalla de Recetas: alertas de P7 y «Copiar a otro plato» (P5).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/recipes_repository.dart';
import 'package:mangopos/presentation/settings/more settings/menus/recipes/state/recipes_state.dart';
import 'package:mangopos/presentation/settings/more settings/menus/recipes/view/recipes_view.dart';
import 'package:mangopos/presentation/settings/more settings/menus/recipes/viewmodel/recipes_viewmodel.dart';

class _NoRepo implements RecipesRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// ViewModel con estado fijo: nada toca Supabase.
class _FakeVm extends RecipesViewModel {
  _FakeVm(this._fixed) : super(_NoRepo());

  final RecipesState _fixed;
  int saveCalls = 0;
  final enabled = <String>[];

  @override
  RecipesState get state => _fixed;

  @override
  Future<void> init({bool force = false}) async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> saveRecipe({
    required String menuItemId,
    required double yieldQuantity,
    String? instructions,
    required List<RecipeDraftIngredient> ingredients,
    bool enableDeduction = false,
  }) async {
    saveCalls += 1;
  }

  @override
  Future<void> enableDeduction(String menuItemId) async {
    enabled.add(menuItemId);
  }
}

const _queso = RecipeInventoryItem(
  id: 'queso',
  name: 'Queso',
  sku: '',
  unit: 'lb',
  cost: 120,
  isActive: true,
);

const _sandwichArmado = RecipeInventoryItem(
  id: 'armado',
  name: 'Sandwich armado',
  sku: '',
  unit: 'unidad',
  cost: 0,
  isActive: true,
);

RecipesState _state() {
  return RecipesState(
    businessId: 'biz',
    menuProducts: const [
      RecipeMenuProduct(
        id: 'sandwich',
        name: 'Sandwich italiano',
        isActive: true,
        price: 450,
        isInventoryTracked: false,
      ),
      RecipeMenuProduct(
        id: 'panini',
        name: 'Panini',
        isActive: true,
        price: 400,
        isInventoryTracked: true,
      ),
      RecipeMenuProduct(
        id: 'croissant',
        name: 'Croissant jamón',
        isActive: true,
        price: 300,
        isInventoryTracked: true,
      ),
    ],
    inventoryItems: const [_queso, _sandwichArmado],
    productionRecipes: const [
      ProductionRecipe(
        id: 'p1',
        itemId: 'armado',
        itemName: 'Sandwich armado',
        itemUnit: 'unidad',
        itemCost: 0,
        itemIsActive: true,
        yieldQuantity: 4,
        instructions: '',
        ingredients: [
          RecipeIngredientEntry(
            id: 'pl1',
            inventoryItemId: 'queso',
            inventoryItemName: 'Queso',
            inventoryItemSku: '',
            quantity: 1,
            unit: 'lb',
            unitCost: 120,
            itemUnit: 'lb',
          ),
        ],
      ),
    ],
    recipes: [
      RecipeSummary(
        id: 'r1',
        menuItemId: 'sandwich',
        menuItemName: 'Sandwich italiano',
        menuItemIsActive: true,
        yieldQuantity: 1,
        instructions: '',
        createdAt: DateTime(2026, 11, 23),
        ingredients: const [
          RecipeIngredientEntry(
            id: 'l1',
            inventoryItemId: 'queso',
            inventoryItemName: 'Queso',
            inventoryItemSku: '',
            quantity: 0.0625,
            unit: 'lb',
            unitCost: 120,
            itemUnit: 'lb',
          ),
        ],
      ),
      RecipeSummary(
        id: 'r2',
        menuItemId: 'panini',
        menuItemName: 'Panini',
        menuItemIsActive: true,
        yieldQuantity: 1,
        instructions: '',
        createdAt: DateTime(2026, 11, 23),
        ingredients: const [
          RecipeIngredientEntry(
            id: 'l2',
            inventoryItemId: 'queso',
            inventoryItemName: 'Queso',
            inventoryItemSku: '',
            quantity: 0.25,
            unit: 'lb',
            unitCost: 120,
            itemUnit: 'lb',
          ),
        ],
      ),
    ],
  );
}

Future<_FakeVm> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final vm = _FakeVm(_state());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [recipesViewModelProvider.overrideWith((ref) => vm)],
      child: const MaterialApp(home: RecipesView()),
    ),
  );
  await tester.pumpAndSettle();
  return vm;
}

void main() {
  testWidgets('receta de un producto sin Inventariable: alerta y botón',
      (tester) async {
    final vm = await _pump(tester);

    expect(find.textContaining('Sus ventas no descuentan esta receta'),
        findsOneWidget);
    await tester.tap(find.text('Activar descuento'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cada venta de «Sandwich italiano»'),
        findsOneWidget);
    await tester.tap(find.text('Activar'));
    await tester.pumpAndSettle();
    expect(vm.enabled, ['sandwich']);
  });

  testWidgets('lista los Inventariables que se venden sin receta',
      (tester) async {
    await _pump(tester);
    expect(find.text('1 producto Inventariable sin receta'), findsOneWidget);
    await tester.tap(find.text('1 producto Inventariable sin receta'));
    await tester.pumpAndSettle();
    expect(find.text('Croissant jamón'), findsOneWidget);
    expect(find.text('Crear receta'), findsOneWidget);
  });

  testWidgets('la tarjeta de alertas filtra la lista', (tester) async {
    await _pump(tester);
    expect(find.text('Panini'), findsOneWidget);
    await tester.tap(find.text('Con alertas · toca para filtrar'));
    await tester.pumpAndSettle();
    expect(find.text('Panini'), findsNothing);
    expect(find.text('Sandwich italiano'), findsOneWidget);
  });

  testWidgets(
      'copiar a otro plato: trae los ingredientes, no elige producto y no '
      'guarda sin él', (tester) async {
    final vm = await _pump(tester);

    await tester.tap(find.text('Copiar a otro plato').first);
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Nueva receta'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Ingredientes copiados de «Sandwich italiano»'),
      findsOneWidget,
    );
    // La cantidad vuelve completa, no redondeada a 0.06.
    expect(find.widgetWithText(TextField, '0.0625'), findsOneWidget);

    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.text('Elige el producto de la receta.'), findsOneWidget);
    expect(vm.saveCalls, 0);
  });

  testWidgets('pestaña Producción: costo por unidad producida', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Producción (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Sandwich armado'), findsOneWidget);
    expect(find.text('Produce: 4 ea'), findsOneWidget);
    // 1 lb × 120 = 120 el lote ÷ 4 = 30 cada uno.
    expect(find.text('Costo por ea: RD\$30.00'), findsOneWidget);
  });

  testWidgets('receta de producción nueva: pide el insumo que se produce',
      (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Producción (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nueva receta').first);
    await tester.pumpAndSettle();

    expect(find.text('Nueva receta de producción'), findsOneWidget);
    expect(find.text('Insumo que se produce'), findsOneWidget);
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.text('Elige el insumo que se produce.'), findsOneWidget);
  });
}

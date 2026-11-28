import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/inventory/item_classification.dart';
import '../../presentation/settings/more settings/menus/recipes/state/recipes_state.dart';

class RecipesRepository {
  final SupabaseClient _client;

  // PostgREST manda el `in.(...)` en la query string: con muchas recetas la URL
  // pasa del limite del proxy y devuelve 414 (URI Too Long).
  static const int _inFilterBatchSize = 150;

  RecipesRepository(this._client);

  double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<List<Map<String, dynamic>>> _selectInBatches({
    required String table,
    required String select,
    required String column,
    required List<String> values,
  }) async {
    if (values.isEmpty) return <Map<String, dynamic>>[];

    final rows = <Map<String, dynamic>>[];
    for (var start = 0; start < values.length; start += _inFilterBatchSize) {
      final end = (start + _inFilterBatchSize > values.length)
          ? values.length
          : start + _inFilterBatchSize;
      final chunk = values.sublist(start, end);
      final chunkRows = await _client
          .from(table)
          .select(select)
          .inFilter(column, chunk);
      rows.addAll(List<Map<String, dynamic>>.from(chunkRows));
    }
    return rows;
  }

  /// Equivalencia propia del insumo (migración 20260915_0001). Sin ella se
  /// repite la lectura sin esas columnas: la receta se arma igual, solo que sin
  /// convertir contra la equivalencia.
  // Estático: la columna existe o no en el SERVIDOR. Por instancia, cada
  // repositorio nuevo volvería a pagar la consulta fallida.
  static bool? _conversionSupported;

  Future<T> _withConversionColumns<T>(
    String columns,
    Future<T> Function(String columns) run,
  ) async {
    if (_conversionSupported == false) return run(columns);
    try {
      final result = await run('$columns, conversion_unit, conversion_factor');
      _conversionSupported = true;
      return result;
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204') rethrow;
      _conversionSupported = false;
      return run(columns);
    }
  }

  Future<List<RecipeMenuProduct>> getMenuProducts(String businessId) async {
    Future<List<dynamic>> fetch(String columns) => _client
        .from('menu_items')
        .select(columns)
        .eq('business_id', businessId)
        .order('name');

    List<dynamic> response;
    try {
      // Precio y marca de inventario: sin ellos no hay alertas (P7).
      response = await fetch(
        'id, name, is_active, price, is_inventory_tracked, '
        'inventory_item_id, item_type',
      );
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204') rethrow;
      response = await fetch('id, name, is_active');
    }

    return List<Map<String, dynamic>>.from(
      response,
    ).map(RecipeMenuProduct.fromMap).toList(growable: false);
  }

  /// Marca el producto para que sus ventas descuenten la receta. Con receta,
  /// la RPC solo prende `is_inventory_tracked`: no le crea insumo propio.
  Future<void> enableInventoryDeduction(String menuItemId) async {
    await _client.rpc(
      'fn_menu_item_set_inventory_tracked',
      params: {
        'p_menu_item_id': menuItemId,
        'p_tracked': true,
        'p_initial_stock': 0,
      },
    );
  }

  Future<List<RecipeInventoryItem>> getInventoryItems(String businessId) async {
    final response = await _withConversionColumns(
      'id, name, sku, unit, cost, is_active, purchase_unit, pack_size',
      (columns) => _client
          .from('inventory_items')
          .select(columns)
          .eq('business_id', businessId)
          .eq('is_active', true)
          // El menaje (copas, ollas) no se consume: en una receta, cada venta
          // descontaría piezas que siguen en el estante.
          .neq('item_classification', ItemClassification.smallware)
          .order('name'),
    );

    return List<Map<String, dynamic>>.from(
      response,
    ).map(RecipeInventoryItem.fromMap).toList(growable: false);
  }

  Future<List<RecipeSummary>> getRecipes(String businessId) async {
    final recipesResponse = await _client
        .from('recipes')
        .select(
          'id, menu_item_id, yield_quantity, instructions, created_at, menu_items!inner(id, name, business_id, is_active)',
        )
        .eq('menu_items.business_id', businessId)
        .order('created_at', ascending: false);

    final recipesRaw = List<Map<String, dynamic>>.from(recipesResponse);
    if (recipesRaw.isEmpty) return const [];

    final ingredientsByRecipe = await _ingredientsByRecipe([
      for (final row in recipesRaw)
        if (row['id'] != null) row['id'].toString(),
    ]);

    return recipesRaw.map((row) {
      final menuItem = Map<String, dynamic>.from(
        row['menu_items'] as Map<String, dynamic>,
      );
      final recipeId = row['id']?.toString() ?? '';
      return RecipeSummary(
        id: recipeId,
        menuItemId: row['menu_item_id']?.toString() ?? '',
        menuItemName: menuItem['name']?.toString() ?? 'Producto',
        menuItemIsActive: menuItem['is_active'] != false,
        yieldQuantity: _toDouble(row['yield_quantity']),
        instructions: row['instructions']?.toString() ?? '',
        createdAt:
            DateTime.tryParse(row['created_at']?.toString() ?? '') ??
            DateTime.now(),
        ingredients: ingredientsByRecipe[recipeId] ?? const [],
      );
    }).toList(growable: false);
  }

  /// Ingredientes de cada receta con la ficha de su insumo (costo, unidad,
  /// activo). Lo usan las recetas de platos y las de producción.
  Future<Map<String, List<RecipeIngredientEntry>>> _ingredientsByRecipe(
    List<String> recipeIds,
  ) async {
    if (recipeIds.isEmpty) return const {};
    final ingredientsRaw = await _selectInBatches(
      table: 'recipe_ingredients',
      select: 'id, recipe_id, inventory_item_id, quantity, unit',
      column: 'recipe_id',
      values: recipeIds,
    );

    final inventoryIds = ingredientsRaw
        .map((row) => row['inventory_item_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList(growable: false);

    final inventoryById = <String, RecipeInventoryItem>{};
    if (inventoryIds.isNotEmpty) {
      final inventoryRows = await _withConversionColumns(
        'id, name, sku, unit, cost, is_active, purchase_unit, pack_size',
        (columns) => _selectInBatches(
          table: 'inventory_items',
          select: columns,
          column: 'id',
          values: inventoryIds,
        ),
      );

      for (final row in inventoryRows) {
        final item = RecipeInventoryItem.fromMap(row);
        inventoryById[item.id] = item;
      }
    }

    final ingredientsByRecipe = <String, List<RecipeIngredientEntry>>{};
    for (final row in ingredientsRaw) {
      final recipeId = row['recipe_id']?.toString();
      if (recipeId == null || recipeId.isEmpty) continue;
      final inventoryItemId = row['inventory_item_id']?.toString() ?? '';
      final inventoryItem = inventoryById[inventoryItemId];
      ingredientsByRecipe.putIfAbsent(recipeId, () => <RecipeIngredientEntry>[]);
      ingredientsByRecipe[recipeId]!.add(
        RecipeIngredientEntry(
          id: row['id']?.toString() ?? '',
          inventoryItemId: inventoryItemId,
          inventoryItemName: inventoryItem?.name ?? 'Insumo',
          inventoryItemSku: inventoryItem?.sku ?? '',
          quantity: _toDouble(row['quantity']),
          unit: row['unit']?.toString() ?? inventoryItem?.unit ?? 'unidad',
          unitCost: inventoryItem?.cost ?? 0,
          itemUnit: inventoryItem?.unit ?? '',
          itemIsActive: inventoryItem?.isActive ?? false,
          itemFound: inventoryItem != null,
        ),
      );
    }
    return ingredientsByRecipe;
  }

  /// Recetas de PRODUCCIÓN del negocio (`recipes.inventory_item_id`). Sin
  /// embeber `inventory_items` desde `recipes`: con `recipe_ingredients` en
  /// medio, PostgREST ve dos caminos y la consulta puede fallar por ambigua.
  Future<List<ProductionRecipe>> getProductionRecipes(String businessId) async {
    final rows = List<Map<String, dynamic>>.from(
      await _client
          .from('recipes')
          .select('id, inventory_item_id, yield_quantity, instructions')
          .not('inventory_item_id', 'is', null),
    );
    if (rows.isEmpty) return const [];

    final targetRows = await _selectInBatches(
      table: 'inventory_items',
      select: 'id, name, unit, cost, is_active, business_id',
      column: 'id',
      values: {
        for (final row in rows) row['inventory_item_id'].toString(),
      }.toList(growable: false),
    );
    // Quien entra a varios negocios ve las de todos: solo las de este.
    final targets = {
      for (final t in targetRows)
        if (t['business_id']?.toString() == businessId) t['id'].toString(): t,
    };
    final mine = [
      for (final row in rows)
        if (targets.containsKey(row['inventory_item_id'].toString())) row,
    ];
    final ingredients = await _ingredientsByRecipe([
      for (final row in mine) row['id'].toString(),
    ]);

    final out = [
      for (final row in mine)
        () {
          final t = targets[row['inventory_item_id'].toString()]!;
          final id = row['id'].toString();
          return ProductionRecipe(
            id: id,
            itemId: t['id'].toString(),
            itemName: t['name']?.toString() ?? 'Insumo',
            itemUnit: t['unit']?.toString() ?? 'unidad',
            itemCost: _toDouble(t['cost']),
            itemIsActive: t['is_active'] != false,
            yieldQuantity: _toDouble(row['yield_quantity']),
            instructions: row['instructions']?.toString() ?? '',
            ingredients: ingredients[id] ?? const [],
          );
        }(),
    ]..sort((a, b) => a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase()));
    return out;
  }

  /// Crea o reemplaza la receta de producción de [itemId] en una sola
  /// transacción (mig 20261123_0002). [yieldQuantity] va en la unidad del
  /// insumo producido; cada ingrediente, en la unidad base del suyo.
  Future<void> saveProductionRecipe({
    required String itemId,
    required double yieldQuantity,
    String? instructions,
    required List<RecipeDraftIngredient> ingredients,
  }) async {
    await _client.rpc(
      'fn_production_recipe_save',
      params: {
        'p_item_id': itemId,
        'p_yield': yieldQuantity,
        'p_ingredients': [
          for (final i in ingredients)
            {'inventory_item_id': i.inventoryItemId, 'quantity': i.quantity},
        ],
        'p_instructions': instructions,
      },
    );
  }

  Future<void> deleteProductionRecipe(String itemId) async {
    await _client.rpc(
      'fn_production_recipe_delete',
      params: {'p_item_id': itemId},
    );
  }

  Future<void> saveRecipe({
    required String menuItemId,
    required double yieldQuantity,
    String? instructions,
    required List<RecipeDraftIngredient> ingredients,
  }) async {
    if (ingredients.isEmpty) {
      throw Exception('Debes agregar al menos un ingrediente.');
    }

    final existing = await _client
        .from('recipes')
        .select('id')
        .eq('menu_item_id', menuItemId)
        .limit(1)
        .maybeSingle();

    String recipeId;
    if (existing == null) {
      final created = await _client
          .from('recipes')
          .insert({
            'menu_item_id': menuItemId,
            'yield_quantity': yieldQuantity,
            'instructions': instructions,
          }..removeWhere((key, value) => value == null || value == ''))
          .select('id')
          .single();
      recipeId = created['id']?.toString() ?? '';
    } else {
      recipeId = existing['id']?.toString() ?? '';
      await _client
          .from('recipes')
          .update({
            'yield_quantity': yieldQuantity,
            'instructions': instructions,
          }..removeWhere((key, value) => value == null || value == ''))
          .eq('id', recipeId);
      await _client.from('recipe_ingredients').delete().eq('recipe_id', recipeId);
    }

    if (recipeId.isEmpty) {
      throw Exception('No se pudo guardar la receta.');
    }

    await _client.from('recipe_ingredients').insert(
      ingredients
          .map(
            (ingredient) => {
              'recipe_id': recipeId,
              'inventory_item_id': ingredient.inventoryItemId,
              'quantity': ingredient.quantity,
              'unit': ingredient.unit,
            },
          )
          .toList(growable: false),
    );
  }

  Future<void> deleteRecipe(String recipeId) async {
    await _client.from('recipes').delete().eq('id', recipeId);
  }
}

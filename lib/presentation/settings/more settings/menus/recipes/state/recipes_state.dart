class RecipeMenuProduct {
  final String id;
  final String name;
  final bool isActive;

  /// Precio de venta (0 = sin precio o con variantes).
  final double price;

  /// `menu_items.is_inventory_tracked`. El motor de consumo SOLO descuenta la
  /// receta de un producto marcado: sin la marca, se vende sin descontar
  /// nada. null = no se pudo leer (servidor viejo): no se alerta.
  final bool? isInventoryTracked;

  /// Insumo ligado directo (producto que se vende tal cual).
  final String? inventoryItemId;

  /// Los combos descuentan por sus componentes, no por receta propia.
  final bool isCombo;

  const RecipeMenuProduct({
    required this.id,
    required this.name,
    required this.isActive,
    this.price = 0,
    this.isInventoryTracked,
    this.inventoryItemId,
    this.isCombo = false,
  });

  factory RecipeMenuProduct.fromMap(Map<String, dynamic> map) {
    final price = map['price'];
    final link = map['inventory_item_id']?.toString().trim();
    final tracked = map['is_inventory_tracked'];
    return RecipeMenuProduct(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? 'Producto',
      isActive: map['is_active'] != false,
      price: price is num ? price.toDouble() : double.tryParse('$price') ?? 0,
      isInventoryTracked: !map.containsKey('is_inventory_tracked')
          ? null
          : tracked == true,
      inventoryItemId: (link == null || link.isEmpty) ? null : link,
      isCombo: map['item_type']?.toString() == 'combo',
    );
  }
}

class RecipeInventoryItem {
  final String id;
  final String name;
  final String sku;
  final String unit;
  final double cost;
  final bool isActive;

  /// Unidad de compra (ej. botella) y su contenido en unidad base
  /// (`packSize`, ej. 700 ml). Permiten que una receta exprese cantidades en
  /// la unidad de compra (1 botella) o en otra de la familia (oz) y se
  /// conviertan a la unidad base al guardar. Ver core/inventory/unit_conversion.
  final String? purchaseUnit;
  final double packSize;

  /// Equivalencia propia del insumo (1 ea = 200 g): permite escribir la
  /// receta en gramos aunque el insumo se cuente por unidad.
  final String? conversionUnit;
  final double conversionFactor;

  const RecipeInventoryItem({
    required this.id,
    required this.name,
    required this.sku,
    required this.unit,
    required this.cost,
    required this.isActive,
    this.purchaseUnit,
    this.packSize = 1,
    this.conversionUnit,
    this.conversionFactor = 0,
  });

  factory RecipeInventoryItem.fromMap(Map<String, dynamic> map) {
    double toDouble(dynamic value) {
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? 0;
    }

    final rawPack = toDouble(map['pack_size']);
    final pu = map['purchase_unit']?.toString().trim();
    final cu = map['conversion_unit']?.toString().trim();
    return RecipeInventoryItem(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? 'Insumo',
      sku: map['sku']?.toString() ?? '',
      unit: map['unit']?.toString() ?? 'unidad',
      cost: toDouble(map['cost']),
      isActive: map['is_active'] != false,
      purchaseUnit: (pu == null || pu.isEmpty) ? null : pu,
      packSize: rawPack <= 0 ? 1 : rawPack,
      conversionUnit: (cu == null || cu.isEmpty) ? null : cu,
      conversionFactor: toDouble(map['conversion_factor']),
    );
  }
}

class RecipeIngredientEntry {
  final String id;
  final String inventoryItemId;
  final String inventoryItemName;
  final String inventoryItemSku;
  final double quantity;
  final String unit;
  final double unitCost;

  /// Unidad base del insumo HOY. El editor guarda la línea en esa unidad; si
  /// [unit] dice otra, la cantidad quedó escrita en otra unidad (carga por
  /// SQL, o el insumo cambió de unidad sin convertir) y el motor la descuenta
  /// como si estuviera en esta.
  final String itemUnit;
  final bool itemIsActive;

  /// false = el insumo ya no existe o no se pudo leer.
  final bool itemFound;

  const RecipeIngredientEntry({
    required this.id,
    required this.inventoryItemId,
    required this.inventoryItemName,
    required this.inventoryItemSku,
    required this.quantity,
    required this.unit,
    required this.unitCost,
    this.itemUnit = '',
    this.itemIsActive = true,
    this.itemFound = true,
  });

  double get totalCost => quantity * unitCost;
}

class RecipeDraftIngredient {
  final String inventoryItemId;
  final String unit;
  final double quantity;

  const RecipeDraftIngredient({
    required this.inventoryItemId,
    required this.unit,
    required this.quantity,
  });
}

class RecipeSummary {
  final String id;
  final String menuItemId;
  final String menuItemName;
  final bool menuItemIsActive;
  final double yieldQuantity;
  final String instructions;
  final DateTime createdAt;
  final List<RecipeIngredientEntry> ingredients;

  const RecipeSummary({
    required this.id,
    required this.menuItemId,
    required this.menuItemName,
    required this.menuItemIsActive,
    required this.yieldQuantity,
    required this.instructions,
    required this.createdAt,
    required this.ingredients,
  });

  double get totalCost => ingredients.fold<double>(
    0,
    (sum, ingredient) => sum + ingredient.totalCost,
  );

  double get costPerYield => yieldQuantity <= 0 ? totalCost : totalCost / yieldQuantity;
}

/// Receta de PRODUCCIÓN: convierte insumos en OTRO insumo (Inventario ›
/// Producción). Ej.: 20 lb de pollo crudo → 40 fundas de 8 oz. Rinde
/// [yieldQuantity] en la unidad del insumo que se produce; la orden de
/// producción escala los ingredientes por planeado ÷ rendimiento.
class ProductionRecipe {
  final String id;
  final String itemId;
  final String itemName;
  final String itemUnit;

  /// Costo de hoy del insumo producido, para compararlo con el del lote.
  final double itemCost;
  final bool itemIsActive;
  final double yieldQuantity;
  final String instructions;
  final List<RecipeIngredientEntry> ingredients;

  const ProductionRecipe({
    required this.id,
    required this.itemId,
    required this.itemName,
    required this.itemUnit,
    required this.itemCost,
    required this.itemIsActive,
    required this.yieldQuantity,
    required this.instructions,
    required this.ingredients,
  });

  double get batchCost => ingredients.fold<double>(
    0,
    (sum, ingredient) => sum + ingredient.totalCost,
  );

  /// Lo que cuesta producir 1 unidad del insumo con esta receta.
  double get costPerUnit =>
      yieldQuantity <= 0 ? batchCost : batchCost / yieldQuantity;
}

class RecipesState {
  final bool loading;
  final bool saving;
  final String? error;
  final String? businessId;
  final List<RecipeMenuProduct> menuProducts;
  final List<RecipeInventoryItem> inventoryItems;
  final List<RecipeSummary> recipes;
  final List<ProductionRecipe> productionRecipes;

  /// false = el servidor no tiene recetas de producción (falta
  /// 20260516_0007): la pestaña lo dice en vez de quedar vacía.
  final bool productionAvailable;

  const RecipesState({
    this.loading = false,
    this.saving = false,
    this.error,
    this.businessId,
    this.menuProducts = const [],
    this.inventoryItems = const [],
    this.recipes = const [],
    this.productionRecipes = const [],
    this.productionAvailable = true,
  });

  RecipesState copyWith({
    bool? loading,
    bool? saving,
    String? error,
    String? businessId,
    List<RecipeMenuProduct>? menuProducts,
    List<RecipeInventoryItem>? inventoryItems,
    List<RecipeSummary>? recipes,
    List<ProductionRecipe>? productionRecipes,
    bool? productionAvailable,
    bool clearError = false,
  }) {
    return RecipesState(
      loading: loading ?? this.loading,
      saving: saving ?? this.saving,
      error: clearError ? null : (error ?? this.error),
      businessId: businessId ?? this.businessId,
      menuProducts: menuProducts ?? this.menuProducts,
      inventoryItems: inventoryItems ?? this.inventoryItems,
      recipes: recipes ?? this.recipes,
      productionRecipes: productionRecipes ?? this.productionRecipes,
      productionAvailable: productionAvailable ?? this.productionAvailable,
    );
  }
}

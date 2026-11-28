import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../../../../core/inventory/unit_conversion.dart';
import 'package:mangopos/presentation/inventory/view/widgets/unit_dropdown.dart';
import '../../../../../../../app/router/routes.dart';
import '../../../../../../../app/theme/mango_tokens.dart';
import '../state/recipe_alerts.dart';
import '../state/recipes_state.dart';
import '../viewmodel/recipes_viewmodel.dart';
import 'production_recipes_section.dart';
import 'widgets/searchable_select_field.dart';

/// Minúsculas y sin tildes, para que «jamon» encuentre «Jamón».
String _fold(String s) {
  const accents = {'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u', 'ñ': 'n'};
  var out = s.toLowerCase();
  accents.forEach((k, v) => out = out.replaceAll(k, v));
  return out;
}

class RecipesView extends ConsumerStatefulWidget {
  const RecipesView({super.key});

  @override
  ConsumerState<RecipesView> createState() => _RecipesViewState();
}

class _RecipesViewState extends ConsumerState<RecipesView> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  /// Solo las recetas con alertas (se prende tocando la tarjeta).
  bool _onlyAlerts = false;

  /// Platos del menú o recetas de producción (insumo → insumo).
  bool _production = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(recipesViewModelProvider).init();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Filtra por nombre del plato, de sus ingredientes o su SKU. Cada palabra
  /// escrita tiene que aparecer en alguno («pechuga crema»), sin importar
  /// mayúsculas ni tildes: así «papas» trae todas las recetas que la usan.
  List<RecipeSummary> _filter(List<RecipeSummary> recipes) {
    final words = _fold(_query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty) return recipes;
    return recipes.where((recipe) {
      final haystack = _fold([
        recipe.menuItemName,
        for (final i in recipe.ingredients) ...[
          i.inventoryItemName,
          i.inventoryItemSku,
        ],
      ].join(' '));
      return words.every(haystack.contains);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(recipesViewModelProvider);
    final state = vm.state;
    final currency = NumberFormat.currency(
      locale: 'en_US',
      symbol: 'RD\$',
      decimalDigits: 2,
    );

    final totalIngredients = state.recipes.fold<int>(
      0,
      (sum, recipe) => sum + recipe.ingredients.length,
    );
    final totalCost = state.recipes.fold<double>(
      0,
      (sum, recipe) => sum + recipe.totalCost,
    );
    final productById = {for (final p in state.menuProducts) p.id: p};
    final alertsById = {
      for (final r in state.recipes)
        r.id: recipeAlerts(
          r,
          product: productById[r.menuItemId],
          money: currency.format,
        ),
    };
    final withAlerts = alertsById.values.where((a) => a.isNotEmpty).length;
    final orphans = trackedWithoutRecipe(state.menuProducts, state.recipes);
    final filtered = _filter(state.recipes);
    final visible = _onlyAlerts
        ? filtered
            .where((r) => alertsById[r.id]?.isNotEmpty ?? false)
            .toList(growable: false)
        : filtered;

    return Scaffold(
      backgroundColor: MangoTokens.background,
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _HeaderRow(
                  onBack: () => context.go(AppRoutes.settings),
                  onRefresh: state.saving
                      ? null
                      : () => ref.read(recipesViewModelProvider).refresh(),
                  onAdd: state.saving
                      ? null
                      : () => _production
                          ? _openProductionDialog()
                          : _openRecipeDialog(),
                ),
                const SizedBox(height: 16),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      icon: const Icon(Icons.restaurant_menu, size: 18),
                      label: Text('Platos del menú (${state.recipes.length})'),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: const Icon(Icons.blender_outlined, size: 18),
                      label: Text(
                        'Producción (${state.productionRecipes.length})',
                      ),
                    ),
                  ],
                  selected: {_production},
                  onSelectionChanged: (v) =>
                      setState(() => _production = v.first),
                ),
                const SizedBox(height: 24),
                if (_production)
                  ProductionRecipesSection(
                    recipes: state.productionRecipes,
                    available: state.productionAvailable,
                    loading: state.loading,
                    currency: currency,
                    error: state.error,
                    onAdd: state.saving ? null : () => _openProductionDialog(),
                    onEdit: state.saving
                        ? null
                        : (r) => _openProductionDialog(initial: r),
                    onDelete: state.saving
                        ? null
                        : (r) => _confirmDeleteProduction(r),
                  )
                else ...[
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    _KpiCard(
                      label: 'Recetas activas',
                      value: '${state.recipes.length}',
                      valueColor: MangoTokens.foreground,
                    ),
                    _KpiCard(
                      label: 'Ingredientes ligados',
                      value: '$totalIngredients',
                      valueColor: MangoTokens.info,
                    ),
                    _KpiCard(
                      label: 'Costo teórico total',
                      value: currency.format(totalCost),
                      valueColor: MangoTokens.success,
                    ),
                    _KpiCard(
                      label: _onlyAlerts
                          ? 'Con alertas · viendo solo estas'
                          : 'Con alertas · toca para filtrar',
                      value: '$withAlerts',
                      valueColor: withAlerts > 0
                          ? MangoTokens.warning
                          : MangoTokens.success,
                      onTap: withAlerts == 0 && !_onlyAlerts
                          ? null
                          : () => setState(() => _onlyAlerts = !_onlyAlerts),
                    ),
                  ],
                ),
                if (orphans.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _OrphanProducts(
                    products: orphans,
                    onCreate: state.saving
                        ? null
                        : (product) => _openRecipeDialog(menuItemId: product.id),
                  ),
                ],
                if (state.error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      state.error!,
                      style: const TextStyle(color: Color(0xFF991B1B)),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (state.recipes.isNotEmpty) ...[
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      hintText: 'Buscar por plato o ingrediente',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Limpiar',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                      filled: true,
                      fillColor: MangoTokens.card,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(MangoTokens.radius),
                        borderSide: const BorderSide(color: MangoTokens.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(MangoTokens.radius),
                        borderSide: const BorderSide(color: MangoTokens.border),
                      ),
                    ),
                  ),
                  if (_query.trim().isNotEmpty || _onlyAlerts) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${visible.length} de ${state.recipes.length} recetas',
                      style: MangoTokens.label(),
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
                Container(
                  decoration: BoxDecoration(
                    color: MangoTokens.card,
                    borderRadius: BorderRadius.circular(MangoTokens.radius),
                    border: Border.all(color: MangoTokens.border),
                    boxShadow: MangoTokens.shadowCard,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: state.loading && state.recipes.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : state.recipes.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'Todavia no hay recetas configuradas.',
                              style: TextStyle(color: MangoTokens.mutedForeground),
                            ),
                          )
                        : visible.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              _query.trim().isEmpty
                                  ? 'Ninguna receta con alertas.'
                                  : 'Ninguna receta coincide con «${_query.trim()}».',
                              style: const TextStyle(color: MangoTokens.mutedForeground),
                            ),
                          )
                        : Column(
                            children: visible
                                .map(
                                  (recipe) => Padding(
                                    padding: const EdgeInsets.only(bottom: 16),
                                    child: _RecipeCard(
                                      recipe: recipe,
                                      currency: currency,
                                      alerts: alertsById[recipe.id] ?? const [],
                                      foodCost: foodCostPct(
                                        recipe,
                                        productById[recipe.menuItemId],
                                      ),
                                      onEnableDeduction: state.saving
                                          ? null
                                          : () => _confirmEnableDeduction(recipe),
                                      onEdit: state.saving
                                          ? null
                                          : () => _openRecipeDialog(
                                                initialRecipe: recipe,
                                              ),
                                      onCopy: state.saving
                                          ? null
                                          : () => _openRecipeDialog(
                                                copyFrom: recipe,
                                              ),
                                      onDelete: state.saving
                                          ? null
                                          : () => _confirmDelete(recipe),
                                    ),
                                  ),
                                )
                                .toList(growable: false),
                          ),
                  ),
                ),
                ],
              ],
            ),
          ),
          if (state.loading && state.recipes.isNotEmpty)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                minHeight: 2,
                color: MangoTokens.primary,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openRecipeDialog({
    RecipeSummary? initialRecipe,
    String? menuItemId,
    RecipeSummary? copyFrom,
  }) async {
    final state = ref.read(recipesViewModelProvider).state;
    final result = await showDialog<_RecipeFormResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RecipeFormDialog(
        menuProducts: state.menuProducts,
        inventoryItems: state.inventoryItems,
        recipes: state.recipes,
        initialRecipe: initialRecipe,
        initialMenuItemId: menuItemId,
        copyFrom: copyFrom,
      ),
    );

    if (result == null) return;

    await ref.read(recipesViewModelProvider).saveRecipe(
      menuItemId: result.targetId,
      yieldQuantity: result.yieldQuantity,
      instructions: result.instructions,
      ingredients: result.ingredients,
      enableDeduction: result.enableDeduction,
    );
  }

  Future<void> _openProductionDialog({ProductionRecipe? initial}) async {
    final state = ref.read(recipesViewModelProvider).state;
    final result = await showDialog<_RecipeFormResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RecipeFormDialog(
        production: true,
        menuProducts: const [],
        inventoryItems: state.inventoryItems,
        productionRecipes: state.productionRecipes,
        initialProduction: initial,
      ),
    );
    if (result == null) return;
    await ref.read(recipesViewModelProvider).saveProductionRecipe(
      itemId: result.targetId,
      yieldQuantity: result.yieldQuantity,
      instructions: result.instructions,
      ingredients: result.ingredients,
    );
  }

  Future<void> _confirmDeleteProduction(ProductionRecipe recipe) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar receta de producción'),
        content: Text(
          'Se elimina la receta de «${recipe.itemName}». Las órdenes de '
          'producción ya creadas no cambian: guardaron sus cantidades.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref
        .read(recipesViewModelProvider)
        .deleteProductionRecipe(recipe.itemId);
  }

  /// Dice qué cambia antes de hacerlo: desde ahora cada venta descuenta.
  Future<void> _confirmEnableDeduction(RecipeSummary recipe) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Activar descuento'),
        content: Text(
          'Desde ahora, cada venta de «${recipe.menuItemName}» descuenta sus '
          'ingredientes del inventario. Las ventas anteriores no se tocan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Activar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(recipesViewModelProvider).enableDeduction(recipe.menuItemId);
  }

  Future<void> _confirmDelete(RecipeSummary recipe) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar receta'),
        content: Text(
          'Se eliminara la receta de "${recipe.menuItemName}" y todos sus ingredientes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await ref.read(recipesViewModelProvider).deleteRecipe(recipe.id);
  }
}

class _HeaderRow extends StatelessWidget {
  final VoidCallback onBack;
  final VoidCallback? onRefresh;
  final VoidCallback? onAdd;

  const _HeaderRow({
    required this.onBack,
    required this.onRefresh,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recetas', style: MangoTokens.h1()),
              const SizedBox(height: 2),
              Text(
                'Relaciona productos con insumos y costo teorico.',
                style: MangoTokens.subtitle(),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: onAdd,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Nueva receta'),
        ),
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final VoidCallback? onTap;

  const _KpiCard({
    required this.label,
    required this.value,
    required this.valueColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = _card();
    if (onTap == null) return card;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: card),
    );
  }

  Widget _card() {
    return Container(
      width: 240,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MangoTokens.card,
        borderRadius: BorderRadius.circular(MangoTokens.radius),
        border: Border.all(color: MangoTokens.border),
        boxShadow: MangoTokens.shadowCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: MangoTokens.label()),
          const SizedBox(height: 8),
          Text(value, style: MangoTokens.kpiValue(color: valueColor)),
        ],
      ),
    );
  }
}

class _RecipeCard extends StatelessWidget {
  final RecipeSummary recipe;
  final NumberFormat currency;
  final List<RecipeAlert> alerts;

  /// Costo de lo que descuenta una venta ÷ precio, en %. null sin precio.
  final double? foodCost;
  final VoidCallback? onEnableDeduction;
  final VoidCallback? onEdit;

  /// Abre una receta NUEVA con estos ingredientes, para otro plato (P5).
  final VoidCallback? onCopy;
  final VoidCallback? onDelete;

  const _RecipeCard({
    required this.recipe,
    required this.currency,
    this.alerts = const [],
    this.foodCost,
    this.onEnableDeduction,
    required this.onEdit,
    this.onCopy,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: MangoTokens.background,
        borderRadius: BorderRadius.circular(MangoTokens.radius),
        border: Border.all(color: MangoTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.menuItemName,
                        style: MangoTokens.body().copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        recipe.menuItemIsActive ? 'Producto activo' : 'Producto inactivo',
                        style: MangoTokens.label(
                          color: recipe.menuItemIsActive
                              ? MangoTokens.success
                              : MangoTokens.warning,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Editar'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('Copiar a otro plato'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Eliminar'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                Text('Rinde: ${recipe.yieldQuantity.toStringAsFixed(2)}'),
                Text('Ingredientes: ${recipe.ingredients.length}'),
                Text('Costo total: ${currency.format(recipe.totalCost)}'),
                Text('Costo x rendimiento: ${currency.format(recipe.costPerYield)}'),
                if (foodCost != null)
                  Text('Costo / precio: ${foodCost!.toStringAsFixed(1)}%'),
              ],
            ),
            if (alerts.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final alert in alerts) _AlertLine(alert: alert),
              if (alerts.any((a) => a.kind == RecipeAlertKind.notDeducting))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: FilledButton.tonalIcon(
                    onPressed: onEnableDeduction,
                    icon: const Icon(Icons.inventory_2_outlined, size: 18),
                    label: const Text('Activar descuento'),
                  ),
                ),
            ],
            if (recipe.instructions.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                recipe.instructions,
                style: MangoTokens.body(color: MangoTokens.mutedForeground),
              ),
            ],
            const SizedBox(height: 16),
            ...recipe.ingredients.map(
              (ingredient) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        ingredient.inventoryItemSku.trim().isEmpty
                            ? ingredient.inventoryItemName
                            : '${ingredient.inventoryItemName} · ${ingredient.inventoryItemSku}',
                      ),
                    ),
                    Text(
                      '${formatUnitQty(ingredient.quantity)} ${ingredient.unit}',
                      style: MangoTokens.label(),
                    ),
                    const SizedBox(width: 16),
                    Text(
                      currency.format(ingredient.totalCost),
                      style: MangoTokens.label(color: MangoTokens.foreground),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlertLine extends StatelessWidget {
  final RecipeAlert alert;

  const _AlertLine({required this.alert});

  @override
  Widget build(BuildContext context) {
    final isError = alert.level == RecipeAlertLevel.error;
    final color = isError ? MangoTokens.destructive : MangoTokens.warning;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.warning_amber_rounded,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(alert.message, style: MangoTokens.body())),
        ],
      ),
    );
  }
}

/// Productos Inventariables que se venden sin descontar nada: no tienen
/// receta ni insumo ligado.
class _OrphanProducts extends StatelessWidget {
  final List<RecipeMenuProduct> products;
  final void Function(RecipeMenuProduct product)? onCreate;

  const _OrphanProducts({required this.products, required this.onCreate});

  @override
  Widget build(BuildContext context) {
    final n = products.length;
    return Container(
      decoration: BoxDecoration(
        color: MangoTokens.card,
        borderRadius: BorderRadius.circular(MangoTokens.radius),
        border: Border.all(color: MangoTokens.warning.withValues(alpha: 0.5)),
      ),
      child: ExpansionTile(
        shape: const Border(),
        leading: const Icon(Icons.warning_amber_rounded, color: MangoTokens.warning),
        title: Text(
          n == 1
              ? '1 producto Inventariable sin receta'
              : '$n productos Inventariables sin receta',
          style: MangoTokens.body().copyWith(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text(
          'Se venden sin descontar nada: no tienen receta ni insumo ligado.',
        ),
        children: [
          for (final p in products)
            ListTile(
              dense: true,
              title: Text(p.name),
              trailing: TextButton(
                onPressed: onCreate == null ? null : () => onCreate!(p),
                child: const Text('Crear receta'),
              ),
            ),
        ],
      ),
    );
  }
}

class _RecipeFormResult {
  /// Producto del menú (receta de plato) o insumo que se produce.
  final String targetId;
  final double yieldQuantity;
  final String? instructions;
  final List<RecipeDraftIngredient> ingredients;

  /// Marcar el producto Inventariable al guardar, para que sus ventas
  /// descuenten la receta.
  final bool enableDeduction;

  const _RecipeFormResult({
    required this.targetId,
    required this.yieldQuantity,
    required this.instructions,
    required this.ingredients,
    this.enableDeduction = false,
  });
}

class _RecipeFormDialog extends StatefulWidget {
  final List<RecipeMenuProduct> menuProducts;
  final List<RecipeInventoryItem> inventoryItems;
  final RecipeSummary? initialRecipe;

  /// Producto ya elegido para una receta nueva («Crear receta» desde la
  /// lista de Inventariables sin receta).
  final String? initialMenuItemId;

  /// Todas las recetas: para copiar ingredientes y para avisar qué producto
  /// ya tiene la suya.
  final List<RecipeSummary> recipes;

  /// Receta NUEVA que arranca con los ingredientes de esta (P5).
  final RecipeSummary? copyFrom;

  /// Receta de PRODUCCIÓN: el destino es un insumo, no un plato (P6).
  final bool production;
  final ProductionRecipe? initialProduction;

  /// Para avisar qué insumo ya tiene receta de producción.
  final List<ProductionRecipe> productionRecipes;

  const _RecipeFormDialog({
    required this.menuProducts,
    required this.inventoryItems,
    this.recipes = const [],
    this.initialRecipe,
    this.initialMenuItemId,
    this.copyFrom,
    this.production = false,
    this.initialProduction,
    this.productionRecipes = const [],
  });

  @override
  State<_RecipeFormDialog> createState() => _RecipeFormDialogState();
}

class _RecipeFormDialogState extends State<_RecipeFormDialog> {
  final _yieldController = TextEditingController(text: '1');
  final _instructionsController = TextEditingController();
  String? _menuItemId;

  /// Insumo que se produce (solo en recetas de producción).
  String? _targetItemId;
  final List<_IngredientDraftRow> _rows = <_IngredientDraftRow>[];

  bool get _editing =>
      widget.initialRecipe != null || widget.initialProduction != null;

  /// Solo se ofrece si el producto no está marcado Inventariable.
  bool _enableDeduction = true;

  /// Por qué no se guardó (antes el botón no hacía nada y no decía nada).
  String? _formError;

  /// Receta de la que salieron los ingredientes, para decirlo.
  String? _copiedFrom;

  /// Ingredientes que no se copiaron porque el insumo está inactivo o ya no
  /// existe: el editor no los ofrece y se guardarían en otra unidad.
  int _skippedOnCopy = 0;

  /// Sin redondear a 2 decimales: 1 oz guardada como 0.0625 lb volvía como
  /// «0.06» y al guardar la receta se perdía un 4 %.
  static String _qtyText(double v) {
    var s = v.toStringAsFixed(6);
    if (s.contains('.')) {
      while (s.endsWith('0')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRecipe;
    final production = widget.initialProduction;
    // Una receta nueva arranca SIN producto: con el primero de la lista
    // preseleccionado, guardar sin mirar reemplazaba la receta de ese plato.
    _menuItemId = initial?.menuItemId ?? widget.initialMenuItemId;
    _targetItemId = production?.itemId;
    final yieldQty = initial?.yieldQuantity ?? production?.yieldQuantity;
    final ingredients = initial?.ingredients ?? production?.ingredients;
    if (yieldQty != null) {
      _yieldController.text = _qtyText(yieldQty);
      _instructionsController.text =
          initial?.instructions ?? production?.instructions ?? '';
      for (final ingredient in ingredients ?? const <RecipeIngredientEntry>[]) {
        _rows.add(
          _IngredientDraftRow(
            inventoryItemId: ingredient.inventoryItemId,
            quantity: _qtyText(ingredient.quantity),
            unit: ingredient.unit,
          ),
        );
      }
    }
    final template = widget.copyFrom;
    if (initial == null && template != null) _applyTemplate(template);
    if (_rows.isEmpty) {
      _rows.add(_IngredientDraftRow());
    }
  }

  /// Pone los ingredientes, el rendimiento y las instrucciones de [template]
  /// en esta receta. Reemplaza las filas: copiar es empezar de esa receta.
  void _applyTemplate(RecipeSummary template) {
    for (final row in _rows) {
      row.dispose();
    }
    final usable = [
      for (final ingredient in template.ingredients)
        if (_itemById(ingredient.inventoryItemId) != null) ingredient,
    ];
    _skippedOnCopy = template.ingredients.length - usable.length;
    _rows
      ..clear()
      ..addAll([
        for (final ingredient in usable)
          _IngredientDraftRow(
            inventoryItemId: ingredient.inventoryItemId,
            quantity: _qtyText(ingredient.quantity),
            unit: ingredient.unit,
          ),
      ]);
    if (_rows.isEmpty) _rows.add(_IngredientDraftRow());
    _yieldController.text = _qtyText(template.yieldQuantity);
    if (_instructionsController.text.trim().isEmpty) {
      _instructionsController.text = template.instructions;
    }
    _copiedFrom = template.menuItemName;
  }

  /// El producto elegido ya tiene receta (y no es la que se está editando).
  bool get _replacesRecipe =>
      widget.initialRecipe == null &&
      _menuItemId != null &&
      widget.recipes.any((r) => r.menuItemId == _menuItemId);

  @override
  void dispose() {
    _yieldController.dispose();
    _instructionsController.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.production
            ? (_editing
                ? 'Editar receta de producción'
                : 'Nueva receta de producción')
            : (_editing ? 'Editar receta' : 'Nueva receta'),
      ),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.production) ..._productionTarget() else ...[
              SearchableSelectField<RecipeMenuProduct>(
                labelText: 'Producto',
                hintText: 'Busca el producto por nombre...',
                items: widget.menuProducts,
                selected: _productById(_menuItemId),
                labelOf: (product) => product.name,
                subtitleOf: (product) => [
                  if (!product.isActive) 'Producto inactivo',
                  if (widget.initialRecipe == null &&
                      widget.recipes.any((r) => r.menuItemId == product.id))
                    'Ya tiene receta',
                ].join(' · ').nullIfEmpty,
                // El producto de una receta ya creada no se puede cambiar.
                enabled: widget.initialRecipe == null,
                onSelected: (product) => setState(() {
                  _menuItemId = product.id;
                  _formError = null;
                }),
              ),
              if (_replacesRecipe)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '«${_productById(_menuItemId)?.name}» ya tiene receta: al '
                    'guardar, esta la reemplaza.',
                    style: const TextStyle(color: MangoTokens.warning),
                  ),
                ),
              if (widget.initialRecipe == null) ...[
                const SizedBox(height: 12),
                SearchableSelectField<RecipeSummary>(
                  labelText: 'Copiar ingredientes de otra receta (opcional)',
                  hintText: 'Busca la receta por plato...',
                  items: widget.recipes,
                  selected: null,
                  labelOf: (recipe) => recipe.menuItemName,
                  subtitleOf: (recipe) =>
                      '${recipe.ingredients.length} ingrediente(s)',
                  onSelected: (recipe) =>
                      setState(() => _applyTemplate(recipe)),
                ),
                if (_copiedFrom != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Ingredientes copiados de «$_copiedFrom». Ajusta lo que '
                      'cambie en este plato.'
                      '${_skippedOnCopy > 0 ? ' $_skippedOnCopy ingrediente(s) '
                          'inactivo(s) no se copiaron.' : ''}',
                      style: MangoTokens.label(),
                    ),
                  ),
              ],
              ],
              if (_productById(_menuItemId)?.isInventoryTracked == false)
                CheckboxListTile(
                  value: _enableDeduction,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Descontar estos ingredientes en cada venta'),
                  subtitle: const Text(
                    'El producto no está marcado Inventariable: sin esto, sus '
                    'ventas no descuentan la receta.',
                  ),
                  onChanged: (v) => setState(() => _enableDeduction = v ?? false),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _yieldController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: widget.production
                    ? InputDecoration(
                        labelText: 'Produce (en '
                            '${unitShortLabel(_itemById(_targetItemId)?.unit ?? 'unidad')})',
                        helperText: 'Cuánto sale de esta receta, en la unidad '
                            'del insumo que se produce.',
                      )
                    : const InputDecoration(
                        labelText: 'Rendimiento',
                        helperText: 'Cada venta descuenta la receta completa: '
                            'escribe las cantidades de UNA porción.',
                      ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _instructionsController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Instrucciones',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Ingredientes',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextButton.icon(
                    onPressed: _addRow,
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ..._buildRows(),
              if (_formError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _formError!,
                    style: const TextStyle(color: MangoTokens.destructive),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Guardar'),
        ),
      ],
    );
  }

  /// Selector del insumo que se produce, con aviso si ya tiene receta.
  List<Widget> _productionTarget() {
    final taken = {for (final r in widget.productionRecipes) r.itemId};
    final target = _itemById(_targetItemId);
    return [
      SearchableSelectField<RecipeInventoryItem>(
        labelText: 'Insumo que se produce',
        hintText: 'Ej. pollo porcionado, salsa de la casa...',
        items: widget.inventoryItems,
        selected: target,
        labelOf: (item) => item.name,
        subtitleOf: (item) => [
          unitShortLabel(item.unit),
          if (!_editing && taken.contains(item.id)) 'Ya tiene receta',
        ].join(' · '),
        keywordsOf: (item) => [item.sku],
        enabled: !_editing,
        onSelected: (item) => setState(() {
          _targetItemId = item.id;
          _formError = null;
          // Si ya estaba como ingrediente, se quita: no puede ser las dos cosas.
          for (final row in _rows) {
            if (row.inventoryItemId == item.id) row.inventoryItemId = null;
          }
        }),
      ),
      if (!_editing && target != null && taken.contains(target.id))
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            '«${target.name}» ya tiene receta de producción: al guardar, esta '
            'la reemplaza.',
            style: const TextStyle(color: MangoTokens.warning),
          ),
        ),
    ];
  }

  List<Widget> _buildRows() {
    return List<Widget>.generate(_rows.length, (index) {
      final row = _rows[index];
      return Padding(
        key: row.key,
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: SearchableSelectField<RecipeInventoryItem>(
                labelText: 'Insumo',
                hintText: 'Busca por nombre o SKU...',
                // Un insumo no es ingrediente de sí mismo.
                items: widget.production && _targetItemId != null
                    ? widget.inventoryItems
                        .where((i) => i.id != _targetItemId)
                        .toList(growable: false)
                    : widget.inventoryItems,
                selected: _itemById(row.inventoryItemId),
                labelOf: (item) => item.name,
                subtitleOf: (item) => item.sku.trim().isEmpty
                    ? item.unit
                    : '${item.sku} · ${item.unit}',
                keywordsOf: (item) => [item.sku],
                onSelected: (item) {
                  setState(() {
                    row.inventoryItemId = item.id;
                    // Al cambiar de insumo, fijamos la unidad a su unidad base
                    // (las opciones del selector dependen del insumo).
                    row.unit.text = item.unit;
                  });
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: row.quantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Cantidad',
                  // Se puede escribir en oz/ml/botella; se convierte a la
                  // unidad base del insumo al guardar.
                  helperText: 'se convierte a la unidad base',
                  helperMaxLines: 2,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Builder(
                builder: (_) {
                  final current = row.unit.text.trim();
                  final options = _unitOptionsFor(
                    row.inventoryItemId,
                    current: current,
                  );
                  final value = matchUnitOption(options, current) ??
                      (options.isNotEmpty ? options.first : null);
                  return DropdownButtonFormField<String>(
                    initialValue: value,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Unidad'),
                    items: unitOptionItems(options),
                    selectedItemBuilder: unitOptionSelectedBuilder(options),
                    onChanged: (u) {
                      if (u != null) setState(() => row.unit.text = u);
                    },
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: _rows.length == 1 ? null : () => _removeRow(index),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      );
    });
  }

  void _addRow() {
    setState(() {
      _rows.add(_IngredientDraftRow());
    });
  }

  void _removeRow(int index) {
    setState(() {
      final removed = _rows.removeAt(index);
      removed.dispose();
    });
  }

  RecipeMenuProduct? _productById(String? id) {
    if (id == null || id.isEmpty) return null;
    return widget.menuProducts
        .where((product) => product.id == id)
        .cast<RecipeMenuProduct?>()
        .firstWhere((product) => product != null, orElse: () => null);
  }

  RecipeInventoryItem? _itemById(String? id) {
    if (id == null || id.isEmpty) return null;
    return widget.inventoryItems
        .where((item) => item.id == id)
        .cast<RecipeInventoryItem?>()
        .firstWhere((item) => item != null, orElse: () => null);
  }

  /// Unidades ofrecidas para un ingrediente. La regla vive en el catálogo
  /// (`unitOptionsFor`), la misma que usan los modificadores; `current`
  /// conserva la unidad con que se guardó la fila aunque ya no se ofrezca.
  List<String> _unitOptionsFor(String? itemId, {String? current}) {
    final item = _itemById(itemId);
    return unitOptionsFor(
      baseUnit: item?.unit ?? 'unidad',
      purchaseUnit: item?.purchaseUnit,
      current: current,
      conversionUnit: item?.conversionUnit,
    );
  }

  /// Convierte `qty` (en `fromUnit`) a la unidad base del insumo con la regla
  /// compartida: unidad de compra → ×pack_size; misma familia → factor; si no
  /// → se asume ya en unidad base.
  double _toBaseQty(double qty, String fromUnit, RecipeInventoryItem item) =>
      toBaseQuantity(
        quantity: qty,
        fromUnit: fromUnit,
        baseUnit: item.unit,
        purchaseUnit: item.purchaseUnit,
        packSize: item.packSize,
        conversionUnit: item.conversionUnit,
        conversionFactor: item.conversionFactor,
      );

  void _submit() {
    final menuItemId = widget.production ? _targetItemId : _menuItemId;
    if (menuItemId == null || menuItemId.isEmpty) {
      setState(() => _formError = widget.production
          ? 'Elige el insumo que se produce.'
          : 'Elige el producto de la receta.');
      return;
    }

    final yieldQuantity = double.tryParse(_yieldController.text.trim()) ?? 0;
    if (yieldQuantity <= 0) {
      setState(() => _formError = 'El rendimiento tiene que ser mayor que 0.');
      return;
    }

    // Convertimos cada ingrediente a la UNIDAD BASE del insumo al guardar, para
    // que el descuento de stock (que opera en unidad base) sea correcto.
    final ingredients = <RecipeDraftIngredient>[];
    for (final row in _rows) {
      final id = row.inventoryItemId;
      if (id == null || id.isEmpty) continue;
      final qty = double.tryParse(row.quantity.text.trim()) ?? 0;
      if (qty <= 0) continue;
      final item = _itemById(id);
      final baseUnit = (item?.unit.trim().isNotEmpty ?? false)
          ? item!.unit.trim()
          : 'unidad';
      final fromUnit =
          row.unit.text.trim().isEmpty ? baseUnit : row.unit.text.trim();
      final baseQty = item == null ? qty : _toBaseQty(qty, fromUnit, item);
      ingredients.add(
        RecipeDraftIngredient(
          inventoryItemId: id,
          unit: baseUnit,
          quantity: baseQty,
        ),
      );
    }

    if (ingredients.isEmpty) {
      setState(() => _formError =
          'Agrega al menos un ingrediente con cantidad mayor que 0.');
      return;
    }

    Navigator.of(context).pop(
      _RecipeFormResult(
        targetId: menuItemId,
        yieldQuantity: yieldQuantity,
        instructions: _instructionsController.text.trim().isEmpty
            ? null
            : _instructionsController.text.trim(),
        ingredients: ingredients,
        enableDeduction: !widget.production &&
            _productById(menuItemId)?.isInventoryTracked == false &&
            _enableDeduction,
      ),
    );
  }
}

class _IngredientDraftRow {
  /// Identidad estable de la fila: los buscadores mantienen su texto en el
  /// estado del widget, asi que al borrar una fila el resto debe conservar
  /// el suyo en vez de correrse por indice.
  final Key key = UniqueKey();
  String? inventoryItemId;
  final TextEditingController quantity;
  final TextEditingController unit;

  _IngredientDraftRow({
    this.inventoryItemId,
    String quantity = '',
    String unit = '',
  }) : quantity = TextEditingController(text: quantity),
       unit = TextEditingController(text: unit);

  void dispose() {
    quantity.dispose();
    unit.dispose();
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

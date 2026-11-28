// Pestaña «Producción» de Recetas (DH P6): recetas que convierten insumos en
// otro insumo, las que usa Inventario › Producción. Antes no había dónde
// crearlas: el editor solo hacía recetas de platos.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mangopos/app/theme/mango_tokens.dart';
import 'package:mangopos/core/inventory/unit_conversion.dart'
    show formatUnitQty, unitShortLabel;

import '../state/recipes_state.dart';

class ProductionRecipesSection extends StatelessWidget {
  final List<ProductionRecipe> recipes;

  /// false = el servidor no tiene `recipes.inventory_item_id`.
  final bool available;
  final bool loading;
  final NumberFormat currency;
  final String? error;
  final VoidCallback? onAdd;
  final void Function(ProductionRecipe recipe)? onEdit;
  final void Function(ProductionRecipe recipe)? onDelete;

  const ProductionRecipesSection({
    super.key,
    required this.recipes,
    required this.available,
    required this.loading,
    required this.currency,
    this.error,
    this.onAdd,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Una receta de producción convierte insumos en OTRO insumo: 20 lb '
          'de pollo crudo → 40 fundas de 8 oz, o la salsa de la casa. Con '
          'ella, Inventario › Producción descuenta los ingredientes y suma lo '
          'que se produjo. Las cantidades van por lote: lo que entra para '
          'producir lo que dice «Produce».',
          style: MangoTokens.body(color: MangoTokens.mutedForeground),
        ),
        if (error != null) ...[
          const SizedBox(height: 16),
          Text(error!, style: const TextStyle(color: MangoTokens.destructive)),
        ],
        const SizedBox(height: 16),
        if (!available)
          Text(
            'Este servidor todavía no tiene recetas de producción.',
            style: MangoTokens.body(color: MangoTokens.warning),
          )
        else if (recipes.isEmpty)
          loading
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Todavía no hay recetas de producción.',
                      style: MangoTokens.body(
                        color: MangoTokens.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Nueva receta de producción'),
                    ),
                  ],
                )
        else
          for (final recipe in recipes)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _ProductionRecipeCard(
                recipe: recipe,
                currency: currency,
                onEdit: onEdit == null ? null : () => onEdit!(recipe),
                onDelete: onDelete == null ? null : () => onDelete!(recipe),
              ),
            ),
      ],
    );
  }
}

class _ProductionRecipeCard extends StatelessWidget {
  final ProductionRecipe recipe;
  final NumberFormat currency;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _ProductionRecipeCard({
    required this.recipe,
    required this.currency,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final unit = unitShortLabel(recipe.itemUnit);
    return Container(
      decoration: BoxDecoration(
        color: MangoTokens.card,
        borderRadius: BorderRadius.circular(MangoTokens.radius),
        border: Border.all(color: MangoTokens.border),
      ),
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
                      recipe.itemName,
                      style: MangoTokens.body().copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    if (!recipe.itemIsActive)
                      Text(
                        'Insumo inactivo',
                        style: MangoTokens.label(color: MangoTokens.warning),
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
              Text('Produce: ${formatUnitQty(recipe.yieldQuantity)} $unit'),
              Text('Costo del lote: ${currency.format(recipe.batchCost)}'),
              Text(
                'Costo por $unit: ${currency.format(recipe.costPerUnit)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (recipe.itemCost > 0)
                Text(
                  'Costo actual del insumo: ${currency.format(recipe.itemCost)}',
                  style: MangoTokens.label(),
                ),
            ],
          ),
          if (recipe.instructions.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              recipe.instructions,
              style: MangoTokens.body(color: MangoTokens.mutedForeground),
            ),
          ],
          const SizedBox(height: 16),
          for (final ingredient in recipe.ingredients)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(child: Text(ingredient.inventoryItemName)),
                  Text(
                    '${formatUnitQty(ingredient.quantity)} '
                    '${unitShortLabel(ingredient.unit)}',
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
        ],
      ),
    );
  }
}

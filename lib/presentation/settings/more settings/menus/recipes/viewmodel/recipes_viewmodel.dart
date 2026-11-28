import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../../../../data/repositories/recipes_repository.dart';
import '../../../../../../../data/utils/business_id_resolver.dart';
import '../state/recipes_state.dart';

final recipesRepositoryProvider = Provider<RecipesRepository>((ref) {
  return RecipesRepository(Supabase.instance.client);
});

final recipesViewModelProvider = ChangeNotifierProvider<RecipesViewModel>((ref) {
  return RecipesViewModel(ref.read(recipesRepositoryProvider));
});

class RecipesViewModel extends ChangeNotifier {
  final RecipesRepository _repository;

  RecipesState _state = const RecipesState();

  RecipesViewModel(this._repository);

  RecipesState get state => _state;

  Future<void> init({bool force = false}) async {
    if (_state.loading && !force) return;

    _state = _state.copyWith(loading: true, clearError: true);
    notifyListeners();

    try {
      final businessId = await resolveBusinessIdOrNull(
        Supabase.instance.client,
        'auto',
      );
      if (businessId == null) {
        throw Exception('No se pudo resolver el negocio actual');
      }

      _state = _state.copyWith(businessId: businessId);
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        loading: false,
        error: 'Error cargando recetas: $e',
      );
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    _state = _state.copyWith(loading: true, clearError: true);
    notifyListeners();

    try {
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        loading: false,
        error: 'Error refrescando recetas: $e',
      );
      notifyListeners();
    }
  }

  Future<void> saveRecipe({
    required String menuItemId,
    required double yieldQuantity,
    String? instructions,
    required List<RecipeDraftIngredient> ingredients,
    bool enableDeduction = false,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.saveRecipe(
        menuItemId: menuItemId,
        yieldQuantity: yieldQuantity,
        instructions: instructions,
        ingredients: ingredients,
      );
      String? deductionError;
      if (enableDeduction) {
        // La receta ya quedó: si esto falla se dice, sin deshacerla.
        try {
          await _repository.enableInventoryDeduction(menuItemId);
        } catch (e) {
          deductionError = _deductionErrorText(e);
        }
      }
      _state = _state.copyWith(saving: false);
      await refresh();
      if (deductionError != null) {
        _state = _state.copyWith(
          error: 'La receta se guardó, pero sus ventas todavía no la '
              'descuentan: $deductionError',
        );
        notifyListeners();
      }
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error guardando receta: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Marca el producto para que sus ventas descuenten la receta (alerta
  /// «no descuenta» de P7).
  Future<void> enableDeduction(String menuItemId) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.enableInventoryDeduction(menuItemId);
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'No se pudo activar el descuento: ${_deductionErrorText(e)}',
      );
      notifyListeners();
    }
  }

  static String _deductionErrorText(Object e) {
    final raw = '$e';
    if (raw.contains('INSUFFICIENT_ROLE')) {
      return 'solo el dueño, un administrador o un gerente pueden activarlo.';
    }
    return raw;
  }

  /// Crea o reemplaza la receta de producción de [itemId] (P6).
  Future<void> saveProductionRecipe({
    required String itemId,
    required double yieldQuantity,
    String? instructions,
    required List<RecipeDraftIngredient> ingredients,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.saveProductionRecipe(
        itemId: itemId,
        yieldQuantity: yieldQuantity,
        instructions: instructions,
        ingredients: ingredients,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'No se guardó la receta de producción: '
            '${productionRecipeErrorText(e)}',
      );
      notifyListeners();
    }
  }

  Future<void> deleteProductionRecipe(String itemId) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.deleteProductionRecipe(itemId);
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'No se eliminó la receta de producción: '
            '${productionRecipeErrorText(e)}',
      );
      notifyListeners();
    }
  }

  /// Los códigos de `fn_production_recipe_*` traen la explicación después de
  /// los dos puntos.
  static String productionRecipeErrorText(Object e) {
    final raw = '$e';
    if (raw.contains('fn_production_recipe') &&
        (raw.contains('PGRST202') || raw.contains('Could not find the function'))) {
      return 'este servidor todavía no tiene las recetas de producción '
          '(falta la actualización 20261123_0002).';
    }
    if (raw.contains('INSUFFICIENT_ROLE')) {
      return 'solo el dueño, un administrador o un gerente pueden editarlas.';
    }
    final m = RegExp(r'PRODUCTION_RECIPE_INVALID:\s*([^,\n]+)').firstMatch(raw);
    if (m != null) return m.group(1)!.trim();
    return raw;
  }

  Future<void> deleteRecipe(String recipeId) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.deleteRecipe(recipeId);
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error eliminando receta: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _reload() async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    final menuProducts = await _repository.getMenuProducts(businessId);
    final inventoryItems = await _repository.getInventoryItems(businessId);
    final recipes = await _repository.getRecipes(businessId);
    var production = const <ProductionRecipe>[];
    var productionAvailable = true;
    try {
      production = await _repository.getProductionRecipes(businessId);
    } on PostgrestException catch (e) {
      // Sin `recipes.inventory_item_id` (20260516_0007) no hay producción;
      // cualquier otro error es de verdad.
      if (e.code != '42703' && e.code != 'PGRST204') rethrow;
      productionAvailable = false;
    }

    _state = _state.copyWith(
      loading: false,
      menuProducts: menuProducts,
      inventoryItems: inventoryItems,
      recipes: recipes,
      productionRecipes: production,
      productionAvailable: productionAvailable,
      clearError: true,
    );
    notifyListeners();
  }
}

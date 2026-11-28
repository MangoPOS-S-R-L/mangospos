import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../../../../../data/repositories/modifiers_repository.dart';
import '../../../../../../../data/utils/business_id_resolver.dart';
import '../state/modifiers_state.dart';

final modifiersRepositoryProvider = Provider<ModifiersRepository>((ref) {
  return ModifiersRepository(Supabase.instance.client);
});

final modifiersViewModelProvider =
    ChangeNotifierProvider<ModifiersViewModel>((ref) {
      return ModifiersViewModel(ref.read(modifiersRepositoryProvider));
    });

class ModifiersViewModel extends ChangeNotifier {
  /// La base todavía no tiene `modifier_ingredients` (migración
  /// 20260907_0001 sin aplicar): el modificador sí se guardó.
  static const _ingredientsUnavailableMessage =
      'El modificador se guardó, pero sus insumos no: falta aplicar la '
      'migración de insumos por modificador en la base.';

  final ModifiersRepository _repository;

  ModifiersState _state = const ModifiersState();

  ModifiersViewModel(this._repository);

  ModifiersState get state => _state;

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
        error: 'Error cargando modificadores: $e',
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
        error: 'Error refrescando modificadores: $e',
      );
      notifyListeners();
    }
  }

  /// Recarga por detrás (cambios hechos en otro equipo, LiveRefresh): sin
  /// barra de carga ni error en pantalla; si falla, queda lo que había. No
  /// se cruza con una carga o un guardado en curso: esos recargan al
  /// terminar.
  Future<void> refreshSilently() async {
    if (_state.businessId == null || _state.loading || _state.saving) return;
    try {
      await _reload();
    } catch (e) {
      debugPrint('ModifiersViewModel: recarga en segundo plano falló: $e');
    }
  }

  void selectGroup(String groupId) {
    _state = _state.copyWith(selectedGroupId: groupId);
    notifyListeners();
  }

  Future<void> createGroup({
    required String name,
    required int minSelect,
    required int maxSelect,
    required bool isActive,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final id = const Uuid().v4();
      await _repository.createGroup(
        businessId: businessId,
        id: id,
        name: name,
        minSelect: minSelect,
        maxSelect: maxSelect,
        isActive: isActive,
      );
      _state = _state.copyWith(saving: false, selectedGroupId: id);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error creando grupo: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateGroup({
    required String id,
    required String name,
    required int minSelect,
    required int maxSelect,
    required bool isActive,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.updateGroup(
        id: id,
        name: name,
        minSelect: minSelect,
        maxSelect: maxSelect,
        isActive: isActive,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error actualizando grupo: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteGroup(String id) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.deleteGroup(id);
      final fallback = _state.groups
          .where((group) => group.id != id)
          .map((group) => group.id)
          .toList(growable: false);
      _state = _state.copyWith(
        saving: false,
        selectedGroupId: fallback.isEmpty ? null : fallback.first,
      );
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error eliminando grupo: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Crea el modificador y, si trae líneas, sus insumos. Si la base todavía no
  /// tiene `modifier_ingredients`, el modificador se guarda igual y avisamos —
  /// no se pierde el trabajo de capturar nombre y precio.
  Future<void> createModifier({
    required String groupId,
    required String name,
    required double priceDelta,
    required bool isActive,
    List<ModifierIngredientDraft> ingredients = const [],
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final id = const Uuid().v4();
      await _repository.createModifier(
        businessId: businessId,
        id: id,
        groupId: groupId,
        name: name,
        priceDelta: priceDelta,
        isActive: isActive,
      );
      final savedIngredients = await _repository.replaceIngredients(
        modifierId: id,
        ingredients: ingredients,
      );
      _state = _state.copyWith(saving: false, selectedGroupId: groupId);
      await refresh();
      // El aviso va DESPUÉS del refresh: `refresh()` limpia el error, así que
      // ponerlo antes lo borraría sin que nadie lo vea.
      if (!savedIngredients) {
        _state = _state.copyWith(error: _ingredientsUnavailableMessage);
        notifyListeners();
      }
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error creando modificador: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateModifier({
    required String id,
    required String groupId,
    required String name,
    required double priceDelta,
    required bool isActive,
    List<ModifierIngredientDraft> ingredients = const [],
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.updateModifier(
        id: id,
        groupId: groupId,
        name: name,
        priceDelta: priceDelta,
        isActive: isActive,
      );
      final savedIngredients = await _repository.replaceIngredients(
        modifierId: id,
        ingredients: ingredients,
      );
      _state = _state.copyWith(saving: false, selectedGroupId: groupId);
      await refresh();
      // El aviso va DESPUÉS del refresh: `refresh()` limpia el error, así que
      // ponerlo antes lo borraría sin que nadie lo vea.
      if (!savedIngredients) {
        _state = _state.copyWith(error: _ingredientsUnavailableMessage);
        notifyListeners();
      }
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error actualizando modificador: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteModifier(String id) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.deleteModifier(id);
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error eliminando modificador: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Reordena globalmente los grupos del negocio. Persiste sort_order = 1..N
  /// en modifier_groups. Aplica optimistic update para evitar el glitch de
  /// "vuelve al lugar viejo" mientras se persiste.
  Future<void> reorderGroups({
    required List<String> orderedGroupIds,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null || businessId.isEmpty) return;

    // Optimistic update: aplicar el orden nuevo en memoria antes del await
    final byId = <String, ModifierGroupSummary>{
      for (final g in _state.groups) g.id: g,
    };
    final reordered = <ModifierGroupSummary>[];
    for (final id in orderedGroupIds) {
      final g = byId.remove(id);
      if (g != null) reordered.add(g);
    }
    // Cualquier grupo que no esté en orderedGroupIds queda al final (defensa)
    reordered.addAll(byId.values);

    _state = _state.copyWith(
      groups: reordered,
      saving: true,
      clearError: true,
    );
    notifyListeners();

    try {
      await _repository.reorderGroupsGlobal(
        businessId: businessId,
        orderedGroupIds: orderedGroupIds,
      );
      _state = _state.copyWith(saving: false);
      notifyListeners();
    } catch (e) {
      // Rollback: recargar estado real desde BD
      try {
        await refresh();
      } catch (_) {}
      _state = _state.copyWith(
        saving: false,
        error: 'Error reordenando grupos: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Reordena los modificadores (opciones) dentro de un grupo persistiendo
  /// `sort_order = 1..N`. Aplica optimistic update.
  Future<void> reorderModifiers({
    required String groupId,
    required List<String> orderedModifierIds,
  }) async {
    // Optimistic update: aplicar el nuevo orden a los modificadores del grupo
    final byId = <String, ModifierOption>{
      for (final m in _state.modifiers) m.id: m,
    };
    final reorderedInGroup = <ModifierOption>[];
    for (final id in orderedModifierIds) {
      final m = byId.remove(id);
      if (m != null) reorderedInGroup.add(m);
    }
    // Mantener intactos los modificadores que NO son del grupo actual,
    // y agregar al final cualquiera del grupo que no haya sido ordenado.
    final others = byId.values.toList(growable: false);
    final newList = <ModifierOption>[
      ...others.where((m) => m.groupId != groupId),
      ...reorderedInGroup,
      ...others.where((m) => m.groupId == groupId),
    ];

    _state = _state.copyWith(
      modifiers: newList,
      saving: true,
      selectedGroupId: groupId,
      clearError: true,
    );
    notifyListeners();

    try {
      await _repository.reorderModifiersInGroup(
        groupId: groupId,
        orderedModifierIds: orderedModifierIds,
      );
      _state = _state.copyWith(saving: false);
      notifyListeners();
    } catch (e) {
      try {
        await refresh();
      } catch (_) {}
      _state = _state.copyWith(
        saving: false,
        error: 'Error reordenando modificadores: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> replaceAssignments({
    required String groupId,
    required List<String> menuItemIds,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.replaceAssignments(
        groupId: groupId,
        menuItemIds: menuItemIds,
      );
      _state = _state.copyWith(saving: false, selectedGroupId: groupId);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error asignando productos: $e',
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

    final groups = await _repository.getGroups(businessId);
    final products = await _repository.getProducts(businessId);
    final modifiers = await _repository.getModifiers(businessId);
    final assignments = await _repository.getAssignments(businessId);
    final inventoryItems = await _repository.getInventoryItems(businessId);
    final ingredients = await _repository.getIngredients(businessId);

    final selectedGroupId = _resolveSelectedGroupId(groups);

    _state = _state.copyWith(
      loading: false,
      products: products,
      groups: groups,
      modifiers: modifiers,
      assignedProductIdsByGroup: assignments,
      inventoryItems: inventoryItems,
      ingredientsByModifier: ingredients.byModifier,
      ingredientsSupported: ingredients.supported,
      selectedGroupId: selectedGroupId,
      clearError: true,
    );
    notifyListeners();
  }

  String? _resolveSelectedGroupId(List<ModifierGroupSummary> groups) {
    if (groups.isEmpty) return null;
    final current = _state.selectedGroupId;
    if (current == null || current.isEmpty) return groups.first.id;
    for (final group in groups) {
      if (group.id == current) return current;
    }
    return groups.first.id;
  }
}

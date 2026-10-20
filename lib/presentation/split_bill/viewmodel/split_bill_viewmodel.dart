import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../data/models/order_edit.dart';
import '../../../data/models/bill_split_edit.dart';
import '../../../data/utils/grouped_item_edit.dart';
import '../../../data/utils/offer_deal_pricing.dart';
import '../../../core/utils/friendly_error.dart';
import '../../../data/models/sales_models.dart';
import '../../../data/repositories/sales_repository.dart';
import '../../../data/utils/order_pricing_utils.dart';
import 'package:mangopos/core/multimesero/operator_permissions.dart';
import '../../../services/session/session_controller.dart';
import '../../sales/state/sales_state.dart' show EditConflictNotice;
import '../../sales/viewmodel/sales_viewmodel.dart';
import '../domain/split_units.dart';
import '../state/split_bill_state.dart';

// Provider
final splitBillViewModelProvider =
    StateNotifierProvider.autoDispose<SplitBillViewModel, SplitBillState>(
      (ref) => SplitBillViewModel(ref),
    );

/// 📄 ViewModel para división de cuenta
class SplitBillViewModel extends StateNotifier<SplitBillState> {
  final Ref _ref;
  Map<String, String?> _initialCheckIdByItemId = const {};
  Timer? _errorDismissTimer;
  Map<String, OrderItem> _initialItems = {};
  Map<String, OrderCheck> _initialChecks = {};
  BillSplitEdit? _pendingCommit;

  /// B1: unidades que solo existen en pantalla (ID visual → su línea real).
  /// La cuenta no se toca hasta Aplicar.
  Map<String, SplitUnitRef> _units = {};

  static const _lockedItemMessage =
      'Este producto está en una subcuenta con pago o comprobante; '
      'no se puede mover.';
  static const _protectedCheckMessage =
      'Esa subcuenta ya tiene un pago o comprobante; no se puede modificar.';
  bool _canStage() {
    if (state.loading || state.initializationFailed) return false;
    if (_pendingCommit != null) {
      _setErrorWithAutoDismiss(
        'Hay una división sin confirmar. Reintenta Aplicar antes de cambiarla.',
      );
      return false;
    }
    return true;
  }

  List<OrderItem> _priceItems(List<OrderItem> items) =>
      repriceOfferGroups(items.map(recoverLegacyOfferRule).toList());

  SplitBillViewModel(this._ref)
    : _salesRepo = _ref.read(salesRepositoryProvider),
      super(const SplitBillState());

  final SalesRepository _salesRepo;

  @override
  void dispose() {
    _errorDismissTimer?.cancel();
    super.dispose();
  }

  /// Sets error and auto-clears it after 5 seconds for non-critical errors.
  void _setErrorWithAutoDismiss(String message) {
    state = state.copyWith(error: message);
    _errorDismissTimer?.cancel();
    _errorDismissTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && state.error == message) {
        state = state.copyWith(error: null);
      }
    });
  }

  String? get _activeBusinessId => _ref.read(sessionProvider).activeBusinessId;

  // ============================================================
  // T04 (20261010_0006): ediciones versionadas
  // ============================================================

  // Versión de la cuenta que ve el operador (la del bundle más las que
  // dejaron sus propias ediciones).
  int? _orderVersion;

  Future<void> Function()? _conflictApplyMine;
  Future<void> Function()? _conflictKeepCurrent;

  /// Vuelve a cargar lo que hay en el servidor (descarta lo no aplicado).
  Future<void> _reloadFromServer() async {
    final order = state.order;
    if (!mounted || order == null) return;
    await initialize(order);
  }

  void _onEditConflict(
    OrderEditConflict conflict, {
    required String what,
    required Future<void> Function() applyMine,
    Future<void> Function()? keepCurrent,
  }) {
    if (!mounted) return;
    final canApply =
        conflict.result.reason != 'order_closed' &&
        conflict.result.reason != 'item_missing' &&
        conflict.result.reason != 'item_closed' &&
        conflict.result.reason != 'check_closed' &&
        conflict.result.reason != 'check_exists' &&
        conflict.result.reason != 'check_not_empty' &&
        // Las unidades ya no son las que se repartieron: hay que recargar.
        conflict.result.reason != 'units_changed';
    _conflictApplyMine = canApply ? applyMine : null;
    _conflictKeepCurrent = keepCurrent ?? _reloadFromServer;
    state = state.copyWith(
      loading: false,
      error: state.error,
      editConflict: EditConflictNotice(
        id: const Uuid().v4(),
        message: '${conflict.message} Tu cambio: $what.',
        detail: conflict.currentDescription,
      ),
    );
  }

  /// ¿Se puede aplicar el cambio del operador ante el conflicto actual?
  bool get canApplyConflictingEdit => _conflictApplyMine != null;

  /// La decisión del operador ante el conflicto [noticeId]: [applyMine]
  /// aplica su cambio sobre lo vigente; si no, se muestra lo que hay ahora.
  Future<void> resolveEditConflict({
    required bool applyMine,
    required String noticeId,
  }) async {
    if (!mounted || state.editConflict?.id != noticeId) return;
    final apply = _conflictApplyMine;
    final keep = _conflictKeepCurrent;
    _conflictApplyMine = null;
    _conflictKeepCurrent = null;
    if (!mounted) return;
    state = state.copyWith(error: state.error, clearEditConflict: true);
    try {
      if (applyMine && apply != null) {
        await apply();
      } else if (keep != null) {
        await keep();
      }
    } on OrderEditConflict catch (conflict) {
      // Otro cambio más mientras decidía: se vuelve a preguntar.
      _onEditConflict(
        conflict,
        what: 'el mismo cambio',
        applyMine: apply ?? () async {},
        keepCurrent: keep,
      );
    } catch (e) {
      if (mounted) _setErrorWithAutoDismiss('No se pudo aplicar tu cambio: $e');
    }
  }

  // ============================================================
  // 🚀 INICIALIZACIÓN
  // ============================================================

  /// Inicializar con orden y sus items.
  ///
  /// B1 (2026-10-20): abrir el modal NO escribe nada en la cuenta. Antes se
  /// llamaba aquí a fn_explode_items_to_units y la cuenta quedaba reescrita
  /// (filas de 1 con IDs nuevos) aunque el operador cerrara sin dividir; las
  /// demás pantallas y equipos chocaban en su siguiente edición (MESA78).
  /// Ahora cada unidad se muestra como una fila solo en pantalla y se separa
  /// en el servidor recién al Aplicar (ver [_prepareCommit]).
  Future<void> initialize(Order order) async {
    _pendingCommit = null;
    state = state.copyWith(
      loading: true,
      initializationFailed: false,
      error: null,
      clearEditConflict: true,
    );

    try {
      // Solo lecturas: bundle (order + checks + items abiertos) y, en
      // paralelo, qué subcuentas tienen pago/comprobante (B7).
      final protectedFuture = _loadProtectedCheckIds(order.id);
      final bundle = await _salesRepo.getOrderBundle(
        order.id,
        businessId: _activeBusinessId,
      );
      final serverProtected = await protectedFuture;
      if (!mounted) return;
      final items = bundle.items
          .where((i) => i.status != 'paid' && i.status != 'void')
          .toList();
      _initialItems = {for (final i in items) i.id: i};
      final existingChecks = List<OrderCheck>.from(bundle.checks);
      final effectiveOrder = bundle.order ?? order;
      _initialChecks = {for (final c in existingChecks) c.id: c};

      // B7: lo que el servidor no deja mover (fn_bill_split_check_protected)
      // se muestra fijo; antes una línea de N unidades en una subcuenta con
      // pago bloqueaba el modal para siempre (BillSplitUnitsNotReady).
      final protectedIds = <String>{
        ...serverProtected,
        for (final c in existingChecks)
          if (c.isClosed) c.id,
      };
      final lockedItemIds = <String>{
        for (final i in items)
          if (i.checkId != null && protectedIds.contains(i.checkId)) i.id,
      };

      // 1. Identificar Checks Reales (Subcuentas Creadas)
      // Si tenemos C1, C2, C3. Ordenados por posicion.
      // C1 se considera la Cuenta Principal (Pool).
      // C2, C3 son las subcuentas visibles.
      List<OrderCheck> visibleChecks = [];
      Set<String> visibleCheckIds = {};

      if (existingChecks.isNotEmpty) {
        // Ordenar
        existingChecks.sort((a, b) => a.position.compareTo(b.position));
        // Tomar todos MENOS el primero y solo abiertos
        visibleChecks = existingChecks
            .where((c) => c.position > 1 && !c.isClosed)
            .toList();
        visibleCheckIds = visibleChecks.map((c) => c.id).toSet();
      }

      // 2. Preparar Items
      // Una fila visual por unidad (B1). Ofertas y líneas fijas (B7) quedan
      // enteras: el servidor tampoco las separa.
      final units = <String, SplitUnitRef>{};
      final expanded = <OrderItem>[];
      for (final item in items) {
        if (lockedItemIds.contains(item.id) || !splitsIntoUnits(item)) {
          expanded.add(item);
          continue;
        }
        final lineUnits = expandLineIntoUnits(item);
        for (var index = 0; index < lineUnits.length; index++) {
          units[lineUnits[index].id] = SplitUnitRef(
            lineId: item.id,
            index: index + 1,
            units: lineUnits.length,
          );
        }
        expanded.addAll(lineUnits);
      }
      _units = units;

      // Si el item NO pertenece a ninguno de los visibleChecks, lo forzamos a checkId: null
      // Esto "jala" items de la cuenta principal (C1) O items con checkId nulo real hacia la izquierda.
      List<OrderItem> visibleItems = expanded.map((i) {
        if (i.checkId != null && visibleCheckIds.contains(i.checkId)) {
          return i; // Se queda en su subcuenta (C2, C3...)
        }
        // Si no esta en una subcuenta visible, es "Sin Asignar" (C1 o Null)
        return i.copyWith(forceCheckIdNull: true);
      }).toList();

      visibleItems = _priceItems(visibleItems);

      // Recalculate check totals using catalog prices (not DB values which
      // may include service fee or have rounding drift for inclusive items).
      final reconciledChecks = _recalculateChecksTotals(
        visibleChecks,
        visibleItems,
      );

      // reservedPositions incluye TODAS las positions ya en uso en BD,
      // tanto abiertas como cerradas. _getNextPosition lo consulta para
      // no asignar position de un check cerrado (que fn_get_or_create_check
      // retornaría como existente, redirigiendo el item al check cerrado
      // y disparando el guard 0004 que lo manda a NULL — la sub-cuenta
      // "nueva" desaparece silenciosamente).
      final reservedPositions = <int>{
        for (final check in existingChecks) check.position,
      };

      _orderVersion = effectiveOrder.version;
      state = state.copyWith(
        loading: false,
        order: effectiveOrder,
        allItems: visibleItems,
        checks: reconciledChecks,
        selectedItemIds: {},
        pendingDeletedCheckIds: <String>{},
        reservedPositions: reservedPositions,
        lockedItemIds: lockedItemIds,
        protectedCheckIds: {
          for (final c in visibleChecks)
            if (protectedIds.contains(c.id)) c.id,
        },
      );
      _snapshotItemAssignments(visibleItems);
    } catch (e, st) {
      // El mensaje en pantalla es genérico; aquí queda la causa real.
      debugPrint('[SplitBillVM] preparar división falló (orden ${order.id}): $e\n$st');
      if (!mounted) return;
      _initialItems = {};
      _initialChecks = {};
      _initialCheckIdByItemId = const {};
      _units = {};
      state = state.copyWith(
        loading: false,
        initializationFailed: true,
        allItems: [],
        checks: [],
        selectedItemIds: {},
        pendingDeletedCheckIds: {},
        lockedItemIds: {},
        protectedCheckIds: {},
        error:
            'No se pudo preparar la división. Reintenta. ${FriendlyError.from(e)}',
      );
    }
  }

  /// Subcuentas con pago completado, comprobante activo o productos
  /// cobrados (B7). Sin esta lectura solo se protegen las cerradas; el
  /// servidor igual rechaza mover lo protegido (item_closed / check_closed).
  Future<Set<String>> _loadProtectedCheckIds(String orderId) async {
    try {
      return await _salesRepo.getBillSplitProtectedCheckIds(orderId);
    } catch (e) {
      debugPrint(
        '[SplitBillVM] no se pudieron leer las subcuentas protegidas '
        '(orden $orderId): $e',
      );
      return const {};
    }
  }

  // ============================================================
  // 📋 GESTIÓN DE CHECKS
  // ============================================================

  /// Crear nuevo check
  /// Crear nuevo check (LOCAL STATE)
  /// Crear nuevo check (LOCAL STATE)
  Future<void> createNewCheck() async {
    if (!_canStage()) return;
    final newId = 'temp_${const Uuid().v4()}';
    final nextPosition = _getNextPosition();

    final newCheck = OrderCheck(
      id: newId,
      orderId: state.order?.id ?? '',
      label: 'C$nextPosition',
      position: nextPosition,
      isClosed: false,
      subtotal: 0,
      discounts: 0,
      serviceFee: 0,
      tax: 0,
      total: 0,
    );

    final updatedChecks = List<OrderCheck>.from(state.checks)..add(newCheck);

    state = state.copyWith(checks: updatedChecks);
  }

  int _getNextPosition() {
    // Empezamos en 2 (C1 es principal oculto). Saltamos positions que ya
    // están reservadas en BD (checks abiertos visibles + checks cerrados
    // del state, + las explícitas en reservedPositions cargadas en
    // initialize).
    final inUse = <int>{
      ...state.reservedPositions,
      ...state.checks.map((c) => c.position),
    };
    var candidate = 2;
    while (inUse.contains(candidate)) {
      candidate += 1;
    }
    return candidate;
  }

  Future<void> assignCustomerToCheck({
    required String checkId,
    required String customerId,
    required String customerName,
    String? customerRnc,
  }) async {
    if (!_canStage() || _refuseProtectedCheck(checkId)) return;
    state = state.copyWith(
      checks: [
        for (final c in state.checks)
          if (c.id == checkId)
            c
                .copyWith(clearCustomer: true)
                .copyWith(
                  customerId: customerId,
                  customerName: customerName,
                  customerRnc: customerRnc?.trim(),
                )
          else
            c,
      ],
    );
  }

  Future<void> clearCustomerFromCheck(String checkId) async {
    if (!_canStage() || _refuseProtectedCheck(checkId)) return;
    state = state.copyWith(
      checks: [
        for (final c in state.checks)
          c.id == checkId ? c.copyWith(clearCustomer: true) : c,
      ],
    );
  }

  Future<void> setNcfTypeForCheck(String checkId, String? ncfType) async {
    if (!_canStage() || _refuseProtectedCheck(checkId)) return;
    final value = ncfType?.trim();
    state = state.copyWith(
      checks: [
        for (final c in state.checks)
          if (c.id != checkId)
            c
          else if (value == null || value.isEmpty)
            c.copyWith(clearNcfType: true)
          else
            c.copyWith(requestedNcfType: value),
      ],
    );
  }

  Future<void> deleteCheck(String checkId) async {
    if (!_canStage() || _refuseProtectedCheck(checkId)) return;
    final items = _priceItems([
      for (final i in state.allItems)
        i.checkId == checkId ? i.copyWith(forceCheckIdNull: true) : i,
    ]);
    final checks = state.checks.where((c) => c.id != checkId).toList();
    state = state.copyWith(
      allItems: items,
      checks: _recalculateChecksTotals(checks, items),
      selectedItemIds: {},
      pendingDeletedCheckIds: {
        ...state.pendingDeletedCheckIds,
        if (_isUuid(checkId)) checkId,
      },
    );
  }

  bool _isUuid(String value) {
    final regex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    return regex.hasMatch(value);
  }

  /// B7: una subcuenta con pago o comprobante no se modifica (el servidor la
  /// rechazaría con check_closed y tumbaría la división completa).
  bool _refuseProtectedCheck(String checkId) {
    if (!state.protectedCheckIds.contains(checkId)) return false;
    _setErrorWithAutoDismiss(_protectedCheckMessage);
    return true;
  }

  /// Todas las filas físicas conservan su ID hasta confirmar la transacción.
  Future<void> mergeChecks({
    required String sourceCheckId,
    required String targetCheckId,
  }) async {
    if (!_canStage()) return;
    if (!operatorHasPermissionRef(_ref, 'ventas.mesas.mover_unir')) {
      _setErrorWithAutoDismiss(
        'No tienes permiso para unir o mover sub-cuentas.',
      );
      return;
    }
    if (sourceCheckId == targetCheckId ||
        !state.checks.any((c) => c.id == sourceCheckId && !c.isClosed) ||
        !state.checks.any((c) => c.id == targetCheckId && !c.isClosed)) {
      return;
    }
    if (_refuseProtectedCheck(sourceCheckId) ||
        _refuseProtectedCheck(targetCheckId)) {
      return;
    }
    final items = _priceItems([
      for (final i in state.allItems)
        i.checkId == sourceCheckId ? i.copyWith(checkId: targetCheckId) : i,
    ]);
    final checks = state.checks.where((c) => c.id != sourceCheckId).toList();
    state = state.copyWith(
      allItems: items,
      checks: _recalculateChecksTotals(checks, items),
      selectedItemIds: {},
      pendingDeletedCheckIds: {
        ...state.pendingDeletedCheckIds,
        if (_isUuid(sourceCheckId)) sourceCheckId,
      },
    );
  }

  // ============================================================
  // 🔄 SELECCIÓN DE ITEMS
  // ============================================================

  /// Toggle selección de item
  void toggleItemSelection(String itemId) {
    if (!_canStage()) return;
    if (state.lockedItemIds.contains(itemId)) {
      _setErrorWithAutoDismiss(_lockedItemMessage);
      return;
    }
    final newSelection = Set<String>.from(state.selectedItemIds);

    if (newSelection.contains(itemId)) {
      newSelection.remove(itemId);
    } else {
      newSelection.add(itemId);
    }

    state = state.copyWith(selectedItemIds: newSelection);
  }

  /// Seleccionar todos los items no asignados
  void selectAllUnassigned() {
    if (!_canStage()) return;
    final unassignedIds = {
      for (final i in state.unassignedItems)
        if (!state.lockedItemIds.contains(i.id)) i.id,
    };
    state = state.copyWith(selectedItemIds: unassignedIds);
  }

  /// Limpiar selección
  void clearSelection() {
    state = state.copyWith(selectedItemIds: {});
  }

  // ============================================================
  // 📌 ASIGNACIÓN DE ITEMS A CHECKS
  // ============================================================

  /// Asignar items seleccionados a un check
  /// Asignar items seleccionados a un check (LOCAL)
  /// Asignar items seleccionados a un check (LOCAL)
  Future<void> assignSelectedItemsToCheck(String checkId) async {
    if (!_canStage()) return;
    if (!state.checks.any((c) => c.id == checkId && !c.isClosed)) return;
    if (_refuseProtectedCheck(checkId)) return;
    if (!operatorHasPermissionRef(_ref, 'ventas.cuenta.split_manual')) {
      _setErrorWithAutoDismiss(
        'No tienes permiso para dividir cuentas manualmente.',
      );
      return;
    }
    if (state.selectedItemIds.isEmpty) return;

    // Actualizar items locales
    final updatedItems = _priceItems(
      state.allItems.map((item) {
        if (state.selectedItemIds.contains(item.id) &&
            !state.lockedItemIds.contains(item.id)) {
          // Si el item se asigna, le ponemos el checkId
          return item.copyWith(checkId: checkId, forceCheckIdNull: false);
        }
        return item;
      }).toList(),
    );

    // Recalcular totales de checks locales (opcional pero bueno para UI)
    final updatedChecks = _recalculateChecksTotals(state.checks, updatedItems);

    state = state.copyWith(
      allItems: updatedItems,
      checks: updatedChecks,
      selectedItemIds: {},
    );
  }

  List<OrderCheck> _recalculateChecksTotals(
    List<OrderCheck> checks,
    List<OrderItem> items,
  ) {
    final itemsByCheckId = <String, List<OrderItem>>{};

    for (final item in items) {
      final checkId = item.checkId;
      if (checkId == null) continue;
      itemsByCheckId.putIfAbsent(checkId, () => <OrderItem>[]).add(item);
    }

    return checks
        .map((c) {
          final checkItems = itemsByCheckId[c.id] ?? const <OrderItem>[];
          final summary = summarizeOrderPricing(state.order, checkItems);

          return c.copyWith(
            subtotal: summary.subtotal,
            discounts: summary.discounts,
            serviceFee: summary.serviceFee,
            tax: summary.tax,
            total: summary.total,
            items: checkItems,
          );
        })
        .toList(growable: false);
  }

  /// Retornar item a 'Sin Asignar' (Check position 0)
  /// Retornar item a 'Sin Asignar' (LOCAL)
  /// Retornar item a 'Sin Asignar' (LOCAL)
  Future<void> unassignItem(String itemId) async {
    if (!_canStage()) return;
    if (state.lockedItemIds.contains(itemId)) {
      _setErrorWithAutoDismiss(_lockedItemMessage);
      return;
    }
    final updatedItems = _priceItems(
      state.allItems.map((item) {
        if (item.id == itemId) {
          return item.copyWith(forceCheckIdNull: true);
        }
        return item;
      }).toList(),
    );

    final updatedChecks = _recalculateChecksTotals(state.checks, updatedItems);

    state = state.copyWith(allItems: updatedItems, checks: updatedChecks);
  }

  // ============================================================
  // ⚖️ DIVISIÓN IGUALITARIA
  // ============================================================

  /// Mostrar/ocultar panel de división igualitaria
  void toggleEqualSplit() {
    if (!_canStage()) return;
    state = state.copyWith(showEqualSplit: !state.showEqualSplit);
  }

  /// Cambiar número de personas para división igualitaria
  void setEqualSplitPeople(int people) {
    if (!_canStage()) return;
    if (people < 2) return;
    state = state.copyWith(equalSplitPeople: people);
  }

  /// Aplicar división igualitaria en backend y refrescar estado local.
  ///
  /// Pre-validaciones:
  ///   1. Si ya hay división activa (items abiertos en sub-cuentas abiertas),
  ///      bloquear con mensaje. El cajero debe deshacer primero. Esto evita
  ///      que un segundo "Dividir en partes iguales" machaque asignaciones
  ///      manuales (drag & drop) o re-fraccione items ya distribuidos.
  ///   2. Si total de unidades abiertas < personas, bloquear (no se puede
  ///      repartir 2 productos entre 4 personas sin fraccionar).
  Future<void> applyEqualSplit() async {
    if (state.loading || state.initializationFailed) return;
    if (_pendingCommit != null) {
      await _commit(retry: _pendingCommit);
      return;
    }
    if (!operatorHasPermissionRef(_ref, 'ventas.cuenta.split_equiv')) {
      _setErrorWithAutoDismiss(
        'No tienes permiso para dividir la cuenta en partes iguales.',
      );
      return;
    }
    if (state.order == null) return;
    if (state.equalSplitPeople < 2) return;

    // B7: el servidor rechaza repartir si algo abierto está en una subcuenta
    // con pago o comprobante (CHECK_CLOSED). Avisar antes, sin escribir.
    if (state.lockedItemIds.isNotEmpty) {
      state = state.copyWith(
        loading: false,
        error:
            'Hay productos en una subcuenta con pago o comprobante; no se '
            'puede dividir en partes iguales. Asigna los productos manualmente.',
      );
      return;
    }

    if (state.hasActiveDivision) {
      state = state.copyWith(
        loading: false,
        error:
            'La mesa ya tiene una división activa. Si quieres redistribuir '
            'desde cero, primero deshaz la división actual con "Unir todo" '
            'y vuelve a dividir. Si solo quieres mover items entre '
            'sub-cuentas, hazlo arrastrándolos uno por uno.',
      );
      return;
    }

    final totalUnits = state.allItems
        .where((i) => i.status != 'paid' && i.status != 'void')
        .fold<double>(0, (sum, item) => sum + item.quantity);
    final totalUnitsInt = totalUnits.round();
    final people = state.equalSplitPeople;

    if (totalUnitsInt < people) {
      state = state.copyWith(
        loading: false,
        error:
            'No se puede dividir $totalUnitsInt producto(s) entre $people '
            'persona(s): no hay suficientes unidades para repartir una a '
            'cada cuenta. Reduce el número de personas o agrega más '
            'productos a la mesa antes de dividir.',
      );
      return;
    }

    // Solo unidades enteras: el cajero del MangoPOS decidió mantener split
    // estrictamente entero. Si los productos no se reparten de forma
    // exacta entre las personas, rechazamos en vez de generar fracciones.
    // Ej: 5 productos entre 3 personas = 1.67 cada uno → bloqueado.
    if (totalUnitsInt % people != 0) {
      final base = totalUnitsInt ~/ people;
      final remainder = totalUnitsInt - (base * people);
      state = state.copyWith(
        loading: false,
        error:
            'No se puede dividir $totalUnitsInt producto(s) entre $people '
            'persona(s) de forma exacta (quedan $remainder de sobra). '
            'Para mantener cantidades enteras: usa un número de personas '
            'que divida exacto, o asigna los productos manualmente '
            'arrastrándolos a cada sub-cuenta.',
      );
      return;
    }

    await _commit(equalPeople: people);
  }

  // ============================================================
  // ✅ APLICAR DIVISIÓN (PERSISTENCIA)
  // ============================================================

  /// Aplicar y confirmar la división. [force]: el operador decidió aplicar
  /// su división sobre lo que cambió otro equipo (T04).
  Future<void> applySplit({bool force = false}) async {
    if (!state.canApplySplit) return;
    await _commit(retry: _pendingCommit, force: force);
  }

  /// Arma la intención completa con IDs REALES.
  ///
  /// B1: una línea que se mueve entera viaja con su ID de siempre. Solo si
  /// alguna quedó repartida por unidades entre cuentas distintas se separa en
  /// el servidor (aquí, al confirmar; nunca al abrir) y cada unidad elegida se
  /// asigna a su fila real ([matchExplodedRows]). Lo que otro equipo cambió
  /// mientras tanto se detecta: la línea debe seguir siendo la que se veía.
  Future<BillSplitEdit> _prepareCommit({
    bool force = false,
    int? equalPeople,
  }) async {
    final order = state.order!;
    // Lo que ve el operador, agrupado por la línea real de la que sale.
    final unitsByLine = <String, List<OrderItem>>{};
    for (final item in state.allItems) {
      final lineId = _units[item.id]?.lineId ?? item.id;
      unitsByLine.putIfAbsent(lineId, () => []).add(item);
    }
    bool moved(OrderItem unit) =>
        _initialCheckIdByItemId[unit.id] != unit.checkId;
    bool splitAcross(List<OrderItem> units) =>
        units.map((u) => u.checkId).toSet().length > 1;
    final pending = {
      for (final entry in unitsByLine.entries)
        if (entry.value.any(moved)) entry.key: entry.value,
    };
    final needsUnits = pending.values.any(splitAcross);
    // Al aplicar sobre lo vigente, otro equipo (versión anterior de la app)
    // pudo haber separado la línea: se buscan sus filas actuales para no
    // mover solo la primera unidad.
    final needsRows =
        needsUnits ||
        (force &&
            pending.keys.any((id) => (_initialItems[id]?.quantity ?? 1) > 1));
    var rowsByLine = const <String, List<OrderItem>?>{};
    if (needsRows) {
      if (needsUnits) {
        // Idempotente: lo ya separado (por un intento anterior o por otro
        // equipo) no se vuelve a tocar.
        await _salesRepo.explodeItemsToUnits(orderId: order.id);
        if (mounted) state = state.copyWith(serverUnitsPrepared: true);
      }
      final bundle = await _salesRepo.getOrderBundle(
        order.id,
        businessId: _activeBusinessId,
      );
      rowsByLine = matchExplodedRows(
        snapshot: _initialItems,
        current: bundle.items
            .where((i) => i.status != 'paid' && i.status != 'void')
            .toList(),
        lineIds: pending.keys,
      );
    }

    final positions = {for (final c in state.checks) c.id: c.position};
    final assignments = <Map<String, dynamic>>[];
    void assign(OrderItem row, String? targetCheckId) => assignments.add({
      'item_id': row.id,
      'target_position': positions[targetCheckId] ?? 1,
      'source_check_id': row.checkId,
      ...OrderEditBase.ofItem(row).toAction(),
    });
    for (final MapEntry(key: lineId, value: units) in pending.entries) {
      final line = _initialItems[lineId] ?? units.first;
      final split = splitAcross(units);
      final rows = needsRows ? rowsByLine[lineId] : [line];
      if (rows == null) {
        throw const OrderEditConflict(
          OrderEditResult(status: 'conflict', reason: 'units_changed'),
        );
      }
      if (rows.isEmpty) {
        throw const OrderEditConflict(
          OrderEditResult(status: 'conflict', reason: 'item_missing'),
        );
      }
      if (rows.length == 1 && rows.single.quantity >= line.quantity) {
        // Sigue entera en el servidor.
        if (split) throw SplitUnitsUnavailable(line.productName);
        // Lo que se veía al abrir: el servidor detecta cualquier cambio.
        assign(line, units.first.checkId);
        continue;
      }
      if (!force && !rowsMatchLine(line, rows)) {
        throw const OrderEditConflict(
          OrderEditResult(status: 'conflict', reason: 'stale_version'),
        );
      }
      if (!split) {
        for (final row in rows) {
          assign(row, units.first.checkId);
        }
        continue;
      }
      if (rows.length != units.length || rows.any((r) => r.quantity != 1)) {
        throw OrderEditConflict(
          OrderEditResult(
            status: 'conflict',
            reason: 'units_changed',
            current: {
              'qty': rows.fold<double>(0, (sum, r) => sum + r.quantity),
            },
          ),
        );
      }
      // La unidad 1 es la fila original; las demás, en el mismo orden de
      // descuento con que el servidor creó sus filas.
      final ordered = [...units]..sort(_unitOrder);
      for (var index = 0; index < ordered.length; index++) {
        if (moved(ordered[index])) {
          assign(rows[index], ordered[index].checkId);
        }
      }
    }

    return BillSplitEdit(
      opId: const Uuid().v4(),
      orderId: order.id,
      baseVersion: _orderVersion,
      force: force,
      equalPeople: equalPeople,
      assignments: assignments,
      checks: [
        for (final c in state.checks)
          // B7: una subcuenta protegida no cambia; enviarla haría que el
          // servidor rechazara toda la división (check_closed).
          if (!state.protectedCheckIds.contains(c.id))
            {
              'id': _isUuid(c.id) ? c.id : null,
              'position': c.position,
              'write_metadata':
                  _initialChecks[c.id] == null ||
                  _initialChecks[c.id]!.customerId != c.customerId ||
                  _initialChecks[c.id]!.customerName != c.customerName ||
                  _initialChecks[c.id]!.customerRnc != c.customerRnc ||
                  _initialChecks[c.id]!.requestedNcfType != c.requestedNcfType,
              'customer_id': c.customerId,
              'customer_name': c.customerName,
              'customer_rnc': c.customerRnc,
              'requested_ncf_type': c.requestedNcfType,
              if (_initialChecks[c.id] case final original?)
                'expected_metadata': {
                  'customer_id': original.customerId,
                  'customer_name': original.customerName,
                  'customer_rnc': original.customerRnc,
                  'requested_ncf_type': original.requestedNcfType,
                },
            },
      ],
      deletedCheckIds: state.pendingDeletedCheckIds.where(_isUuid).toList(),
    );
  }

  /// Orden de las unidades de una línea: la 1 primero (conserva el ID
  /// original en el servidor); las demás por descuento, impuesto e índice.
  int _unitOrder(OrderItem a, OrderItem b) {
    final ia = _units[a.id]?.index ?? 1;
    final ib = _units[b.id]?.index ?? 1;
    if (ia == 1 || ib == 1) return ia.compareTo(ib);
    final discount = a.discounts.compareTo(b.discounts);
    if (discount != 0) return discount;
    double taxOf(OrderItem i) =>
        i.taxLines.fold<double>(0, (sum, line) => sum + line.amount);
    final tax = taxOf(a).compareTo(taxOf(b));
    if (tax != 0) return tax;
    return ia.compareTo(ib);
  }

  /// [retry]: la misma intención (mismo op_id y contenido) tras una
  /// respuesta perdida. Sin ella se arma una nueva con [_prepareCommit].
  Future<void> _commit({
    BillSplitEdit? retry,
    bool force = false,
    int? equalPeople,
  }) async {
    if (state.loading) return;
    state = state.copyWith(loading: true, error: null);
    var intent = retry;
    try {
      intent ??= await _prepareCommit(force: force, equalPeople: equalPeople);
      if (!mounted) return;
      _pendingCommit = intent;
      final result = await _salesRepo.applyBillSplit(intent);
      _pendingCommit = null;
      if (!mounted) return;
      _orderVersion = result.version ?? _orderVersion;
      if (intent.equalPeople != null) {
        await initialize(state.order!);
        if (!mounted) return;
        state = state.copyWith(
          showEqualSplit: false,
          selectedItemIds: {},
          error: state.error,
        );
      } else {
        state = state.copyWith(
          loading: false,
          splitApplied: true,
          pendingDeletedCheckIds: {},
        );
        _snapshotItemAssignments(state.allItems);
      }
    } on OrderEditConflict catch (conflict) {
      _pendingCommit = null;
      final people = intent?.equalPeople ?? equalPeople;
      _onEditConflict(
        conflict,
        what: 'la división completa',
        applyMine: () => _commit(force: true, equalPeople: people),
      );
    } catch (e) {
      if (!mounted) return;
      // Un rechazo SQL confirmado permite corregir la intención. Solo una
      // respuesta incierta conserva la llave/payload para consultar por replay.
      if (e is PostgrestException || e is BillSplitServerOutdated) {
        _pendingCommit = null;
      }
      final detail = e.toString();
      final known = detail.contains('OFFER_PACKAGES_NOT_DIVISIBLE')
          ? 'Las ofertas completas no se pueden repartir así. Asigna los productos manualmente.'
          : detail.contains('ACTIVE_SPLIT_EXISTS')
          ? 'La cuenta ya tiene una división. Recárgala antes de redistribuir.'
          : detail.contains('MAX_CHECKS_REACHED')
          ? 'No hay posiciones disponibles para más subcuentas.'
          : detail.contains('SPLIT_AMOUNT_MISMATCH')
          ? 'Se rechazó la división porque alteraba el importe. No se guardó ningún cambio.'
          : detail.contains('CHECK_CLOSED')
          ? 'Hay productos en una subcuenta con pago o comprobante; no se pueden repartir así.'
          : null;
      state = state.copyWith(
        loading: false,
        error: switch (e) {
          BillSplitServerOutdated() => BillSplitServerOutdated.message,
          BillSplitUnitsNotReady() => BillSplitUnitsNotReady.message,
          SplitUnitsUnavailable() => e.message,
          _ =>
            known ??
                'No se confirmó la división. Reintenta para comprobarla. ${FriendlyError.from(e)}',
        },
      );
    }
  }

  void _snapshotItemAssignments(List<OrderItem> items) {
    _initialCheckIdByItemId = {for (final item in items) item.id: item.checkId};
  }

  // ============================================================
  // 🔄 RESET
  // ============================================================

  void reset() {
    _initialCheckIdByItemId = const {};
    _initialItems = {};
    _initialChecks = {};
    _units = {};
    _pendingCommit = null;
    state = const SplitBillState();
  }
}

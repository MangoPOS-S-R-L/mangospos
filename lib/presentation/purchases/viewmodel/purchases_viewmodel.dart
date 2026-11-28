import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/resilient_http_client.dart';
import '../../../core/utils/friendly_error.dart';
import '../../../data/repositories/inventory_repository.dart';
import '../../../data/repositories/purchases_repository.dart';
import '../../../data/utils/business_id_resolver.dart';
import '../../inventory/viewmodel/inventory_viewmodel.dart'
    show inventoryRepositoryProvider;
import '../state/goods_receipt.dart';
import '../state/purchases_state.dart';

final purchasesRepositoryProvider = Provider<PurchasesRepository>((ref) {
  return PurchasesRepository(Supabase.instance.client);
});

final purchasesViewModelProvider = ChangeNotifierProvider<PurchasesViewModel>((
  ref,
) {
  return PurchasesViewModel(
    ref.read(purchasesRepositoryProvider),
    ref.read(inventoryRepositoryProvider),
  );
});

class PurchasesViewModel extends ChangeNotifier {
  final PurchasesRepository _repository;
  final InventoryRepository _inventoryRepository;

  PurchasesState _state = const PurchasesState();

  PurchasesViewModel(this._repository, this._inventoryRepository);

  PurchasesState get state => _state;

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
        error: 'Error cargando compras: $e',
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
        error: 'Error refrescando compras: $e',
      );
      notifyListeners();
    }
  }

  Future<void> selectStatus(String? status) async {
    _state = _state.copyWith(
      selectedStatus: status == 'all' ? null : status,
      loading: true,
      clearError: true,
    );
    notifyListeners();

    try {
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        loading: false,
        error: 'Error filtrando compras: $e',
      );
      notifyListeners();
    }
  }

  Future<String> generateNextOrderNumber() async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    return _repository.generateNextOrderNumber(businessId);
  }

  Future<PurchaseSupplier> createSupplier({
    required String name,
    String? contactName,
    String? phone,
    String? email,
    String? rnc,
    String? address,
    String? paymentTerms,
    int? paymentTermsDays,
    String? notes,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final created = await _repository.createSupplier(
        businessId: businessId,
        name: name,
        contactName: contactName,
        phone: phone,
        email: email,
        rnc: rnc,
        address: address,
        paymentTerms: paymentTerms,
        paymentTermsDays: paymentTermsDays,
        notes: notes,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return created;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error creando proveedor: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<PurchaseWarehouse> createWarehouse({
    required String name,
    bool isMain = false,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final created = await _repository.createWarehouse(
        businessId: businessId,
        name: name,
        isMain: isMain,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return created;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error creando almacén: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Crea un insumo inventariable sin salir del registro de compra. Reusa el
  /// repositorio de inventario (asegura presencia en el almacén principal) y
  /// refresca la lista para que el nuevo insumo quede disponible en el buscador.
  Future<PurchaseInventoryItem> createInventoryItem({
    required String name,
    String? sku,
    String unit = 'unidad',
    double cost = 0,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final row = await _inventoryRepository.createItem(
        businessId: businessId,
        name: name,
        sku: sku,
        unit: unit,
        cost: cost,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return PurchaseInventoryItem.fromMap(Map<String, dynamic>.from(row));
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error creando insumo: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Devuelve la orden creada: el id vincula la CxP en compras a crédito y el
  /// número es el que asignó la base (puede no ser el que se pidió si otro
  /// equipo lo tomó antes).
  ///
  /// [idempotencyKey] la genera la pantalla y la reusa en cada reintento: un
  /// doble toque o un reenvío tras un timeout devuelven la MISMA orden en vez
  /// de registrar la factura dos veces.
  Future<CreatedPurchaseOrder> createPurchaseOrder({
    required String supplierId,
    required String warehouseId,
    required String orderNumber,
    required String status,
    required DateTime expectedDate,
    String? notes,
    String? invoiceNumber,
    String? ncf,
    required List<PurchaseDraftItem> items,
    double discount = 0,
    String? idempotencyKey,
  }) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final created = await _repository.createPurchaseOrderWithNumber(
        businessId: businessId,
        supplierId: supplierId,
        warehouseId: warehouseId,
        orderNumber: orderNumber,
        status: status,
        expectedDate: expectedDate,
        notes: notes,
        invoiceNumber: invoiceNumber,
        ncf: ncf,
        items: items,
        discount: discount,
        idempotencyKey: idempotencyKey,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return created;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        // Sin respuesta NO es «no se guardó»: la base pudo terminar después
        // de que la app dejara de esperar. La pantalla reusa su llave de
        // idempotencia, así que reintentar devuelve la misma compra.
        error: ResilientHttpClient.isTransportFailure(e)
            ? 'No llegó la confirmación del servidor, pero la compra pudo '
                'haber quedado guardada. Toca guardar otra vez desde esta '
                'pantalla: si ya se guardó, no se duplica.'
            : 'Error registrando compra: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Corrige una compra ya registrada. Devuelve lo que hizo el servidor
  /// (estado final, total y cuántos movimientos de inventario hizo falta
  /// postear) para que la pantalla lo pueda decir en el aviso.
  Future<PurchaseOrderUpdateResult> updatePurchaseOrder({
    required String orderId,
    required String supplierId,
    required String warehouseId,
    required DateTime expectedDate,
    required List<PurchaseDraftItem> items,
    required String idempotencyKey,
    String? notes,
    String? invoiceNumber,
    String? ncf,
    double discount = 0,
    String? reason,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final result = await _repository.updatePurchaseOrder(
        orderId: orderId,
        supplierId: supplierId,
        warehouseId: warehouseId,
        expectedDate: expectedDate,
        items: items,
        idempotencyKey: idempotencyKey,
        notes: notes,
        invoiceNumber: invoiceNumber,
        ncf: ncf,
        discount: discount,
        reason: reason,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return result;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        // El repositorio ya devuelve el motivo en español: no se le antepone
        // otro prefijo que lo convierta en "Error: Error: ...".
        error: FriendlyError.humanize('$e'),
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Vista previa de la anulación: no escribe nada ni toca el estado de la
  /// pantalla (el diálogo maneja su propio "cargando").
  Future<PurchaseOrderCancelPreview> previewCancelPurchaseOrder(
    String orderId,
  ) {
    return _repository.previewCancelPurchaseOrder(orderId);
  }

  /// Anula una compra registrada y recarga el listado (el estado, los totales
  /// por estado y los pendientes de CxP cambian).
  Future<PurchaseOrderCancelResult> cancelPurchaseOrder({
    required String orderId,
    required String reason,
    required String idempotencyKey,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      final result = await _repository.cancelPurchaseOrder(
        orderId: orderId,
        reason: reason,
        idempotencyKey: idempotencyKey,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return result;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: FriendlyError.humanize('$e'),
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Resuelve un código de barras (o SKU) contra el catálogo de insumos.
  /// Devuelve todas las coincidencias: la vista toma la primera y avisa si
  /// hay más de una. Lanza si no hay conexión — la vista lo informa.
  Future<List<PurchaseInventoryItem>> findItemsByCode(String code) async {
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }
    return _repository.findInventoryItemsByCode(
      businessId: businessId,
      code: code,
    );
  }

  /// Marca la orden como «CxP pendiente de registrar» (§6.4). No toca el
  /// estado de guardado: la compra ya quedó registrada.
  Future<void> markPayablePending({
    required String orderId,
    required String currentNotes,
  }) {
    return _repository.markPayablePending(
      orderId: orderId,
      currentNotes: currentNotes,
    );
  }

  Future<void> receiveOrder(String orderId, {String? notes}) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();

    try {
      await _repository.receivePurchaseOrder(orderId, notes: notes);
      _state = _state.copyWith(saving: false);
      await refresh();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error recibiendo compra: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Detalle de UNA factura de compra: cabecera con su desglose + líneas.
  /// No toca el estado del listado — la pantalla de detalle lo maneja
  /// localmente y se lee por id, así abre igual desde un enlace directo.
  Future<PurchaseOrderDetail> loadOrderDetail(String orderId) {
    return _repository.getOrderDetail(orderId);
  }

  /// Sprint 3 — Recepción parcial.
  /// Devuelve las líneas de la OC para mostrar el dialog (con qty pedida vs
  /// recibida). No persiste estado: el dialog lo maneja localmente.
  Future<List<PurchaseOrderLine>> loadOrderLines(String orderId) {
    return _repository.getOrderLines(orderId);
  }

  /// Sprint 3 — Recepción parcial.
  /// [lineItems] es una lista de mapas `[{poi_id, quantity}]`. Tras la
  /// recepción la OC puede quedar en status 'partial' (si todavía hay líneas
  /// pendientes) o 'received' (si todas se completaron).
  Future<Map<String, dynamic>> receiveOrderPartial({
    required String orderId,
    required List<Map<String, dynamic>> lineItems,
    String? notes,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      final result = await _repository.receivePurchaseOrderPartial(
        orderId: orderId,
        lineItems: lineItems,
        notes: notes,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return result;
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error en recepción parcial: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Recepción de mercancía CON conduce. Igual que [receiveOrderPartial] en
  /// efecto sobre el stock, pero además deja el documento numerado que el
  /// contable archiva.
  ///
  /// [idempotencyKey] la genera la pantalla y la reusa en cada reintento:
  /// reenviar tras un timeout devuelve la misma recepción en vez de duplicar
  /// la entrada de mercancía.
  Future<Map<String, dynamic>> receiveOrderWithReceipt({
    required String warehouseId,
    required List<Map<String, dynamic>> lines,
    required String idempotencyKey,
    String? orderId,
    String? supplierId,
    String? notes,
    String closeMode = 'complete',
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      final result = await _repository.receivePurchaseOrderWithReceipt(
        warehouseId: warehouseId,
        lines: lines,
        idempotencyKey: idempotencyKey,
        orderId: orderId,
        supplierId: supplierId,
        notes: notes,
        closeMode: closeMode,
      );
      _state = _state.copyWith(saving: false);
      await refresh();
      return result;
    } catch (e) {
      _state = _state.copyWith(saving: false);
      // GoodsReceiptUnavailable NO es un error del usuario: la pantalla lo
      // atrapa y reintenta por la ruta sin documento. Pintarlo en el estado
      // dejaría un banner rojo sobre una recepción que sí funcionó.
      if (e is! GoodsReceiptUnavailable) {
        _state = _state.copyWith(error: 'Error en la recepción: $e');
      }
      notifyListeners();
      rethrow;
    }
  }

  /// Órdenes que todavía admiten mercancía, para el selector de "Recibir
  /// orden de compra". No toca el estado del listado: la pantalla de
  /// recepción vive fuera del módulo de compras.
  Future<List<PurchaseOrderSummary>> loadReceivableOrders() async {
    // El selector se abre desde Inventario, donde este viewmodel puede no
    // haber corrido init(): el negocio se resuelve aquí en vez de devolver
    // una lista vacía que se leería como "no hay órdenes pendientes".
    var id = _state.businessId;
    if (id == null || id.isEmpty) {
      id = await resolveBusinessIdOrNull(Supabase.instance.client, 'auto');
    }
    if (id == null || id.isEmpty) return const [];
    return _repository.getReceivableOrders(id);
  }

  Future<GoodsReceipt> loadGoodsReceipt(String receptionId) {
    return _repository.getGoodsReceipt(receptionId);
  }

  Future<List<GoodsReceipt>> loadGoodsReceiptsForOrder(String orderId) {
    return _repository.getGoodsReceiptsForOrder(orderId);
  }

  /// ¿Este negocio obliga a pasar por recepción en almacén? Cuando es true,
  /// el registro de compras no ofrece guardar la orden ya "Recibida".
  Future<bool> requiresGoodsReceipt() async {
    final businessId = _state.businessId;
    if (businessId == null) return false;
    return _repository.requiresGoodsReceipt(businessId);
  }

  /// Sube con cada recarga normal y con cada página extra: una recarga
  /// silenciosa que vuelve después de alguna de ellas trae datos viejos (otro
  /// filtro, menos páginas) y se descarta.
  int _reloadGeneration = 0;

  Future<void> _reload() async {
    _reloadGeneration++;
    final businessId = _state.businessId;
    if (businessId == null) {
      throw Exception('No hay negocio activo.');
    }

    final data = await _fetchList(
      businessId: businessId,
      status: _state.selectedStatus,
      limit: PurchasesState.ordersPageSize,
    );

    _state = _state.copyWith(
      loading: false,
      suppliers: data.suppliers,
      warehouses: data.warehouses,
      inventoryItems: data.inventoryItems,
      orders: data.orders,
      ordersHasMore: data.orders.length == PurchasesState.ordersPageSize,
      totalsByStatus: data.totals,
      clearError: true,
    );
    notifyListeners();
  }

  /// Lo que cambió en otro equipo (Realtime, volver a la sección, volver la
  /// app al frente): relee sin spinner y conserva el filtro y las páginas ya
  /// cargadas. Si falla, la lista queda como estaba. Con otra carga o un
  /// guardado en curso no hace nada: esa ya trae lo último.
  Future<void> refreshSilently() async {
    final businessId = _state.businessId;
    if (businessId == null || _state.loading || _state.saving) return;
    if (_state.ordersLoadingMore) return;
    final generation = _reloadGeneration;
    final limit = _state.orders.length > PurchasesState.ordersPageSize
        ? _state.orders.length
        : PurchasesState.ordersPageSize;
    try {
      final data = await _fetchList(
        businessId: businessId,
        status: _state.selectedStatus,
        limit: limit,
      );
      if (generation != _reloadGeneration ||
          businessId != _state.businessId ||
          _state.loading) {
        return;
      }
      _state = _state.copyWith(
        suppliers: data.suppliers,
        warehouses: data.warehouses,
        inventoryItems: data.inventoryItems,
        orders: data.orders,
        ordersHasMore: data.orders.length == limit,
        totalsByStatus: data.totals,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[compras] recarga silenciosa falló: $e');
    }
  }

  Future<
    ({
      List<PurchaseSupplier> suppliers,
      List<PurchaseWarehouse> warehouses,
      List<PurchaseInventoryItem> inventoryItems,
      List<PurchaseOrderSummary> orders,
      Map<String, double> totals,
    })
  >
  _fetchList({
    required String businessId,
    required String? status,
    required int limit,
  }) async {
    final suppliers = await _repository.getSuppliers(businessId);
    final warehouses = await _repository.getWarehouses(businessId);
    final inventoryItems = await _repository.getInventoryItems(businessId);
    final orders = await _repository.getOrders(
      businessId: businessId,
      status: status,
      limit: limit,
      offset: 0,
    );
    final totals = await _repository.getOrderTotalsByStatus(businessId);
    return (
      suppliers: suppliers,
      warehouses: warehouses,
      inventoryItems: inventoryItems,
      orders: orders,
      totals: totals,
    );
  }

  /// Carga la siguiente página de órdenes y la concatena a la lista actual.
  /// No hace nada si ya está cargando, no hay más resultados o no hay negocio.
  Future<void> loadMoreOrders() async {
    final businessId = _state.businessId;
    if (businessId == null) return;
    if (_state.ordersLoadingMore || _state.loading) return;
    if (!_state.ordersHasMore) return;
    _reloadGeneration++;
    _state = _state.copyWith(ordersLoadingMore: true, clearError: true);
    notifyListeners();
    try {
      final page = await _repository.getOrders(
        businessId: businessId,
        status: _state.selectedStatus,
        limit: PurchasesState.ordersPageSize,
        offset: _state.orders.length,
      );
      _state = _state.copyWith(
        ordersLoadingMore: false,
        orders: [..._state.orders, ...page],
        ordersHasMore: page.length == PurchasesState.ordersPageSize,
      );
      notifyListeners();
    } catch (e) {
      _state = _state.copyWith(
        ordersLoadingMore: false,
        error: 'Error cargando más órdenes: $e',
      );
      notifyListeners();
    }
  }
}

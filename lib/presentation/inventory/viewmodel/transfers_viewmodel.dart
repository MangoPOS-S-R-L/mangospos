import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/repositories/inventory_repository.dart';
import '../../../data/utils/business_id_resolver.dart';
import '../../../services/session/session_controller.dart';
import '../state/transfers_state.dart';
import 'inventory_viewmodel.dart';

/// Una instancia por sucursal activa. Antes era una sola para toda la
/// sesión y guardaba el negocio de la primera vez: al cambiar de sucursal,
/// «Nueva transferencia» mandaba la bodega de la sucursal nueva con el
/// negocio viejo (FROM_WAREHOUSE_NOT_FOUND) y en la sucursal destino la lista
/// seguía siendo la de la otra, que veía la entrante como enviada por ella y
/// no dejaba recibirla.
final transfersViewModelProvider =
    ChangeNotifierProvider<TransfersViewModel>((ref) {
      final businessId = ref.watch(
        sessionProvider.select((s) => s.activeBusinessId),
      );
      return TransfersViewModel(
        ref.read(inventoryRepositoryProvider),
        businessId: businessId,
      );
    });

class TransfersViewModel extends ChangeNotifier {
  final InventoryRepository _repository;
  TransfersState _state;

  TransfersViewModel(this._repository, {String? businessId})
    : _state = TransfersState(
        businessId: businessId == null || businessId.isEmpty
            ? null
            : businessId,
      );

  TransfersState get state => _state;

  /// Negocio activo: el de la sesión al crear la instancia (el provider crea
  /// otra al cambiar de sucursal) o, si no venía, resuelto BAJO DEMANDA y
  /// cacheado en el estado.
  ///
  /// [init] solo corre cuando se entra a la pantalla de Transferencias, pero
  /// el diálogo de envío también se abre desde Bodegas y desde el interior de
  /// una bodega. Por ese camino nadie inicializaba el viewmodel y la
  /// transferencia moría con "No hay negocio seleccionado" aunque el negocio
  /// estuviera perfectamente activo. Resolverlo aquí deja al viewmodel
  /// autosuficiente sin importar por qué puerta se entre.
  Future<String?> _ensureBusinessId() async {
    final cached = _state.businessId;
    if (cached != null && cached.isNotEmpty) return cached;
    final resolved = await resolveBusinessIdOrNull(
      Supabase.instance.client,
      'auto',
    );
    if (resolved != null && resolved.isNotEmpty) {
      _state = _state.copyWith(businessId: resolved);
    }
    return resolved;
  }

  Future<void> init({bool force = false}) async {
    if (_state.loading && !force) return;
    _state = _state.copyWith(loading: true, clearError: true);
    notifyListeners();
    try {
      final businessId = await _ensureBusinessId();
      if (businessId == null) {
        throw Exception('No se pudo resolver el negocio actual');
      }
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        loading: false,
        error: 'Error cargando transferencias: $e',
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
        error: 'Error refrescando: $e',
      );
      notifyListeners();
    }
  }

  Future<void> _reload() async {
    final businessId = _state.businessId;
    if (businessId == null) {
      _state = _state.copyWith(
        loading: false,
        transfers: const [],
        hasMore: false,
      );
      notifyListeners();
      return;
    }
    final page = await _repository.listTransfers(
      businessId: businessId,
      limit: TransfersState.pageSize,
      offset: 0,
    );
    _state = _state.copyWith(
      loading: false,
      transfers: page,
      hasMore: page.length == TransfersState.pageSize,
      clearError: true,
    );
    notifyListeners();
  }

  /// Carga la siguiente página y la concatena a la lista existente.
  /// No hace nada si ya está cargando, no hay más resultados o no hay negocio.
  Future<void> loadMore() async {
    final businessId = _state.businessId;
    if (businessId == null) return;
    if (_state.loadingMore || _state.loading) return;
    if (!_state.hasMore) return;
    _state = _state.copyWith(loadingMore: true, clearError: true);
    notifyListeners();
    try {
      final page = await _repository.listTransfers(
        businessId: businessId,
        limit: TransfersState.pageSize,
        offset: _state.transfers.length,
      );
      _state = _state.copyWith(
        loadingMore: false,
        transfers: [..._state.transfers, ...page],
        hasMore: page.length == TransfersState.pageSize,
      );
      notifyListeners();
    } catch (e) {
      _state = _state.copyWith(
        loadingMore: false,
        error: 'Error cargando más transferencias: $e',
      );
      notifyListeners();
    }
  }

  Future<List<StockTransferItem>> loadItems(String transferId) {
    return _repository.getTransferItems(transferId);
  }

  /// Crea una transferencia. Si [targetBusinessId] se provee y es distinto
  /// del negocio activo, la transferencia es inter-sucursal: el receiver
  /// debe ser un usuario con rol owner/admin/manager en el target business.
  Future<void> createTransfer({
    required String fromWarehouseId,
    required String toWarehouseId,
    required List<Map<String, dynamic>> items,
    String? notes,
    String? targetBusinessId,
  }) async {
    final businessId = await _ensureBusinessId();
    if (businessId == null) {
      throw Exception('No hay negocio seleccionado');
    }
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.sendTransfer(
        businessId: businessId,
        fromWarehouseId: fromWarehouseId,
        toWarehouseId: toWarehouseId,
        items: items,
        notes: notes,
        targetBusinessId: targetBusinessId,
      );
      _state = _state.copyWith(saving: false);
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error enviando transferencia: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> receiveTransfer({
    required String transferId,
    required List<Map<String, dynamic>> receivedItems,
    String? varianceNotes,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.receiveTransfer(
        transferId: transferId,
        receivedItems: receivedItems,
        varianceNotes: varianceNotes,
      );
      _state = _state.copyWith(saving: false);
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error recibiendo transferencia: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> cancelTransfer({
    required String transferId,
    String? reason,
  }) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.cancelTransfer(
        transferId: transferId,
        reason: reason,
      );
      _state = _state.copyWith(saving: false);
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error cancelando transferencia: $e',
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Aprueba una transferencia en `pending_approval`. Mueve el stock y
  /// la deja en `sent`. Requiere permiso `inventario.transferencias.aprobar`
  /// (validado en backend vía rol).
  Future<void> approveTransfer({required String transferId}) async {
    _state = _state.copyWith(saving: true, clearError: true);
    notifyListeners();
    try {
      await _repository.approveTransfer(transferId: transferId);
      _state = _state.copyWith(saving: false);
      await _reload();
    } catch (e) {
      _state = _state.copyWith(
        saving: false,
        error: 'Error aprobando transferencia: $e',
      );
      notifyListeners();
      rethrow;
    }
  }
}

// 01-nov: al cambiar de sucursal, Transferencias seguía con el negocio de la
// primera vez. «Nueva transferencia» mandaba la bodega de la sucursal nueva
// con el negocio viejo (FROM_WAREHOUSE_NOT_FOUND) y en la sucursal destino la
// entrante salía como enviada por ella, sin poder recibirla.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/presentation/inventory/state/transfers_state.dart';
import 'package:mangopos/presentation/inventory/viewmodel/inventory_viewmodel.dart';
import 'package:mangopos/presentation/inventory/viewmodel/transfers_viewmodel.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Session extends SessionController {
  @override
  SessionState build() => const SessionState(activeBusinessId: 'sucursal-a');

  void switchTo(String businessId) =>
      state = SessionState(activeBusinessId: businessId);
}

/// Anota con qué negocio se lista y se envía.
class _Repo extends InventoryRepository {
  _Repo() : super(SupabaseClient('http://localhost', 'test-key'));

  final listedFor = <String>[];
  final sentFor = <String>[];

  @override
  Future<List<StockTransfer>> listTransfers({
    required String businessId,
    String? status,
    int limit = 50,
    int offset = 0,
  }) async {
    listedFor.add(businessId);
    return const [];
  }

  @override
  Future<Map<String, dynamic>> sendTransfer({
    required String businessId,
    required String fromWarehouseId,
    required String toWarehouseId,
    required List<Map<String, dynamic>> items,
    String? notes,
    String? targetBusinessId,
  }) async {
    sentFor.add(businessId);
    return const {};
  }
}

void main() {
  test('al cambiar de sucursal, Transferencias lista y envía con la nueva',
      () async {
    final repo = _Repo();
    final c = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(_Session.new),
        inventoryRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(c.dispose);
    // La pantalla abierta mantiene vivo el provider.
    c.listen(transfersViewModelProvider, (_, _) {});

    final enA = c.read(transfersViewModelProvider);
    await enA.init();
    expect(enA.state.businessId, 'sucursal-a');

    (c.read(sessionProvider.notifier) as _Session).switchTo('sucursal-b');
    final enB = c.read(transfersViewModelProvider);
    expect(identical(enA, enB), isFalse);

    await enB.init();
    await enB.createTransfer(
      fromWarehouseId: 'bodega-b',
      toWarehouseId: 'bodega-b2',
      items: const [
        {'item_id': 'x', 'quantity': 1},
      ],
    );

    expect(enB.state.businessId, 'sucursal-b');
    expect(repo.listedFor.last, 'sucursal-b');
    expect(repo.sentFor, ['sucursal-b']);
  });
}

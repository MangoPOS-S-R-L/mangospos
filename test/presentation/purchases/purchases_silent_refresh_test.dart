// Recarga silenciosa de Compras (la que dispara LiveRefresh cuando otro
// equipo registra o cambia una orden): sin spinner, conserva el filtro y las
// páginas ya cargadas, y si falla deja la lista como estaba.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/data/repositories/purchases_repository.dart';
import 'package:mangopos/presentation/purchases/state/purchases_state.dart';
import 'package:mangopos/presentation/purchases/viewmodel/purchases_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

PurchaseOrderSummary _order(String id) => PurchaseOrderSummary.fromMap(
  {
    'id': id,
    'order_number': 'PO-$id',
    'status': 'received',
    'total': 100,
    'created_at': '2026-11-28T10:00:00Z',
  },
  supplierName: 'Bepensa',
  warehouseName: 'Principal',
);

class _Repo extends PurchasesRepository {
  _Repo(super.client);

  List<PurchaseOrderSummary> orders = [_order('1')];
  Object? fail;
  Completer<void>? gate;
  final limits = <int>[];

  @override
  Future<List<PurchaseSupplier>> getSuppliers(String businessId) async =>
      const [];

  @override
  Future<List<PurchaseWarehouse>> getWarehouses(String businessId) async =>
      const [];

  @override
  Future<List<PurchaseInventoryItem>> getInventoryItems(
    String businessId,
  ) async => const [];

  @override
  Future<List<PurchaseOrderSummary>> getOrders({
    required String businessId,
    String? status,
    List<String>? statuses,
    int limit = PurchasesState.ordersPageSize,
    int offset = 0,
  }) async {
    limits.add(limit);
    final g = gate;
    if (g != null) await g.future;
    final f = fail;
    if (f != null) throw f;
    return orders.skip(offset).take(limit).toList();
  }

  @override
  Future<Map<String, double>> getOrderTotalsByStatus(
    String businessId,
  ) async => const {};
}

void main() {
  late SupabaseClient client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    client = SupabaseClient('http://localhost:54321', 'test-key');
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      httpClient: MockClient(
        (request) async => http.Response(
          request.method == 'GET' ? '[]' : 'null',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
    BusinessResolver.setActiveBusinessId('biz-1');
  });

  Future<(PurchasesViewModel, _Repo)> loaded() async {
    final repo = _Repo(client);
    final vm = PurchasesViewModel(repo, InventoryRepository(client));
    await vm.init();
    expect(vm.state.businessId, 'biz-1');
    return (vm, repo);
  }

  test('trae lo nuevo sin pasar por loading', () async {
    final (vm, repo) = await loaded();
    repo.orders = [_order('2'), _order('1')];
    final loadingSeen = <bool>[];
    vm.addListener(() => loadingSeen.add(vm.state.loading));

    await vm.refreshSilently();

    expect(vm.state.orders.map((o) => o.id), ['2', '1']);
    expect(loadingSeen, isNot(contains(true)));
  });

  test('si falla, la lista queda como estaba y sin error', () async {
    final (vm, repo) = await loaded();
    repo.fail = Exception('sin red');

    await vm.refreshSilently();

    expect(vm.state.orders.map((o) => o.id), ['1']);
    expect(vm.state.error, isNull);
    expect(vm.state.loading, isFalse);
  });

  test('conserva las páginas ya cargadas', () async {
    final (vm, repo) = await loaded();
    repo.orders = [
      for (var i = 0; i < PurchasesState.ordersPageSize + 10; i++)
        _order('$i'),
    ];
    await vm.refresh();
    await vm.loadMoreOrders();
    expect(vm.state.orders, hasLength(PurchasesState.ordersPageSize + 10));

    await vm.refreshSilently();

    expect(repo.limits.last, PurchasesState.ordersPageSize + 10);
    expect(vm.state.orders, hasLength(PurchasesState.ordersPageSize + 10));
  });

  test('se descarta si una recarga normal terminó mientras tanto', () async {
    final (vm, repo) = await loaded();
    repo.gate = Completer<void>();
    final silent = vm.refreshSilently();

    repo.gate!.complete();
    repo.gate = null;
    repo.orders = [_order('3')];
    await vm.refresh();
    repo.orders = [_order('viejo')];
    await silent;

    expect(vm.state.orders.map((o) => o.id), ['3']);
  });
}

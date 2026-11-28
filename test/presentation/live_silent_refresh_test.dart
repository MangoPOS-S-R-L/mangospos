// Recarga silenciosa de Clientes, Créditos y Promociones (lo que dispara
// LiveRefresh cuando otro equipo cambia algo): sin spinner, respeta la
// búsqueda en pantalla y, si falla, deja lo que ya se veía.

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/data/repositories/credits_repository.dart';
import 'package:mangopos/data/repositories/customers_repository.dart';
import 'package:mangopos/data/repositories/promos_repository.dart';
import 'package:mangopos/presentation/credits/viewmodel/credits_viewmodel.dart';
import 'package:mangopos/presentation/customers/viewmodel/customers_viewmodel.dart';
import 'package:mangopos/presentation/promos/state/promos_state.dart';
import 'package:mangopos/presentation/promos/viewmodel/promos_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Customers extends CustomersRepository {
  _Customers(super.client);

  List<Map<String, dynamic>> rows = [
    {'id': 'c1', 'name': 'Ana'},
  ];
  Object? fail;
  final queries = <String?>[];

  @override
  Future<List<Map<String, dynamic>>> getCustomers(
    String businessId, {
    String? query,
  }) async {
    queries.add(query);
    final f = fail;
    if (f != null) throw f;
    return rows;
  }
}

class _Credits extends CreditsRepository {
  _Credits(super.client);

  List<Map<String, dynamic>> receivables = [
    {'id': 'r1', 'customer_id': 'c1', 'balance': 100, 'status': 'open'},
  ];
  Object? fail;

  @override
  Future<List<Map<String, dynamic>>> getReceivables(
    String businessId, {
    bool onlyOpen = false,
  }) async {
    final f = fail;
    if (f != null) throw f;
    return receivables.map(Map<String, dynamic>.from).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getPayables(
    String businessId, {
    bool onlyOpen = false,
  }) async => [];

  @override
  Future<Map<String, Map<String, dynamic>>> getReceivableInvoices(
    List<Map<String, dynamic>> credits,
  ) async => {};
}

class _Promos extends PromosRepository {
  _Promos(super.client);

  List<String> couponCodes = ['HOLA'];
  Object? fail;

  @override
  Future<List<PromotionSummary>> getPromotions(String businessId) async =>
      const [];

  @override
  Future<List<PromoProductSummary>> getProducts(String businessId) async =>
      const [];

  @override
  Future<List<CouponSummary>> getCoupons(String businessId) async {
    final f = fail;
    if (f != null) throw f;
    return [
      for (final code in couponCodes)
        CouponSummary.fromMap({
          'id': code,
          'code': code,
          'created_at': '2026-11-28T10:00:00Z',
        }),
    ];
  }

  @override
  Future<List<GiftCardSummary>> getGiftCards(String businessId) async =>
      const [];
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

  tearDownAll(() async {
    await client.dispose();
    await Supabase.instance.dispose();
  });

  group('Clientes', () {
    test('respeta la búsqueda y no prende el spinner', () async {
      final repo = _Customers(client);
      final vm = CustomersViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init();
      await vm.search('an');

      repo.rows = [
        {'id': 'c1', 'name': 'Ana María'},
      ];
      final loading = <bool>[];
      vm.addListener(() => loading.add(vm.isLoading));
      await vm.refreshSilently();

      expect(repo.queries.last, 'an');
      expect(loading, everyElement(isFalse));
      expect(vm.customers.single['name'], 'Ana María');
    });

    test('si falla, deja la lista que se veía', () async {
      final repo = _Customers(client);
      final vm = CustomersViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init();

      repo.fail = Exception('sin red');
      await vm.refreshSilently();
      expect(vm.customers.single['name'], 'Ana');
    });
  });

  group('Créditos', () {
    test('trae el saldo nuevo sin spinner; si falla, deja el anterior', () async {
      final repo = _Credits(client);
      final vm = CreditsViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init();
      expect(vm.receivables.single['balance'], 100);

      repo.receivables = [
        {'id': 'r1', 'customer_id': 'c1', 'balance': 40, 'status': 'open'},
      ];
      final loading = <bool>[];
      vm.addListener(() => loading.add(vm.isLoading));
      await vm.refreshSilently();
      expect(loading, everyElement(isFalse));
      expect(vm.receivables.single['balance'], 40);

      repo.fail = Exception('sin red');
      await vm.refreshSilently();
      expect(vm.receivables.single['balance'], 40);
      expect(vm.error, isNull);
    });
  });

  group('Promociones', () {
    test('trae lo nuevo sin spinner; si falla, deja lo anterior', () async {
      final repo = _Promos(client);
      final vm = PromosViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init();
      expect(vm.state.coupons.map((c) => c.code), ['HOLA']);

      repo.couponCodes = ['HOLA', 'NAVIDAD'];
      final loading = <bool>[];
      vm.addListener(() => loading.add(vm.state.loading));
      await vm.refreshSilently();
      expect(loading, everyElement(isFalse));
      expect(vm.state.coupons.map((c) => c.code), ['HOLA', 'NAVIDAD']);

      repo.fail = Exception('sin red');
      await vm.refreshSilently();
      expect(vm.state.coupons, hasLength(2));
      expect(vm.state.error, isNull);
    });
  });
}

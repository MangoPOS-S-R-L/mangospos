// Pantalla Productos: «Error cargando productos. El servidor tardó demasiado»
// (28-nov). La RPC del catálogo cortada por statement_timeout ya no deja la
// pantalla vacía, y la recarga por detrás (cambio desde otro equipo, vuelta a
// la sección) no tapa la lista con el spinner ni la borra si falla.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/repositories/products_repository.dart';
import 'package:mangopos/presentation/products/viewmodel/products_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _Catalog = ({
  List<Map<String, dynamic>> products,
  List<Map<String, dynamic>> categories,
  List<Map<String, dynamic>> menus,
});

class _Repo extends ProductsRepository {
  _Repo(super.client);

  Object? failWith;

  @override
  Future<_Catalog> getProductsCatalog(String businessId) async {
    final f = failWith;
    if (f != null) throw f;
    return (
      products: [
        {'id': 'p1', 'name': 'Presidente'},
      ],
      categories: const <Map<String, dynamic>>[],
      menus: const <Map<String, dynamic>>[],
    );
  }

  @override
  Future<Map<String, List<Map<String, dynamic>>>> getPrintAreasByProduct(
    String businessId,
  ) async => const {};

  @override
  Future<Map<String, int>> getStockAcrossWarehouses(String businessId) async =>
      const {};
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
  });

  tearDownAll(() async {
    await client.dispose();
    await Supabase.instance.dispose();
  });

  group('ProductsViewModel.init(silent: true)', () {
    test('no enciende el spinner y, si falla, deja la lista sin aviso', () async {
      final repo = _Repo(client);
      final vm = ProductsViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init(businessId: 'biz-1');
      expect(vm.products, hasLength(1));

      final loadingSeen = <bool>[];
      vm.addListener(() => loadingSeen.add(vm.isLoading));
      repo.failWith = const PostgrestException(
        message: 'canceling statement due to statement timeout',
        code: '57014',
      );
      await vm.init(businessId: 'biz-1', silent: true);

      expect(loadingSeen, isNot(contains(true)));
      expect(vm.products, hasLength(1), reason: 'la lista se queda');
      expect(vm.error, isNull, reason: 'falla por detrás: sin banner');
    });

    test('si la pantalla estaba vacía por un fallo, la recarga la llena y '
        'quita el aviso', () async {
      final repo = _Repo(client)
        ..failWith = const PostgrestException(
          message: 'canceling statement due to statement timeout',
          code: '57014',
        );
      final vm = ProductsViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init(businessId: 'biz-2');
      expect(vm.products, isEmpty);
      expect(vm.error, isNotNull);

      repo.failWith = null;
      await vm.init(businessId: 'biz-2', silent: true);
      expect(vm.products, hasLength(1));
      expect(vm.error, isNull);
    });

    test('con la pantalla vacía, un fallo por detrás sí deja el aviso', () async {
      final repo = _Repo(client)..failWith = Exception('sin red');
      final vm = ProductsViewModel(repo);
      addTearDown(vm.dispose);
      await vm.init(businessId: 'biz-3', silent: true);
      expect(vm.products, isEmpty);
      expect(vm.error, isNotNull);
    });
  });

  group('ProductsRepository.getProductsCatalog', () {
    test('RPC cortada por statement_timeout (57014): arma el catálogo con las '
        'consultas sueltas', () async {
      final paths = <String>[];
      final repo = ProductsRepository(
        SupabaseClient(
          'http://localhost:54321',
          'test-key',
          httpClient: MockClient((request) async {
            paths.add(request.url.path);
            if (request.url.path.endsWith('/rpc/get_products_catalog')) {
              return http.Response(
                jsonEncode({
                  'code': '57014',
                  'message': 'canceling statement due to statement timeout',
                }),
                500,
                headers: {'content-type': 'application/json'},
                request: request,
              );
            }
            final table = request.url.pathSegments.last;
            final body = switch (table) {
              'menu_items' => [
                {'id': 'p1', 'name': 'Presidente', 'business_id': 'biz'},
              ],
              'categories' => [
                {'id': 'c1', 'name': 'Cervezas'},
              ],
              'menus' => [
                {'id': 'm1', 'name': 'Bar'},
              ],
              _ => <Object>[],
            };
            return http.Response(
              jsonEncode(body),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        ),
      );

      final catalog = await repo.getProductsCatalog('biz');
      expect(catalog.products.single['name'], 'Presidente');
      expect(catalog.categories.single['name'], 'Cervezas');
      expect(catalog.menus.single['name'], 'Bar');
      expect(paths, contains('/rest/v1/menu_items'));
    });

    test('cualquier otro error de la RPC se propaga igual', () async {
      final repo = ProductsRepository(
        SupabaseClient(
          'http://localhost:54321',
          'test-key',
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({'code': '42501', 'message': 'permission denied'}),
              403,
              headers: {'content-type': 'application/json'},
              request: request,
            ),
          ),
        ),
      );
      expect(
        () => repo.getProductsCatalog('biz'),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
    });
  });
}

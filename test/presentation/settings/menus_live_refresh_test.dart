// Categorías y menús se recargan solos cuando otro equipo los cambia
// (LiveRefresh). Esa recarga es silenciosa: nunca pasa por loading (la
// lista no parpadea ni pierde el scroll) y, si falla, queda lo que había.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/presentation/settings/more%20settings/menus/categories/viewmodel/category_viewmodel.dart';
import 'package:mangopos/presentation/settings/more%20settings/menus/menus/viewmodel/menus_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _bid = '00000000-0000-0000-0000-0000000000b1';

/// Lo que responde el servidor; se cambia entre pasos de cada prueba.
List<Map<String, dynamic>> _categories = [];
List<Map<String, dynamic>> _menus = [];
bool _serverDown = false;

Map<String, dynamic> _category(String id, String name) => {
  'id': id,
  'business_id': _bid,
  'name': name,
  'position': 0,
  'is_active': true,
};

Map<String, dynamic> _menu(String id, String name) => {
  'id': id,
  'business_id': _bid,
  'name': name,
  'is_active': true,
};

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      httpClient: MockClient((request) async {
        if (_serverDown) {
          return http.Response(
            jsonEncode({'code': '57014', 'message': 'statement timeout'}),
            500,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        final path = request.url.path;
        final body = path.endsWith('/categories')
            ? _categories
            : path.endsWith('/v_menus_with_counts')
            ? _menus
            : const <Map<String, dynamic>>[];
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
  });

  setUp(() {
    _serverDown = false;
    _categories = [_category('c1', 'Bebidas')];
    _menus = [_menu('m1', 'Principal')];
  });

  group('categorías', () {
    test('trae lo nuevo sin pasar por loading', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final vm = container.read(categoriesVmProvider.notifier);
      await vm.load(businessId: _bid);
      expect(vm.resolvedBusinessId, _bid);

      final seen = <bool>[];
      container.listen(
        categoriesVmProvider,
        (_, next) => seen.add(next.data.isLoading),
      );
      _categories = [_category('c1', 'Bebidas'), _category('c2', 'Postres')];
      await vm.refreshSilently();

      expect(seen, isNot(contains(true)));
      expect(
        container.read(categoriesVmProvider).list.map((c) => c.name),
        ['Bebidas', 'Postres'],
      );
    });

    test('si falla, queda la lista que había y sin error', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final vm = container.read(categoriesVmProvider.notifier);
      await vm.load(businessId: _bid);

      _serverDown = true;
      await vm.refreshSilently();

      final state = container.read(categoriesVmProvider);
      expect(state.error, isNull);
      expect(state.list.map((c) => c.name), ['Bebidas']);
    });

    test('antes de la primera carga no hace nada', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(categoriesVmProvider.notifier).refreshSilently();
      expect(container.read(categoriesVmProvider).list, isEmpty);
    });
  });

  group('menús', () {
    test('trae lo nuevo sin loading y conserva la selección', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final vm = container.read(menusVmProvider.notifier);
      await vm.load(businessId: _bid);
      _menus = [_menu('m1', 'Principal'), _menu('m2', 'Bar')];
      await vm.load(businessId: _bid);
      vm.select('m2');

      final seen = <bool>[];
      container.listen(menusVmProvider, (_, next) => seen.add(next.loading));
      _menus = [_menu('m1', 'Principal'), _menu('m2', 'Barra')];
      await vm.refreshSilently();

      final state = container.read(menusVmProvider);
      expect(seen, isNot(contains(true)));
      expect(state.selectedId, 'm2');
      expect(state.list.map((m) => m.name), ['Principal', 'Barra']);
    });

    test('si falla, queda la lista que había y sin error', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final vm = container.read(menusVmProvider.notifier);
      await vm.load(businessId: _bid);

      _serverDown = true;
      await vm.refreshSilently();

      final state = container.read(menusVmProvider);
      expect(state.error, isNull);
      expect(state.list.map((m) => m.name), ['Principal']);
    });
  });
}

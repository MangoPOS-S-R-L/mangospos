// «Actualizamos un producto con los impuestos, le damos a confirmar, y cuando
// cargamos de nuevo vuelve sin impuestos» (02-dic). El diálogo cerraba sin
// esperar el guardado y cualquier error se perdía; además un UPDATE frenado
// por RLS no lanza error (0 filas) y los impuestos se borraban ANTES de
// insertar los nuevos.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/repositories/products_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _Handler = http.Response Function(http.Request request);

({SupabaseClient client, List<http.Request> requests}) _client(
  _Handler handler,
) {
  final requests = <http.Request>[];
  final client = SupabaseClient(
    'http://localhost:54321',
    'test-key',
    httpClient: MockClient((request) async {
      requests.add(request);
      final r = handler(request);
      // postgrest lee response.request para saber el método.
      return http.Response.bytes(
        r.bodyBytes,
        r.statusCode,
        headers: r.headers,
        request: request,
      );
    }),
  );
  return (client: client, requests: requests);
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response _empty([int status = 204]) => http.Response('', status);

http.Response _rlsDenied() => _json({
  'code': '42501',
  'message':
      'new row violates row-level security policy for table "menu_item_taxes"',
  'details': null,
  'hint': null,
}, 403);

bool _isTaxes(http.Request r) => r.url.path.endsWith('/menu_item_taxes');

void main() {
  group('ProductsRepository.replaceTaxLinks', () {
    test('agrega los que faltan y DESPUÉS quita los que sobran', () async {
      final c = _client((r) => r.method == 'POST' ? _empty(201) : _empty());
      addTearDown(c.client.dispose);

      await ProductsRepository(c.client).replaceTaxLinks('p1', ['t1', 't2']);

      expect(c.requests.map((r) => r.method), ['POST', 'DELETE']);
      final insert = c.requests[0];
      expect(insert.url.queryParameters['on_conflict'], 'item_id,tax_id');
      expect(insert.headers['Prefer'], contains('resolution=ignore-duplicates'));
      expect(jsonDecode(insert.body), [
        {'item_id': 'p1', 'tax_id': 't1'},
        {'item_id': 'p1', 'tax_id': 't2'},
      ]);
      final delete = c.requests[1];
      expect(delete.url.queryParameters['item_id'], 'eq.p1');
      expect(delete.url.queryParameters['tax_id'], 'not.in.(t1,t2)');
    });

    test('sin impuestos: solo borra los del producto', () async {
      final c = _client((r) => _empty());
      addTearDown(c.client.dispose);

      await ProductsRepository(c.client).replaceTaxLinks('p1', const []);

      expect(c.requests.map((r) => r.method), ['DELETE']);
      expect(c.requests.single.url.queryParameters['item_id'], 'eq.p1');
      expect(c.requests.single.url.queryParameters.containsKey('tax_id'), isFalse);
    });

    test('si el insert falla, NO borra los que ya tenía', () async {
      final c = _client((r) => r.method == 'POST' ? _rlsDenied() : _empty());
      addTearDown(c.client.dispose);

      await expectLater(
        ProductsRepository(c.client).replaceTaxLinks('p1', ['t1']),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
      expect(c.requests.where((r) => r.method == 'DELETE'), isEmpty);
    });
  });

  group('ProductsRepository.updateProduct', () {
    test('UPDATE frenado por RLS (0 filas) lanza 42501 y no toca impuestos', () async {
      final c = _client((r) => r.method == 'PATCH' ? _json(<Object>[]) : _empty());
      addTearDown(c.client.dispose);

      await expectLater(
        ProductsRepository(c.client).updateProduct(
          id: 'p1',
          name: 'Pudding',
          price: 150,
          categoryId: 'c1',
          isActive: true,
          taxIds: const ['t1', 't2'],
        ),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
      expect(c.requests.where(_isTaxes), isEmpty);
    });

    test('con permiso guarda los impuestos marcados', () async {
      final c = _client((r) {
        if (r.method == 'PATCH') {
          return _json([
            {'id': 'p1'},
          ]);
        }
        return r.method == 'POST' ? _empty(201) : _empty();
      });
      addTearDown(c.client.dispose);

      await ProductsRepository(c.client).updateProduct(
        id: 'p1',
        name: 'Pudding',
        price: 150,
        categoryId: 'c1',
        isActive: true,
        menuId: 'm1',
        taxIds: const ['t1', 't2'],
      );

      final taxes = c.requests.where(_isTaxes).toList();
      expect(taxes.map((r) => r.method), ['POST', 'DELETE']);
      expect(jsonDecode(taxes.first.body), hasLength(2));
    });
  });
}

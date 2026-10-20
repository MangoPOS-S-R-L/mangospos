import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/models/order_item_tax_line.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/split_bill/domain/split_units.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _at = DateTime.utc(2026, 10, 17, 21, 30);

OrderItem _row(
  String id, {
  double qty = 1,
  double discounts = 0,
  String? notes,
  String? checkId = 'c1',
  String product = 'jugo',
  DateTime? createdAt,
  List<OrderItemModifier> modifiers = const [],
  List<OrderItemTaxLine> taxLines = const [],
  int version = 1,
}) => OrderItem(
  id: id,
  orderId: 'order',
  productId: product,
  productName: 'JUGO',
  quantity: qty,
  unitPrice: 250,
  subtotal: 250 * qty,
  discounts: discounts,
  tax: 0,
  total: 250 * qty - discounts,
  checkId: checkId,
  isTakeout: false,
  status: 'pending',
  notes: notes,
  createdAt: createdAt ?? _at,
  modifiers: modifiers,
  taxLines: taxLines,
  version: version,
);

void main() {
  group('unidades visuales', () {
    test('el reparto por unidad suma exactamente el importe', () {
      for (final (amount, units) in [(10.0, 3), (0.05, 2), (100.0, 7)]) {
        final parts = [
          for (var i = 1; i <= units; i++) unitShare(amount, i, units),
        ];
        expect(parts.fold<double>(0, (a, b) => a + b), closeTo(amount, 1e-9));
      }
      // El mismo reparto acumulado que fn_explode_items_to_units.
      expect([1, 2, 3].map((i) => unitShare(10, i, 3)), [3.33, 3.34, 3.33]);
    });

    test('una línea de 3 se ve como 3 unidades con su parte de todo', () {
      final line = _row(
        'line',
        qty: 3,
        discounts: 10,
        modifiers: const [
          OrderItemModifier(
            id: 'm',
            itemId: 'line',
            name: 'Extra hielo',
            qty: 1,
            price: 25,
          ),
        ],
        taxLines: [
          OrderItemTaxLine(
            id: 't',
            orderItemId: 'line',
            taxId: 'itbis',
            taxName: 'ITBIS',
            taxRate: 18,
            amount: 100,
            createdAt: _at,
          ),
        ],
      );
      final units = expandLineIntoUnits(line);
      expect(units.map((u) => u.id), ['line#u1', 'line#u2', 'line#u3']);
      expect(units.every((u) => u.quantity == 1), true);
      expect(units.map((u) => u.discounts), [3.33, 3.34, 3.33]);
      expect(
        units.fold<double>(0, (s, u) => s + u.taxLines.single.amount),
        closeTo(100, 1e-9),
      );
      // Los extras son por unidad: cada una conserva el suyo.
      expect(units.every((u) => u.modifiers.length == 1), true);
      expect(units.map((u) => u.subtotal), [250, 250, 250]);
    });

    test('solo se separa lo que separa el servidor', () {
      expect(splitsIntoUnits(_row('a', qty: 3)), true);
      expect(splitsIntoUnits(_row('a', qty: 1)), false);
      expect(splitsIntoUnits(_row('a', qty: 2.5)), false);
      expect(splitsIntoUnits(_row('a', qty: 4, notes: '[DEAL:promo]')), false);
    });
  });

  group('filas reales al aplicar', () {
    test('la fila original es la unidad 1 y las nuevas la siguen', () {
      final line = _row('a', qty: 3);
      final result = matchExplodedRows(
        snapshot: {
          'a': line,
          'b': _row('b', product: 'otro'),
        },
        current: [
          _row('z-new', version: 1),
          _row('a', version: 2),
          _row('b', product: 'otro'),
          _row('m-new', version: 1),
          // Otro producto agregado por otro equipo: no es suyo.
          _row(
            'x',
            product: 'agua',
            createdAt: _at.add(const Duration(minutes: 1)),
          ),
        ],
        lineIds: ['a', 'b'],
      );
      expect(result['a']!.map((r) => r.id), ['a', 'm-new', 'z-new']);
      expect(result['b']!.map((r) => r.id), ['b']);
      expect(rowsMatchLine(line, result['a']!), true);
    });

    test('una línea que ya no existe se informa vacía', () {
      final result = matchExplodedRows(
        snapshot: {'a': _row('a', qty: 3)},
        current: const [],
        lineIds: ['a'],
      );
      expect(result['a'], isEmpty);
    });

    test('líneas gemelas se reparten las filas nuevas en orden', () {
      final result = matchExplodedRows(
        snapshot: {'a': _row('a', qty: 2), 'b': _row('b', qty: 2)},
        current: [_row('a'), _row('b'), _row('n1'), _row('n2')],
        lineIds: ['a', 'b'],
      );
      expect(result['a']!.map((r) => r.id), ['a', 'n1']);
      expect(result['b']!.map((r) => r.id), ['b', 'n2']);
    });

    test('gemelas con descuento distinto no se adivinan', () {
      final result = matchExplodedRows(
        snapshot: {
          'a': _row('a', qty: 2, discounts: 50),
          'b': _row('b', qty: 2),
        },
        current: [
          _row('a', discounts: 25),
          _row('b'),
          _row('n1', discounts: 25),
          _row('n2'),
        ],
        lineIds: ['a'],
      );
      expect(result['a'], isNull);
    });

    test('un cambio de otro equipo no pasa por la misma línea', () {
      final line = _row('a', qty: 3);
      expect(
        rowsMatchLine(line, [_row('a'), _row('n1'), _row('n2', notes: 'x')]),
        false,
      );
      expect(rowsMatchLine(line, [_row('a'), _row('n1')]), false);
      expect(
        rowsMatchLine(line, [_row('a'), _row('n1'), _row('n2', checkId: 'c2')]),
        false,
      );
    });
  });

  test('las subcuentas protegidas se leen sin escribir nada', () async {
    final requests = <http.BaseRequest>[];
    final client = SupabaseClient(
      'http://localhost:54321',
      'test',
      httpClient: MockClient((r) async {
        requests.add(r);
        final body = switch (r.url.pathSegments.last) {
          'payments' => [
            {'check_id': 'paid-check'},
          ],
          'fiscal_documents' => [
            {'check_id': 'ncf-check'},
            {'check_id': 'paid-check'},
          ],
          _ => [],
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      }),
    );
    addTearDown(client.dispose);
    final ids = await SalesRepository(
      client,
    ).getBillSplitProtectedCheckIds('order-1');
    expect(ids, {'paid-check', 'ncf-check'});
    expect(requests.every((r) => r.method == 'GET'), true);
    expect(requests.map((r) => r.url.pathSegments.last).toSet(), {
      'order_items',
      'fiscal_documents',
      'payments',
    });
    for (final r in requests) {
      expect(r.url.queryParameters['order_id'], 'eq.order-1');
      expect(r.url.queryParameters['check_id'], 'not.is.null');
    }
  });
}

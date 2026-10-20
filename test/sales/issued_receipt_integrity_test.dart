import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/data/utils/issued_receipt_order.dart';

OrderItem item(
  String id, {
  double qty = 1,
  double subtotal = 250,
  double discount = 0,
}) => OrderItem.fromMap({
  'id': id,
  'order_id': 'order',
  'qty': qty,
  'unit_price': 250,
  'subtotal': subtotal,
  'tax': 0,
  'discounts': discount,
  'total': subtotal - discount,
  'status': 'paid',
  'created_at': '2026-10-15T00:00:00Z',
});
Order receipt({double subtotal = 500, double discount = 0}) => Order.fromMap({
  'id': 'order',
  'subtotal': subtotal,
  'tax': 0,
  'discounts': discount,
  'total': subtotal - discount,
  'created_at': '2026-10-15T00:00:00Z',
});
void main() {
  test('el cero por defecto fiscal toma el descuento que registran las '
      'líneas', () {
    // B0100000012: cinco ofertas de RD$250 registradas en sus líneas; el NCF
    // dejó `discount` en su cero por defecto.
    final lines = [
      for (var i = 0; i < 5; i++) item('oferta-$i', discount: 250),
      item('sin-oferta'),
    ];
    final printed = issuedReceiptOrder(receipt(subtotal: 0), {
      'ncf_number': 'B0100000012',
      'ncf_type': 'B01',
      'subtotal': 4296.88,
      'itbis_amount': 773.46,
      'service_fee': 429.67,
      'discount': 0,
      'total': 4250,
    }, items: lines);
    // Coincide con la diferencia del documento (redondeo por línea): se usa
    // esa diferencia para que el papel cuadre al centavo.
    expect(printed.discounts, 1250.01);
    expect(printed.total, 4250);
    expect(printed.subtotal, 4296.88);
    expect(printed.tax, 773.46);
    expect(printed.serviceFee, 429.67);
  });

  test('sin las líneas, el cero fiscal no se rellena con la diferencia', () {
    final printed = issuedReceiptOrder(receipt(subtotal: 0), {
      'ncf_number': 'B0100000012',
      'subtotal': 4296.88,
      'itbis_amount': 773.46,
      'service_fee': 429.67,
      'discount': 0,
      'total': 4250,
    });
    expect(printed.discounts, 0);
    expect(printed.total, 4250);
  });

  test('abono: total menor que las partes y líneas sin descuento → no se '
      'inventa un descuento y se reimprime tal cual', () {
    final lines = [item('a'), item('b')];
    final printed = issuedReceiptOrder(receipt(subtotal: 0), {
      'ncf_number': 'B0200000077',
      'ncf_type': 'B02',
      'subtotal': 500,
      'itbis_amount': 0,
      'discount': 0,
      'total': 300,
    }, items: lines);
    expect(printed.discounts, 0);
    expect(printed.total, 300);
    expect(() => validateIssuedReceiptItems(printed, lines), returnsNormally);
    expect(issuedReceiptPartsGap(printed), closeTo(200, 0.001));
  });

  test(
    'NCF viejo con lo cobrado de más como total: ni descuento ni bloqueo',
    () {
      final lines = [item('a'), item('b')];
      final printed = issuedReceiptOrder(receipt(subtotal: 0), {
        'ncf_number': 'B0200000078',
        'subtotal': 500,
        'itbis_amount': 0,
        'discount': 0,
        'total': 600,
      }, items: lines);
      expect(printed.discounts, 0);
      expect(printed.total, 600);
      expect(() => validateIssuedReceiptItems(printed, lines), returnsNormally);
      expect(issuedReceiptPartsGap(printed), closeTo(-100, 0.001));
    },
  );

  test('si lo registrado en las líneas no es la diferencia, manda lo '
      'registrado', () {
    // Descuento real de 50 en las líneas + un abono de 100: la diferencia
    // (150) no es descuento; solo los 50 que la venta registró.
    final lines = [item('a', discount: 25), item('b', discount: 25)];
    final printed = issuedReceiptOrder(receipt(subtotal: 0), {
      'ncf_number': 'B0200000079',
      'subtotal': 500,
      'itbis_amount': 0,
      'discount': 0,
      'total': 350,
    }, items: lines);
    expect(printed.discounts, 50);
    expect(() => validateIssuedReceiptItems(printed, lines), returnsNormally);
  });

  test('las líneas anuladas no aportan descuento', () {
    final printed = issuedReceiptOrder(
      receipt(subtotal: 0),
      {
        'ncf_number': 'B0200000080',
        'subtotal': 250,
        'itbis_amount': 0,
        'discount': 0,
        'total': 200,
      },
      items: [
        item('a'),
        item('b', discount: 50).copyWith(status: 'void'),
      ],
    );
    expect(printed.discounts, 0);
  });

  test('la nota conserva su descuento explícito aunque no cuadre', () {
    final printed = issuedReceiptOrder(
      receipt(subtotal: 0),
      {
        'note_number': 'NV-000123',
        'subtotal': 500,
        'tax': 0,
        'discount': 0,
        'total': 400,
      },
      items: [item('a', discount: 50), item('b', discount: 50)],
    );
    expect(printed.discounts, 0);
    // Que el documento no cuadre consigo mismo no bloquea la reimpresión.
    expect(
      () => validateIssuedReceiptItems(printed, [item('a'), item('b')]),
      returnsNormally,
    );
    expect(issuedReceiptPartsGap(printed), closeTo(100, 0.001));
  });

  test('un descuento fiscal explícito distinto de cero se conserva', () {
    final printed = issuedReceiptOrder(
      receipt(subtotal: 0),
      {
        'ncf_number': 'B0100000012',
        'subtotal': 500,
        'itbis_amount': 0,
        'discount': 50,
        'total': 400,
      },
      items: [item('a'), item('b')],
    );
    expect(printed.discounts, 50);
    // El total no cuadra con las partes (450): se reimprime tal cual.
    expect(
      () => validateIssuedReceiptItems(printed, [
        item('a', discount: 25),
        item('b', discount: 25),
      ]),
      returnsNormally,
    );
    // Pero un descuento que las líneas no tienen sí delata otro detalle.
    expect(
      () => validateIssuedReceiptItems(printed, [item('a'), item('b')]),
      throwsStateError,
    );
  });

  test('un NCF sin descuento en sus líneas que no cuadra se reimprime sin '
      'descuento inventado', () {
    final printed = issuedReceiptOrder(
      receipt(subtotal: 0),
      {
        'ncf_number': 'B0100000012',
        'subtotal': 500,
        'itbis_amount': 0,
        'discount': 0,
        'total': 400,
      },
      items: [item('a'), item('b')],
    );
    expect(printed.discounts, 0);
    expect(
      () => validateIssuedReceiptItems(printed, [item('a'), item('b')]),
      returnsNormally,
    );
  });

  test('una factura válida conserva su detalle completo', () {
    expect(
      () => validateIssuedReceiptItems(receipt(), [item('a'), item('b')]),
      returnsNormally,
    );
  });
  test('una factura con solo la mitad del detalle no imprime', () {
    expect(
      () => validateIssuedReceiptItems(receipt(), [item('a')]),
      throwsStateError,
    );
  });
  test(
    'falta una unidad gratis: aunque el total cuadre, subtotal y descuento no cuadran',
    () {
      expect(
        () => validateIssuedReceiptItems(receipt(discount: 250), [item('a')]),
        throwsStateError,
      );
    },
  );
  test('el detalle repetido por paginación concurrente no se acepta', () {
    expect(
      () => validateIssuedReceiptItems(receipt(), [item('a'), item('a')]),
      throwsStateError,
    );
  });
  test('no se aceptan importes no finitos de una línea', () {
    expect(
      () => validateIssuedReceiptItems(receipt(), [
        item('a').copyWith(subtotal: double.nan),
        item('b'),
      ]),
      throwsStateError,
    );
  });
  test(
    'la reimpresión carga todas las páginas, también más de 500 líneas',
    () async {
      final offsets = <int>[];
      final client = SupabaseClient(
        'http://localhost:54321',
        'test',
        httpClient: MockClient((r) async {
          Object payload = [];
          if (r.url.path.endsWith('/orders')) payload = {'id': 'order'};
          if (r.url.path.endsWith('/order_items')) {
            final start = int.parse(r.url.queryParameters['offset'] ?? '0');
            final limit = int.parse(r.url.queryParameters['limit'] ?? '250');
            offsets.add(start);
            final count = (601 - start).clamp(0, limit);
            payload = List.generate(
              count,
              (i) => {
                'id': 'item-${start + i}',
                'order_id': 'order',
                'qty': 1,
                'unit_price': 250,
                'subtotal': 250,
                'tax': 0,
                'discounts': 0,
                'total': 250,
                'status': 'paid',
                'created_at': '2026-10-15T00:00:00Z',
              },
            );
          }
          return http.Response(
            jsonEncode(payload),
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final result = await SalesRepository(
        client,
      ).getAllOrderItems('order', businessId: 'biz');
      expect(result, hasLength(601));
      expect(result.last.id, 'item-600');
      expect(offsets, [0, 250, 500]);
      await client.dispose();
    },
  );
}

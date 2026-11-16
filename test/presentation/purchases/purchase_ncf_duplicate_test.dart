// Un comprobante (NCF) de un proveedor se registra UNA sola vez (2026-11-06):
// «lo que no puede coincidir es el comprobante y el proveedor». El número de
// factura no cuenta, y sin NCF no aplica. La app avisa antes con la compra que
// ya lo tiene; el índice uq_purchase_orders_supplier_ncf (20261106_0001)
// cubre la carrera entre dos equipos.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/repositories/purchases_repository.dart';
import 'package:mangopos/data/utils/purchase_ncf_duplicate.dart';
import 'package:mangopos/presentation/purchases/state/purchases_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _order({
  String id = 'po-1',
  String invoice = 'F-0042',
  String? ncf = 'B0100000284',
  String status = 'received',
  String? key,
}) => {
  'id': id,
  'order_number': 'PO-00180',
  'invoice_number': invoice,
  'ncf': ncf,
  'status': status,
  'created_at': '2026-11-03T15:00:00Z',
  'idempotency_key': key,
};

/// Cliente falso: `purchase_orders` devuelve [existing]; las RPC responden
/// con [rpc] y se cuentan.
({SupabaseClient client, Map<String, int> calls}) _fakeClient({
  List<Map<String, dynamic>> existing = const [],
  (Object, int) Function(String fn)? rpc,
}) {
  final calls = <String, int>{};
  http.Response json(http.Request request, Object body, [int status = 200]) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
  final client = SupabaseClient(
    'http://localhost:54321',
    'test-key',
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (path.startsWith('/rest/v1/rpc/')) {
        final fn = path.substring('/rest/v1/rpc/'.length);
        calls[fn] = (calls[fn] ?? 0) + 1;
        final reply = rpc?.call(fn) ??
            ({'id': 'po-new', 'order_number': 'PO-00181', 'reused': false}, 200);
        return json(request, reply.$1, reply.$2);
      }
      if (path == '/rest/v1/purchase_orders' && request.method == 'GET') {
        calls['select'] = (calls['select'] ?? 0) + 1;
        return json(request, existing);
      }
      return json(request, <Object>[]);
    }),
  );
  return (client: client, calls: calls);
}

Future<CreatedPurchaseOrder> _register(
  SupabaseClient client, {
  String invoice = 'F-0042',
  String? ncf = 'B0100000284',
}) => PurchasesRepository(client).createPurchaseOrderWithNumber(
  businessId: 'biz-1',
  supplierId: 'sup-1',
  warehouseId: 'wh-1',
  orderNumber: 'PO-00181',
  status: 'sent',
  expectedDate: DateTime(2026, 11, 6),
  invoiceNumber: invoice,
  ncf: ncf,
  items: const [
    PurchaseDraftItem(
      inventoryItemId: 'ins-1',
      description: 'Harina',
      quantity: 10,
      unitCost: 50,
      taxRate: 18,
    ),
  ],
  idempotencyKey: 'llave-nueva',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('la regla (espejo del índice)', () {
    Map<String, dynamic>? find(
      List<Map<String, dynamic>> rows, {
      String? ncf = 'B0100000284',
      String? exclude,
      String? key,
    }) => findDuplicatePurchaseNcf(
      rows,
      ncf: ncf,
      excludeOrderId: exclude,
      idempotencyKey: key,
    );

    test('mismo NCF del mismo proveedor: repetido', () {
      expect(find([_order()]), isNotNull);
    });

    test('el número de factura no cuenta', () {
      expect(find([_order(invoice: 'OTRA-999')]), isNotNull);
    });

    test('sin distinguir mayúsculas ni espacios a los lados', () {
      expect(find([_order(ncf: ' b0100000284 ')]), isNotNull);
    });

    test('NCF distinto: no', () {
      expect(find([_order(ncf: 'B0100000285')]), isNull);
    });

    test('sin NCF no aplica: la fecha como factura varias veces pasa', () {
      expect(find([_order(invoice: '6/11/2026', ncf: null)], ncf: null), isNull);
      expect(find([_order(invoice: '6/11/2026', ncf: '')], ncf: '  '), isNull);
      // Y una compra con NCF no choca con una vieja sin NCF.
      expect(find([_order(ncf: null)]), isNull);
    });

    test('cancelada no cuenta: anular libera el comprobante', () {
      expect(find([_order(status: 'cancelled')]), isNull);
    });

    test('la misma compra que se corrige no cuenta', () {
      expect(find([_order()], exclude: 'po-1'), isNull);
      expect(find([_order()], exclude: 'po-2'), isNotNull);
    });

    test('el reintento del mismo registro (misma llave) no cuenta', () {
      expect(find([_order(key: 'llave-1')], key: 'llave-1'), isNull);
      expect(find([_order(key: 'llave-1')], key: 'llave-2'), isNotNull);
    });

    test('el aviso dice cuál compra lo tiene', () {
      final message = duplicatePurchaseNcfMessage(
        ncf: 'b0100000284',
        existing: _order(),
      );
      expect(message, contains('B0100000284'));
      expect(message, contains('PO-00180'));
      expect(message, contains('factura F-0042'));
      expect(message, contains('/11/2026'));
    });
  });

  group('al registrar', () {
    test('si ya existe, NO llama al servidor para crearla', () async {
      final fake = _fakeClient(existing: [_order(invoice: 'OTRA')]);

      await expectLater(
        _register(fake.client),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'mensaje',
            allOf(contains('ya está registrado'), contains('PO-00180')),
          ),
        ),
      );
      expect(fake.calls['fn_purchase_order_create'], isNull);
    });

    test('con otro NCF sí la registra', () async {
      final fake = _fakeClient(existing: [_order(ncf: 'B0100000999')]);

      final created = await _register(fake.client);

      expect(created.id, 'po-new');
      expect(fake.calls['fn_purchase_order_create'], 1);
    });

    test('sin NCF no consulta nada y la registra', () async {
      final fake = _fakeClient(existing: [_order(ncf: null)]);

      final created = await _register(fake.client, ncf: null);

      expect(created.id, 'po-new');
      expect(fake.calls['select'], isNull);
    });

    test('carrera: el índice lo rechaza y se ve el mismo aviso', () async {
      final fake = _fakeClient(
        rpc: (fn) => (
          {
            'code': '23505',
            'message':
                'duplicate key value violates unique constraint '
                '"$purchaseNcfUniqueIndex"',
          },
          409,
        ),
      );

      await expectLater(
        _register(fake.client),
        throwsA(
          isA<Exception>()
              .having((e) => e is PostgrestException, 'técnico', isFalse)
              .having(
                (e) => e.toString(),
                'mensaje',
                contains('ya está registrado'),
              ),
        ),
      );
    });
  });

  group('al corregir', () {
    Future<PurchaseOrderUpdateResult> update(SupabaseClient client) =>
        PurchasesRepository(client).updatePurchaseOrder(
          orderId: 'po-1',
          supplierId: 'sup-1',
          warehouseId: 'wh-1',
          expectedDate: DateTime(2026, 11, 6),
          items: const [
            PurchaseDraftItem(
              inventoryItemId: 'ins-1',
              description: 'Harina',
              quantity: 12,
              unitCost: 50,
              taxRate: 18,
            ),
          ],
          idempotencyKey: 'edit-1',
          invoiceNumber: 'F-0042',
          ncf: 'B0100000284',
        );

    test('la propia compra no se bloquea a sí misma', () async {
      final fake = _fakeClient(
        existing: [_order()],
        rpc: (fn) => (
          {'order_id': 'po-1', 'movements_created': 0, 'payable_adjusted': false},
          200,
        ),
      );

      await update(fake.client);

      expect(fake.calls['fn_purchase_order_update'], 1);
    });

    test('chocar con OTRA compra se bloquea antes del servidor', () async {
      final fake = _fakeClient(existing: [_order(id: 'po-9')]);

      await expectLater(update(fake.client), throwsA(isA<Exception>()));
      expect(fake.calls['fn_purchase_order_update'], isNull);
    });
  });
}

// Registro de compra: cuando se pierde la RESPUESTA (no cuando el servidor
// dice que no), el repositorio reintenta con la misma llave en vez de mostrar
// «TimeoutException» de una compra que la base sí guardó (04-nov-2026: la base
// tarda < 1.5 s, la respuesta a veces no volvía en 30 s).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/repositories/purchases_repository.dart';
import 'package:mangopos/presentation/purchases/state/purchases_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Respuesta de una RPC falsa: cuerpo JSON y estado HTTP.
typedef _Reply = (Object body, int status);

_Reply _ok(Object body) => (body, 200);

/// Cliente falso: [rpc] decide la respuesta de cada llamada a una RPC según
/// cuántas veces se ha llamado (o lanza, como la red). El resto de rutas
/// responde vacío.
({SupabaseClient client, Map<String, int> calls}) _fakeClient(
  _Reply Function(String fn, int attempt) rpc,
) {
  http.Response json(http.Request request, _Reply reply) => http.Response(
        jsonEncode(reply.$1),
        reply.$2,
        headers: {'content-type': 'application/json'},
        request: request,
      );

  final calls = <String, int>{};
  final client = SupabaseClient(
    'http://localhost:54321',
    'test-key',
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (path.startsWith('/rest/v1/rpc/')) {
        final fn = path.substring('/rest/v1/rpc/'.length);
        final attempt = calls[fn] = (calls[fn] ?? 0) + 1;
        return json(request, rpc(fn, attempt));
      }
      return json(request, _ok(<Object>[]));
    }),
  );
  return (client: client, calls: calls);
}

Future<CreatedPurchaseOrder> _register(
  SupabaseClient client, {
  String? idempotencyKey = 'llave-pantalla',
}) {
  return PurchasesRepository(client).createPurchaseOrderWithNumber(
    businessId: 'biz-1',
    supplierId: 'sup-1',
    warehouseId: 'wh-1',
    orderNumber: 'PO-00180',
    status: 'received',
    expectedDate: DateTime(2026, 11, 4),
    invoiceNumber: '01-02-0042942',
    items: const [
      PurchaseDraftItem(
        inventoryItemId: 'ins-1',
        description: 'Harina',
        quantity: 10,
        unitCost: 50,
        taxRate: 18,
      ),
    ],
    idempotencyKey: idempotencyKey,
  );
}

const _created = {'id': 'po-1', 'order_number': 'PO-00180', 'reused': false};
const _received = {
  'order_id': 'po-1',
  'status': 'received',
  'movements_created': 1,
  'already_received': false,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Duration> originalDelays;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    originalDelays = PurchasesRepository.lostResponseRetryDelays;
    PurchasesRepository.lostResponseRetryDelays = const [
      Duration.zero,
      Duration.zero,
    ];
  });
  tearDown(() {
    PurchasesRepository.lostResponseRetryDelays = originalDelays;
  });

  test('se pierde la respuesta al crear: reintenta con la misma llave y '
      'termina', () async {
    final fake = _fakeClient((fn, attempt) {
      if (fn == 'fn_purchase_order_create' && attempt == 1) {
        throw TimeoutException('sin respuesta', const Duration(seconds: 30));
      }
      return _ok(fn == 'fn_purchase_order_create' ? _created : _received);
    });

    final created = await _register(fake.client);

    expect(created.id, 'po-1');
    expect(fake.calls['fn_purchase_order_create'], 2);
    expect(fake.calls['fn_receive_purchase_order'], 1);
  });

  test('se pierde la respuesta al recibir: reintenta la recepción', () async {
    final fake = _fakeClient((fn, attempt) {
      if (fn == 'fn_receive_purchase_order' && attempt == 1) {
        throw http.ClientException('XMLHttpRequest error.');
      }
      return _ok(fn == 'fn_purchase_order_create' ? _created : _received);
    });

    final created = await _register(fake.client);

    expect(created.id, 'po-1');
    expect(fake.calls['fn_purchase_order_create'], 1);
    expect(fake.calls['fn_receive_purchase_order'], 2);
  });

  test('el servidor dice que no: NO reintenta', () async {
    final fake = _fakeClient(
      (fn, attempt) => ({
        'code': 'P0001',
        'message': 'PURCHASE_ORDER_INVALID: el almacén no es de este negocio',
      }, 400),
    );

    await expectLater(_register(fake.client), throwsA(isA<PostgrestException>()));
    expect(fake.calls['fn_purchase_order_create'], 1);
  });

  test('sin llave de idempotencia NO reintenta la creación', () async {
    final fake = _fakeClient(
      (fn, attempt) =>
          throw TimeoutException('sin respuesta', const Duration(seconds: 30)),
    );

    await expectLater(
      _register(fake.client, idempotencyKey: null),
      throwsA(isA<TimeoutException>()),
    );
    expect(fake.calls['fn_purchase_order_create'], 1);
  });

  test('la red sigue muerta: se rinde tras los reintentos', () async {
    final fake = _fakeClient(
      (fn, attempt) =>
          throw TimeoutException('sin respuesta', const Duration(seconds: 30)),
    );

    await expectLater(_register(fake.client), throwsA(isA<TimeoutException>()));
    expect(fake.calls['fn_purchase_order_create'], 3);
  });
}

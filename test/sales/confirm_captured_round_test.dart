// «Enviar Pedido» confirma a cocina SOLO la ronda capturada
// (fn_confirm_order_items_to_kitchen, 20261010_0002) y conserva la fusión con
// la comanda anterior del KDS. Sin la migración en el servidor falla con un
// error visible antes de imprimir: nunca amplía la confirmación a la orden
// entera (marcaría enviados productos que no salen en el papel).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _order = '0e000000-0000-4000-8000-000000000001';
const _a = '4e000000-0000-4000-8000-000000000001';
const _b = '4e000000-0000-4000-8000-000000000002';

class _Sales extends SalesRepository {
  _Sales(super.client, {this.roundError});
  final Object? roundError;
  final rounds = <String>[];
  final wholeOrders = <String>[];

  @override
  Future<({bool merged, DateTime roundStamp})> confirmRoundToKitchen(
    String orderId,
    List<String> itemIds,
  ) async {
    final error = roundError;
    if (error != null) throw error;
    rounds.add('$orderId:${itemIds.join(',')}');
    return (merged: true, roundStamp: DateTime.utc(2026, 10, 10, 21, 51));
  }

  @override
  Future<({bool merged, DateTime roundStamp})> sendToKitchen(
    String orderId, {
    bool allowMerge = true,
  }) async {
    wholeOrders.add(orderId);
    return (merged: false, roundStamp: DateTime.utc(2026, 10, 10));
  }
}

void main() {
  final client = SupabaseClient('http://localhost:54321', 'test-key');
  tearDownAll(client.dispose);

  test('confirma solo las líneas de la ronda y conserva la fusión', () async {
    final sales = _Sales(client);
    final printing = PrintingService(client, salesRepository: sales);
    final result = await printing.confirmCapturedRound(_order, [_a, _b]);
    expect(sales.rounds, ['$_order:$_a,$_b']);
    expect(sales.wholeOrders, isEmpty);
    expect(result.merged, isTrue, reason: '«AGREGADO A COMANDA» sigue igual');
  });

  test('[P2] sin la migración 0002 NO amplía la confirmación: error visible '
      'y nada confirmado', () async {
    final sales = _Sales(
      client,
      roundError: const PostgrestException(
        message:
            'Could not find the function '
            'public.fn_confirm_order_items_to_kitchen in the schema cache',
        code: 'PGRST202',
      ),
    );
    final printing = PrintingService(client, salesRepository: sales);
    await expectLater(
      printing.confirmCapturedRound(_order, [_a]),
      throwsA(
        isA<KitchenRoundRpcMissingException>().having(
          (e) => e.toString(),
          'mensaje',
          contains('20261010_0002'),
        ),
      ),
    );
    expect(sales.wholeOrders, isEmpty, reason: 'nunca la orden entera');
    expect(sales.rounds, isEmpty);
  });

  test('otro error no cae a la orden entera: se propaga', () async {
    final sales = _Sales(client, roundError: http.ClientException('reset'));
    final printing = PrintingService(client, salesRepository: sales);
    await expectLater(
      printing.confirmCapturedRound(_order, [_a]),
      throwsA(isA<http.ClientException>()),
    );
    expect(sales.wholeOrders, isEmpty);
  });

  test('SalesRepository.confirmRoundToKitchen: RPC con los ids y sello de '
      'ronda solo en esas líneas', () async {
    final requests = <http.Request>[];
    final mock = SupabaseClient(
      'http://localhost:54321',
      'test-key',
      httpClient: MockClient((request) async {
        requests.add(request);
        final body = request.method == 'GET' ? '[]' : 'null';
        return http.Response(
          body,
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(mock.dispose);
    final result = await SalesRepository(
      mock,
    ).confirmRoundToKitchen(_order, [_a, _b]);
    expect(result.merged, isFalse, reason: 'sin ronda anterior');

    final rpc = requests.firstWhere(
      (r) => r.url.path.endsWith('/rpc/fn_confirm_order_items_to_kitchen'),
    );
    expect(jsonDecode(rpc.body), {
      'p_order_id': _order,
      'p_item_ids': [_a, _b],
    });
    final stamp = requests.firstWhere(
      (r) => r.method == 'PATCH' && r.url.path.endsWith('/order_items'),
    );
    final query = Uri.decodeComponent(stamp.url.query);
    expect(query, contains('id=in.("$_a","$_b")'));
    expect(query, contains('kitchen_sent_at=is.null'));
    expect(query, contains('order_id=eq.$_order'));
  });

  // 17-oct: otro equipo confirmó la ronda entre la lectura y el envío. La RPC
  // devuelve cuántas líneas confirmó; antes se ignoraba e imprimía todo igual
  // (dos papeles de la misma ronda).
  group('cuenta de la RPC', () {
    ({SupabaseClient client, List<http.Request> requests}) mockWithRpc(
      String rpcBody,
    ) {
      final requests = <http.Request>[];
      final mock = SupabaseClient(
        'http://localhost:54321',
        'test-key',
        httpClient: MockClient((request) async {
          requests.add(request);
          final isRpc = request.url.path.contains('/rpc/');
          final body = request.method == 'GET'
              ? '[]'
              : (isRpc ? rpcBody : 'null');
          return http.Response(
            body,
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(mock.dispose);
      return (client: mock, requests: requests);
    }

    test('0 de una ronda con líneas: «Ya estaba en cocina», sin sellar ni '
        'reabrir la cocina', () async {
      final m = mockWithRpc('0');
      await expectLater(
        SalesRepository(m.client).confirmRoundToKitchen(_order, [_a, _b]),
        throwsA(
          isA<KitchenRoundAlreadySentException>().having(
            (e) => e.toString(),
            'mensaje',
            contains('Ya estaba en cocina'),
          ),
        ),
      );
      expect(
        m.requests.where((r) => r.method == 'PATCH'),
        isEmpty,
        reason: 'la ronda la selló el equipo que la confirmó',
      );
    });

    test('todas confirmadas: sella la ronda', () async {
      final m = mockWithRpc('2');
      await SalesRepository(m.client).confirmRoundToKitchen(_order, [_a, _b]);
      expect(
        m.requests.where(
          (r) => r.method == 'PATCH' && r.url.path.endsWith('/order_items'),
        ),
        hasLength(1),
      );
    });

    test('parcial (1 de 2): no se sabe cuáles confirmó esta llamada, la ronda '
        'sigue y se imprime completa', () async {
      final m = mockWithRpc('1');
      final result = await SalesRepository(
        m.client,
      ).confirmRoundToKitchen(_order, [_a, _b]);
      expect(result.merged, isFalse);
    });

    test(
      'el servicio la propaga tal cual (sin envolver ni imprimir)',
      () async {
        final sales = _Sales(
          client,
          roundError: const KitchenRoundAlreadySentException(),
        );
        final printing = PrintingService(client, salesRepository: sales);
        await expectLater(
          printing.confirmCapturedRound(_order, [_a]),
          throwsA(isA<KitchenRoundAlreadySentException>()),
        );
        expect(sales.wholeOrders, isEmpty);
      },
    );
  });
}

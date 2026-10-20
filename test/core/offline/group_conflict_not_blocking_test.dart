// 20-oct, MESA78 (cuenta 8cdb3c92): al quitar un producto, el cambio de grupo
// llevaba una línea que el servidor ya no tenía en la cuenta. El servidor
// rechazaba el grupo entero («Otro equipo quitó este producto»), la acción
// moría y frenaba los 12 cambios siguientes de la cuenta; además el rechazo
// se seguía pintando, así que el producto «se quedaba» y cada cambio nuevo se
// armaba sobre esa copia. Ahora un cambio de productos en «Sin resolver» no
// frena lo que sigue de su cuenta, no se pinta ni congela la pantalla.

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/offline/order_item_snapshot.dart';
import 'package:mangopos/core/offline/storage/offline_queue_db.dart';
import 'package:mangopos/data/models/order_edit.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/sales/state/sales_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _order = '8cdb3c92-0000-4000-8000-000000000001';
const _real = '8cdb3c92-0000-4000-8000-0000000000a1';
const _gone = '8cdb3c92-0000-4000-8000-0000000000b2';

/// El servidor solo tiene [live]; un grupo que nombra otra línea es
/// rechazado entero con item_missing, como fn_apply_order_item_group.
class _Server extends SalesRepository {
  _Server(super.client, this.live);

  final Set<String> live;
  String? forcedReason;
  final calls = <({String opId, List<String> ids})>[];

  @override
  Future<Map<String, String>> fetchItemStatuses(
    String orderId,
    List<String> itemIds,
  ) async => {
    for (final id in itemIds)
      if (live.contains(id)) id: 'pending',
  };

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    calls.add((
      opId: opId,
      ids: [for (final a in actions) a['item_id'].toString()],
    ));
    final reason = forcedReason;
    if (reason != null) {
      throw OrderEditConflict(OrderEditResult(status: 'conflict', reason: reason));
    }
    final missing = actions.any(
      (a) => a['kind'] != 'add' && !live.contains(a['item_id']),
    );
    if (missing) {
      throw const OrderEditConflict(
        OrderEditResult(status: 'conflict', reason: 'item_missing'),
      );
    }
    return const OrderEditResult(status: 'applied');
  }
}

OrderItem _line(String id, {double qty = 1, String status = 'pending'}) =>
    OrderItem(
      id: id,
      orderId: _order,
      productId: 'chilaquiles',
      productName: 'CHILAQUILES',
      quantity: qty,
      unitPrice: 700,
      subtotal: 700 * qty,
      discounts: 0,
      tax: 0,
      total: 700 * qty,
      isTakeout: false,
      status: status,
      createdAt: DateTime(2026, 10, 20),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secureStore = <String, String>{};
  late OfflineQueueDb db;
  late SupabaseClient client;
  final service = OfflinePosService();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args = (call.arguments as Map?) ?? const {};
            if (call.method == 'write') {
              secureStore[args['key'] as String] = args['value'] as String;
            }
            if (call.method == 'read') return secureStore[args['key']];
            if (call.method == 'containsKey') {
              return secureStore.containsKey(args['key']);
            }
            if (call.method == 'readAll') return Map.of(secureStore);
            if (call.method == 'delete') secureStore.remove(args['key']);
            return null;
          },
        );
    db = OfflineQueueDb.inMemory(NativeDatabase.memory());
    OfflineQueueDb.debugInstance = db;
    client = SupabaseClient('http://localhost:54321', 'test');
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  tearDownAll(() async {
    await db.close();
    await client.dispose();
    await Supabase.instance.dispose();
  });

  Future<void> sync(String biz, _Server server, {bool force = false}) =>
      service.syncPendingActions(
        businessId: biz,
        salesRepository: server,
        printingService: PrintingService(client),
        inventoryRepository: InventoryRepository(client),
        cashierRepository: CashierRepository(client),
        force: force,
      );

  /// Quitar 1 de 2 CHILAQUILES: queda la real con 1 y se borra la otra.
  Future<void> enqueueRemoval(
    String biz,
    String id, {
    required String keep,
    required String delete,
    String status = 'pending',
  }) => service.enqueueAction(
    businessId: biz,
    action: {
      'id': id,
      'type': 'edit_item_group',
      'order_id': _order,
      'status': status,
      'actions': [
        {
          'kind': 'details',
          'item_id': keep,
          'expected': OrderEditBase.expectedValuesOf(_line(keep)),
          'args': {'qty': 1, 'notes': ''},
        },
        {
          'kind': 'delete',
          'item_id': delete,
          'expected': OrderEditBase.expectedValuesOf(_line(delete)),
        },
      ],
      'result_items': [OrderItemSnapshot.encode(_line(keep))],
      'removed_ids': [delete],
    },
  );

  test('un cambio rechazado (línea que ya no está) queda en «Sin resolver» '
      'y el siguiente cambio de la cuenta sube en la misma pasada', () async {
    const biz = 'dead-not-blocking';
    final server = _Server(client, {_real});
    await enqueueRemoval(biz, '$biz-1', keep: _gone, delete: _real);
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-2',
        'type': 'edit_item_group',
        'order_id': _order,
        'actions': [
          {
            'kind': 'details',
            'item_id': _real,
            'expected': OrderEditBase.expectedValuesOf(_line(_real)),
            'args': {'qty': 1, 'notes': 'sin queso'},
          },
        ],
        'result_items': [OrderItemSnapshot.encode(_line(_real))],
        'removed_ids': <String>[],
      },
    );

    await sync(biz, server);

    expect(server.calls.map((c) => c.ids), [
      [_gone, _real], // rechazado entero: nada de él se aplica
      [_real], // el siguiente, sin freno
    ]);
    final left = await service.unsettledActions(biz);
    expect(left.map((a) => a['id']), ['$biz-1']);
    expect(left.single['status'], 'dead');
    expect(left.single['edit_conflict'], isTrue);

    // Ya muerto, tampoco frena lo que llegue después (pasada automática).
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-3',
        'type': 'edit_item_group',
        'order_id': _order,
        'actions': [
          {
            'kind': 'details',
            'item_id': _real,
            'expected': OrderEditBase.expectedValuesOf(_line(_real)),
            'args': {'qty': 1, 'notes': 'bien cocido'},
          },
        ],
        'result_items': [OrderItemSnapshot.encode(_line(_real))],
        'removed_ids': <String>[],
      },
    );
    await sync(biz, server);
    expect(server.calls.last.ids, [_real]);
    expect(
      (await service.unsettledActions(biz)).map((a) => a['id']),
      ['$biz-1'],
    );
  });

  test('un choque de verdad (otro equipo cambió la línea) sigue en revisión',
      () async {
    const biz = 'real-conflict';
    final server = _Server(client, {_real})..forcedReason = 'stale_values';
    await enqueueRemoval(biz, '$biz-1', keep: _real, delete: _real);

    await sync(biz, server);

    final held = (await service.unsettledActions(biz)).single;
    expect(held['status'], 'dead');
    expect(held['edit_conflict'], isTrue);
    expect(server.calls, hasLength(1));
  });

  test('un cambio en «Sin resolver» no congela la cuenta en la copia local',
      () async {
    const biz = 'dead-not-freezing';
    await enqueueRemoval(
      biz,
      '$biz-1',
      keep: _gone,
      delete: _real,
      status: 'dead',
    );
    final status = await service.orderQueueStatus(
      businessId: biz,
      orderId: _order,
    );
    expect(status.unsettled, isFalse, reason: 'se lee lo del servidor');
  });

  test('un cambio en «Sin resolver» no se pinta: la pantalla muestra lo que '
      'tiene el servidor', () async {
    const biz = 'dead-not-overlaid';
    await enqueueRemoval(
      biz,
      '$biz-1',
      keep: _gone,
      delete: _real,
      status: 'dead',
    );
    final state = CurrentOrderState(
      order: Order(
        id: _order,
        sessionId: 'session-$_order',
        status: 'open',
        subtotal: 1400,
        discounts: 0,
        serviceFee: 0,
        tax: 0,
        total: 1400,
        createdAt: DateTime(2026, 10, 20),
      ),
      origin: 'table',
      items: [_line(_real, qty: 2)],
    );

    final shown = await service.overlayQueuedItemGroups(biz, state);

    expect(shown.items.map((i) => i.id), [_real]);
    expect(shown.items.single.quantity, 2);
  });
}

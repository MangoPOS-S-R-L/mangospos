// Incidente 17-10 («se digitan bien, luego que se envía aparece doble»): un
// cambio de grupo (nota, cantidad) capturado sobre la línea temporal (`tmp_`)
// de un alta que terminó en línea. El mapeo `tmp_` → real solo se guardaba si
// una comanda lo pedía: el cambio moría por OFFLINE_ITEM_MAPPING_REQUIRED y
// frenaba la orden, y cada carga del respaldo volvía a superponer la copia
// temporal al lado de la línea real (la línea DOBLE).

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

const _order = '0a000000-0000-4000-8000-000000000017';
const _real = '0a000000-0000-4000-8000-0000000000b1';
const _tmp = 'tmp_1760700000000000';

class _Server extends SalesRepository {
  _Server(super.client);

  final groups = <List<Map<String, dynamic>>>[];

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    groups.add(actions);
    return const OrderEditResult(status: 'applied');
  }
}

OrderItem _pollo(String id, {String? notes}) => OrderItem(
  id: id,
  orderId: _order,
  productId: 'pollo',
  productName: 'Pollo',
  quantity: 1,
  unitPrice: 100,
  subtotal: 100,
  discounts: 0,
  tax: 0,
  total: 100,
  isTakeout: false,
  status: 'draft',
  notes: notes,
  createdAt: DateTime(2026, 10, 17),
);

CurrentOrderState _table(List<OrderItem> items) => CurrentOrderState(
  order: Order(
    id: _order,
    sessionId: 'session-$_order',
    status: 'open',
    subtotal: 0,
    discounts: 0,
    serviceFee: 0,
    tax: 0,
    total: 0,
    createdAt: DateTime(2026, 10, 17),
  ),
  origin: 'table',
  items: items,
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

  Future<void> sync(String biz, SalesRepository server) =>
      service.syncPendingActions(
        businessId: biz,
        salesRepository: server,
        printingService: PrintingService(client),
        inventoryRepository: InventoryRepository(client),
        cashierRepository: CashierRepository(client),
      );

  /// La nota «sin sal» sobre la línea [lineId], como la encola saveItemGroup.
  Future<void> enqueueNote(String biz, String lineId) {
    final edited = _pollo(lineId, notes: 'sin sal');
    return service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-group',
        'type': 'edit_item_group',
        'order_id': _order,
        'table_id': 'mesa-a26',
        'actions': [
          {
            'kind': 'details',
            'item_id': lineId,
            'base_version': null,
            'expected': OrderEditBase.expectedValuesOf(_pollo(lineId)),
            'args': {'qty': 1, 'notes': 'sin sal'},
          },
        ],
        'result_items': [OrderItemSnapshot.encode(edited)],
        'removed_ids': <String>[],
      },
    );
  }

  test('el alta en línea termina con un cambio de grupo esperando su id '
      'temporal: se guarda el mapeo y el cambio sube con el id real', () async {
    const biz = 'group-tmp-mapping';
    final server = _Server(client);
    await enqueueNote(biz, _tmp);

    // Lo que hace el VM al volver el alta (sin comanda de por medio).
    await service.rememberKitchenItemMapping(
      businessId: biz,
      localItemId: _tmp,
      remoteItemId: _real,
    );
    expect(
      await service.mappedRemoteItemId(businessId: biz, localItemId: _tmp),
      _real,
    );

    await sync(biz, server);
    expect(server.groups.single.single['item_id'], _real);
    expect(await service.unsettledActions(biz), isEmpty);
  });

  test('sin nada en la cola que nombre la línea, el alta en línea no llena '
      'el mapa', () async {
    const biz = 'group-tmp-no-reference';
    await service.rememberKitchenItemMapping(
      businessId: biz,
      localItemId: _tmp,
      remoteItemId: _real,
    );
    expect(
      await service.mappedRemoteItemId(businessId: biz, localItemId: _tmp),
      isNull,
    );
  });

  test('con mapeo, el respaldo muestra UNA línea: la real con la nota', () async {
    const biz = 'overlay-mapped';
    await enqueueNote(biz, _tmp);
    await service.rememberKitchenItemMapping(
      businessId: biz,
      localItemId: _tmp,
      remoteItemId: _real,
      force: true,
    );

    final shown = await service.overlayQueuedItemGroups(
      biz,
      _table([_pollo(_real)]),
    );
    expect(shown.items.map((i) => i.id), [_real]);
    expect(shown.items.single.notes, 'sin sal');
    expect(shown.order!.total, 100, reason: 'se cobra una sola vez');
  });

  // 18-oct, Mesa Elido1 (2.0.27, 7 pendientes): la nota se puso con la línea
  // en borrador; la línea salió a cocina y el cambio siguió sin subir. El
  // respaldo la volvía a pintar «POR CONFIRMAR» y «Enviar» decía «ya estaba
  // en cocina» en bucle.
  test('cambio pendiente sobre una línea ya enviada: conserva la nota y NO '
      'la devuelve a «por confirmar»', () async {
    const biz = 'overlay-keeps-sent';
    await enqueueNote(biz, _real);

    final sent = _pollo(_real).copyWith(status: 'pending');
    final shown = await service.overlayQueuedItemGroups(biz, _table([sent]));

    expect(shown.items.map((i) => i.id), [_real]);
    expect(shown.items.single.notes, 'sin sal');
    expect(shown.items.single.status, 'pending');
  });

  test('cambio pendiente sobre una línea todavía en borrador: sigue en '
      'borrador', () async {
    const biz = 'overlay-keeps-draft';
    await enqueueNote(biz, _real);

    final shown = await service.overlayQueuedItemGroups(
      biz,
      _table([_pollo(_real)]),
    );

    expect(shown.items.single.status, 'draft');
    expect(shown.items.single.notes, 'sin sal');
  });

  test('cambio huérfano (alta ya subida, mapeo nunca guardado): se retira la '
      'copia temporal que dejó en el respaldo y no vuelve a superponerse', () async {
    const biz = 'overlay-orphan';
    await enqueueNote(biz, _tmp);

    // El respaldo como lo dejaba la versión anterior: la real + la copia.
    final shown = await service.overlayQueuedItemGroups(
      biz,
      _table([_pollo(_real), _pollo(_tmp, notes: 'sin sal')]),
    );
    expect(shown.items.map((i) => i.id), [_real]);
    expect(shown.order!.total, 100);
  });

  test('sin la línea real, la copia huérfana se conserva (no desaparece un '
      'producto de la cuenta)', () async {
    const biz = 'overlay-orphan-alone';
    await enqueueNote(biz, _tmp);
    final shown = await service.overlayQueuedItemGroups(
      biz,
      _table([_pollo(_tmp, notes: 'sin sal')]),
    );
    expect(shown.items.map((i) => i.id), [_tmp]);
  });

  test('alta sin red todavía en la cola: el cambio se superpone sobre su '
      'línea temporal, como siempre', () async {
    const biz = 'overlay-queued-add';
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-add',
        'type': 'add_item',
        'order_id': _order,
        'table_id': 'mesa-a26',
        'item_id': _tmp,
        'menu_item_id': 'pollo',
        'qty': 1,
        'product_name': 'Pollo',
        'product_price': 100,
        'item_snapshot': OrderItemSnapshot.encode(_pollo(_tmp)),
      },
    );
    await enqueueNote(biz, _tmp);
    final shown = await service.overlayQueuedItemGroups(
      biz,
      _table([_pollo(_tmp)]),
    );
    expect(shown.items.map((i) => i.id), [_tmp]);
    expect(shown.items.single.notes, 'sin sal');
  });
}

// Motor de la cola, 19-oct («le doy a Limpiar cola y me sigue entaponando»):
// 1. Un 404 del proxy (Traefik «404 page not found», Kong «no Route
//    matched») o la sesión vencida («JWT expired») son pasajeros. Antes
//    mataban la acción en ~3 minutos y, en notas/cantidad/borrar/anular, el
//    «Not Found» del encabezado HTTP los daba por hechos SIN aplicarlos.
// 2. Una cuenta sin red cuya operación no guardó la mesa (versión anterior a
//    2.0.13) la toma de otra operación de la misma cuenta.
// 3. Una comanda que no salió y lleva más de 30 min no se imprime sola.
// 4. «Descartar cuenta»: una cuenta trabada para siempre (Pai Campo, mesa
//    EML14 del 11-oct) sale de la cola con su cobro, respaldada; la caja
//    nunca. «Limpiar cola» la conservaba para siempre por el cobro.

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/offline/storage/offline_queue_db.dart';
import 'package:mangopos/core/storage/storage_service.dart';
import 'package:mangopos/data/models/offline_payment_replay.dart';
import 'package:mangopos/data/models/order_edit.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _order = '0e000000-0000-4000-8000-000000000001';
const _remoteOrder = '0e000000-0000-4000-8000-000000000002';
const _item = '0e000000-0000-4000-8000-0000000000a1';
const _localOrder = 'local-order-1760200000000';

class _Server extends SalesRepository {
  _Server(super.client);

  Object? notesError;
  final notes = <String>[];
  final openedTables = <String>[];
  final groups = <String>[];
  final confirmed = <List<String>>[];

  @override
  Future<OrderEditResult> updateItemNotes({
    required String itemId,
    required String notes,
    required OrderEdit edit,
  }) async {
    final error = notesError;
    if (error != null) throw error;
    this.notes.add(itemId);
    return const OrderEditResult(status: 'applied');
  }

  @override
  Future<Map<String, dynamic>> openLocalTableOrder({
    required String clientOrderId,
    required String tableId,
    int peopleCount = 1,
    String? openedByEmployeeId,
  }) async {
    openedTables.add(tableId);
    return {'order_id': _remoteOrder};
  }

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    groups.add(orderId);
    return const OrderEditResult(status: 'applied');
  }

  @override
  Future<void> confirmItemsToKitchen(
    String orderId,
    List<String> itemIds,
  ) async {
    confirmed.add(itemIds);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secureStore = <String, String>{};
  late OfflineQueueDb db;
  late SupabaseClient client;
  late _Server server;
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

  setUp(() => server = _Server(client));

  Future<void> sync(String biz) => service.syncPendingActions(
    businessId: biz,
    salesRepository: server,
    printingService: PrintingService(client),
    inventoryRepository: InventoryRepository(client),
    cashierRepository: CashierRepository(client),
    force: true,
  );

  Future<Map<String, dynamic>?> queued(String biz, String id) async {
    for (final action in await service.unsettledActions(biz)) {
      if (action['id'] == id) return action;
    }
    return null;
  }

  Future<void> enqueueNote(String biz) => service.enqueueAction(
    businessId: biz,
    action: {
      'id': '$biz-note',
      'type': 'update_item_notes',
      'order_id': _order,
      'item_id': _item,
      'notes': 'sin sal',
      'base_version': 3,
    },
  );

  group('404 del proxy y sesión vencida', () {
    final transient = <String, Object>{
      'Traefik sin el servidor': const PostgrestException(
        message: '404 page not found',
        code: '404',
        details: 'Not Found',
      ),
      'Kong sin la ruta': const PostgrestException(
        message: 'no Route matched with those values',
        code: '404',
        details: 'Not Found',
      ),
      '404 envuelto por el repositorio': Exception(
        'Error al actualizar notas: PostgrestException(message: 404 page '
        'not found, code: 404, details: Not Found, hint: null)',
      ),
      'sesión vencida': const PostgrestException(
        message: 'JWT expired',
        code: 'PGRST303',
        details: 'Unauthorized',
      ),
    };

    for (final MapEntry(key: name, value: error) in transient.entries) {
      test('$name: la nota NO se da por hecha ni muere; al volver el '
          'servidor, se aplica', () async {
        final biz = 'proxy-${name.hashCode}';
        await enqueueNote(biz);
        server.notesError = error;
        for (var i = 0; i < OfflinePosService.maxAttempts + 2; i++) {
          await sync(biz);
          expect(
            (await queued(biz, '$biz-note'))?['status'],
            'failed',
            reason: 'pasada ${i + 1}: sigue esperando',
          );
        }
        expect(server.notes, isEmpty);

        server.notesError = null;
        await sync(biz);
        expect(server.notes, [_item], reason: 'la nota llegó');
        expect(await queued(biz, '$biz-note'), isNull);
      });
    }

    test('ítem que de verdad ya no existe (PGRST116): se da por resuelto, '
        'como antes', () async {
      const biz = 'missing-for-real';
      await enqueueNote(biz);
      server.notesError = const PostgrestException(
        message: 'JSON object requested, multiple (or no) rows returned',
        code: 'PGRST116',
        details: 'The result contains 0 rows',
      );
      await sync(biz);
      expect(await queued(biz, '$biz-note'), isNull);
    });

    test('tabla que falta en el servidor (PGRST205): no se da por resuelta',
        () async {
      const biz = 'schema-missing';
      await enqueueNote(biz);
      server.notesError = const PostgrestException(
        message: "Could not find the table 'public.order_items' in the "
            'schema cache',
        code: 'PGRST205',
        details: 'Not Found',
      );
      await sync(biz);
      expect((await queued(biz, '$biz-note'))?['status'], 'failed');
    });
  });

  test('cuenta sin red de una versión anterior (sin table_id): toma la mesa '
      'de otra operación de la misma cuenta', () async {
    const biz = 'sibling-table';
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-group',
        'type': 'edit_item_group',
        'origin': 'table',
        'order_id': _localOrder,
        'actions': [
          {
            'kind': 'details',
            'item_id': _item,
            'base_version': 3,
            'args': {'qty': 1, 'notes': 'sin hielo'},
          },
        ],
        'result_items': <Map<String, dynamic>>[],
        'removed_ids': <String>[],
      },
    );
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-add',
        'type': 'add_item',
        'origin': 'table',
        'table_id': 'mesa-eml14',
        'order_id': _localOrder,
        'item_id': 'tmp_1760200000001',
        'menu_item_id': 'corona',
        'qty': 1,
        'product_name': 'Corona',
        'product_price': 150,
      },
    );

    await sync(biz);

    expect(server.openedTables.first, 'mesa-eml14');
    expect(server.groups, [_remoteOrder]);
    expect(await queued(biz, '$biz-group'), isNull);
  });

  test('comanda que no salió hace horas: no se imprime sola, queda para '
      'decidir; «Sí salió» la confirma sin papel', () async {
    const biz = 'stale-round';
    await service.enqueueAction(
      businessId: biz,
      action: {
        'id': '$biz-round',
        'type': 'confirm_local_order',
        'origin': 'table',
        'order_id': _order,
        'table_name': 'EML14',
        'item_ids_by_area': {
          'COCINA': [_item],
        },
        'printed_areas': <String>[],
        'missing_areas': ['COCINA'],
        'area_results': <String, String>{},
        'queued_at': DateTime.now()
            .subtract(const Duration(hours: 3))
            .toIso8601String(),
      },
    );

    await sync(biz);

    final held = (await queued(biz, '$biz-round'))!;
    expect(held['status'], 'dead');
    expect(held['kitchen_uncertain'], isTrue);
    expect(held['uncertain_areas'], ['COCINA']);
    expect(held['last_error'], contains('no se imprime sola'));
    expect(server.confirmed, isEmpty);

    expect(
      await service.resolveUncertainKitchenRound(
        businessId: biz,
        roundId: '$biz-round',
        printed: true,
      ),
      isTrue,
    );
    await sync(biz);
    expect(server.confirmed, [
      [_item],
    ]);
    expect(await queued(biz, '$biz-round'), isNull);
  });

  group('Descartar cuenta', () {
    Future<void> enqueue(String biz, Map<String, dynamic> action) =>
        service.enqueueAction(businessId: biz, action: action);

    test('cuenta trabada para siempre: sale entera con su cobro, '
        'respaldada; la caja y las demás cuentas se quedan', () async {
      const biz = 'discard-stuck';
      await enqueue(biz, {
        'type': 'add_item',
        'origin': 'table',
        'order_id': _localOrder,
        'menu_item_id': 'presidente',
        'qty': 1,
        'status': 'dead',
        'attempts': 25,
        'last_error':
            'No se pudo resolver la mesa para sincronizar la orden local',
      });
      await enqueue(biz, {
        'type': 'confirm_local_order',
        'order_id': _localOrder,
        'table_name': 'EML14',
        'item_ids_by_area': {
          'BAR': ['tmp_1'],
        },
      });
      await enqueue(biz, {
        'type': 'process_payment',
        'order_id': _localOrder,
        'amount': 500,
      });
      await enqueue(biz, {
        'type': 'cash_transaction',
        'order_id': _localOrder,
        'amount': 20,
        'kind': 'out',
      });
      await enqueue(biz, {
        'type': 'add_item',
        'order_id': 'local-order-otra',
        'menu_item_id': 'corona',
        'qty': 1,
      });

      expect(
        await service.discardStuckAccount(
          businessId: biz,
          orderId: 'local-order-otra',
        ),
        0,
        reason: 'esa cuenta no está trabada',
      );

      final discarded = await service.discardStuckAccount(
        businessId: biz,
        orderId: _localOrder,
        discardedBy: 'Dueño',
      );

      expect(discarded, 3);
      expect(
        (await service.unsettledActions(
          biz,
        )).map((a) => '${a['type']}:${a['order_id']}'),
        unorderedEquals([
          'cash_transaction:$_localOrder',
          'add_item:local-order-otra',
        ]),
      );
      final backup = await service.discardedActionsBackup(biz);
      expect(
        backup.map((a) => a['type']),
        unorderedEquals([
          'add_item',
          'confirm_local_order',
          'process_payment',
        ]),
      );
      expect(
        backup.firstWhere((a) => a['type'] == 'process_payment')['amount'],
        500,
      );
      expect(backup.every((a) => a['discarded_by'] == 'Dueño'), isTrue);
    });

    test('un cobro «Por decidir» no es una cuenta trabada: se resuelve con '
        '«Resolver»', () async {
      const biz = 'discard-pending-decision';
      final pending = {
        'type': 'process_payment',
        'order_id': _order,
        'amount': 395.01,
        'status': 'dead',
        'payment_resolution': 'cash_session_closed',
      };
      await enqueue(biz, pending);

      expect(OfflinePosService.isStuckAccountAction(pending), isFalse);
      expect(
        await service.discardStuckAccount(businessId: biz, orderId: _order),
        0,
      );
      expect(await service.unsettledActions(biz), hasLength(1));
    });
  });

  test('cobro de una caja ya cerrada: además de registrarlo en la caja '
      'abierta, se puede dejar constancia', () {
    expect(OfflinePaymentResolution.allowedFor('cash_session_closed'), [
      OfflinePaymentResolution.postToOpenSession,
      OfflinePaymentResolution.acknowledge,
    ]);
  });

  // Revisión 20-oct.
  test('una acción que siempre excede el tiempo del servidor (57014) pasa a '
      '«Sin resolver» a los 20 intentos seguidos', () async {
    const biz = 'statement-timeouts';
    await enqueueNote(biz);
    server.notesError = const PostgrestException(
      message: 'canceling statement due to statement timeout',
      code: '57014',
    );
    for (var i = 0; i < OfflinePosService.maxStatementTimeouts - 1; i++) {
      await sync(biz);
      expect((await queued(biz, '$biz-note'))?['status'], 'failed');
    }
    await sync(biz);
    expect((await queued(biz, '$biz-note'))?['status'], 'dead');
  });

  test('«Limpiar cola» quita el respaldo de mesa de una cuenta sin red que '
      'se quedó sin nada por subir (no queda fantasma en el salón)', () async {
    const biz = 'clear-phantom';
    final draft = await service.createLocalDraft(
      businessId: biz,
      origin: 'table',
      tableId: 'mesa-fantasma',
    );
    await service.enqueueAction(
      businessId: biz,
      action: {
        'type': 'add_item',
        'origin': 'table',
        'table_id': 'mesa-fantasma',
        'order_id': draft.order!.id,
        'menu_item_id': 'corona',
        'qty': 1,
      },
    );
    expect(await service.listPendingTableDrafts(biz), hasLength(1));

    expect(await service.clearPendingActions(biz), 1);

    expect(await service.listPendingTableDrafts(biz), isEmpty);
  });

  test('«Descartar cuenta» muestra antes también los cobros guardados con el '
      'id del servidor', () async {
    const biz = 'discard-preview-mapped';
    final storage = await StorageService.getInstance();
    await storage.writeJson('offline_order_map_$biz', {
      _localOrder: _remoteOrder,
    });
    await service.enqueueAction(
      businessId: biz,
      action: {
        'type': 'add_item',
        'order_id': _localOrder,
        'menu_item_id': 'presidente',
        'qty': 1,
        'status': 'dead',
        'last_error': 'No se pudo resolver la mesa',
      },
    );
    await service.enqueueAction(
      businessId: biz,
      action: {
        'type': 'process_payment',
        'order_id': _remoteOrder,
        'amount': 500,
      },
    );

    final preview = await service.stuckAccountPreview(
      businessId: biz,
      orderId: _localOrder,
    );

    expect(
      preview.map((a) => a['type']),
      unorderedEquals(['add_item', 'process_payment']),
    );
  });
}

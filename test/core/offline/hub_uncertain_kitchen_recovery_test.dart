// Una ronda nueva puede llegar al Hub con parte del papel entregada y parte
// incierta. La decisión manual se aplica por el uplink del Hub, que conoce la
// orden de la caja cliente; nunca por el replay local de la cuarentena.
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/offline/hub/hub_config.dart';
import 'package:mangopos/core/offline/hub/hub_state_db.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/offline/pending_kitchen_prints.dart';
import 'package:mangopos/core/offline/storage/offline_queue_db.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _serverOrder = '0c000000-0000-4000-8000-000000000001';
const _hotItem = '5c000000-0000-4000-8000-000000000001';
const _barItem = '5c000000-0000-4000-8000-000000000002';

class _KitchenServer extends SalesRepository {
  _KitchenServer(super.client);

  final confirmations = <({String order, List<String> items})>[];
  final inKitchen = <String>{};

  @override
  Future<void> confirmItemsToKitchen(
    String orderId,
    List<String> itemIds,
  ) async {
    confirmations.add((order: orderId, items: List.of(itemIds)));
    inKitchen.addAll(itemIds);
  }
}

class _KitchenPrints extends PrintingService {
  _KitchenPrints(super.client, this.server);

  final _KitchenServer server;
  final calls = <({String order, Set<String> items, Set<String> excluded})>[];

  @override
  Future<KitchenSendResult> sendOrderToKitchen({
    required String orderId,
    required String businessId,
    String? fallbackTableName,
    String? fallbackWaiterName,
    Set<String> excludeItemIds = const {},
    Set<String> excludeAreaCodes = const {},
    bool allowKitchenMerge = true,
    KitchenAreaPrinterChooser? choosePrinter,
    bool forceChoosePrinter = false,
    Set<String>? onlyItemIds,
    bool recordFailedAreas = true,
  }) async {
    final ids = onlyItemIds ?? <String>{};
    calls.add((
      order: orderId,
      items: Set.of(ids),
      excluded: Set.of(excludeAreaCodes),
    ));
    await server.confirmItemsToKitchen(orderId, ids.toList());
    return const KitchenSendResult(
      dispatchIds: {},
      directAreas: ['bar'],
      escalatedAreas: [],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secureStore = <String, String>{};
  final service = OfflinePosService();
  late OfflineQueueDb queueDb;
  late HubStateDb hubDb;
  late SupabaseClient client;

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
    queueDb = OfflineQueueDb.inMemory(NativeDatabase.memory());
    OfflineQueueDb.debugInstance = queueDb;
    hubDb = HubStateDb.inMemory(NativeDatabase.memory());
    HubStateDb.debugInstance = hubDb;
    client = SupabaseClient('http://localhost:54321', 'test');
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      httpClient: MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('/fn_hub_lease_acquire')
              ? '{"held":true,"device_id":"este-equipo"}'
              : '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  tearDownAll(() async {
    service.setHubUploader(null);
    await queueDb.close();
    await hubDb.close();
    await client.dispose();
    await Supabase.instance.dispose();
  });

  for (final paperDidPrint in [true, false]) {
    test('Hub: ${paperDidPrint ? 'sí salió confirma sin papel' : 'no salió imprime solo el área incierta'} '
        'y la decisión manual se completa una sola vez', () async {
      final biz = 'hub-uncertain-${paperDidPrint ? 'printed' : 'not-printed'}';
      final localOrder = 'local-order-caja-cliente-$biz';
      final roundId = 'round-$biz';
      final server = _KitchenServer(client);
      final printing = _KitchenPrints(client, server);
      service.setHubUploader(null);
      await HubConfigService().setDeviceRole(biz, HubDeviceRole.hub);
      await service.debugSaveOrderMapping(
        businessId: biz,
        localOrderId: localOrder,
        remoteOrderId: _serverOrder,
      );

      // Ronda real creada antes del papel: cocina imprimió, bar no confirmó.
      final claim = await service.beginLocalKitchenRound(
        businessId: biz,
        roundId: roundId,
        orderId: localOrder,
        origin: 'table',
        tableName: 'Mesa 9',
        itemIdsByArea: {
          'hot': [_hotItem],
          'bar': [_barItem],
        },
      );
      for (final area in ['hot', 'bar']) {
        expect(
          await service.recordLocalKitchenArea(
            businessId: biz,
            roundId: roundId,
            claimId: claim,
            areaCode: area,
            result: area == 'hot'
                ? OfflinePosService.kitchenAreaDelivered
                : OfflinePosService.kitchenAreaUncertain,
          ),
          isTrue,
        );
      }
      expect(
        await service.finishLocalKitchenRound(
          businessId: biz,
          roundId: roundId,
          claimId: claim,
        ),
        isTrue,
      );
      service.setHubUploader(service.appendToLocalHubOpLog);
      await service.flushPendingToHub(biz);
      service.setHubUploader(null);

      Future<OfflineQueueSyncResult> uplink() => service.syncHubOpLog(
        businessId: biz,
        salesRepository: server,
        printingService: printing,
        inventoryRepository: InventoryRepository(client),
        cashierRepository: CashierRepository(client),
      );
      Future<Map<String, dynamic>?> queuedRound() async =>
          (await service.unsettledActions(biz))
              .where((action) => action['id'] == roundId)
              .firstOrNull;

      await uplink();
      expect(server.inKitchen, {_hotItem});
      expect(printing.calls, isEmpty);
      final quarantined = (await queuedRound())!;
      expect(quarantined['status'], 'dead');
      expect(quarantined['quarantined_from'], 'hub_oplog');
      expect(quarantined['kitchen_uncertain'], isTrue);
      expect(quarantined['item_ids_by_area'], {
        'bar': [_barItem],
      }, reason: 'lo ya confirmado salió de la intención pendiente');
      expect(await service.pendingHubUplinkCount(biz), 1);

      final visible = await PendingKitchenPrints.instance.list(biz);
      expect(visible, hasLength(1));
      expect(visible.single.uncertain, isTrue);
      expect(
        await service.resolveUncertainKitchenRound(
          businessId: biz,
          roundId: roundId,
          printed: paperDidPrint,
        ),
        isTrue,
      );
      expect((await queuedRound())?['quarantined_from'], 'hub_oplog');

      // «Sincronizar ahora» de la cola local no toma la orden del cliente.
      await service.syncPendingActions(
        businessId: biz,
        salesRepository: server,
        printingService: printing,
        inventoryRepository: InventoryRepository(client),
        cashierRepository: CashierRepository(client),
        force: true,
      );
      expect(server.inKitchen, {_hotItem});
      expect(server.confirmations, hasLength(1));
      expect(printing.calls, isEmpty);

      await uplink();
      expect(server.inKitchen, {_hotItem, _barItem});
      expect(server.confirmations, hasLength(2));
      expect(server.confirmations.last.order, _serverOrder);
      expect(server.confirmations.last.items, [_barItem]);
      expect(printing.calls, hasLength(paperDidPrint ? 0 : 1));
      if (!paperDidPrint) {
        expect(printing.calls.single.order, _serverOrder);
        expect(printing.calls.single.items, {_barItem});
      }
      expect(await queuedRound(), isNull);
      expect(await service.pendingHubUplinkCount(biz), 0);
      expect(await PendingKitchenPrints.instance.list(biz), isEmpty);

      await uplink();
      expect(server.confirmations, hasLength(2));
      expect(printing.calls, hasLength(paperDidPrint ? 0 : 1));
      expect(
        await service.resolveUncertainKitchenRound(
          businessId: biz,
          roundId: roundId,
          printed: paperDidPrint,
        ),
        isFalse,
        reason: 'una decisión ya completada no revive la ronda',
      );
    });
  }
}

// Incidente 17-10 (regresión de 447bc06d/bf720ef8): el modal de una línea
// recién agregada se abría con su id temporal (`tmp_`) mientras el alta
// seguía en vuelo. Al guardar, el cambio se encolaba con ese id: en pantalla
// quedaban la línea real y la copia editada (DOBLE) y en la cola el cambio no
// tenía mapeo con qué subir, moría y frenaba la orden («no sincroniza»).
// Ahora la línea se edita por su id real; si el alta sigue en vuelo se
// espera (con tope) y, si no termina, no se encola nada y se avisa.

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/network/connectivity_service.dart';
import 'package:mangopos/core/offline/business_settings_offline_cache.dart';
import 'package:mangopos/core/offline/hub/hub_config.dart';
import 'package:mangopos/core/offline/hub/hub_mode_controller.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/offline/pos_lookup_offline_cache.dart';
import 'package:mangopos/core/offline/storage/offline_queue_db.dart';
import 'package:mangopos/data/models/order_edit.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/sales/state/sales_state.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _orderId = '0b000000-0000-4000-8000-000000000017';
const _arrozId = '3b000000-0000-4000-8000-0000000000aa';

class _Session extends SessionController {
  _Session(this.businessId);
  final String businessId;
  @override
  SessionState build() => SessionState(
    activeBusinessId: businessId,
    activeBusinessName: 'Moncion',
    userName: 'Cajera',
    permissions: {'ventas.orden.agregar_item', 'ventas.orden.editar_item'},
  );
}

class _Sales extends SalesViewModel {
  _Sales(this.initial);
  final CurrentOrderState initial;
  @override
  CurrentOrderState build() => initial;
}

class _CloudHub extends StateNotifier<TerminalMode>
    implements HubModeController {
  _CloudHub() : super(TerminalMode.cloud);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

OrderItem _serverItem(String id, String name, {String? notes}) => OrderItem(
  id: id,
  orderId: _orderId,
  productId: name.toLowerCase(),
  productName: name,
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

/// Servidor de la orden: el alta de cada producto puede quedar retenida en
/// su compuerta; el cambio de grupo aplica las notas por id (falla si el id
/// no existe, como la transacción real).
class _Server extends SalesRepository {
  _Server(super.client);

  final serverItems = <OrderItem>[_serverItem(_arrozId, 'Arroz')];
  final gates = <String, Completer<void>>{};
  final started = <String, Completer<void>>{};
  final idsByClientOp = <String, String>{};
  final groups = <List<Map<String, dynamic>>>[];

  Completer<void> gate(String key) => gates[key] = Completer<void>();
  Future<void> whenStarted(String key) =>
      (started[key] ??= Completer<void>()).future;

  @override
  Future<({String itemId, bool replayed, bool itemExists})>
  addItemFromMenuIdempotent({
    required String clientOpId,
    required String orderId,
    required String menuItemId,
    double quantity = 1,
    int checkPosition = 1,
    bool isTakeout = false,
    String? notes,
    String? createdByEmployeeId,
  }) async {
    final began = started[menuItemId] ??= Completer<void>();
    if (!began.isCompleted) began.complete();
    final wait = gates[menuItemId];
    if (wait != null) await wait.future;
    final replayed = idsByClientOp.containsKey(clientOpId);
    final id = idsByClientOp[clientOpId] ??=
        '3b000000-0000-4000-8000-${(serverItems.length + 1).toString().padLeft(12, '0')}';
    if (!replayed) serverItems.add(_serverItem(id, menuItemId));
    return (itemId: id, replayed: replayed, itemExists: true);
  }

  @override
  Future<void> setItemCreatedByEmployee({
    required String itemId,
    required String employeeId,
  }) async {}

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    for (final child in actions) {
      final index = serverItems.indexWhere((i) => i.id == child['item_id']);
      if (index < 0) {
        throw PostgrestException(
          message: 'La línea ${child['item_id']} no existe',
          code: 'P0001',
        );
      }
    }
    groups.add(actions);
    for (final child in actions) {
      final index = serverItems.indexWhere((i) => i.id == child['item_id']);
      final args = Map<String, dynamic>.from(child['args'] as Map);
      serverItems[index] = serverItems[index].copyWith(
        notes: args['notes']?.toString(),
      );
    }
    return const OrderEditResult(status: 'applied');
  }

  @override
  Future<
    ({
      Order? order,
      List<OrderItem> items,
      List<OrderCheck> checks,
      String? customerId,
      String? customerName,
      String? note,
    })
  >
  getOrderBundle(String orderId, {String? businessId}) async => (
    order: Order(
      id: orderId,
      sessionId: 'session-$orderId',
      status: 'open',
      subtotal: 0,
      discounts: 0,
      serviceFee: 0,
      tax: 0,
      total: 0,
      createdAt: DateTime(2026, 10, 17),
    ),
    items: List.of(serverItems),
    checks: const <OrderCheck>[],
    customerId: null,
    customerName: null,
    note: null,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OfflineQueueDb db;
  late SupabaseClient client;
  final secureStore = <String, String>{};
  final offline = OfflinePosService();
  final defaultBudget = SalesViewModel.kitchenSendAddWaitBudget;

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
            return null;
          },
        );
    db = OfflineQueueDb.inMemory(NativeDatabase.memory());
    OfflineQueueDb.debugInstance = db;
    client = SupabaseClient(
      'http://localhost:54321',
      'test-key',
      httpClient: MockClient(
        (request) async => throw TimeoutException('lectura sin respuesta'),
      ),
    );
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      httpClient: MockClient(
        (request) async => http.Response(
          request.method == 'GET' ? '[]' : 'null',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });

  setUp(() {
    offline.setHubUploader(null);
    ConnectivityService().simulateReconnect();
  });

  tearDown(() {
    SalesViewModel.kitchenSendAddWaitBudget = defaultBudget;
  });

  tearDownAll(() async {
    ConnectivityService().simulateDisconnect();
    await db.close();
    await client.dispose();
    await Supabase.instance.dispose();
  });

  Future<(ProviderContainer, SalesViewModel)> table(
    String biz,
    _Server server,
  ) async {
    await PosLookupOfflineCache().saveBusinessTaxes(biz, []);
    await BusinessSettingsOfflineCache().saveRow(businessId: biz, row: {});
    final c = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => _Session(biz)),
        currentOrderProvider.overrideWith(
          () => _Sales(
            CurrentOrderState(
              order: Order(
                id: _orderId,
                sessionId: 'session-$_orderId',
                status: 'open',
                subtotal: 100,
                discounts: 0,
                serviceFee: 0,
                tax: 0,
                total: 100,
                createdAt: DateTime(2026, 10, 17),
              ),
              origin: 'table',
              items: [_serverItem(_arrozId, 'Arroz')],
            ),
          ),
        ),
        hubModeProvider.overrideWith((ref) => _CloudHub()),
        salesRepositoryProvider.overrideWithValue(server),
        printingServiceProvider.overrideWithValue(PrintingService(client)),
      ],
    );
    addTearDown(c.dispose);
    return (c, c.read(currentOrderProvider.notifier));
  }

  List<OrderItem> polloRows(ProviderContainer c) => c
      .read(currentOrderProvider)
      .items
      .where((item) => item.productId == 'pollo')
      .toList();

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('modal abierto con la línea temporal y el alta ya terminó: una sola '
      'línea en pantalla y el cambio sube con el id real', () async {
    const biz = 'group-after-add';
    final server = _Server(client);
    final (c, vm) = await table(biz, server);
    final pollo = server.gate('pollo');

    final adding = vm.addItem(
      menuItemId: 'pollo',
      productName: 'Pollo',
      productPrice: 100,
    );
    await server.whenStarted('pollo');
    final captured = polloRows(c).single; // lo que ve el modal
    expect(captured.id, startsWith('tmp_'));

    pollo.complete();
    await adding;
    final realId = server.idsByClientOp.values.single;
    expect(polloRows(c).map((i) => i.id), [realId]);

    expect(
      await vm.saveItemGroup([captured], captured.copyWith(notes: 'sin sal')),
      isTrue,
    );
    expect(polloRows(c).map((i) => i.id), [realId], reason: 'no sale doble');
    expect(polloRows(c).single.notes, 'sin sal');

    await until(() => server.groups.isNotEmpty);
    expect(server.groups.single.single['item_id'], realId);
    await until(() => c.read(currentOrderProvider).syncStatus == null);
    await settle();
    expect(await offline.unsettledActions(biz), isEmpty, reason: 'subió');
    expect(polloRows(c), hasLength(1));
    expect(polloRows(c).single.notes, 'sin sal');
  });

  test('guardar mientras el alta sigue en vuelo: espera el alta y encola el '
      'cambio con el id real', () async {
    const biz = 'group-during-add';
    final server = _Server(client);
    final (c, vm) = await table(biz, server);
    final pollo = server.gate('pollo');

    final adding = vm.addItem(
      menuItemId: 'pollo',
      productName: 'Pollo',
      productPrice: 100,
    );
    await server.whenStarted('pollo');
    final captured = polloRows(c).single;

    final saving = vm.saveItemGroup([
      captured,
    ], captured.copyWith(notes: 'sin sal'));
    await settle();
    expect(
      await offline.unsettledActions(biz),
      isEmpty,
      reason: 'no se encola con el id temporal',
    );

    pollo.complete();
    await adding;
    expect(await saving, isTrue);
    final realId = server.idsByClientOp.values.single;
    await until(() => server.groups.isNotEmpty);
    expect(server.groups.single.single['item_id'], realId);
    await settle();
    expect(polloRows(c).map((i) => i.id), [realId]);
    expect(polloRows(c).single.notes, 'sin sal');
  });

  test('el alta tarda más que la espera: no encola nada y avisa que el '
      'producto todavía se está guardando', () async {
    const biz = 'group-add-too-slow';
    SalesViewModel.kitchenSendAddWaitBudget = const Duration(milliseconds: 30);
    final server = _Server(client);
    final (c, vm) = await table(biz, server);
    final pollo = server.gate('pollo');

    final adding = vm.addItem(
      menuItemId: 'pollo',
      productName: 'Pollo',
      productPrice: 100,
    );
    await server.whenStarted('pollo');
    final captured = polloRows(c).single;

    expect(
      await vm.saveItemGroup([captured], captured.copyWith(notes: 'sin sal')),
      isFalse,
    );
    expect(
      c.read(currentOrderProvider).error,
      contains('todavía se está guardando'),
    );
    expect(await offline.unsettledActions(biz), isEmpty);

    pollo.complete();
    await adding;
    expect(polloRows(c), hasLength(1));
    expect(server.groups, isEmpty);
  });
}

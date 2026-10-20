// 19-oct (mesas con cambios sin subir en 2.0.27): la pantalla mostraba
// «por enviar» una línea que ya había salido a cocina. El «+» le subía la
// cantidad en sitio: el servidor lo aceptaba (cobrado, sin comanda) y
// «Enviar» respondía «ya estaba en cocina»; solo desde el menú salía. Ahora,
// al SUMAR con red, se confirma el estado con el servidor: sobre una línea
// enviada lo sumado va en una línea nueva, que sí sale a cocina.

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

const _orderId = '0c000000-0000-4000-8000-000000000019';
const _polloId = '3c000000-0000-4000-8000-0000000000aa';

class _Session extends SessionController {
  _Session(this.businessId);
  final String businessId;
  @override
  SessionState build() => SessionState(
    activeBusinessId: businessId,
    activeBusinessName: 'Pai Campo',
    userName: 'Mesera',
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

OrderItem _pollo({String status = 'draft'}) => OrderItem(
  id: _polloId,
  orderId: _orderId,
  productId: 'pollo',
  productName: 'Pollo',
  quantity: 1,
  unitPrice: 100,
  subtotal: 100,
  discounts: 0,
  tax: 0,
  total: 100,
  isTakeout: false,
  status: status,
  createdAt: DateTime(2026, 10, 19),
);

/// El servidor dice en qué estado está cada línea y registra los cambios.
class _Server extends SalesRepository {
  _Server(super.client, {required this.liveStatus});

  final String liveStatus;
  final groups = <List<Map<String, dynamic>>>[];

  @override
  Future<Map<String, String>> fetchItemStatuses(
    String orderId,
    List<String> itemIds,
  ) async => {for (final id in itemIds) id: liveStatus};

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
  getOrderBundle(String orderId, {String? businessId}) =>
      Completer<
            ({
              Order? order,
              List<OrderItem> items,
              List<OrderCheck> checks,
              String? customerId,
              String? customerName,
              String? note,
            })
          >()
          .future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OfflineQueueDb db;
  late SupabaseClient client;
  final secureStore = <String, String>{};
  final offline = OfflinePosService();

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
                createdAt: DateTime(2026, 10, 19),
              ),
              origin: 'table',
              // La pantalla la muestra «por enviar».
              items: [_pollo()],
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

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  List<OrderItem> polloRows(ProviderContainer c) => c
      .read(currentOrderProvider)
      .items
      .where((item) => item.productId == 'pollo')
      .toList();

  test('«+» sobre una línea que en el servidor ya salió a cocina: la '
      'enviada se queda igual y lo sumado va en una línea nueva', () async {
    final server = _Server(client, liveStatus: 'pending');
    final (c, vm) = await table('sent-line-add', server);

    final ok = await vm.saveItemGroup([_pollo()], _pollo().copyWith(quantity: 2));

    expect(ok, isTrue);
    final rows = polloRows(c);
    expect(rows, hasLength(2));
    final sent = rows.firstWhere((r) => r.id == _polloId);
    final added = rows.firstWhere((r) => r.id != _polloId);
    expect(sent.status, 'pending', reason: 'se ve como enviada');
    expect(sent.quantity, 1);
    expect(added.status, 'draft', reason: 'la nueva sale con «Enviar»');
    expect(added.quantity, 1);

    await until(() => server.groups.isNotEmpty);
    final actions = server.groups.single;
    expect(
      actions.map((a) => '${a['kind']}:${(a['args'] as Map)['qty']}'),
      unorderedEquals(['details:1.0', 'add:1.0']),
    );
  });

  test('«+» sobre una línea que de verdad está por enviar: sube la cantidad '
      'en la misma línea, como siempre', () async {
    final server = _Server(client, liveStatus: 'draft');
    final (c, vm) = await table('draft-line-add', server);

    final ok = await vm.saveItemGroup([_pollo()], _pollo().copyWith(quantity: 2));

    expect(ok, isTrue);
    final rows = polloRows(c);
    expect(rows.single.quantity, 2);
    expect(rows.single.status, 'draft');

    await until(() => server.groups.isNotEmpty);
    expect(
      server.groups.single.map(
        (a) => '${a['kind']}:${(a['args'] as Map)['qty']}',
      ),
      ['details:2.0'],
    );
  });
}

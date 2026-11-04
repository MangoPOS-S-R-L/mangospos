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
  _Session(this.businessId, {this.extra = const {}});
  final String businessId;

  /// Permisos de más de la cuenta conectada (p. ej. eliminar lo enviado).
  final Set<String> extra;
  @override
  SessionState build() => SessionState(
    activeBusinessId: businessId,
    activeBusinessName: 'Pai Campo',
    userName: 'Mesera',
    permissions: {
      'ventas.orden.agregar_item',
      'ventas.orden.editar_item',
      ...extra,
    },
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

  /// Lo que lanza el servidor al aplicar el grupo (null = aplica).
  Object? failWith;

  /// D1: PIN que el servidor acepta como de supervisor.
  String supervisorPin = '1111';
  final approvals = <({List<String> itemIds, String pin})>[];

  /// Lo que lanza el servidor al pedir la aprobación (null = responde).
  Object? approvalError;

  @override
  Future<({String? token, String? approverName, String? errorCode})>
  issueRemovalApproval({
    required String orderId,
    required List<String> itemIds,
    required String approverPin,
  }) async {
    approvals.add((itemIds: itemIds, pin: approverPin));
    final error = approvalError;
    if (error != null) throw error;
    return approverPin == supervisorPin
        ? (token: 'aprobacion-1', approverName: 'Ana', errorCode: null)
        : (token: null, approverName: null, errorCode: 'APPROVAL_DENIED');
  }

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
    final error = failWith;
    if (error != null) throw error;
    groups.add(actions);
    return OrderEditResult(
      status: 'applied',
      versions: {for (final a in actions) a['item_id'].toString(): 7},
    );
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
    _Server server, {
    Set<String> accountPermissions = const {},
  }) async {
    await PosLookupOfflineCache().saveBusinessTaxes(biz, []);
    await BusinessSettingsOfflineCache().saveRow(businessId: biz, row: {});
    final c = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(
          () => _Session(biz, extra: accountPermissions),
        ),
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
      unorderedEquals(['details:1', 'add:1']),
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
    expect(rows.single.version, 7, reason: 'la versión que dio el servidor');

    await until(() => server.groups.isNotEmpty);
    expect(
      server.groups.single.map(
        (a) => '${a['kind']}:${(a['args'] as Map)['qty']}',
      ),
      ['details:2'],
    );
  });

  // 20-oct, MESA78: con red el cambio iba a la cola y un rechazo quedaba en
  // silencio, con la pantalla mostrándolo hecho y la cuenta trabada.
  test('con red, un cambio que el servidor rechaza se avisa al momento: no '
      'se encola ni cambia la pantalla', () async {
    final server = _Server(client, liveStatus: 'draft')
      ..failWith = const PostgrestException(
        message: 'PERMISSION_DENIED: ventas.orden.eliminar_item',
        code: '42501',
      );
    const biz = 'direct-rejected';
    final (c, vm) = await table(biz, server);

    final ok = await vm.saveItemGroup([_pollo()], _pollo().copyWith(quantity: 2));

    expect(ok, isFalse);
    expect(c.read(currentOrderProvider).error, isNotNull);
    expect(polloRows(c).single.quantity, 1, reason: 'la pantalla no cambia');
    expect(await offline.unsettledActions(biz), isEmpty);
  });

  test('con red que se cae en el camino: el cambio queda en la cola, como '
      'sin internet', () async {
    final server = _Server(client, liveStatus: 'draft')
      ..failWith = TimeoutException('sin respuesta');
    const biz = 'direct-network-drop';
    final (c, vm) = await table(biz, server);

    final ok = await vm.saveItemGroup([_pollo()], _pollo().copyWith(quantity: 2));

    expect(ok, isTrue);
    expect(polloRows(c).single.quantity, 2);
    expect(
      (await offline.unsettledActions(biz)).map((a) => a['type']),
      ['edit_item_group'],
    );
  });

  // D1 (20261020_0002): el PIN del supervisor autoriza en el servidor quitar
  // algo ya enviado. En el borrado viaja la aprobación, nunca el PIN.
  test('quitar algo ya enviado con el PIN del supervisor: el borrado lleva la '
      'aprobación que dio el servidor', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'removal-approved';
    final (c, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending');

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 0),
      reductionReason: 'Cliente cambió de opinión',
      removalApproverPin: '1111',
    );

    expect(ok, isTrue);
    expect(server.approvals.single.itemIds, [_polloId]);
    await until(() => server.groups.isNotEmpty);
    final delete = server.groups.single.single;
    expect(delete['kind'], 'delete');
    expect((delete['args'] as Map)['approval_token'], 'aprobacion-1');
    expect(delete.toString(), isNot(contains('1111')), reason: 'sin el PIN');
    expect(polloRows(c), isEmpty);
  });

  test('PIN que el servidor no acepta: se avisa y no se quita nada', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'removal-denied';
    final (c, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending');

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 0),
      removalApproverPin: '2222',
    );

    expect(ok, isFalse);
    expect(c.read(currentOrderProvider).error, contains('supervisor'));
    expect(server.groups, isEmpty);
    expect(await offline.unsettledActions(biz), isEmpty);
  });

  test('sin PIN (la cuenta tiene el permiso): no se pide aprobación', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'removal-own-permission';
    final (_, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending');

    expect(await vm.saveItemGroup([sent], sent.copyWith(quantity: 0)), isTrue);
    expect(server.approvals, isEmpty);
    await until(() => server.groups.isNotEmpty);
    expect(server.groups.single.single.containsKey('args'), isFalse);
  });

  // 20261020_0004: bajar la cantidad de algo enviado con el PIN también pide
  // la aprobación; el registro de retiros la toma y el historial dice quién
  // autorizó. No hace falta en los args.
  test('bajar la cantidad de algo enviado con PIN: se pide la aprobación de '
      'ese producto', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'reduction-approved';
    final (_, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending').copyWith(quantity: 3);

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 1),
      reductionReason: 'Cliente no quiso',
      removalApproverPin: '1111',
    );

    expect(ok, isTrue);
    expect(server.approvals.single.itemIds, [_polloId]);
    await until(() => server.groups.isNotEmpty);
    final details = server.groups.single.single;
    expect(details['kind'], 'details');
    expect((details['args'] as Map).containsKey('approval_token'), isFalse);
  });

  test('bajar la cantidad con un PIN que el servidor no acepta: la reducción '
      'sigue (como antes), solo queda sin aprobador', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'reduction-denied';
    final (_, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending').copyWith(quantity: 3);

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 1),
      reductionReason: 'Cliente no quiso',
      removalApproverPin: '2222',
    );

    expect(ok, isTrue);
    expect(server.approvals, hasLength(1));
    await until(() => server.groups.isNotEmpty);
    expect(server.groups.single.single['kind'], 'details');
  });
  // 31-oct (TE0117): sin la aprobación del servidor, un retiro de lo enviado
  // con una cuenta sin el permiso se encolaba, el servidor lo rechazaba en
  // silencio y la línea volvía a la cuenta. Ahora se avisa y no se manda.
  test('sin red, cuenta sin permiso y PIN de supervisor: se avisa y no se '
      'encola el retiro', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'removal-offline-no-permission';
    final (c, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending');
    ConnectivityService().simulateDisconnect();

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 0),
      reductionReason: 'Error de digitación',
      removalApproverPin: '1111',
    );

    expect(ok, isFalse);
    expect(c.read(currentOrderProvider).error, contains('Sin conexión'));
    expect(server.approvals, isEmpty);
    expect(await offline.unsettledActions(biz), isEmpty);
    expect(polloRows(c), hasLength(1), reason: 'la línea sigue en la cuenta');
  });

  test('el servidor no responde la aprobación: se avisa y no se quita',
      () async {
    final server = _Server(client, liveStatus: 'pending')
      ..approvalError = TimeoutException('aprobación sin respuesta');
    const biz = 'removal-approval-timeout';
    final (c, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending');

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 0),
      removalApproverPin: '1111',
    );

    expect(ok, isFalse);
    expect(c.read(currentOrderProvider).error, contains('no respondió'));
    expect(server.groups, isEmpty);
    expect(await offline.unsettledActions(biz), isEmpty);
  });

  test('sin red, pero la cuenta tiene el permiso: el retiro se encola como '
      'antes (el servidor lo acepta sin aprobación)', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'removal-offline-with-permission';
    final (c, vm) = await table(
      biz,
      server,
      accountPermissions: {'ventas.orden.eliminar_item'},
    );
    final sent = _pollo(status: 'pending');
    ConnectivityService().simulateDisconnect();

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 0),
      removalApproverPin: '1111',
    );

    expect(ok, isTrue);
    expect(c.read(currentOrderProvider).error, isNull);
    expect(
      (await offline.unsettledActions(biz)).map((a) => a['type']),
      ['edit_item_group'],
    );
  });

  test('sin red, bajar la cantidad con PIN sigue igual (el servidor no lo '
      'frena)', () async {
    final server = _Server(client, liveStatus: 'pending');
    const biz = 'reduction-offline';
    final (_, vm) = await table(biz, server);
    final sent = _pollo(status: 'pending').copyWith(quantity: 3);
    ConnectivityService().simulateDisconnect();

    final ok = await vm.saveItemGroup(
      [sent],
      sent.copyWith(quantity: 1),
      reductionReason: 'Cliente no quiso',
      removalApproverPin: '1111',
    );

    expect(ok, isTrue);
    expect(
      (await offline.unsettledActions(biz)).map((a) => a['type']),
      ['edit_item_group'],
    );
  });
}


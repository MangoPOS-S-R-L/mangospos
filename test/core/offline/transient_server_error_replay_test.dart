// Incidente 17-10 («el botón de sincronizar no sincroniza nada»): un 502/503
// del proxy, PostgREST recargando su caché (PGRST002) o un statement_timeout
// contaban como error lógico. Tras 8 intentos la acción pasaba a dead-letter
// y frenaba todo lo siguiente de su orden (confirmaciones de cocina, cobros).
// Ahora esos fallos son pasajeros: no gastan intentos ni matan la acción.
// Los errores lógicos (constraint, P0001 de negocio, 42501) siguen igual.

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/offline/storage/offline_queue_db.dart';
import 'package:mangopos/data/models/order_edit.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _order = '0f000000-0000-4000-8000-000000000001';
const _item = '0f000000-0000-4000-8000-0000000000a1';

/// Servidor del cambio de grupo: lanza lo que diga [failWith] mientras no
/// sea null; si no, aplica.
class _Server extends SalesRepository {
  _Server(super.client);

  Object? failWith;
  int calls = 0;

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    calls++;
    final error = failWith;
    if (error != null) throw error;
    return const OrderEditResult(status: 'applied');
  }
}

/// Falla solo para [failOrder] (una consulta lenta de esa cuenta); las demás
/// cuentas aplican.
class _SlowOrderServer extends SalesRepository {
  _SlowOrderServer(
    super.client, {
    required this.failOrder,
    required this.error,
  });

  final String failOrder;
  final Object error;
  final applied = <String>[];

  @override
  Future<OrderEditResult> applyItemGroup({
    required String orderId,
    required String opId,
    required List<Map<String, dynamic>> actions,
    bool force = false,
  }) async {
    if (orderId == failOrder) throw error;
    applied.add(orderId);
    return const OrderEditResult(status: 'applied');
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

  // Forzada: salta el backoff para hacer muchos intentos seguidos. El estado
  // que deja cada pasada (failed / dead) es la decisión del replay.
  Future<void> sync(String biz) => service.syncPendingActions(
    businessId: biz,
    salesRepository: server,
    printingService: PrintingService(client),
    inventoryRepository: InventoryRepository(client),
    cashierRepository: CashierRepository(client),
    force: true,
  );

  Future<void> enqueueGroup(String biz) => service.enqueueAction(
    businessId: biz,
    action: {
      'id': '$biz-group',
      'type': 'edit_item_group',
      'order_id': _order,
      'actions': [
        {
          'kind': 'details',
          'item_id': _item,
          'base_version': 3,
          'args': {'qty': 1, 'notes': 'sin cebolla'},
        },
      ],
      'result_items': <Map<String, dynamic>>[],
      'removed_ids': <String>[],
    },
  );

  Future<Map<String, dynamic>?> group(String biz) async {
    for (final action in await service.unsettledActions(biz)) {
      if (action['id'] == '$biz-group') return action;
    }
    return null;
  }

  final transient = <String, Object>{
    '503 del proxy (HTML)': const PostgrestException(
      message: '<html><body><h1>503 Service Temporarily Unavailable</h1>',
      code: '503',
      details: 'Service Unavailable',
    ),
    '502 Bad Gateway': const PostgrestException(
      message: '<html>Bad Gateway</html>',
      code: '502',
      details: 'Bad Gateway',
    ),
    '504 Gateway Timeout': const PostgrestException(
      message: 'upstream request timeout',
      code: '504',
      details: 'Gateway Timeout',
    ),
    'PGRST002 (caché de esquema)': const PostgrestException(
      message: 'Could not query the database for the schema cache. Retrying.',
      code: 'PGRST002',
    ),
    'PGRST003 (pool agotado)': const PostgrestException(
      message: 'Timed out acquiring connection from connection pool.',
      code: 'PGRST003',
    ),
    '57014 statement_timeout': const PostgrestException(
      message: 'canceling statement due to statement timeout',
      code: '57014',
    ),
    for (final (code, message) in const [
      ('40001', 'could not serialize access due to concurrent update'),
      ('40P01', 'deadlock detected'),
      ('08000', 'connection exception'),
      ('08001', 'SQL client unable to establish SQL connection'),
      ('08003', 'connection does not exist'),
      ('08004', 'SQL server rejected establishment of SQL connection'),
      ('08006', 'connection failure'),
      ('53300', 'too many connections'),
    ])
      '$code recuperable de PostgreSQL': PostgrestException(
        message: message,
        code: code,
      ),
    '40001 envuelto por un repositorio': Exception(
      'No se pudo aplicar el cambio: PostgrestException(message: '
      'could not serialize access due to concurrent update, '
      'code: 40001, details: null, hint: null)',
    ),
    '40P01 envuelto por un repositorio': Exception(
      'No se pudo aplicar el cambio: PostgrestException(message: '
      'deadlock detected, code: 40P01, details: null, hint: null)',
    ),
    '429 límite de peticiones': const PostgrestException(
      message: '{"message":"API rate limit exceeded"}',
      code: '429',
      details: 'Too Many Requests',
    ),
    '503 envuelto por un repositorio': Exception(
      'No se pudo aplicar el cambio: PostgrestException(message: <html>, '
      'code: 503, details: Service Unavailable, hint: null)',
    ),
    'refresco de sesión sin servidor': Exception(
      'AuthRetryableFetchException(message: <html>502 Bad Gateway</html>, '
      'statusCode: 502)',
    ),
  };

  for (final MapEntry(key: name, value: error) in transient.entries) {
    test('$name: no gasta intentos ni pasa a dead-letter; al volver el '
        'servidor, sube', () async {
      final biz = 'transient-${name.hashCode}';
      await enqueueGroup(biz);
      server.failWith = error;
      for (var i = 0; i < OfflinePosService.maxAttempts + 3; i++) {
        await sync(biz);
        final held = await group(biz);
        expect(held?['status'], 'failed', reason: 'pasada ${i + 1}');
      }
      final held = (await group(biz))!;
      expect(held['transient_attempts'], OfflinePosService.maxAttempts + 3);

      server.failWith = null;
      await sync(biz);
      expect(await group(biz), isNull, reason: 'subió');
    });
  }

  for (final (code, message) in const [
    ('57014', 'canceling statement due to statement timeout'),
    ('40001', 'could not serialize access due to concurrent update'),
    ('40P01', 'deadlock detected'),
  ]) {
    test('$code de UNA cuenta no corta la pasada: las demás '
        'cuentas suben igual', () async {
      final biz = 'slow-one-order-$code';
      const otherOrder = '0f000000-0000-4000-8000-000000000002';
      final slow = _SlowOrderServer(
        client,
        failOrder: _order,
        error: PostgrestException(
          message: message,
          code: code,
        ),
      );
      await enqueueGroup(biz);
      await service.enqueueAction(
        businessId: biz,
        action: {
          'id': '$biz-other',
          'type': 'edit_item_group',
          'order_id': otherOrder,
          'actions': [
            {
              'kind': 'details',
              'item_id': '0f000000-0000-4000-8000-0000000000b2',
              'base_version': 1,
              'args': {'qty': 1, 'notes': 'sin hielo'},
            },
          ],
          'result_items': <Map<String, dynamic>>[],
          'removed_ids': <String>[],
        },
      );

      await service.syncPendingActions(
        businessId: biz,
        salesRepository: slow,
        printingService: PrintingService(client),
        inventoryRepository: InventoryRepository(client),
        cashierRepository: CashierRepository(client),
        force: true,
      );

      expect(slow.applied, [otherOrder], reason: 'la otra cuenta subió');
      final held = (await group(biz))!;
      expect(held['status'], 'failed', reason: 'la lenta sigue viva');
      expect(held['transient_attempts'], 1);
    });
  }

  test('tras una racha de 503, un error lógico no la mata de una: los '
      'intentos pasajeros no cuentan para el tope', () async {
    const biz = 'transient-then-logical';
    await enqueueGroup(biz);
    server.failWith = transient['503 del proxy (HTML)'];
    for (var i = 0; i < OfflinePosService.maxAttempts; i++) {
      await sync(biz);
    }
    server.failWith = const PostgrestException(
      message: 'La línea ya fue cobrada',
      code: 'P0001',
    );
    await sync(biz);
    expect((await group(biz))?['status'], 'failed');
  });

  for (final (name, error) in [
    (
      'P0001 de negocio',
      const PostgrestException(
        message: 'La cuenta está cerrada',
        code: 'P0001',
      ),
    ),
    (
      '42501 sin permiso',
      const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
      ),
    ),
    (
      '23505 constraint',
      const PostgrestException(
        message: 'duplicate key value violates unique constraint',
        code: '23505',
      ),
    ),
  ]) {
    test(
      '$name sigue siendo lógico: dead-letter al agotar los intentos',
      () async {
        final biz = 'logical-${name.hashCode}';
        await enqueueGroup(biz);
        server.failWith = error;
        for (var i = 0; i < OfflinePosService.maxAttempts - 1; i++) {
          await sync(biz);
          expect((await group(biz))?['status'], 'failed');
        }
        await sync(biz);
        expect((await group(biz))?['status'], 'dead');
      },
    );
  }

  test('clasificador: pasajeros vs lógicos', () {
    for (final error in transient.values) {
      expect(
        OfflinePosService.isTransientReplayError(error),
        isTrue,
        reason: '$error',
      );
    }
    for (final error in <Object>[
      const PostgrestException(
        message: 'La cuenta está cerrada',
        code: 'P0001',
      ),
      const PostgrestException(message: 'permission denied', code: '42501'),
      // Columna inexistente: también dice «schema cache», pero es lógico.
      const PostgrestException(
        message:
            "Could not find the 'foo' column of 'orders' in the schema "
            'cache',
        code: 'PGRST204',
      ),
      const PostgrestException(message: 'Internal Server Error', code: '500'),
      // Un uuid que contiene 57014 / 503 no es un código.
      StateError('item a5701400-503a-4000-8000-000000000001 no encontrado'),
    ]) {
      expect(
        OfflinePosService.isTransientReplayError(error),
        isFalse,
        reason: '$error',
      );
    }
  });
}

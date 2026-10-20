// test/core/printing/expired_print_jobs_provider_test.dart
//
// Comandas que la cola dio por VENCIDAS (no salen tarde) solo se veían en
// Salud de impresión, pantalla a la que el cajero no entra: la mesa esperaba
// un plato que la cocina nunca recibió. Ahora el badge de impresoras del
// encabezado y el aviso de la Pre-Cuenta las muestran, sin snackbars.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/printing/cloud_print_queue_worker.dart';
import 'package:mangopos/core/printing/expired_print_jobs_provider.dart';
import 'package:mangopos/data/repositories/printing_repository.dart';
import 'package:mangopos/presentation/printing/widgets/expired_print_jobs_section.dart';
import 'package:mangopos/presentation/settings/more settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _orderId = '54f92ea5-0a85-4b6e-b494-95222b817f74';
const _printerId = '7f141e8f-92f1-4f40-9e28-a17d00a424f2';

Map<String, dynamic> _expiredRow({
  String id = 'job-1',
  String kind = 'kitchen_order',
  String status = 'failed',
  String? error,
  String? key,
}) => {
  'id': id,
  'kind': kind,
  'area_code': 'COCINA',
  'status': status,
  'error':
      error ?? '$kPrintJobExpiredReason (12 min en la cola; máximo 10 min)',
  'created_at': '2026-10-20T00:31:00Z',
  'idempotency_key':
      key ?? 'kitchen-$_orderId-COCINA-$_printerId-round-0123456789ab',
  'printer_id': _printerId,
  'printers': {'name': 'Cocina caliente'},
};

class _FakeRepo extends PrintingRepository {
  _FakeRepo(super.client, {this.rows = const []});

  List<Map<String, dynamic>> rows;
  final retried = <String>[];
  final cancelled = <String>[];
  int queries = 0;
  Object? failWith;

  @override
  Future<List<Map<String, dynamic>>> getRecentExpiredPrintJobs(
    String businessId, {
    required String errorPrefix,
    Duration window = const Duration(hours: 3),
    int limit = 30,
  }) async {
    queries++;
    expect(errorPrefix, kPrintJobExpiredReason);
    if (failWith != null) throw failWith!;
    return rows;
  }

  @override
  Future<void> retryJob(String jobId) async => retried.add(jobId);

  @override
  Future<void> cancelJob(String jobId) async => cancelled.add(jobId);
}

class _Session extends SessionController {
  _Session(this.permissions);
  final Set<String> permissions;

  @override
  SessionState build() =>
      SessionState(activeBusinessId: 'biz', permissions: permissions);
}

// Sin auto-refresh: GoTrue arma timers que un testWidgets reporta como
// pendientes.
SupabaseClient _client() => SupabaseClient(
  'http://localhost:54321',
  'test-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
  httpClient: MockClient(
    (request) async => http.Response(
      '[]',
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    ),
  ),
);

void main() {
  group('kitchenOrderIdFromIdempotencyKey', () {
    test('lee la orden de la clave de la comanda (con y sin ronda)', () {
      expect(
        kitchenOrderIdFromIdempotencyKey(
          'kitchen-$_orderId-COCINA-$_printerId-round-0123456789ab',
        ),
        _orderId,
      );
      expect(
        kitchenOrderIdFromIdempotencyKey('kitchen-$_orderId-BAR-$_printerId'),
        _orderId,
      );
    });

    test('cualquier otra forma no adivina una orden', () {
      for (final key in [
        null,
        '',
        'precheck-$_orderId',
        'kitchen-',
        'kitchen-no-es-un-uuid-pero-tiene-36-caracteres-x',
        'kitchen-${_orderId}X-COCINA',
      ]) {
        expect(kitchenOrderIdFromIdempotencyKey(key), isNull, reason: key);
      }
    });
  });

  group('parseExpiredPrintJobs', () {
    test('arma el aviso con destino, hora y orden', () {
      final jobs = parseExpiredPrintJobs([_expiredRow()]);
      expect(jobs, hasLength(1));
      final job = jobs.single;
      expect(job.id, 'job-1');
      expect(job.isKitchenOrder, isTrue);
      expect(job.kindLabel, 'Comanda');
      expect(job.areaCode, 'COCINA');
      expect(job.printerName, 'Cocina caliente');
      expect(job.orderId, _orderId);
      expect(job.createdAt, DateTime.utc(2026, 10, 20, 0, 31));
    });

    test('solo cuenta lo vencido que sigue sin atender', () {
      final jobs = parseExpiredPrintJobs([
        _expiredRow(id: 'vencida'),
        // Alguien ya tocó «Reintentar» o «Descartar».
        _expiredRow(id: 'reintentada', status: 'pending'),
        _expiredRow(id: 'descartada', status: 'cancelled'),
        // Falló por otra causa (incierta): tiene su propio flujo.
        _expiredRow(
          id: 'incierta',
          error: '$kPrintDeliveryUncertainTag sin confirmar',
        ),
        'basura',
      ]);
      expect(jobs.map((j) => j.id), ['vencida']);
    });
  });

  group('getRecentExpiredPrintJobs', () {
    test('pide los failed con el motivo de vencida del negocio', () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'http://localhost:54321',
        'test-key',
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      await PrintingRepository(
        client,
      ).getRecentExpiredPrintJobs('biz', errorPrefix: kPrintJobExpiredReason);

      final query = Uri.decodeQueryComponent(requests.single.url.query);
      expect(requests.single.url.path, endsWith('/print_jobs'));
      expect(query, contains('business_id=eq.biz'));
      expect(query, contains('status=eq.failed'));
      expect(query, contains('error=like.$kPrintJobExpiredReason%'));
      expect(query, contains('created_at=gte.'));
      expect(query, contains('idempotency_key'));
    });
  });

  group('expiredPrintJobsProvider', () {
    test('si la consulta falla no lanza: emite lo último conocido', () async {
      final client = _client();
      addTearDown(client.dispose);
      final repo = _FakeRepo(client, rows: [_expiredRow()])
        ..failWith = Exception('sin red');
      final container = ProviderContainer(
        overrides: [printingPrintersRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final sub = container.listen(expiredPrintJobsProvider('biz'), (_, _) {});
      addTearDown(sub.close);
      expect(
        await container.read(expiredPrintJobsProvider('biz').future),
        isEmpty,
      );
    });

    test('emite los vencidos del negocio', () async {
      final client = _client();
      addTearDown(client.dispose);
      final repo = _FakeRepo(client, rows: [_expiredRow()]);
      final container = ProviderContainer(
        overrides: [printingPrintersRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(expiredPrintJobsProvider('biz'), (_, _) {});
      addTearDown(sub.close);
      final jobs = await container.read(expiredPrintJobsProvider('biz').future);
      expect(jobs.map((j) => j.id), ['job-1']);
      expect(repo.queries, 1);
    });

    test('sin negocio no consulta', () async {
      final client = _client();
      addTearDown(client.dispose);
      final repo = _FakeRepo(client, rows: [_expiredRow()]);
      final container = ProviderContainer(
        overrides: [printingPrintersRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final sub = container.listen(expiredPrintJobsProvider(''), (_, _) {});
      addTearDown(sub.close);
      expect(
        await container.read(expiredPrintJobsProvider('').future),
        isEmpty,
      );
      expect(repo.queries, 0);
    });
  });

  group('ExpiredPrintJobsSection', () {
    late SupabaseClient client;
    setUpAll(() => client = _client());
    tearDownAll(() => client.dispose());

    Future<_FakeRepo> pump(
      WidgetTester tester, {
      required Set<String> permissions,
      List<Map<String, dynamic>> rows = const [],
    }) async {
      final repo = _FakeRepo(client, rows: rows);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(() => _Session(permissions)),
            printingPrintersRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ExpiredPrintJobsSection(businessId: 'biz')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return repo;
    }

    testWidgets('sin vencidos no ocupa lugar', (tester) async {
      await pump(tester, permissions: const {});
      expect(find.text('No se imprimieron'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('el cajero la ve aunque no pueda reintentarla', (tester) async {
      await pump(tester, permissions: const {}, rows: [_expiredRow()]);
      expect(find.text('No se imprimieron'), findsOneWidget);
      expect(find.text('Comanda · Cocina caliente'), findsOneWidget);
      expect(find.byTooltip('Reintentar'), findsNothing);
      expect(
        find.text('Un encargado puede reintentarlas o descartarlas.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('quien gestiona impresoras la reintenta o la descarta', (
      tester,
    ) async {
      final repo = await pump(
        tester,
        permissions: const {'settings.impresoras.gestionar'},
        rows: [_expiredRow()],
      );
      await tester.tap(find.byTooltip('Reintentar'));
      await tester.pump();
      expect(repo.retried, ['job-1']);

      repo.rows = [_expiredRow(id: 'job-2')];
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      await tester.tap(find.byTooltip('Descartar').first);
      await tester.pump();
      expect(repo.cancelled, isNotEmpty);
      // Deja correr el toast y desmonta (cancela el sondeo).
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}

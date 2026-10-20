// test/core/printing/cloud_print_queue_worker_test.dart
//
// «Impresiones repetidas solas» (17-oct): el drenador de `print_jobs` mandaba
// a 'retry' un ticket cuya entrega era INCIERTA (bytes ya enviados) y uno que
// SÍ imprimió pero no se pudo marcar → la misma comanda salía otra vez, con el
// pie original. Además no tenía edad máxima (37 comandas de Medio Tiempo
// esperando desde el día anterior habrían salido de golpe), ignoraba el
// backoff del servidor y drenaba el PRIMER negocio del usuario, no el activo.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/printing/cloud_print_queue_worker.dart';
import 'package:mangopos/data/repositories/printing_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('runClaimedCloudQueueJob', () {
    late List<String> calls;
    late String? uncertainReason;

    setUp(() {
      calls = [];
      uncertainReason = null;
    });

    Future<CloudQueueJobResult> run({
      required Future<void> Function() printJob,
      Future<void> Function()? markPrinted,
    }) {
      return runClaimedCloudQueueJob(
        jobId: 'job-1',
        printJob: printJob,
        markPrinted: markPrinted ?? () async => calls.add('printed'),
        markUncertain: (reason) async {
          calls.add('uncertain');
          uncertainReason = reason;
        },
        markFailed: (error) async {
          calls.add('failed');
          return 'retry';
        },
      );
    }

    test('entrega incierta es TERMINAL: nunca markFailed (= retry = otra '
        'copia)', () async {
      final result = await run(
        printJob: () async =>
            throw const PrintDeliveryUncertainException('socket reset'),
      );
      expect(result, CloudQueueJobResult.uncertain);
      expect(calls, ['uncertain']);
      expect(uncertainReason, startsWith(kPrintDeliveryUncertainTag));
    });

    test(
      'impreso pero markPrinted falla: se deja, NO se marca fallido',
      () async {
        final result = await run(
          printJob: () async {},
          markPrinted: () async {
            calls.add('printed');
            throw http.ClientException('timeout');
          },
        );
        expect(result, CloudQueueJobResult.printedButNotMarked);
        expect(calls, ['printed'], reason: 'sin markFailed tras imprimir');
      },
    );

    test('impreso y marcado', () async {
      final result = await run(printJob: () async {});
      expect(result, CloudQueueJobResult.printed);
      expect(calls, ['printed']);
    });

    test('RST post-flush cuenta como impreso, sin reintento', () async {
      final result = await run(
        printJob: () async => throw PrintLikelyDeliveredException('EPIPE'),
      );
      expect(result, CloudQueueJobResult.printed);
      expect(calls, ['printed']);
    });

    test('fallo ANTES de enviar bytes sí vuelve a la cola', () async {
      final result = await run(
        printJob: () async => throw http.ClientException('refused'),
      );
      expect(result, CloudQueueJobResult.failed);
      expect(calls, ['failed']);
    });
  });

  group('decideCloudQueueJob', () {
    final now = DateTime.utc(2026, 10, 17, 20, 0);
    Map<String, dynamic> row(
      String kind,
      Duration age, {
      DateTime? nextAttemptAt,
      DateTime? nextRetryAt,
      String status = 'pending',
    }) => {
      'id': 'job-1',
      'kind': kind,
      'status': status,
      'retry_count': 0,
      'created_at': now.subtract(age).toIso8601String(),
      'next_attempt_at': nextAttemptAt?.toIso8601String(),
      'next_retry_at': nextRetryAt?.toIso8601String(),
    };

    /// Lo que deja `PrintingRepository.retryJob` («Reintentar»): 'pending',
    /// retry_count 0, sin error ni last_error; el trigger mueve updated_at.
    Map<String, dynamic> manuallyRetried(Duration age, Duration sinceRetry) =>
        row('kitchen_order', age)
          ..['error'] = null
          ..['last_error'] = null
          ..['updated_at'] = now.subtract(sinceRetry).toIso8601String();

    test('comanda de más de 10 min: vencida, no se imprime tarde', () {
      expect(
        decideCloudQueueJob(
          row('kitchen_order', const Duration(minutes: 11)),
          now,
        ),
        CloudQueueJobDecision.expire,
      );
      expect(
        decideCloudQueueJob(
          row('kitchen_order', const Duration(hours: 20)),
          now,
        ),
        CloudQueueJobDecision.expire,
      );
      expect(
        decideCloudQueueJob(
          row('kitchen_order', const Duration(minutes: 9)),
          now,
        ),
        CloudQueueJobDecision.print,
      );
    });

    test('precuenta y demás: vencen a los 5 min', () {
      expect(
        decideCloudQueueJob(row('precheck', const Duration(minutes: 6)), now),
        CloudQueueJobDecision.expire,
      );
      expect(
        decideCloudQueueJob(row('other', const Duration(minutes: 4)), now),
        CloudQueueJobDecision.print,
      );
      expect(cloudQueueMaxAge(null), const Duration(minutes: 5));
    });

    test('respeta el reintento programado por el servidor', () {
      final later = now.add(const Duration(seconds: 30));
      final earlier = now.subtract(const Duration(seconds: 1));
      expect(
        decideCloudQueueJob(
          row(
            'kitchen_order',
            const Duration(minutes: 1),
            nextAttemptAt: later,
          ),
          now,
        ),
        CloudQueueJobDecision.waitForRetry,
      );
      expect(
        decideCloudQueueJob(
          row('kitchen_order', const Duration(minutes: 1), nextRetryAt: later),
          now,
        ),
        CloudQueueJobDecision.waitForRetry,
      );
      expect(
        decideCloudQueueJob(
          row(
            'kitchen_order',
            const Duration(minutes: 1),
            nextAttemptAt: earlier,
          ),
          now,
        ),
        CloudQueueJobDecision.print,
      );
    });

    test('vencida manda aunque tenga reintento programado', () {
      expect(
        decideCloudQueueJob(
          row(
            'kitchen_order',
            const Duration(minutes: 30),
            nextAttemptAt: now.add(const Duration(minutes: 1)),
          ),
          now,
        ),
        CloudQueueJobDecision.expire,
      );
    });

    test('sin created_at no se descarta', () {
      expect(
        decideCloudQueueJob({'id': 'job-1', 'kind': 'kitchen_order'}, now),
        CloudQueueJobDecision.print,
      );
    });

    // «Reintentar» en Salud de impresión pone el job en 'pending' sin tocar
    // created_at; el trigger le actualiza updated_at. Medida desde created_at,
    // la comanda vencida se volvía a vencer sin imprimirse nunca.
    test('reintento a mano de una comanda vieja: se imprime', () {
      final retried = manuallyRetried(
        const Duration(hours: 2),
        const Duration(seconds: 20),
      );
      expect(isManualCloudQueueRetry(retried), isTrue);
      expect(decideCloudQueueJob(retried, now), CloudQueueJobDecision.print);
    });

    test('comanda que nadie tocó desde que entró: vence igual', () {
      final created = now.subtract(const Duration(minutes: 40));
      final untouched = row('kitchen_order', const Duration(minutes: 40))
        ..['updated_at'] = created.toIso8601String();
      expect(decideCloudQueueJob(untouched, now), CloudQueueJobDecision.expire);
    });

    test('reintento a mano que tampoco salió en 10 min: vence otra vez', () {
      final retriedLongAgo = manuallyRetried(
        const Duration(hours: 2),
        const Duration(minutes: 11),
      );
      expect(
        decideCloudQueueJob(retriedLongAgo, now),
        CloudQueueJobDecision.expire,
      );
    });

    test('updated_at anterior a created_at (reloj raro): manda created_at', () {
      final odd = manuallyRetried(
        const Duration(minutes: 2),
        const Duration(hours: 3),
      );
      expect(cloudQueueAgeReference(odd), DateTime.parse(odd['created_at']));
      expect(decideCloudQueueJob(odd, now), CloudQueueJobDecision.print);
    });

    // El trigger trg_print_jobs_touch_updated_at mueve updated_at en CADA
    // claim, fallo y reclaim. Si eso reiniciara el reloj, una comanda trabada
    // que falla cada pocos segundos nunca vencería y saldría 20+ min tarde.
    group('los cambios automáticos NO reinician el reloj', () {
      test('fallo del worker (fn_mark_print_job_failed → retry + error)', () {
        final failed =
            row('kitchen_order', const Duration(minutes: 22), status: 'retry')
              ..['error'] = 'Connection refused'
              ..['updated_at'] = now
                  .subtract(const Duration(seconds: 5))
                  .toIso8601String();
        expect(isManualCloudQueueRetry(failed), isFalse);
        expect(
          cloudQueueAgeReference(failed),
          DateTime.parse(failed['created_at']),
        );
        expect(decideCloudQueueJob(failed, now), CloudQueueJobDecision.expire);
      });

      test('reclaim viejo / failover (pending con last_error)', () {
        for (final lastError in [
          ' [reclaimed: claim > 60s]',
          'Primary printer falló: timeout. Failover a backup.',
        ]) {
          final requeued = row('kitchen_order', const Duration(minutes: 15))
            ..['last_error'] = lastError
            ..['updated_at'] = now
                .subtract(const Duration(seconds: 3))
                .toIso8601String();
          expect(isManualCloudQueueRetry(requeued), isFalse);
          expect(
            decideCloudQueueJob(requeued, now),
            CloudQueueJobDecision.expire,
          );
        }
      });

      test('pending con reintentos acumulados no es un «Reintentar»', () {
        final retried = manuallyRetried(
          const Duration(minutes: 30),
          const Duration(seconds: 10),
        )..['retry_count'] = 2;
        expect(isManualCloudQueueRetry(retried), isFalse);
        expect(decideCloudQueueJob(retried, now), CloudQueueJobDecision.expire);
      });

      test('reintento a mano que vuelve a fallar: vence desde su creación', () {
        // Tras «Reintentar», el worker lo reclama y falla: queda 'retry' con
        // error. Ya no es un pedido nuevo; vuelve a Salud como vencido.
        final failedAgain =
            row('kitchen_order', const Duration(hours: 2), status: 'retry')
              ..['error'] = 'Connection refused'
              ..['updated_at'] = now
                  .subtract(const Duration(seconds: 15))
                  .toIso8601String();
        expect(
          decideCloudQueueJob(failedAgain, now),
          CloudQueueJobDecision.expire,
        );
      });
    });

    test('sin created_at ni «Reintentar»: no se descarta', () {
      final noDates = {
        'id': 'job-1',
        'kind': 'kitchen_order',
        'status': 'retry',
        'error': 'x',
        'updated_at': now.subtract(const Duration(hours: 1)).toIso8601String(),
      };
      expect(cloudQueueAgeReference(noDates), isNull);
      expect(decideCloudQueueJob(noDates, now), CloudQueueJobDecision.print);
    });
  });

  group('cloudQueueExpiredReason', () {
    final now = DateTime.utc(2026, 10, 17, 20, 0);

    test('empieza con el motivo de vencida y dice cuánto esperó', () {
      final reason = cloudQueueExpiredReason({
        'kind': 'kitchen_order',
        'status': 'pending',
        'created_at': now
            .subtract(const Duration(minutes: 12))
            .toIso8601String(),
      }, now);
      expect(reason, startsWith(kPrintJobExpiredReason));
      expect(reason, contains('12 min en la cola'));
      expect(reason, contains('máximo 10 min'));
      expect(reason, isNot(contains('último error')));
    });

    test('conserva el último error (recortado)', () {
      final reason = cloudQueueExpiredReason({
        'kind': 'precheck',
        'status': 'retry',
        'error': 'Connection refused ${'x' * 300}',
        'created_at': now
            .subtract(const Duration(minutes: 6))
            .toIso8601String(),
      }, now);
      expect(reason, startsWith(kPrintJobExpiredReason));
      expect(reason, contains('máximo 5 min'));
      expect(reason, contains('último error: Connection refused'));
      expect(reason.length, lessThan(kPrintJobExpiredReason.length + 260));
    });
  });

  group('resolveCloudQueueBusinessId', () {
    test('drena el negocio ACTIVO, no el primero del usuario', () async {
      var fallbackCalls = 0;
      final id = await resolveCloudQueueBusinessId(
        activeBusinessId: 'sucursal-activa',
        firstBusinessFallback: () async {
          fallbackCalls++;
          return 'primer-negocio';
        },
      );
      expect(id, 'sucursal-activa');
      expect(fallbackCalls, 0);
    });

    test('sin negocio activo cae al primero', () async {
      for (final active in [null, '', '  ']) {
        final id = await resolveCloudQueueBusinessId(
          activeBusinessId: active,
          firstBusinessFallback: () async => 'primer-negocio',
        );
        expect(id, 'primer-negocio');
      }
    });
  });

  group('markPrintJobTerminal', () {
    test('deja el job con la forma terminal del servidor y condicionado al '
        'estado', () async {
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

      await markPrintJobTerminal(
        client,
        jobId: 'job-1',
        reason: '$kPrintDeliveryUncertainTag sin confirmar',
        fromStatuses: const ['in_progress'],
      );

      final patch = requests.single;
      expect(patch.method, 'PATCH');
      expect(patch.url.path, endsWith('/print_jobs'));
      final query = Uri.decodeComponent(patch.url.query);
      expect(query, contains('id=eq.job-1'));
      expect(query, contains('status=in.("in_progress")'));
      final body = jsonDecode(patch.body) as Map<String, dynamic>;
      // 'failed' + retry_count 5: fuera de este worker (pending/retry) y del
      // agente (fn_claim_next_print_job exige retry_count < 5).
      expect(body['status'], 'failed');
      expect(body['retry_count'], 5);
      expect(body['next_retry_at'], isNull);
      expect(body['next_attempt_at'], isNull);
      expect(body['last_error'], startsWith(kPrintDeliveryUncertainTag));
    });

    test('si el servidor falla no lanza', () async {
      final client = SupabaseClient(
        'http://localhost:54321',
        'test-key',
        httpClient: MockClient(
          (request) async => throw http.ClientException('x'),
        ),
      );
      addTearDown(client.dispose);
      await markPrintJobTerminal(
        client,
        jobId: 'job-1',
        reason: kPrintJobExpiredReason,
        fromStatuses: const ['pending', 'retry'],
      );
    });
  });
}

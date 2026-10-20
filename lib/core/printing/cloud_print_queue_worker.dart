// Drenador de la cola de impresión (cloud queue) desde la app.
//
// Contexto: cuando TODOS los caminos directos de impresión fallan (TCP/USB/BT),
// el job se encola en `print_jobs` (ver `enqueuePrintJobToCloud`). En despliegues
// CON un agente Node ese agente drena la cola. Pero en despliegues SOLO-TABLETS
// (lo más común: 4 tablets, 3 impresoras de red compartidas, sin PC) NADIE la
// drena → una comanda que falla en pico (puerto 9100 ocupado) queda atascada
// para siempre = "la comanda no salió".
//
// Este worker convierte esa cola en una RED DE SEGURIDAD real: cada ~15s lista
// los jobs pendientes/retry del negocio, hace un CLAIM ATÓMICO (`fn_claim_print_job`)
// y, si lo gana, imprime los bytes ESC/POS (guardados en `data_hex`) por el path
// TCP directo. Con 4 tablets corriendo el worker, el claim atómico garantiza que
// solo UNA imprima cada job → sin doble impresión.
//
// Reglas que evitan las «impresiones repetidas solas» (17-oct):
//   - Entrega INCIERTA (los bytes empezaron a salir y la conexión murió) es
//     TERMINAL: nunca vuelve a la cola. Reintentarla sacaba la misma comanda
//     otra vez, con el pie original.
//   - Una vez impreso, jamás se marca como fallido: si `markPrinted` falla, el
//     job se queda como está (en proceso), sin reintento.
//   - Edad máxima: una comanda que lleva más de 10 min en la cola (5 min el
//     resto) ya no se imprime. Se marca vencida y queda en Salud de impresión
//     y en el badge de impresoras del encabezado (`expiredPrintJobsProvider`).
//     La edad cuenta desde que entró a la cola; solo un «Reintentar» manual
//     reinicia el reloj (ver [cloudQueueAgeReference]).
//   - Respeta la hora de reintento que fija el servidor (backoff).
//
// Ciclo de vida: igual que el heartbeat scheduler — `start()` al entrar al shell
// de ventas, `stop()` al disponer el provider. No-op en Web (no hay socket TCP).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mangopos/core/network/network_time.dart';
import 'package:mangopos/data/repositories/printing_repository.dart';
import 'package:mangopos/data/repositories/printing_v2_repository.dart';
import 'package:mangopos/presentation/settings/more settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'device_identity.dart';

/// Marca que el servidor y la app reconocen como «pudo haber salido»: con
/// ella `fn_complete_print_job` y `fn_reclaim_stale_print_jobs` (20261009_0001)
/// dejan el job terminal, sin reintento ni failover.
const String kPrintDeliveryUncertainTag = '[DELIVERY_UNCERTAIN]';

/// Motivo con el que se descarta un job que esperó demasiado en la cola.
const String kPrintJobExpiredReason = 'vencida: no se imprime tarde';

/// Edad máxima con la que el worker todavía imprime un job de la cola.
///
/// Una comanda que sale 40 min (o un día) después llega repetida o fuera de
/// tiempo: la cocina ya la hizo, o la mesa ya se fue. Una precuenta o factura
/// vieja confunde más de lo que ayuda. Mejor dejarla visible en Salud de
/// impresión para que alguien decida si la reimprime. El aviso de vencidas
/// del encabezado (`ExpiredPrintJobsSection`) cita estos mismos límites.
Duration cloudQueueMaxAge(String? kind) => kind == 'kitchen_order'
    ? const Duration(minutes: 10)
    : const Duration(minutes: 5);

/// Qué hace el worker con un job pendiente que acaba de listar.
@visibleForTesting
enum CloudQueueJobDecision {
  /// Elegible: se intenta el claim y se imprime.
  print,

  /// Pasó su edad máxima: se marca vencida (terminal) sin imprimir.
  expire,

  /// El servidor fijó un reintento a futuro (backoff): se deja para después.
  waitForRetry,
}

/// `true` si [row] es un job que alguien volvió a poner en la cola con
/// «Reintentar» (Salud de impresión → `PrintingRepository.retryJob`).
///
/// `retryJob` deja una firma que ningún camino automático produce: 'pending',
/// `retry_count` 0 y sin `error` ni `last_error`. Los requeue automáticos sí
/// dejan rastro: el failover y el reclaim viejo escriben `last_error`, y
/// `fn_mark_print_job_failed` deja 'retry' con `error`. Un job recién
/// encolado también tiene esa forma, pero su `updated_at` es su `created_at`
/// (ver [cloudQueueAgeReference]).
@visibleForTesting
bool isManualCloudQueueRetry(Map<String, dynamic> row) {
  if (row['status']?.toString() != 'pending') return false;
  final retryCount = row['retry_count'];
  if (retryCount is num && retryCount != 0) return false;
  bool blank(Object? value) => value == null || value.toString().trim().isEmpty;
  return blank(row['error']) && blank(row['last_error']);
}

/// Desde cuándo se mide la edad de [row]: su creación, salvo que alguien lo
/// haya reencolado a mano con «Reintentar» (entonces, desde ese momento).
///
/// NO desde cualquier `updated_at`: el trigger trg_print_jobs_touch_updated_at
/// lo mueve en CADA claim, fallo y reclaim, así que medir desde ahí reiniciaba
/// el reloj de 10 min a cada intento y una comanda trabada salía 20+ min
/// tarde. «Reintentar» sí es un pedido nuevo de alguien: medirlo desde
/// `created_at` la volvía a vencer sin imprimirla. Ese reinicio vale mientras
/// el job siga esperando; si el intento vuelve a fallar, la edad cuenta otra
/// vez desde su creación y se vence (queda en Salud para otro «Reintentar»).
@visibleForTesting
DateTime? cloudQueueAgeReference(Map<String, dynamic> row) {
  final createdAt = _parseUtc(row['created_at']);
  if (isManualCloudQueueRetry(row)) {
    final updatedAt = _parseUtc(row['updated_at']);
    if (updatedAt != null &&
        (createdAt == null || updatedAt.isAfter(createdAt))) {
      return updatedAt;
    }
  }
  return createdAt;
}

/// Decide qué hacer con [row] (fila de `print_jobs`) a la hora [nowUtc].
///
/// La edad manda sobre el backoff: un job vencido se descarta aunque tenga un
/// reintento programado. La edad cuenta desde su creación o desde un
/// «Reintentar» manual (ver [cloudQueueAgeReference]); sin fecha legible no
/// se descarta (no hay con qué medirla).
@visibleForTesting
CloudQueueJobDecision decideCloudQueueJob(
  Map<String, dynamic> row,
  DateTime nowUtc,
) {
  final since = cloudQueueAgeReference(row);
  if (since != null &&
      nowUtc.difference(since) > cloudQueueMaxAge(row['kind'] as String?)) {
    return CloudQueueJobDecision.expire;
  }
  // `next_attempt_at` lo fija fn_mark_print_job_failed (v2, la que usa este
  // worker); `next_retry_at`, fn_complete_print_job (agente). Se respetan las
  // dos: antes se reintentaba cada 15 s sin importar el backoff.
  for (final column in const ['next_attempt_at', 'next_retry_at']) {
    final at = _parseUtc(row[column]);
    if (at != null && at.isAfter(nowUtc)) {
      return CloudQueueJobDecision.waitForRetry;
    }
  }
  return CloudQueueJobDecision.print;
}

/// Motivo con el que queda un job vencido. Empieza SIEMPRE con
/// [kPrintJobExpiredReason]: así lo reconocen los avisos de comandas vencidas
/// (`expiredPrintJobsProvider`). Conserva el último error del job, si lo
/// tenía: tras un «Reintentar» que vuelve a fallar, «vencida» sola escondía
/// que la impresora seguía sin responder.
@visibleForTesting
String cloudQueueExpiredReason(Map<String, dynamic> row, DateTime nowUtc) {
  final since = cloudQueueAgeReference(row);
  final minutes = since == null
      ? '?'
      : nowUtc.difference(since).inMinutes.toString();
  final maxAge = cloudQueueMaxAge(row['kind'] as String?).inMinutes;
  final reason =
      '$kPrintJobExpiredReason ($minutes min en la cola; máximo $maxAge min)';
  final lastError = (row['error'] ?? row['last_error'])?.toString().trim();
  if (lastError == null || lastError.isEmpty) return reason;
  final short = lastError.length > 160
      ? '${lastError.substring(0, 160)}…'
      : lastError;
  return '$reason · último error: $short';
}

DateTime? _parseUtc(Object? raw) {
  if (raw == null) return null;
  return DateTime.tryParse(raw.toString())?.toUtc();
}

/// Cómo terminó un job que este equipo ya reclamó.
@visibleForTesting
enum CloudQueueJobResult {
  /// Impreso y registrado como impreso.
  printed,

  /// Impreso, pero no se pudo registrar: queda en proceso, SIN reintento.
  printedButNotMarked,

  /// Pudo haber salido: terminal con [kPrintDeliveryUncertainTag].
  uncertain,

  /// Falló antes de enviar bytes: el servidor decide el reintento.
  failed,
}

/// Imprime un job ya reclamado y lo reporta, sin que un fallo de REPORTE se
/// convierta jamás en una segunda copia.
///
/// - [markUncertain] debe dejar el job terminal (sin reintento).
/// - [markFailed] solo se llama si los bytes NO alcanzaron a salir.
/// - Si [markPrinted] falla después de imprimir, se registra y se deja: antes
///   el mismo `catch` lo mandaba a `markFailed` → 'retry' → otra copia.
@visibleForTesting
Future<CloudQueueJobResult> runClaimedCloudQueueJob({
  required String jobId,
  required Future<void> Function() printJob,
  required Future<void> Function() markPrinted,
  required Future<void> Function(String reason) markUncertain,
  required Future<String> Function(String error) markFailed,
}) async {
  try {
    await printJob();
  } on PrintLikelyDeliveredException {
    // Los bytes salieron (RST post-flush). Se trata como impreso para no
    // re-imprimir el mismo ticket.
    return _markPrintedOrLeave(jobId, markPrinted);
  } on PrintDeliveryUncertainException catch (e) {
    // Los bytes empezaron a salir y no se sabe si llegaron. Reintentar aquí
    // sacaba la misma comanda dos veces: queda terminal y visible para que
    // alguien revise en el área antes de reimprimir.
    try {
      await markUncertain('$kPrintDeliveryUncertainTag $e');
    } catch (err) {
      debugPrint('[QueueDrainer] job $jobId incierto sin registrar: $err');
    }
    return CloudQueueJobResult.uncertain;
  } catch (e) {
    // No alcanzó a salir nada: reintentar es seguro. markFailed decide del
    // lado servidor si reintenta (con backoff) o lo manda a dead-letter.
    try {
      final status = await markFailed(e.toString());
      debugPrint('[QueueDrainer] job $jobId falló ($status): $e');
    } catch (err) {
      debugPrint('[QueueDrainer] job $jobId falló sin registrar: $err ($e)');
    }
    return CloudQueueJobResult.failed;
  }
  return _markPrintedOrLeave(jobId, markPrinted);
}

/// Ya hay papel: desde aquí NUNCA se marca como fallido.
Future<CloudQueueJobResult> _markPrintedOrLeave(
  String jobId,
  Future<void> Function() markPrinted,
) async {
  try {
    await markPrinted();
    return CloudQueueJobResult.printed;
  } catch (e) {
    // El job queda 'in_progress': ni este worker (lista pending/retry) ni el
    // agente (pending/failed) lo vuelven a tomar. Mejor un estado viejo en
    // la cola que una segunda comanda en la cocina.
    debugPrint('[QueueDrainer] job $jobId impreso pero sin marcar: $e');
    return CloudQueueJobResult.printedButNotMarked;
  }
}

/// El negocio cuya cola drena este equipo: el ACTIVO de la sesión. Solo sin
/// negocio activo cae a [firstBusinessFallback] (el primero del usuario).
/// Antes siempre usaba el primero: un dueño con varias sucursales drenaba la
/// cola de otro local y la del suyo quedaba atascada.
@visibleForTesting
Future<String?> resolveCloudQueueBusinessId({
  required String? activeBusinessId,
  required Future<String?> Function() firstBusinessFallback,
}) async {
  final active = activeBusinessId?.trim();
  if (active != null && active.isNotEmpty) return active;
  return firstBusinessFallback();
}

/// Deja el job TERMINAL con [reason], con la misma forma que usa el
/// servidor para la entrega incierta (20261009_0001): 'failed' con
/// `retry_count` 5 y sin hora de reintento. Así no lo toma este worker
/// (lista pending/retry), ni el agente (`fn_claim_next_print_job` exige
/// retry_count < 5), y Salud de impresión lo cuenta como fallido.
///
/// No usa `fn_mark_print_job_failed`: esa siempre programa 'retry' hasta
/// agotar intentos. Ni `fn_complete_print_job`: sin la marca incierta
/// reintenta (y un vencido NO es incierto: nunca salió). UPDATE directo
/// bajo RLS del negocio, como `retryJob`/`cancelJob`.
@visibleForTesting
Future<void> markPrintJobTerminal(
  SupabaseClient sb, {
  required String jobId,
  required String reason,
  required List<String> fromStatuses,
}) async {
  try {
    await sb
        .from('print_jobs')
        .update({
          'status': 'failed',
          'retry_count': 5,
          'next_retry_at': null,
          'next_attempt_at': null,
          'claimed_by': null,
          'claimed_at': null,
          'error': reason,
          'last_error': reason,
        })
        .eq('id', jobId)
        .inFilter('status', fromStatuses);
  } catch (e) {
    // Sin registrar, el job queda donde estaba. Un vencido se reintenta
    // marcar en el próximo tick; un incierto queda 'in_progress', que nadie
    // vuelve a tomar.
    debugPrint('[QueueDrainer] no se pudo cerrar el job $jobId: $e');
  }
}

class CloudPrintQueueWorker {
  CloudPrintQueueWorker(this._ref);

  final Ref _ref;
  Timer? _timer;
  bool _tickInFlight = false;

  // 15s: lo bastante ágil para que una comanda atascada salga rápido, sin
  // martillar Supabase. El path directo (con attempts:4 + jitter + lock por IP)
  // resuelve la mayoría en tiempo real; esto es solo el último recurso.
  static const Duration _interval = Duration(seconds: 15);

  // Cuántos jobs procesamos por tick. Con el claim atómico repartido entre las
  // tablets, cada una toma un puñado y entre todas drenan la cola rápido.
  static const int _batchPerTick = 10;

  void start() {
    if (_timer != null) return;
    if (kIsWeb) return; // Web no puede imprimir por socket TCP directo.
    _timer = Timer.periodic(_interval, (_) => _safeTick());
    // Primer barrido inmediato: no esperar 15s para drenar lo ya pendiente.
    Future.microtask(_safeTick);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _safeTick() async {
    if (_tickInFlight) return;
    _tickInFlight = true;
    try {
      await _tick();
    } catch (e, st) {
      debugPrint('[QueueDrainer] tick error: $e\n$st');
    } finally {
      _tickInFlight = false;
    }
  }

  Future<void> _tick() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;
    if (user == null) return; // sin auth, sin negocio que drenar

    final businessId = await resolveCloudQueueBusinessId(
      activeBusinessId: _ref.read(sessionProvider).activeBusinessId,
      firstBusinessFallback: () => _firstBusinessId(supabase, user.id),
    );
    if (businessId == null) return;

    final List<dynamic> rows;
    try {
      // Todas las columnas: si a una base le faltara alguna de las que se
      // leen (updated_at, next_attempt_at…), pedirla por nombre rompería la
      // consulta y la cola no se drenaría nunca.
      rows = await supabase
          .from('print_jobs')
          .select('*')
          .eq('business_id', businessId)
          .inFilter('status', const ['pending', 'retry'])
          .order('created_at', ascending: true)
          .limit(_batchPerTick);
    } catch (e) {
      // Si el esquema/estados difieren, no rompemos nada: simplemente no
      // drenamos este tick.
      debugPrint('[QueueDrainer] no se pudo listar la cola: $e');
      return;
    }
    if (rows.isEmpty) return;

    // Hora de la red si ya se midió (main.dart la sondea al arrancar): un
    // equipo con el reloj adelantado daría por vencidas comandas recién
    // encoladas. `created_at` es hora del servidor.
    final nowUtc = NetworkTime.instantOrNull() ?? DateTime.now().toUtc();

    final deviceId = await DeviceIdentity.getOrCreateId(businessId);
    final v2 = PrintJobV2Repository(supabase);
    final repo = _ref.read(printingPrintersRepositoryProvider);

    for (final raw in rows) {
      final m = raw as Map<String, dynamic>;
      final jobId = (m['id'] as String?)?.trim();
      if (jobId == null || jobId.isEmpty) continue;

      switch (decideCloudQueueJob(m, nowUtc)) {
        case CloudQueueJobDecision.waitForRetry:
          continue;
        case CloudQueueJobDecision.expire:
          // También los USB/BT ('0.0.0.0'): si el equipo que los imprime
          // vuelve horas después, sacaría todo de golpe. Y vencidos al frente
          // de la cola tapaban a los nuevos (se listan 10 por tick).
          final reason = cloudQueueExpiredReason(m, nowUtc);
          await markPrintJobTerminal(
            supabase,
            jobId: jobId,
            reason: reason,
            // Condicional: si otra tablet o el agente lo tomó mientras tanto,
            // no se toca.
            fromStatuses: const ['pending', 'retry'],
          );
          debugPrint('[QueueDrainer] job $jobId $reason');
          continue;
        case CloudQueueJobDecision.print:
          break;
      }

      final ip = (m['ip'] as String?)?.trim();
      final port = (m['port'] as num?)?.toInt() ?? 9100;
      final hex = (m['data_hex'] as String?)?.trim();

      // Sin destino de red real (USB/BT van por host; '0.0.0.0' es placeholder).
      if (ip == null || ip.isEmpty || ip == '0.0.0.0') continue;
      if (hex == null || hex.length < 2) continue;
      final bytes = _hexToBytes(hex);
      if (bytes.isEmpty) continue;

      // CLAIM ATÓMICO: con 4 tablets corriendo el worker, solo UNA gana cada
      // job. Si el claim no está disponible (RPC ausente), abortamos el tick:
      // NUNCA imprimimos sin haber ganado el claim, porque eso sí causaría
      // impresión múltiple del mismo ticket.
      bool won;
      try {
        won = await v2.claim(jobId: jobId, deviceId: deviceId);
      } catch (e) {
        debugPrint('[QueueDrainer] claim no disponible, aborto tick: $e');
        return;
      }
      if (!won) continue; // otra tablet lo tomó

      final result = await runClaimedCloudQueueJob(
        jobId: jobId,
        printJob: () => repo.printRawDirectTcp(
          ip: ip,
          port: port,
          data: bytes,
          attempts: 3,
        ),
        markPrinted: () => v2.markPrinted(jobId),
        markUncertain: (reason) => markPrintJobTerminal(
          supabase,
          jobId: jobId,
          reason: reason,
          // Solo el claim de este worker (fn_claim_print_job → in_progress).
          fromStatuses: const ['in_progress'],
        ),
        markFailed: (error) =>
            v2.markFailed(jobId: jobId, error: error, transport: 'network'),
      );
      if (result == CloudQueueJobResult.printed) {
        debugPrint(
          '[QueueDrainer] job $jobId impreso desde la cola → $ip:$port',
        );
      }
    }
  }

  Future<String?> _firstBusinessId(SupabaseClient sb, String userId) async {
    try {
      final row = await sb
          .from('user_businesses')
          .select('business_id')
          .eq('user_id', userId)
          .order('created_at', ascending: true)
          .limit(1)
          .maybeSingle();
      return row?['business_id'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Decodifica el ESC/POS guardado como hex contiguo (2 chars por byte, ver
  /// `_bytesToHex` en printing_service.dart). Si el hex es inválido devuelve
  /// vacío para NO mandar basura a la impresora.
  List<int> _hexToBytes(String hex) {
    final clean = hex.length.isEven ? hex : hex.substring(0, hex.length - 1);
    final out = <int>[];
    for (var i = 0; i + 1 < clean.length; i += 2) {
      final b = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (b == null) return const [];
      out.add(b);
    }
    return out;
  }
}

/// Provider singleton del worker. Mirror de `printerHeartbeatSchedulerProvider`:
/// la app llama `.start()` al entrar al shell de ventas; `onDispose` lo detiene.
final cloudPrintQueueWorkerProvider = Provider<CloudPrintQueueWorker>((ref) {
  final worker = CloudPrintQueueWorker(ref);
  ref.onDispose(worker.stop);
  return worker;
});

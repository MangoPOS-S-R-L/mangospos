// Comandas y tickets que la cola de impresión dio por VENCIDOS.
//
// El worker de la cola (`cloud_print_queue_worker.dart`) no imprime tarde: una
// comanda que pasó 10 min en la cola (5 min el resto) se marca 'failed' con
// [kPrintJobExpiredReason] y NO sale. Hasta ahora eso solo se veía entrando a
// Ajustes › Impresión › Salud, pantalla a la que el cajero ni siquiera tiene
// permiso: la mesa esperaba un plato que la cocina nunca recibió.
//
// Este provider lista los vencidos recientes del negocio que nadie reintentó
// ni descartó (siguen 'failed' con ese motivo). Lo consumen, sin snackbars:
//   - el badge de impresoras del encabezado (main_shell), con el detalle;
//   - el aviso de la Pre-Cuenta de esa cuenta (kitchenRoundsOfCurrentOrder).
// Lee del servidor, así que lo ve CUALQUIER equipo, no solo el que la venció.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mangopos/presentation/settings/more settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'cloud_print_queue_worker.dart' show kPrintJobExpiredReason;

/// Cada cuánto se vuelve a consultar. El worker corre cada 15 s; 30 s basta
/// para un aviso y es lo mismo que el sondeo de impresoras del encabezado.
const Duration _kExpiredPrintJobsPolling = Duration(seconds: 30);

/// Un job de `print_jobs` que se venció en la cola sin imprimirse.
@immutable
class ExpiredPrintJob {
  const ExpiredPrintJob({
    required this.id,
    this.kind,
    this.areaCode,
    this.printerName,
    this.createdAt,
    this.orderId,
    this.reason,
  });

  final String id;
  final String? kind;
  final String? areaCode;
  final String? printerName;

  /// Cuándo entró a la cola (hora del servidor).
  final DateTime? createdAt;

  /// Orden de la comanda, leída de su clave de idempotencia. Null en tickets
  /// que no son comanda o con clave legacy.
  final String? orderId;

  /// Motivo guardado por el worker («vencida: … · último error: …»).
  final String? reason;

  bool get isKitchenOrder => kind == 'kitchen_order';

  /// Etiqueta corta para la UI (misma convención que Salud de impresión).
  String get kindLabel => switch (kind) {
    'kitchen_order' => 'Comanda',
    'precheck' => 'Precuenta',
    'invoice' => 'Factura',
    'cash_close' => 'Cierre de caja',
    _ => 'Ticket',
  };

  factory ExpiredPrintJob.fromMap(Map<String, dynamic> map) {
    final printer = map['printers'];
    return ExpiredPrintJob(
      id: map['id']?.toString() ?? '',
      kind: map['kind']?.toString(),
      areaCode: map['area_code']?.toString(),
      printerName: printer is Map ? printer['name']?.toString() : null,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
      orderId: kitchenOrderIdFromIdempotencyKey(
        map['idempotency_key']?.toString(),
      ),
      reason: map['error']?.toString(),
    );
  }
}

final RegExp _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Orden de una comanda a partir de su clave de idempotencia
/// (`kitchenTicketIdempotencyKey`: `kitchen-<orden>-<área>-<impresora>[-…]`).
/// La orden es un UUID de 36 caracteres; cualquier otra forma devuelve null.
@visibleForTesting
String? kitchenOrderIdFromIdempotencyKey(String? key) {
  const prefix = 'kitchen-';
  if (key == null || !key.startsWith(prefix)) return null;
  final rest = key.substring(prefix.length);
  if (rest.length < 36) return null;
  final candidate = rest.substring(0, 36);
  if (!_uuid.hasMatch(candidate)) return null;
  // Tras la orden viene el área: una clave truncada no se adivina.
  if (rest.length > 36 && rest[36] != '-') return null;
  return candidate;
}

/// Filas de `print_jobs` → vencidos. Descarta lo que no lleva el motivo de
/// vencimiento (por si el filtro del servidor no se aplicó) o no está
/// 'failed' (alguien ya lo reintentó o lo canceló).
@visibleForTesting
List<ExpiredPrintJob> parseExpiredPrintJobs(Iterable<dynamic> rows) => [
  for (final raw in rows)
    if (raw is Map &&
        raw['status']?.toString() == 'failed' &&
        (raw['error']?.toString().startsWith(kPrintJobExpiredReason) ?? false))
      ExpiredPrintJob.fromMap(Map<String, dynamic>.from(raw)),
];

/// Vencidos recientes del negocio. Sondea cada 30 s mientras alguien lo
/// escuche (autoDispose). Un fallo de red conserva lo último conocido: el
/// encabezado no debe mostrar errores técnicos.
final expiredPrintJobsProvider = StreamProvider.autoDispose
    .family<List<ExpiredPrintJob>, String>((ref, businessId) {
      if (businessId.isEmpty) {
        return Stream<List<ExpiredPrintJob>>.value(const []);
      }
      final repo = ref.read(printingPrintersRepositoryProvider);
      final controller = StreamController<List<ExpiredPrintJob>>();
      var last = const <ExpiredPrintJob>[];
      var closed = false;

      Future<void> tick() async {
        if (closed) return;
        try {
          final rows = await repo.getRecentExpiredPrintJobs(
            businessId,
            errorPrefix: kPrintJobExpiredReason,
          );
          last = parseExpiredPrintJobs(rows);
        } catch (e) {
          debugPrint('[ExpiredPrintJobs] no se pudo consultar: $e');
        }
        if (!closed) controller.add(last);
      }

      unawaited(tick());
      final timer = Timer.periodic(_kExpiredPrintJobsPolling, (_) => tick());
      ref.onDispose(() {
        closed = true;
        timer.cancel();
        controller.close();
      });
      return controller.stream;
    });

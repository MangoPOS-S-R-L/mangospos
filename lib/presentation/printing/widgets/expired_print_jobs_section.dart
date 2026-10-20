// Lista de comandas/tickets vencidos en la cola, para el detalle del badge de
// impresoras del encabezado. Sin snackbars automáticos: solo se ve al abrir
// el detalle, y las acciones (Reintentar / Descartar) son de quien las toca.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mangopos/core/printing/cloud_print_queue_worker.dart';
import 'package:mangopos/core/printing/expired_print_jobs_provider.dart';
import 'package:mangopos/core/utils/app_toast.dart';
import 'package:mangopos/presentation/settings/more settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/services/session/session_controller.dart';

/// Mismo permiso que Salud de impresión (`/settings/printing`): reintentar o
/// descartar un job de la cola es lo que esa pantalla ya permite.
const String _kManagePrintersPermission = 'settings.impresoras.gestionar';

class ExpiredPrintJobsSection extends ConsumerStatefulWidget {
  const ExpiredPrintJobsSection({super.key, required this.businessId});

  final String businessId;

  @override
  ConsumerState<ExpiredPrintJobsSection> createState() =>
      _ExpiredPrintJobsSectionState();
}

class _ExpiredPrintJobsSectionState
    extends ConsumerState<ExpiredPrintJobsSection> {
  final Set<String> _busy = {};

  Future<void> _run(ExpiredPrintJob job, {required bool retry}) async {
    if (_busy.contains(job.id)) return;
    setState(() => _busy.add(job.id));
    final repo = ref.read(printingPrintersRepositoryProvider);
    // El contenedor y no `ref`: si cierran el detalle a mitad de la llamada,
    // el badge igual tiene que refrescarse.
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      if (retry) {
        // «Reintentar» = pedido explícito: el worker lo toma en su próximo
        // tick y su edad cuenta desde ahora (ver cloudQueueAgeReference).
        await repo.retryJob(job.id);
      } else {
        await repo.cancelJob(job.id);
      }
      if (mounted) {
        AppToast.success(
          context,
          retry
              ? 'Se envió de nuevo a la cola de impresión.'
              : 'Se descartó de la cola de impresión.',
        );
      }
    } catch (e) {
      if (mounted) AppToast.error(context, 'No se pudo actualizar: $e');
    } finally {
      container.invalidate(expiredPrintJobsProvider(widget.businessId));
      if (mounted) setState(() => _busy.remove(job.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobs =
        ref.watch(expiredPrintJobsProvider(widget.businessId)).value ??
        const <ExpiredPrintJob>[];
    if (jobs.isEmpty) return const SizedBox.shrink();
    final canManage = ref
        .read(sessionProvider.notifier)
        .hasPermission(_kManagePrintersPermission);
    final kitchenMax = cloudQueueMaxAge('kitchen_order').inMinutes;
    final otherMax = cloudQueueMaxAge(null).inMinutes;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'No se imprimieron',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: Color(0xFFB91C1C),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Pasaron más de $kitchenMax min en la cola (comandas) o '
          '$otherMax min (otros tickets) y no salieron, para no imprimir '
          'tarde. Avisa en el área o reimprímelas desde la cuenta.',
          style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
        ),
        const SizedBox(height: 4),
        for (final job in jobs)
          _ExpiredJobTile(
            job: job,
            busy: _busy.contains(job.id),
            canManage: canManage,
            onRetry: () => _run(job, retry: true),
            onDismiss: () => _run(job, retry: false),
          ),
        if (!canManage)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Un encargado puede reintentarlas o descartarlas.',
              style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
            ),
          ),
      ],
    );
  }
}

class _ExpiredJobTile extends StatelessWidget {
  const _ExpiredJobTile({
    required this.job,
    required this.busy,
    required this.canManage,
    required this.onRetry,
    required this.onDismiss,
  });

  final ExpiredPrintJob job;
  final bool busy;
  final bool canManage;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final created = job.createdAt?.toLocal();
    final time = created == null
        ? null
        : '${created.hour.toString().padLeft(2, '0')}:'
              '${created.minute.toString().padLeft(2, '0')}';
    final destination = job.printerName ?? job.areaCode ?? 'Sin destino';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: const Icon(Icons.error_outline, color: Color(0xFFEF4444)),
      title: Text(
        '${job.kindLabel} · $destination',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        time == null ? 'Vencida en la cola' : 'Entró a la cola a las $time',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: !canManage
          ? null
          : busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Reintentar',
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: onRetry,
                ),
                IconButton(
                  tooltip: 'Descartar',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onDismiss,
                ),
              ],
            ),
    );
  }
}

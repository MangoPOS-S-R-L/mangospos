// Anular una venta: permiso, confirmación, PIN de supervisor, motivo y el
// popup de proceso (anula la venta, emite la nota de crédito si corresponde,
// la manda a la DGII y la imprime).
//
// Vive aparte porque lo usan dos pantallas: el Historial de ventas y Gestión
// de Notas de Crédito (una nota de crédito total ES anular la venta). Dos
// copias de esta barrera terminarían pidiendo cosas distintas para lo mismo.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/utils/app_toast.dart';
import 'package:mangopos/presentation/cashier/widgets/annulment_process_dialog.dart';
import 'package:mangopos/presentation/sales/widgets/pin_verification_modal.dart';
import 'package:mangopos/services/session/session_controller.dart';

/// Corre la anulación completa de la venta del pago [paymentId].
///
/// Devuelve null si no se llegó a anular porque faltó el permiso o el
/// usuario se echó atrás (confirmación, PIN o motivo). Si se intentó,
/// devuelve el resultado del popup, también cuando la anulación falló.
Future<AnnulmentProcessOutcome?> runSaleAnnulment(
  BuildContext context,
  WidgetRef ref, {
  required String paymentId,
  required String orderId,
  String? checkId,
  String defaultReason = 'Anulación desde historial',
  String confirmMessage =
      '¿Está seguro que desea anular esta venta? Esta acción no se puede '
      'deshacer y ajustará el balance de caja.',
}) async {
  if (paymentId.isEmpty || orderId.isEmpty) return null;

  if (!ref.read(sessionProvider.notifier).hasPermission('pagos.anular_pago')) {
    AppToast.info(context, 'No tienes permiso para anular pagos.');
    return null;
  }

  final session = ref.read(sessionProvider);
  final currentRole = session.activeRole;
  // Si el usuario ya es Administrador o Supervisor, no necesita PIN otra vez.
  final bool isManager =
      currentRole == PosRole.administrador ||
      currentRole == PosRole.supervisor;

  // Confirmación inicial
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Anular Venta'),
      content: Text(confirmMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('No, volver'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('Sí, anular'),
        ),
      ],
    ),
  );

  if (confirm != true) return null;

  if (!context.mounted) return null;

  // 1. Verificación de Autorización
  if (!isManager) {
    // Para roles que no son Admin/Super, pedimos el PIN de un supervisor.
    final authorized = await showPinVerificationModal(
      context,
      ref,
      level: PinAccessLevel.supervisor,
      title: 'Autorización Requerida',
      subtitle: 'Ingrese PIN de Supervisor para anular la venta',
    );
    if (!authorized) return null;
  }

  if (!context.mounted) return null;

  // 2. Pedir motivo de anulación (Requerido por el usuario)
  final reason = await _showAnulacionReasonDialog(context);
  if (reason == null) {
    return null; // El usuario canceló o cerró el diálogo de nota.
  }

  // 3. Ejecutar anulación
  //
  // Va por el popup de proceso y no por una llamada suelta: con comprobante
  // fiscal la anulación no termina cuando se anula la venta — todavía falta
  // emitir la NOTA DE CRÉDITO que la reversa, mandarla a la DGII e
  // imprimirla. El popup muestra esos pasos y, si alguno queda pendiente,
  // lo dice ahí mismo en vez de dejarlo escondido.
  if (!context.mounted) return null;
  return showAnnulmentProcessDialog(
    context,
    ref,
    paymentId: paymentId,
    orderId: orderId,
    checkId: checkId,
    reason: reason.isEmpty ? defaultReason : reason,
  );
}

Future<String?> _showAnulacionReasonDialog(BuildContext context) async {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.report_problem_rounded,
                color: MangoColors.primaryOrange,
                size: 44,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Nota de Anulación',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: MangoColors.darkGray,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Esta acción es definitiva. Deja una nota explicando brevemente el motivo de la anulación.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: MangoColors.muted,
                fontSize: 15,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 28),
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 3,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: 'Escriba el motivo aquí...',
                hintStyle: const TextStyle(
                  color: MangoColors.muted,
                  fontWeight: FontWeight.w400,
                ),
                filled: true,
                fillColor: const Color(0xFFF7F8FA),
                contentPadding: const EdgeInsets.all(20),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: const BorderSide(
                    color: MangoColors.primaryOrange,
                    width: 2,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text(
                      'Cancelar',
                      style: TextStyle(
                        color: MangoColors.muted,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: MangoColors.primaryOrange.withValues(
                            alpha: 0.3,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ElevatedButton(
                      onPressed: () =>
                          Navigator.pop(context, controller.text.trim()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: MangoColors.primaryOrange,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: const Text(
                        'Anular Venta',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

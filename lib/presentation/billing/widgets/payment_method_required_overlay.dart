// Bloqueo visible cuando billing_status='trial' Y no hay payment_method
// verificado (PRD-Azul-Subscriptions §8.1 — tarjeta obligatoria al onboarding).
// Lo muestra BillingGuard; la regla vive en `paymentMethodRequired`.
//
// Cubre 3 escenarios:
//   1. Edge case del registro: el comercio cerró el browser entre Step 3 y
//      Step 4, dejando la cuenta creada sin tokenización.
//   2. Comercios pilotos pre-existentes que aún no tienen tarjeta cargada.
//   3. Cuentas que ya operaban en prueba sin tarjeta (decisión del dueño
//      2026-11-06: a ellas también se les pide).
//
// El overlay sustituye TODA la pantalla del shell autenticado. La tarjeta se
// registra aquí mismo con la Payment Page de Azul (sin pasar por Ajustes), y
// el BillingGuard libera el overlay solo cuando llega la tarjeta verificada.
// «Cerrar sesión» es la única otra salida: sin ella, un empleado o un dueño
// con varios negocios quedaría atrapado aquí.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/router/routes.dart';
import '../../../app/theme/mango_colors.dart';
import '../../../data/models/billing_state.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/session/session_controller.dart';
import 'azul_payment_page_launcher.dart';

class PaymentMethodRequiredOverlay extends ConsumerStatefulWidget {
  final String businessId;
  final BillingState? state;
  const PaymentMethodRequiredOverlay({
    super.key,
    required this.businessId,
    required this.state,
  });

  @override
  ConsumerState<PaymentMethodRequiredOverlay> createState() =>
      _PaymentMethodRequiredOverlayState();
}

class _PaymentMethodRequiredOverlayState
    extends ConsumerState<PaymentMethodRequiredOverlay> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await ref.read(sessionProvider.notifier).signOut();
      if (!mounted) return;
      context.go(AppRoutes.login);
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final formatter = DateFormat("d 'de' MMMM yyyy", 'es');
    final trialEnds = widget.state?.trialEndsAt;
    final daysLeft = widget.state?.trialDaysRemaining;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: MangoColors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFFFDDC2), width: 1.5),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 24,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 72,
                        height: 72,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF7F1),
                          borderRadius: BorderRadius.circular(36),
                        ),
                        child: const Icon(
                          Icons.credit_card_rounded,
                          color: MangoColors.primaryOrange,
                          size: 36,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Registra tu método de pago',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: MangoColors.darkGray,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Para usar MangoPOS necesitas registrar una tarjeta. No '
                      'haremos ningún cargo durante la prueba: validamos la '
                      'tarjeta con RD\$1.00 que se libera al instante.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.55,
                        color: MangoColors.darkGray.withValues(alpha: 0.8),
                      ),
                    ),
                    if (trialEnds != null) ...[
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF7F1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.timer_outlined,
                                color: MangoColors.primaryOrange, size: 18),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                daysLeft != null && daysLeft > 0
                                    ? 'Tu prueba gratis termina el '
                                        '${formatter.format(trialEnds)} '
                                        '(${daysLeft == 1 ? "queda 1 día" : "quedan $daysLeft días"})'
                                    : 'Tu prueba gratis terminó el ${formatter.format(trialEnds)}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: MangoColors.primaryOrange,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    AzulPaymentPageLauncher(
                      businessId: widget.businessId,
                      idleLabel: 'Registrar tarjeta · RD\$1',
                    ),
                    const SizedBox(height: 12),
                    // azul-create-tokenization-session solo acepta owner/admin:
                    // un cajero que toca el botón recibe 403.
                    Text(
                      'Solo el dueño o un administrador de la cuenta puede '
                      'registrarla.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: MangoColors.darkGray.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Procesado por Azul · Tus datos nunca pasan por MangoPOS.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: MangoColors.muted.withValues(alpha: 0.8),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _loggingOut ? null : _logout,
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: Text(
                        _loggingOut ? 'Cerrando sesión…' : 'Cerrar sesión',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

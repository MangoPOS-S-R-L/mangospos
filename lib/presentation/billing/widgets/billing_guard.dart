// Guard global del shell autenticado: la tarjeta es obligatoria mientras la
// suscripción esté en período de prueba. Pedido del dueño (2026-11-06): «la
// tarjeta obligatoria, y cada vez que entre y no la tenga se le pide mientras
// no esté activo». También aplica a las cuentas que ya existían en prueba sin
// tarjeta (decisión del dueño, mismo día).
//
// Regla (`paymentMethodRequired` en billing_providers.dart): membership ancla
// en `trial` y sin tarjeta default verificada → PaymentMethodRequiredOverlay en
// lugar del POS, en cada entrada y en cada pantalla del shell. Deja de pedirse
// cuando:
//   - registra la tarjeta: el stream de azul_payment_methods re-emite y el
//     overlay se va solo;
//   - el operador pasa la suscripción a `active` desde el panel.
// La suspensión y la mora NO son de este guard: son de AccessGuard. No
// encender los dos para el mismo caso o salen dos overlays peleándose.
//
// Rutas exentas (donde el usuario está justamente intentando resolver):
//   - /register/*           — pasos del registro inicial
//   - /onboarding/*         — landing post-Azul (payment-result)
//   - /settings/billing/*   — pantallas de billing donde registra método de pago
//   - /login
//
// Falla abierto: mientras carga, sin red o si la lectura falla, deja pasar. Un
// cajero offline nunca queda varado por esto. Antes este guard tapaba el POS
// con un splash durante la primera lectura; con la regla encendida para todos
// eso sumaba espera a cada arranque, y hasta ~40 s sin internet (Riverpod
// reintenta el provider que falla). El costo: una cuenta sin tarjeta puede
// ver el POS menos de un segundo antes del overlay.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../services/session/session_controller.dart';
import '../providers/billing_providers.dart';
import 'payment_method_required_overlay.dart';

class BillingGuard extends ConsumerWidget {
  final Widget child;
  const BillingGuard({super.key, required this.child});

  static const exemptPathPrefixes = <String>[
    '/register',
    '/onboarding',
    '/settings/billing',
    '/login',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final businessId = ref.watch(sessionProvider).activeBusinessId;
    if (businessId == null || businessId.isEmpty) return child;

    // Rutas en las que el usuario está intentando resolver el bloqueo
    // (registro o gestión de tarjeta). No mostrar overlay encima de ellas.
    final currentPath = GoRouterState.of(context).uri.path;
    if (exemptPathPrefixes.any(currentPath.startsWith)) return child;

    // Una lectura por entrada. null (no se sabe) o false → pasa.
    final required = ref.watch(paymentMethodRequiredProvider(businessId)).value;
    if (required != true) return child;

    // A esta cuenta sí se le pide. Desde aquí miramos en vivo, para soltar el
    // overlay apenas registre la tarjeta o el panel active la suscripción, sin
    // esperar a la próxima entrada. Solo estas cuentas abren los streams.
    final stateAsync = ref.watch(billingStateProvider(businessId));
    final cardAsync = ref.watch(defaultPaymentMethodProvider(businessId));
    if (stateAsync.hasValue &&
        cardAsync.hasValue &&
        !paymentMethodRequired(stateAsync.value, cardAsync.value)) {
      return child;
    }

    return PaymentMethodRequiredOverlay(
      businessId: businessId,
      state: stateAsync.value,
    );
  }
}

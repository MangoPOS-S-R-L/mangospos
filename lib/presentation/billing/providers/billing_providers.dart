// Providers Riverpod para el módulo billing.
//
// Convención:
//   - Read providers son family por business_id explícito (no asumimos session
//     desde acá — la UI los watcha pasando el id que viene de sessionProvider).
//   - Streams para datos que cambian en tiempo real (billing state, default
//     payment method) — la UI reacciona cuando el callback de Azul inserta
//     una tarjeta o el cron marca un cobro.
//   - Futures para datos que no cambian frecuentemente (catálogo de planes,
//     histórico de cobros que se refresca por pull-to-refresh).

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../data/models/billing_charge.dart';
import '../../../data/models/billing_payment_method.dart';
import '../../../data/models/billing_plan.dart';
import '../../../data/models/billing_state.dart';
import '../../../data/repositories/billing_repository.dart';

/// Catálogo de planes activos. Se cachea por toda la sesión (rara vez cambia).
/// Source of truth: tabla `plans`, que es espejo de `plan_catalog` (panel admin)
/// vía el trigger de la migración 20260602_0003.
final availablePlansProvider = FutureProvider<List<BillingPlan>>((ref) {
  final repo = ref.watch(billingRepositoryProvider);
  return repo.listAvailablePlans();
});

/// Planes seleccionables en el REGISTRO/onboarding: solo planes de pago.
/// Excluye trial/free (precio 0), que existen en el catálogo para billing pero
/// no son opciones elegibles en el signup (el trial se aplica como periodo, no
/// como plan a elegir). Derivado de [availablePlansProvider].
final signupPlansProvider = FutureProvider<List<BillingPlan>>((ref) async {
  final plans = await ref.watch(availablePlansProvider.future);
  return plans
      .where((p) => p.priceCentsMonthly > 0)
      .toList(growable: false);
});

/// Estado billing del business (membership anchor + plan + último charge).
/// Re-emite cuando cualquier columna de la membership cambia.
final billingStateProvider =
    StreamProvider.family<BillingState?, String>((ref, businessId) {
  final repo = ref.watch(billingRepositoryProvider);
  return repo.watchBillingStateForBusiness(businessId);
});

/// Método de pago default del business. Re-emite cuando se cambia tarjeta.
final defaultPaymentMethodProvider =
    StreamProvider.family<BillingPaymentMethod?, String>((ref, businessId) {
  final repo = ref.watch(billingRepositoryProvider);
  return repo.watchDefaultPaymentMethod(businessId);
});

/// La tarjeta es obligatoria mientras la suscripción esté en prueba (pedido
/// del dueño 2026-11-06; PRD-Azul-Subscriptions D12): membership ancla en
/// `trial` y sin tarjeta default verificada. Con la suscripción activa, en
/// mora, suspendida o cancelada no se pide aquí (la suspensión y la mora son
/// de AccessGuard). Sin membership ancla tampoco: no hay suscripción que
/// cobrar.
bool paymentMethodRequired(BillingState? state, BillingPaymentMethod? card) {
  if (state == null) return false;
  if (state.billingStatus != BillingStatus.trial) return false;
  return card?.status != BillingPaymentMethodStatus.verified;
}

/// ¿Hay que pedirle la tarjeta a este negocio para dejarlo entrar? Lo usa
/// BillingGuard al montar el shell (cada entrada y cada cambio de negocio).
///
/// Es UNA lectura, no un stream: el guard envuelve el POS de todos los
/// clientes, y un stream aquí dejaría cada equipo consultando `memberships`
/// cada 45 s cuando Realtime no está publicado. Solo las cuentas a las que sí
/// se les pide abren los streams en vivo (ver BillingGuard).
///
/// null = no se pudo saber (sin red, timeout, error). El guard deja pasar: un
/// cajero offline nunca queda varado por esto. No se deja que el provider
/// lance: Riverpod reintenta el provider que falla y mientras reintenta queda
/// en loading (ver pending_approval_provider.dart).
final paymentMethodRequiredProvider =
    FutureProvider.autoDispose.family<bool?, String>((ref, businessId) async {
  const timeout = Duration(seconds: 6);
  final repo = ref.watch(billingRepositoryProvider);
  try {
    final state =
        await repo.getBillingStateForBusiness(businessId).timeout(timeout);
    if (!paymentMethodRequired(state, null)) return false;
    final card = await repo.getDefaultPaymentMethod(businessId).timeout(timeout);
    return paymentMethodRequired(state, card);
  } catch (e) {
    debugPrint('[BillingGuard] no se pudo saber si falta la tarjeta: $e');
    return null;
  }
});

/// Histórico de cobros (últimos 24 por default). Refresca al hacer
/// `ref.invalidate(chargesProvider(businessId))`.
final chargesProvider =
    FutureProvider.family<List<BillingCharge>, String>((ref, businessId) {
  final repo = ref.watch(billingRepositoryProvider);
  return repo.listCharges(businessId);
});

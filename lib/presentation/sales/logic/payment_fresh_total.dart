import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/utils/order_pricing_utils.dart';

/// Total de los productos abiertos del alcance que se va a cobrar.
///
/// Los botones de pago pasan este total antes de recargar la cuenta. Se
/// recalcula después de la recarga para incorporar tanto aumentos como
/// reducciones. Los abonos previos los descuenta el candado de cobro en
/// PaymentSplitViewModel; descontarlos aquí también los aplicaría dos veces.
/// Null impide cobrar una orden que cambió o una subcuenta ya cerrada.
///
/// El envío sigue la regla de [orderForPaymentScope], la misma con la que el
/// botón muestra el monto: lo que dice el botón es lo que se cobra.
double? freshPaymentScopeTotal({
  required String expectedOrderId,
  required Order? order,
  required Iterable<OrderItem> items,
  required Iterable<OrderCheck> checks,
  String? checkId,
  String? forcedOrigin,
}) {
  if (order == null ||
      order.id != expectedOrderId ||
      order.closedAt != null ||
      const {'paid', 'closed', 'void', 'cancelled'}.contains(order.status)) {
    return null;
  }

  final scopeChecks = checks
      .where((check) => check.orderId == expectedOrderId)
      .toList(growable: false);
  if (checkId != null) {
    final known = scopeChecks.where((check) => check.id == checkId);
    if (known.any((check) => check.isClosed)) return null;
    // Con las subcuentas cargadas, una que ya no aparece se deshizo o la
    // quitó otro equipo. Sin ninguna cargada (mesa abierta sin red o desde el
    // Hub) no hay lista contra la cual validar: manda la marca de cada
    // producto, y una subcuenta sin productos abiertos sigue sin cobrarse.
    if (known.isEmpty && scopeChecks.isNotEmpty) return null;
  }

  final scopeItems = _openPaymentItems(
    expectedOrderId,
    items,
    scopeChecks,
  ).where((item) => checkId == null || item.checkId == checkId).toList(
    growable: false,
  );
  if (scopeItems.isEmpty) return null;

  final total = summarizeOrderPricing(
    orderForPaymentScope(
      order: order,
      items: items,
      checks: scopeChecks,
      checkId: checkId,
    ),
    scopeItems,
    forcedOrigin: forcedOrigin,
  ).total;
  return total.isFinite && total >= 0 ? total : null;
}

/// La orden con el envío que le toca al alcance que se muestra o se cobra.
///
/// El envío es un cargo de la orden y se cobra UNA sola vez: con la cuenta
/// completa o con la subcuenta que la termina de pagar (fuera de ella no
/// quedan productos abiertos; al cobrarla se cierra la orden). Una subcuenta
/// que deja otras pendientes no lo lleva: si lo llevara, cada subcuenta lo
/// cobraría otra vez; si ninguna lo llevara, al cerrar la última se perdía.
/// El botón «Pagar», la precuenta y el cobro usan esta misma regla.
Order orderForPaymentScope({
  required Order order,
  required Iterable<OrderItem> items,
  required Iterable<OrderCheck> checks,
  String? checkId,
}) {
  if (checkId == null || order.deliveryFee <= 0) return order;
  final othersOpen = _openPaymentItems(
    order.id,
    items,
    checks.where((check) => check.orderId == order.id),
  ).any((item) => item.checkId != checkId);
  return othersOpen ? order.copyWith(deliveryFee: 0) : order;
}

/// Productos de [orderId] pendientes de cobro: ni pagados, ni anulados, ni
/// de una subcuenta ya cerrada.
Iterable<OrderItem> _openPaymentItems(
  String orderId,
  Iterable<OrderItem> items,
  Iterable<OrderCheck> checks,
) {
  final closedCheckIds = checks
      .where((check) => check.isClosed)
      .map((check) => check.id)
      .toSet();
  return items.where(
    (item) =>
        item.orderId == orderId &&
        item.status != 'paid' &&
        item.status != 'void' &&
        !closedCheckIds.contains(item.checkId),
  );
}

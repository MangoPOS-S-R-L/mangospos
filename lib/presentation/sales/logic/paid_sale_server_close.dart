import '../../../data/models/sales_models.dart';

/// Venta rápida/manual recién cobrada: si la pantalla debe cerrarla también en
/// el servidor (`closeOrder(status: 'paid')`) antes de abrir la siguiente.
///
/// Solo cuando el servidor confirmó el cobro en ESTE flujo (los modales
/// llaman `onServerConfirmed` únicamente con la respuesta del servidor). Un
/// cobro que cayó a la cola offline tras un fallo de red todavía no existe
/// allá: cerrar la orden como 'paid' dejaba una venta pagada con 0 pagos, el
/// replay del cobro ya no podía aplicarse y el cierre de caja salía corto
/// (17-oct). Ese replay es el que la cierra al sincronizar.
class PaidSaleServerClose {
  bool _serverConfirmed = false;

  /// `true` cuando el servidor confirmó el cobro en este flujo.
  bool get serverConfirmed => _serverConfirmed;

  /// Envuelve el `onServerConfirmed` de los modales para anotar la
  /// confirmación antes de correr la marca local.
  Future<void> Function(List<Payment> payments) track(
    Future<void> Function(List<Payment> payments) onServerConfirmed,
  ) => (payments) {
    _serverConfirmed = true;
    return onServerConfirmed(payments);
  };

  /// [hasQueuedWork]: la cola de este equipo tiene algo sin asentar de esta
  /// venta (el cobro encolado, un alta…). Sin confirmación del servidor solo
  /// se cierra si la cola está limpia: algún cobro en línea que no pase por
  /// `onServerConfirmed` no debe dejar la venta abierta (carriles de venta
  /// rápida llenos); con algo en la cola, la cierra el replay al sincronizar.
  bool shouldCloseOnServer({
    required bool isConnected,
    required String orderId,
    bool hasQueuedWork = true,
  }) =>
      isConnected &&
      !orderId.startsWith('local-order-') &&
      (_serverConfirmed || !hasQueuedWork);
}

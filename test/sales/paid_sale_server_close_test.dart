// 17-oct: una venta rápida cuyo cobro cayó a la cola offline (fallo de red
// en el primer intento) se cerraba 'paid' en el servidor en cuanto volvía la
// red, sin su pago. El replay del cobro ya no podía aplicarse y el cierre de
// caja salía corto. La pantalla solo cierra la venta si el servidor confirmó
// el cobro en ese mismo flujo.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/presentation/sales/logic/paid_sale_server_close.dart';

const _orderId = '0c170000-0000-4000-8000-000000000001';

Payment _payment(String status) => Payment(
  id: status == 'pending' ? 'local-payment-1-0' : 'pay-1',
  businessId: 'biz',
  orderId: _orderId,
  paymentMethodId: 'cash',
  amount: 500,
  changeAmount: 0,
  status: status,
  createdAt: DateTime(2026, 10, 17, 21),
);

void main() {
  test('cobro encolado offline: no se cierra aunque la red ya volvió', () {
    final close = PaidSaleServerClose();
    // Los modales solo llaman onServerConfirmed con respuesta del servidor;
    // el cobro encolado llega a onConfirmed con pagos 'pending' y nada más.
    expect(close.serverConfirmed, isFalse);
    expect(
      close.shouldCloseOnServer(isConnected: true, orderId: _orderId),
      isFalse,
    );
  });

  test(
    'cobro confirmado por el servidor: se cierra y corre la marca local',
    () async {
      final close = PaidSaleServerClose();
      final marked = <List<Payment>>[];
      final hook = close.track((payments) async => marked.add(payments));

      await hook([_payment('completed')]);

      expect(marked, hasLength(1));
      expect(marked.single.single.id, 'pay-1');
      expect(close.serverConfirmed, isTrue);
      expect(
        close.shouldCloseOnServer(isConnected: true, orderId: _orderId),
        isTrue,
      );
    },
  );

  test('sin red o venta local tampoco se cierra desde la pantalla', () async {
    final close = PaidSaleServerClose();
    await close.track((_) async {})([_payment('completed')]);

    expect(
      close.shouldCloseOnServer(isConnected: false, orderId: _orderId),
      isFalse,
    );
    expect(
      close.shouldCloseOnServer(
        isConnected: true,
        orderId: 'local-order-1729200000000',
      ),
      isFalse,
    );
  });

  test(
    'sin confirmación pero con la cola limpia: se cierra (el carril no queda '
    'ocupado por un cobro en línea que no avisó)',
    () {
      final close = PaidSaleServerClose();
      expect(
        close.shouldCloseOnServer(
          isConnected: true,
          orderId: _orderId,
          hasQueuedWork: false,
        ),
        isTrue,
      );
      // Con algo en la cola (el cobro encolado) la cierra el replay.
      expect(
        close.shouldCloseOnServer(
          isConnected: true,
          orderId: _orderId,
          hasQueuedWork: true,
        ),
        isFalse,
      );
    },
  );
}

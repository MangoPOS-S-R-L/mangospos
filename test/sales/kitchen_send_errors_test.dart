// 17-oct: «Enviar Pedido» sobre productos que otro equipo ya había mandado
// mostraba «Error al enviar el pedido. Intenta de nuevo.». Ese error se
// reconoce para avisar que ya estaban en cocina y recargar la cuenta.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/sales/logic/kitchen_send_errors.dart';

class _KitchenRoundAlreadySent implements Exception {
  @override
  String toString() =>
      'Ya estaba en cocina: otro equipo ya envió esta ronda. No se imprimió '
      'nada.';
}

void main() {
  test('reconoce el error envuelto tal como sale del envío a cocina', () {
    final error = Exception(
      'Error al enviar orden a cocina: Exception: No hay items nuevos '
      'pendientes de enviar a cocina',
    );
    expect(isNothingPendingForKitchen(error), isTrue);
  });

  test('reconoce «Ya estaba en cocina», suelto o envuelto', () {
    expect(isNothingPendingForKitchen(_KitchenRoundAlreadySent()), isTrue);
    expect(
      isNothingPendingForKitchen(
        Exception(
          'Error al enviar orden a cocina: ${_KitchenRoundAlreadySent()}',
        ),
      ),
      isTrue,
    );
  });

  test('otros errores del envío siguen siendo errores', () {
    expect(
      isNothingPendingForKitchen(
        Exception('Error al enviar orden a cocina: SocketException: refused'),
      ),
      isFalse,
    );
    expect(
      isNothingPendingForKitchen(Exception('La orden no tiene items')),
      isFalse,
    );
  });
}

// 20-oct: con la cuenta de un mesero y la mesa abierta con el PIN de un
// administrador, la app no pedía nada y el servidor rechazaba el borrado
// (revisa la cuenta conectada, no el PIN). Ahora se pide el PIN y el
// servidor lo autoriza (20261020_0002).

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/sales/logic/removal_authorization.dart';

void main() {
  test('cuenta de mesero + PIN de administrador: pide el PIN', () {
    expect(
      removalNeedsSupervisorPin(
        operatorIsOwner: false,
        operatorCan: true,
        accountCan: false,
      ),
      isTrue,
    );
  });

  test('mesero sin permiso: pide el PIN, como siempre', () {
    expect(
      removalNeedsSupervisorPin(
        operatorIsOwner: false,
        operatorCan: false,
        accountCan: false,
      ),
      isTrue,
    );
  });

  test('la cuenta conectada tiene el permiso: no pide nada', () {
    expect(
      removalNeedsSupervisorPin(
        operatorIsOwner: false,
        operatorCan: true,
        accountCan: true,
      ),
      isFalse,
    );
  });

  test('el dueño con su sesión: no pide nada', () {
    expect(
      removalNeedsSupervisorPin(
        operatorIsOwner: true,
        operatorCan: true,
        accountCan: true,
      ),
      isFalse,
    );
  });
}

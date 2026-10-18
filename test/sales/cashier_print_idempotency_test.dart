// 17-oct: una segunda Pre-Cuenta con otro total que pasaba por la cola del
// servidor chocaba con la primera («ya encolada») y salía la VIEJA. Cada toque
// de Pre-Cuenta es su propio trabajo; la factura conserva su llave estable.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/sales/logic/cashier_print_idempotency.dart';

const _order = '0d170000-0000-4000-8000-000000000001';
const _check = '0d170000-0000-4000-8000-0000000000c1';
const _printer = '0d170000-0000-4000-8000-0000000000f1';

void main() {
  test('dos toques de Pre-Cuenta son dos trabajos distintos', () {
    final first = cashierPrintIdempotencyKey(
      type: 'precheck',
      orderId: _order,
      checkId: null,
      printerId: _printer,
      tapId: 1000,
    );
    final second = cashierPrintIdempotencyKey(
      type: 'precheck',
      orderId: _order,
      checkId: null,
      printerId: _printer,
      tapId: 2000,
    );
    expect(first, isNot(second));
    // Los reintentos de un mismo toque comparten llave: la cola los descarta.
    expect(
      cashierPrintIdempotencyKey(
        type: 'precheck',
        orderId: _order,
        checkId: null,
        printerId: _printer,
        tapId: 1000,
      ),
      first,
    );
  });

  test('la orden va primero y la impresora al final (diagnósticos)', () {
    final key = cashierPrintIdempotencyKey(
      type: 'precheck',
      orderId: _order,
      checkId: _check,
      printerId: _printer,
      tapId: 1234,
    )!;
    expect(key, startsWith('print-precheck-$_order-'));
    expect(key, contains('-$_check-'));
    expect(key, endsWith('-$_printer'));
  });

  test('la factura conserva su llave estable entre reintentos', () {
    String? invoice(int tap) => cashierPrintIdempotencyKey(
      type: 'invoice',
      orderId: _order,
      checkId: _check,
      printerId: _printer,
      tapId: tap,
    );
    expect(invoice(1), invoice(2));
    expect(invoice(1), 'print-invoice-$_order-$_check-$_printer');
  });

  test('sin orden no hay llave', () {
    expect(
      cashierPrintIdempotencyKey(
        type: 'precheck',
        orderId: '',
        checkId: null,
        printerId: _printer,
        tapId: 1,
      ),
      isNull,
    );
  });
}

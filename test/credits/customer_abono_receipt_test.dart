import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/credits/state/credit_payment_receipt.dart';
import 'package:mangopos/services/printing/credit_payment_ticket.dart';

// Lo que devuelve fn_register_customer_abono (20261123_0005): 4000 en
// efectivo que saldan la de 1200 (vence 10-nov) y dejan 200 en la de 3000.
Map<String, dynamic> _rpc() => {
      'code': 'AB-00008',
      'customer_id': 'c-1',
      'customer_name': 'JUAN PEREZ',
      'amount': 4000,
      'method_code': 'cash',
      'method_name': 'Efectivo',
      'reference': null,
      'created_at': '2026-11-23T15:00:00Z',
      'balance_before': 5700,
      'balance_after': 1700,
      'original_amount': 6500,
      'lines': [
        {
          'payment_id': 'p-1',
          'credit_id': 'cr-1',
          'order_id': 'o-1',
          'ncf': 'B0200000010',
          'sold_at': '2026-10-11T14:00:00Z',
          'amount': 1200,
          'balance_after': 0,
          'original_amount': 2000,
          'credit_status': 'paid',
        },
        {
          'payment_id': 'p-2',
          'credit_id': 'cr-2',
          'order_id': 'o-2',
          'ncf': null,
          'sold_at': '2026-10-21T14:00:00Z',
          'amount': 2800,
          'balance_after': 200,
          'original_amount': 3000,
          'credit_status': 'partial',
        },
      ],
    };

void main() {
  test('fromCustomerAbono: un recibo, las facturas en orden de pago', () {
    final r = CreditPaymentReceipt.fromCustomerAbono(_rpc());
    expect(r.code, 'AB-00008');
    expect(r.amount, 4000);
    expect(r.balanceAfter, 1700);
    expect(r.originalAmount, 6500);
    expect(r.isSettled, isFalse);
    expect(r.paymentId, 'p-1');
    expect(r.creditId, 'cr-1');
    expect(r.lines, hasLength(2));
    expect(r.lines.first.ncf, 'B0200000010');
    expect(r.lines.first.isSettled, isTrue);
    expect(r.lines.last.ncf, isNull);
    expect(r.lines.last.balanceAfter, 200);
  });

  test('saldar todo marca la cuenta saldada', () {
    final r = CreditPaymentReceipt.fromCustomerAbono(
      {..._rpc(), 'balance_after': 0},
    );
    expect(r.isSettled, isTrue);
  });

  test('el ticket detalla a qué facturas fue el dinero', () {
    final text = CreditPaymentTicket.build(
      receipt: CreditPaymentReceipt.fromCustomerAbono(_rpc()),
      businessName: 'Penda Express',
    ).rawText!;
    expect(text, contains('Facturas abonadas:'));
    expect(text, contains('B0200000010'));
    expect(text, contains('Saldada'));
    expect(text, contains('Venta'));
    expect(text, contains('Queda'));
    // Saldo anterior = lo que quedó + el abono.
    expect(text, contains('5,700.00'));
    expect(text, isNot(contains('CUENTA SALDADA')));
  });

  test('el abono a una sola factura no imprime el bloque', () {
    final r = CreditPaymentReceipt.fromCustomerAbono({..._rpc(), 'lines': []});
    final text = CreditPaymentTicket.build(
      receipt: r,
      businessName: 'Penda Express',
      paperWidth: 58,
    ).rawText!;
    expect(text, isNot(contains('Facturas abonadas')));
  });

  test('a 58mm el e-NCF sale entero y nada pasa de 32 columnas', () {
    final rpc = _rpc();
    (rpc['lines'] as List).first['ncf'] = 'E320000000300';
    final text = CreditPaymentTicket.build(
      receipt: CreditPaymentReceipt.fromCustomerAbono(rpc),
      businessName: 'Penda Express',
      paperWidth: 58,
    ).rawText!;
    expect(text, contains('E320000000300'));
    for (final line in text.split('\n')) {
      expect(line.length, lessThanOrEqualTo(32), reason: line);
    }
  });
}

// Comprobante de compras (E41/B11) y gastos menores (E43/B13) — 20261116_0006:
// totales, retenciones, mensajes y el ticket. La regla de verdad vive en
// fn_issue_expense_document; esto la repite.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/presentation/settings/expense_documents/expense_document_rules.dart';
import 'package:mangopos/services/printing/expense_document_ticket.dart';

void main() {
  const servicio = ExpenseLine(
    concept: 'Mantenimiento de nevera',
    unitPrice: 1000,
    itbisRate: 18,
    isService: true,
  );
  const pescado = ExpenseLine(concept: 'Pescado', quantity: 2.5, unitPrice: 300);

  group('ExpenseTotals', () {
    test('mismos números que el servidor: retención solo al servicio', () {
      final t = ExpenseTotals.of(
        const [servicio, pescado],
        itbisPct: defaultItbisWithheldPct,
        isrPct: defaultIsrWithheldPct,
      );
      expect(t.taxable, 1000);
      expect(t.exempt, 750);
      expect(t.itbis, 180);
      expect(t.total, 1930);
      expect(t.itbisWithheld, 180);
      expect(t.isrWithheld, 100);
      expect(t.netToPay, 1650);
    });

    test('un bien no lleva retención aunque tenga ITBIS', () {
      final t = ExpenseTotals.of(
        const [ExpenseLine(concept: 'Queso', unitPrice: 100, itbisRate: 18)],
        itbisPct: 100,
        isrPct: 10,
      );
      expect(t.itbisWithheld, 0);
      expect(t.isrWithheld, 0);
      expect(t.netToPay, 118);
    });

    test('% cambiados y líneas incompletas fuera', () {
      final t = ExpenseTotals.of(const [
        servicio,
        ExpenseLine(concept: '', unitPrice: 50),
        ExpenseLine(concept: 'x', quantity: 0, unitPrice: 50),
      ], itbisPct: 30, isrPct: 2);
      expect(t.total, 1180);
      expect(t.itbisWithheld, 54);
      expect(t.isrWithheld, 20);
    });
  });

  test('lo que se manda al servidor', () {
    expect(servicio.toRpc(), {
      'concept': 'Mantenimiento de nevera',
      'quantity': 1.0,
      'unit_price': 1000.0,
      'itbis_rate': 18,
      'good_service': 2,
    });
    expect(pescado.toRpc()['good_service'], 1);
    expect(
      const ExpenseLine(concept: 'x', unitPrice: 5, itbisRate: 16).isValid,
      isFalse,
    );
  });

  test('RNC o cédula del proveedor', () {
    expect(supplierTaxIdDigits('001-1234567-8'), '00112345678');
    expect(supplierTaxIdDigits('131-99999-9'), '131999999');
    expect(supplierTaxIdDigits('1234'), isNull);
    expect(supplierTaxIdDigits(null), isNull);
  });

  test('mensajes del servidor que no son emisión', () {
    expect(
      expenseDocumentResultMessage({'status': 'no_sequence', 'ncf_type': 'E41'}),
      contains('secuencia E41'),
    );
    expect(
      expenseDocumentResultMessage({
        'status': 'no_sequence_due_date',
        'ncf_type': 'E43',
      }),
      contains('vencimiento'),
    );
    expect(
      expenseDocumentResultMessage({
        'status': 'not_applicable',
        'reason': 'compra_con_ncf',
        'ncf': 'B0100000001',
      }),
      contains('B0100000001'),
    );
    expect(
      expenseDocumentResultMessage({'status': 'invalid', 'reason': 'rnc_invalido'}),
      contains('cédula'),
    );
    expect(
      expenseDocumentResultMessage({
        'status': 'issued',
        'ncf_number': 'E410000000001',
      }),
      contains('E410000000001'),
    );
  });

  group('ticket', () {
    FiscalDocument doc(String type, String ncf, {String name = 'Juan Pérez'}) =>
        FiscalDocument(
          id: 'd1',
          businessId: 'b1',
          ncfType: type,
          ncfNumber: ncf,
          customerName: name,
          customerRnc: type == 'E41' ? '00112345678' : null,
          subtotal: 1750,
          taxableAmount: 1000,
          itbisAmount: 180,
          total: 1930,
          status: 'active',
          issuedAt: DateTime.utc(2026, 11, 16, 15),
          isElectronic: true,
          ecfStatus: 'sent',
        );

    final lines = [
      ExpenseTicketLine.fromRow({
        'product_name': 'Mantenimiento de nevera',
        'quantity': 1,
        'unit_price': 1000,
        'tax_rate': 18,
        'tax_amount': 180,
        'total': 1180,
        'good_service': 2,
      }),
      ExpenseTicketLine.fromRow({
        'product_name': 'Pescado',
        'quantity': 2.5,
        'unit_price': 300,
        'tax_rate': 0,
        'tax_amount': 0,
        'total': 750,
        'good_service': 1,
      }),
    ];

    test('compras: proveedor, condición, retenciones y neto', () {
      final text = ExpenseDocumentTicket.build(
        doc: doc('E41', 'E410000000001'),
        lines: lines,
        onCredit: true,
        itbisWithheld: 180,
        isrWithheld: 100,
        businessName: 'MI NEGOCIO',
      ).rawText;
      expect(text, contains('COMPROBANTE DE COMPRAS'));
      expect(text, contains('E410000000001'));
      expect(text, contains('Proveedor:'));
      expect(text, contains('00112345678'));
      expect(text, contains('Credito'));
      expect(text, contains('Mantenimiento de nevera (S)'));
      expect(text, contains('Pescado (E)'));
      expect(text, contains('2.5 x'));
      expect(text, contains('ITBIS retenido'));
      expect(text, contains('ISR retenido'));
      expect(text, contains('NETO A PAGAR'));
      expect(text, contains('1,650.00'));
      expect(text, contains('Recibido conforme'));
    });

    test('gasto menor: sin proveedor ni retenciones', () {
      final text = ExpenseDocumentTicket.build(
        doc: doc('E43', 'E430000000001', name: 'Gastos menores'),
        lines: [lines[1]],
        onCredit: false,
        itbisWithheld: 0,
        isrWithheld: 0,
        businessName: 'MI NEGOCIO',
      ).rawText;
      expect(text, contains('GASTOS MENORES'));
      expect(text, contains('e-CF 43'));
      expect(text, isNot(contains('Proveedor:')));
      expect(text, isNot(contains('Referencia:')));
      expect(text, isNot(contains('NETO A PAGAR')));
      expect(text, isNot(contains('Condicion:')));
    });
  });
}

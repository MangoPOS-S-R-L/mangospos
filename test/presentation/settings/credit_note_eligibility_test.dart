// Gestión de Notas de Crédito: qué factura se puede anular con nota ANTES de
// anularla. Espejo de fn_issue_credit_note (20261104_0002): solo crédito
// fiscal (B01/E31), activa, que la DGII conozca y con su cobro.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/settings/credit_notes/credit_note_eligibility.dart';

Map<String, dynamic> _doc({
  String type = 'E31',
  String status = 'active',
  bool electronic = true,
  String? ecfStatus = 'accepted',
  String? alanubeId = 'al-1',
  String? paymentId = 'pay-1',
  bool paymentCompleted = true,
}) => {
  'ncf_type': type,
  'ncf_number': '${type}0000000123',
  'status': status,
  'is_electronic': electronic,
  'ecf_status': ecfStatus,
  'alanube_document_id': alanubeId,
  'payment_id': paymentId,
  'payment_completed': paymentCompleted,
};

void main() {
  test('E31 aceptada y cobrada: se puede', () {
    expect(creditNoteBlockReason(_doc()), isNull);
  });

  test('B01 de papel cobrada: se puede', () {
    expect(
      creditNoteBlockReason(
        _doc(type: 'B01', electronic: false, ecfStatus: null, alanubeId: null),
      ),
      isNull,
    );
  });

  test('consumo y gubernamental no llevan nota', () {
    for (final type in ['E32', 'B02', 'E45', 'B15']) {
      expect(
        creditNoteBlockReason(_doc(type: type)),
        contains('no es de crédito fiscal'),
        reason: type,
      );
    }
  });

  test('ya anulada: se manda a Pendientes', () {
    expect(
      creditNoteBlockReason(_doc(status: 'cancelled')),
      contains('Pendientes'),
    );
  });

  test('rechazada por la DGII o sin enviar: no', () {
    expect(
      creditNoteBlockReason(_doc(ecfStatus: 'rejected')),
      contains('rechazó'),
    );
    expect(
      creditNoteBlockReason(_doc(alanubeId: null, ecfStatus: 'pending')),
      contains('no llegó a la DGII'),
    );
  });

  test('sin cobro completado: no se puede anular desde aquí', () {
    expect(
      creditNoteBlockReason(_doc(paymentCompleted: false)),
      contains('cobro'),
    );
    expect(creditNoteBlockReason(_doc(paymentId: null)), contains('cobro'));
  });
}

// Nota de débito (E33 / B03) — 20261116_0003: elegibilidad, totales, mensajes
// y el ticket. La regla de verdad vive en fn_issue_debit_note; esto la repite.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/presentation/settings/credit_notes/debit_note_rules.dart';
import 'package:mangopos/services/printing/debit_note_ticket.dart';

Map<String, dynamic> _doc({
  String type = 'E31',
  String status = 'active',
  bool electronic = true,
  String ecfStatus = 'accepted',
  String? alanubeId = '01ALANUBE',
  String ncf = 'E310000000010',
}) => {
  'ncf_type': type,
  'ncf_number': ncf,
  'status': status,
  'is_electronic': electronic,
  'ecf_status': ecfStatus,
  'alanube_document_id': alanubeId,
};

void main() {
  group('debitNoteBlockReason', () {
    test('cualquier e-CF de venta aceptado', () {
      for (final t in ['E31', 'E32', 'E44', 'E45']) {
        expect(debitNoteBlockReason(_doc(type: t)), isNull, reason: t);
      }
    });

    test('papel de venta, sin pasar por la DGII', () {
      for (final t in ['B01', 'B02', 'B14', 'B15', 'B16']) {
        expect(
          debitNoteBlockReason(
            _doc(type: t, electronic: false, ecfStatus: 'pending', alanubeId: null),
          ),
          isNull,
          reason: t,
        );
      }
    });

    test('no sobre notas, ni anuladas, ni e-CF sin aceptar', () {
      expect(debitNoteBlockReason(_doc(type: 'E34')), contains('nota'));
      expect(debitNoteBlockReason(_doc(type: 'E33')), contains('nota'));
      expect(debitNoteBlockReason(_doc(status: 'cancelled')), contains('anulada'));
      expect(debitNoteBlockReason(_doc(ecfStatus: 'sent')), contains('DGII'));
      expect(debitNoteBlockReason(_doc(alanubeId: null)), contains('DGII'));
      expect(debitNoteBlockReason(_doc(type: 'B11', electronic: false)), contains('venta'));
      expect(debitNoteBlockReason(_doc(ncf: ' ')), contains('NCF'));
    });
  });

  group('DebitNoteTotals', () {
    test('ITBIS por línea, exento aparte, igual que el servidor', () {
      final t = DebitNoteTotals.of(const [
        DebitNoteLine(concept: 'Servicio', amount: 100),
        DebitNoteLine(concept: 'Agua', amount: 50.5, itbisRate: 0),
      ]);
      expect(t.taxable, 100);
      expect(t.exempt, 50.5);
      expect(t.itbis, 18);
      expect(t.subtotal, 150.5);
      expect(t.total, 168.5);
    });

    test('las líneas incompletas no suman', () {
      final t = DebitNoteTotals.of(const [
        DebitNoteLine(concept: '', amount: 100),
        DebitNoteLine(concept: 'x', amount: 0),
        DebitNoteLine(concept: 'Recargo', amount: 10),
      ]);
      expect(t.total, 11.8);
    });

    test('redondeo al centavo por línea', () {
      // 33.33 × 18 % = 5.9994 → 6.00
      expect(const DebitNoteLine(concept: 'x', amount: 33.33).itbis, 6);
      expect(const DebitNoteLine(concept: 'x', amount: 33.33).total, 39.33);
    });

    test('lo que se manda al servidor', () {
      expect(
        const DebitNoteLine(concept: '  Recargo ', amount: 10.005, itbisRate: 0).toRpc(),
        {'concept': 'Recargo', 'amount': 10.01, 'itbis_rate': 0},
      );
      expect(const DebitNoteLine(concept: 'x', amount: 5, itbisRate: 16).isValid, isFalse);
    });
  });

  test('mensajes del servidor que no son emisión', () {
    expect(debitNoteResultMessage({'status': 'no_sequence', 'ncf_type': 'E33'}),
        contains('secuencia E33'));
    expect(
      debitNoteResultMessage({'status': 'no_sequence_due_date', 'ncf_type': 'E33'}),
      contains('vencimiento'),
    );
    expect(
      debitNoteResultMessage({'status': 'not_applicable', 'reason': 'no_aceptado'}),
      contains('DGII'),
    );
    expect(debitNoteResultMessage({'status': 'invalid', 'reason': 'sin_motivo'}),
        contains('motivo'));
    expect(
      debitNoteResultMessage({'status': 'issued', 'ncf_number': 'E330000000001'}),
      contains('E330000000001'),
    );
  });

  test('ticket: título, NCF que modifica, cargos, exento, ITBIS y total', () {
    final note = FiscalDocument(
      id: 'n1',
      businessId: 'b1',
      ncfType: 'E33',
      ncfNumber: 'E330000000001',
      customerName: 'CLIENTE SRL',
      customerRnc: '131999999',
      subtotal: 150.5,
      taxableAmount: 100,
      itbisAmount: 18,
      total: 168.5,
      status: 'active',
      issuedAt: DateTime.utc(2026, 11, 16, 15),
      isElectronic: true,
      ecfStatus: 'sent',
    );
    final text = DebitNoteTicket.build(
      note: note,
      originalNcf: 'E310000000010',
      reason: 'Servicio adicional',
      lines: const [
        DebitNoteTicketLine(concept: 'Servicio', amount: 100, itbisRate: 18),
        DebitNoteTicketLine(concept: 'Agua', amount: 50.5, itbisRate: 0),
      ],
      businessName: 'MI NEGOCIO',
    ).rawText;
    expect(text, contains('NOTA DE DEBITO'));
    expect(text, contains('E330000000001'));
    expect(text, contains('Modifica NCF:'));
    expect(text, contains('E310000000010'));
    expect(text, contains('Servicio adicional'));
    expect(text, contains('Agua (E)'));
    expect(text, contains('Exento'));
    expect(text, contains('ITBIS 18%'));
    expect(text, contains('168.50'));
    expect(text, contains('Enviada a la DGII'));
  });
}

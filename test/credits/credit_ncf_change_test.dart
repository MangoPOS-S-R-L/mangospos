import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/credits/state/credit_ncf_change.dart';

CreditInvoiceInfo _inv(
  String type, {
  bool electronic = false,
  String? status,
  bool sent = false,
}) =>
    CreditInvoiceInfo(
      id: 'fd',
      ncf: '${type}00000040',
      type: type,
      isElectronic: electronic,
      ecfStatus: status,
      sentToDgii: sent,
    );

void main() {
  group('ncfChangeEffect (espejo del paso 4 de 20261123_0006)', () {
    test('B02 papel: se anula sin nota', () {
      expect(ncfChangeEffect(_inv('B02')), NcfChangeEffect.annulOnly);
    });
    test('B01 papel: nota B04', () {
      expect(ncfChangeEffect(_inv('B01')), NcfChangeEffect.paperNote);
    });
    test('e-CF aceptado: nota E34', () {
      expect(
        ncfChangeEffect(
            _inv('E32', electronic: true, status: 'accepted', sent: true)),
        NcfChangeEffect.electronicNote,
      );
    });
    test('e-CF que nunca salió o rechazado: sin nota', () {
      expect(ncfChangeEffect(_inv('E32', electronic: true)),
          NcfChangeEffect.annulOnly);
      expect(
        ncfChangeEffect(
            _inv('E32', electronic: true, status: 'rejected', sent: true)),
        NcfChangeEffect.annulOnly,
      );
    });
    test('e-CF esperando a la DGII: no todavía', () {
      expect(
        ncfChangeEffect(
            _inv('E32', electronic: true, status: 'sent', sent: true)),
        NcfChangeEffect.waitDgii,
      );
    });
  });

  group('ncfChangeTargets', () {
    test('papel: los de venta con números, menos el actual', () {
      expect(
        ncfChangeTargets(
          currentType: 'B02',
          currentIsElectronic: false,
          availableTypes: ['B01', 'B02', 'B04', 'B14'],
        ),
        ['B01', 'B14'],
      );
    });
    test('e-CF: nunca vuelve a papel, sin notas', () {
      expect(
        ncfChangeTargets(
          currentType: 'E32',
          currentIsElectronic: true,
          availableTypes: ['B01', 'B02', 'E31', 'E32', 'E34'],
          ecfEnabled: true,
        ),
        ['E31'],
      );
    });
    test('papel con su e-CF gemelo cargado: solo el e-CF', () {
      expect(
        ncfChangeTargets(
          currentType: 'B02',
          currentIsElectronic: false,
          availableTypes: ['B01', 'B02', 'E31'],
        ),
        ['E31'],
      );
    });
  });

  test('explicación según el efecto', () {
    expect(
      ncfChangeExplanation(
          _inv('E32', electronic: true, status: 'accepted', sent: true), 'E31'),
      contains('nota de crédito E34'),
    );
    expect(ncfChangeExplanation(_inv('B01'), 'B02'), contains('B04'));
    expect(ncfChangeExplanation(_inv('B02'), 'B01'), contains('se anula'));
  });

  test('resultado', () {
    final r = CreditNcfChangeResult.fromMap({
      'original_ncf': 'B0100000011',
      'note_id': 'n',
      'note_ncf': 'B0400000001',
      'new_id': 'x',
      'new_ncf': 'B0200000041',
      'new_type': 'B02',
      'is_electronic': false,
    });
    expect(r.summary, 'B0100000011 → B0200000041 (nota B0400000001).');
    final sinNota = CreditNcfChangeResult.fromMap({
      'original_ncf': 'B0200000040',
      'note_id': null,
      'note_ncf': null,
      'new_id': 'x',
      'new_ncf': 'B0100000011',
    });
    expect(sinNota.noteId, isNull);
    expect(sinNota.summary, 'B0200000040 → B0100000011.');
  });

  group('creditNcfChangeErrorMessage', () {
    test('falta la migración', () {
      expect(
        creditNcfChangeErrorMessage(Exception(
            'PostgrestException(message: Could not find the function public.fn_credit_change_ncf_type, code: PGRST202)')),
        contains('20261123_0006'),
      );
    });
    test('trae el texto del servidor sin la cola de PostgREST', () {
      expect(
        creditNcfChangeErrorMessage(Exception(
            'PostgrestException(message: NCF_CHANGE_RETRY: E320000000303 todavía no tiene respuesta de la DGII (sent); intenta en unos minutos, code: P0001, details: null)')),
        'E320000000303 todavía no tiene respuesta de la DGII (sent); intenta en unos minutos',
      );
    });
    test('permiso', () {
      expect(
        creditNcfChangeErrorMessage(Exception('NCF_CHANGE_DENIED')),
        'No tienes permiso para cambiar comprobantes.',
      );
    });
  });
}

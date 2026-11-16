import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';

/// La nota de venta se enciende desde el dashboard (16-nov-2026). La POS solo
/// la lee, y no hay ciclo de «N notas por factura».
void main() {
  group('Nota de venta en las banderas del negocio', () {
    test('sin la columna queda apagada', () {
      expect(BusinessFeatures.fromMap({}).salesNoteEnabled, isFalse);
    });

    test('se enciende solo con sales_note_enabled, sin depender del ciclo', () {
      expect(
        BusinessFeatures.fromMap({'sales_note_enabled': true}).salesNoteEnabled,
        isTrue,
      );
      expect(
        BusinessFeatures.fromMap({'sales_note_enabled': false}).salesNoteEnabled,
        isFalse,
      );
    });

    test('la POS no escribe la nota de venta al guardar sus banderas', () {
      // Guardar cocina, delivery, etc. no puede pisar lo que el dueño puso en
      // el dashboard con lo que esta POS tenga en caché.
      final payload = PosSettingsRepository.businessFeaturesPayload(
        'b1',
        const BusinessFeatures(
          salesNoteEnabled: true,
          salesNotePrefix: 'NOTA-',
          kitchenEnabled: false,
        ),
      );
      expect(payload.keys.where((k) => k.startsWith('sales_note')), isEmpty);
      expect(payload['business_id'], 'b1');
      expect(payload['kitchen_enabled'], isFalse);
    });
  });
}

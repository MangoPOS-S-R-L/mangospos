import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/fiscal/ncf_types.dart';

/// Distinguir e-CF de NCF de papel decide si el cobro consulta a la DGII o
/// no, y por lo tanto si la UI promete una espera que existe.
///
/// El caso que motivó estos tests: `SalesViewModel._normalizeFiscalTypeValue`
/// le quita la letra al tipo antes de guardarlo, así que al modal de cobro le
/// llega '32' y no 'E32'. Un `startsWith('E')` sobre eso da false, el panel
/// dejaba de listar la etapa de DGII y se pintaba entero en gris mientras el
/// botón decía "Consultando con la DGII".
void main() {
  group('isElectronicNcf', () {
    test('reconoce la serie electrónica venga con letra o pelada', () {
      for (final code in ['E31', 'E32', '31', '32', '41', '46']) {
        expect(isElectronicNcf(code), isTrue, reason: code);
      }
    });

    test('reconoce la serie de papel venga con letra o pelada', () {
      for (final code in ['B01', 'B02', '01', '02', '11', '16']) {
        expect(isElectronicNcf(code), isFalse, reason: code);
      }
    });

    test('null, vacío y basura no se asumen electrónicos', () {
      // Asumir e-CF por defecto haría que la UI prometa una consulta a la
      // DGII que nunca ocurre, y el paso se quedaría girando.
      expect(isElectronicNcf(null), isFalse);
      expect(isElectronicNcf('   '), isFalse);
      expect(isElectronicNcf('99'), isFalse);
    });

    test('tolera espacios y minúsculas', () {
      expect(isElectronicNcf(' e32 '), isTrue);
      expect(isElectronicNcf(' b02 '), isFalse);
    });
  });

  group('fullNcfCode', () {
    test('repone la letra que el módulo de ventas le quita', () {
      expect(fullNcfCode('32'), 'E32');
      expect(fullNcfCode('02'), 'B02');
      expect(fullNcfCode('31'), 'E31');
      expect(fullNcfCode('01'), 'B01');
    });

    test('respeta el código que ya viene completo', () {
      expect(fullNcfCode('E31'), 'E31');
      expect(fullNcfCode('B02'), 'B02');
    });

    test('un sufijo desconocido se devuelve tal cual, sin inventar serie', () {
      // Mejor mostrar '99' que afirmar 'B99' o 'E99': si DGII agrega un
      // código, preferimos que se note que no lo conocemos.
      expect(fullNcfCode('99'), '99');
    });

    test('sin código no hay chip', () {
      expect(fullNcfCode(null), isNull);
      expect(fullNcfCode('  '), isNull);
    });
  });

  group('catálogo completo DGII', () {
    test('cada serie trae todos sus tipos, con nombre', () {
      expect(ncfCodesForSerie('B'), [
        'B01', 'B02', 'B03', 'B04', 'B11', 'B12', 'B13', 'B14', 'B15', 'B16',
        'B17',
      ]);
      expect(ncfCodesForSerie('E'), [
        'E31', 'E32', 'E33', 'E34', 'E41', 'E43', 'E44', 'E45', 'E46', 'E47',
      ]);
      for (final code in [...ncfCodesForSerie('B'), ...ncfCodesForSerie('E')]) {
        expect(ncfTypeName(code), isNot(code), reason: code);
      }
    });

    test('pelados nuevos reponen su serie', () {
      expect(fullNcfCode('12'), 'B12');
      expect(fullNcfCode('17'), 'B17');
      expect(fullNcfCode('47'), 'E47');
    });
  });

  group('tipos del cobro', () {
    test('notas y comprobantes de compra no facturan una venta', () {
      for (final code in ['B03', 'B04', 'E33', 'E34', 'B11', 'B13', 'E41',
          'E43', 'B17', 'E47', 'B12', 'E46']) {
        expect(isSaleNcfType(code), isFalse, reason: code);
      }
    });

    test('venta: consumo, crédito fiscal, especiales, gubernamental', () {
      for (final code in ['B01', 'B02', 'B14', 'B15', 'B16', 'E31', 'E32',
          'E44', 'E45', '15', '45']) {
        expect(isSaleNcfType(code), isTrue, reason: code);
      }
    });

    test('e-CF sin envío a la DGII no se pueden usar; el papel sí', () {
      expect(canUseNcfType('E46'), isFalse);
      // Nota de débito: se envía desde 20261116_0003.
      expect(canUseNcfType('E33'), isTrue);
      // Compras y gastos menores: se envían desde 20261116_0006.
      expect(canUseNcfType('E41'), isTrue);
      expect(canUseNcfType('E43'), isTrue);
      expect(canUseNcfType('E47'), isFalse);
      expect(canUseNcfType('E34'), isTrue);
      expect(canUseNcfType('E45'), isTrue);
      expect(canUseNcfType('B13'), isTrue);
      expect(canUseNcfType('B04'), isTrue);
    });

    test('RNC del comprador: crédito fiscal, especiales y gubernamental', () {
      for (final code in ['B01', 'B14', 'B15', 'E31', 'E44', 'E45', '15']) {
        expect(ncfRequiresBuyerRnc(code), isTrue, reason: code);
      }
      for (final code in ['B02', 'E32', 'B16', null]) {
        expect(ncfRequiresBuyerRnc(code), isFalse, reason: '$code');
      }
    });

    test('vencimiento de secuencia: e-CF menos E32 y E34', () {
      expect(ncfRequiresSequenceDueDate('E31'), isTrue);
      expect(ncfRequiresSequenceDueDate('E45'), isTrue);
      expect(ncfRequiresSequenceDueDate('E32'), isFalse);
      expect(ncfRequiresSequenceDueDate('E34'), isFalse);
      expect(ncfRequiresSequenceDueDate('B01'), isFalse);
    });

    test('notas de crédito/débito', () {
      expect(isNcfNote('B04'), isTrue);
      expect(isNcfNote('E34'), isTrue);
      expect(isNcfNote('E33'), isTrue);
      expect(isNcfNote('E31'), isFalse);
      expect(isNcfNote(null), isFalse);
    });

    test('pista en la pantalla de secuencias', () {
      expect(ncfTypeUsageHint('B02'), isNull);
      expect(ncfTypeUsageHint('E34'), contains('notas de crédito'));
      expect(ncfTypeUsageHint('E33'), contains('notas de débito'));
      expect(ncfTypeUsageHint('B03'), contains('notas de débito'));
      expect(ncfTypeUsageHint('E46'), contains('todavía no'));
      expect(ncfTypeUsageHint('B11'), contains('Comprobante de compras'));
      expect(ncfTypeUsageHint('E43'), contains('Gastos menores'));
      expect(ncfTypeUsageHint('B12'), contains('No sale en el cobro'));
    });

    test('compras y gastos: no son ventas', () {
      for (final code in ['B11', 'E41', 'B13', 'E43', 'B17', 'E47', '41']) {
        expect(isExpenseNcfType(code), isTrue, reason: code);
        expect(isSaleNcfType(code), isFalse, reason: code);
      }
      for (final code in ['B01', 'E32', 'E33', 'E34', 'B12', null]) {
        expect(isExpenseNcfType(code), isFalse, reason: '$code');
      }
    });
  });

  group('negocio electrónico: no ofrecer papel (20261118_0002)', () {
    test('cada tipo de venta en papel tiene su e-CF; B16 y lo demás no', () {
      expect(electronicTwinOfPaperSale('01'), 'E31');
      expect(electronicTwinOfPaperSale('B02'), 'E32');
      expect(electronicTwinOfPaperSale('14'), 'E44');
      expect(electronicTwinOfPaperSale('B15'), 'E45');
      expect(electronicTwinOfPaperSale('B16'), isNull);
      expect(electronicTwinOfPaperSale('E32'), isNull);
      expect(electronicTwinOfPaperSale('B04'), isNull);
    });

    test('con E31/E32 activos, B01/B02 no se ofrecen; sin el e-CF, sí', () {
      const ecf = ['B01', 'B02', 'B04', 'E31', 'E32', 'E34'];
      expect(offeredSaleNcfType('B01', ecf), isFalse);
      expect(offeredSaleNcfType('02', ecf), isFalse);
      expect(offeredSaleNcfType('E31', ecf), isTrue);
      expect(offeredSaleNcfType('32', ecf), isTrue);
      // Notas: nunca al cobrar.
      expect(offeredSaleNcfType('B04', ecf), isFalse);
      expect(offeredSaleNcfType('E34', ecf), isFalse);
      // Negocio en papel (o sin el e-CF de ese tipo): el B sigue.
      expect(offeredSaleNcfType('B01', ['B01', 'B02']), isTrue);
      expect(offeredSaleNcfType('B15', ['B15', 'E31', 'E32']), isTrue);
    });
  });
}

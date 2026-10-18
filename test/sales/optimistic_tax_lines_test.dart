// 17-oct, MESA78: mientras 1 CHILAQUILES + 2 BURRITO estaban sin enviar (y sin
// internet), la pantalla les sumaba el 10% de Ley: total RD$13,309.50 contra
// RD$13,140 del servidor, que solo les cobra ITBIS (no tienen Ley vinculada).
// La estimación del ítem nuevo usaba TODOS los impuestos del negocio.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/tax/tax_engine.dart';
import 'package:mangopos/presentation/sales/logic/optimistic_tax_lines.dart';

const _itbis = TaxDef(name: 'ITBIS', rate: 18);
const _ley = TaxDef(name: '10% De Ley', rate: 10, applyOnTakeout: false);
const _business = [_itbis, _ley];

final _now = DateTime(2026, 10, 17, 22);

double _sum(Iterable<double> values) => values.fold(0.0, (a, b) => a + b);

void main() {
  test('producto solo con ITBIS (precio incluido): no se le suma Ley', () {
    // 1 chilaquiles (700) + 2 burritos (650 c/u) = 2,000 con ITBIS incluido.
    const base = 2000 / 1.18;
    final lines = synthesizeOptimisticTaxLines(
      businessTaxes: _business,
      productTaxNames: productTaxNameSet([
        {'name': 'ITBIS', 'rate': 18, 'is_active': true},
      ]),
      origin: SaleOrigin.zone,
      takeout: false,
      taxBase: base,
      orderItemId: 'tmp_1',
      timestamp: _now,
    );

    expect(lines.map((l) => l.taxName), ['ITBIS']);
    // Base + ITBIS = el precio con impuesto: el total no salta al responder
    // el servidor (antes sumaba 169.49 de Ley).
    expect(base + _sum(lines.map((l) => l.amount)), closeTo(2000, 0.01));
  });

  test('producto con ITBIS y Ley: lleva los dos', () {
    final lines = synthesizeOptimisticTaxLines(
      businessTaxes: _business,
      productTaxNames: productTaxNameSet([
        {'name': 'ITBIS', 'rate': 18},
        {'name': '10% de ley', 'rate': 10},
      ]),
      origin: SaleOrigin.zone,
      takeout: false,
      taxBase: 1000,
      orderItemId: 'tmp_2',
      timestamp: _now,
    );

    expect(lines.map((l) => l.taxName), ['ITBIS', '10% De Ley']);
    expect(lines.map((l) => l.amount), [180.0, 100.0]);
  });

  test(
    'producto sin impuestos vinculados: ninguno (igual que el servidor)',
    () {
      final lines = synthesizeOptimisticTaxLines(
        businessTaxes: _business,
        productTaxNames: productTaxNameSet(const []),
        origin: SaleOrigin.zone,
        takeout: false,
        taxBase: 500,
        orderItemId: 'tmp_3',
        timestamp: _now,
      );

      expect(lines, isEmpty);
    },
  );

  test('sin datos del producto: los del negocio, como antes', () {
    final lines = synthesizeOptimisticTaxLines(
      businessTaxes: _business,
      productTaxNames: productTaxNameSet(null),
      origin: SaleOrigin.zone,
      takeout: false,
      taxBase: 1000,
      orderItemId: 'tmp_4',
      timestamp: _now,
    );

    expect(lines.map((l) => l.taxName), ['ITBIS', '10% De Ley']);
  });

  test('para llevar y origen siguen filtrando como antes', () {
    final takeout = synthesizeOptimisticTaxLines(
      businessTaxes: _business,
      productTaxNames: {'itbis', '10% de ley'},
      origin: SaleOrigin.zone,
      takeout: true,
      taxBase: 1000,
      orderItemId: 'tmp_5',
      timestamp: _now,
    );
    expect(takeout.map((l) => l.taxName), ['ITBIS']);

    final quickOnly = synthesizeOptimisticTaxLines(
      businessTaxes: const [
        _itbis,
        TaxDef(name: '10% De Ley', rate: 10, applyOnQuick: false),
      ],
      productTaxNames: {'itbis', '10% de ley'},
      origin: SaleOrigin.quick,
      takeout: false,
      taxBase: 1000,
      orderItemId: 'tmp_6',
      timestamp: _now,
    );
    expect(quickOnly.map((l) => l.taxName), ['ITBIS']);
  });

  test('las líneas conservan el formato de ids provisionales', () {
    final lines = synthesizeOptimisticTaxLines(
      businessTaxes: _business,
      productTaxNames: null,
      origin: SaleOrigin.zone,
      takeout: false,
      taxBase: 100,
      orderItemId: 'tmp_7',
      timestamp: _now,
    );

    expect(lines.first.taxId, 'tmp_tax_ITBIS');
    expect(lines.first.orderItemId, 'tmp_7');
    expect(lines.first.id, 'tmp_tl_${_now.microsecondsSinceEpoch}_0');
  });
}

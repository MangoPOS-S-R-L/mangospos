import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/inventory/purchase_cost_guard.dart';

String _money(double v) => 'RD\$${v.toStringAsFixed(2)}';

void main() {
  group('checkPurchaseLineCost', () {
    test('unidades escritas como cajas (210 «Caja x84» a 36.31)', () {
      // Lo que guarda la línea: 36.31 por caja ÷ 84 = 0.4323 por unidad.
      final w = checkPurchaseLineCost(
        baseUnitCost: 36.31 / 84,
        referenceCost: 36.31,
        packSize: 84,
      );
      expect(w?.issue, PurchaseCostIssue.unitsInPackField);
      final text = w!.describe(
        qty: 210,
        packSize: 84,
        purchaseUnit: 'Caja x84',
        baseUnit: 'unidad',
        money: _money,
      );
      expect(text, startsWith('210 Caja x84 × 84 = 17,640 ea a RD\$0.43 c/u'));
      expect(text, contains('hoy cuesta RD\$36.31'));
    });

    test('el patrón aguanta que el precio haya cambiado un poco', () {
      final w = checkPurchaseLineCost(
        baseUnitCost: 40 / 84,
        referenceCost: 36.31,
        packSize: 84,
      );
      expect(w?.issue, PurchaseCostIssue.unitsInPackField);
    });

    test('caja bien escrita: no pregunta', () {
      expect(
        checkPurchaseLineCost(
          baseUnitCost: 3050 / 84,
          referenceCost: 36.31,
          packSize: 84,
        ),
        isNull,
      );
    });

    test('subida o bajada dentro de ×3: no pregunta', () {
      expect(checkPurchaseLineCost(baseUnitCost: 100, referenceCost: 40), isNull);
      expect(checkPurchaseLineCost(baseUnitCost: 15, referenceCost: 40), isNull);
    });

    test('costo muy alto sin empaque', () {
      final w = checkPurchaseLineCost(baseUnitCost: 2778, referenceCost: 173.6);
      expect(w?.issue, PurchaseCostIssue.costTooHigh);
      expect(
        w!.describe(
          qty: 10,
          packSize: 1,
          purchaseUnit: '',
          baseUnit: 'lb',
          money: _money,
        ),
        contains('16 veces más caro'),
      );
    });

    test('costo muy bajo que NO es el patrón del empaque', () {
      final w = checkPurchaseLineCost(
        baseUnitCost: 1,
        referenceCost: 36.31,
        packSize: 12,
      );
      expect(w?.issue, PurchaseCostIssue.costTooLow);
      expect(
        w!.describe(
          qty: 5,
          packSize: 12,
          purchaseUnit: 'Caja',
          baseUnit: 'unidad',
          money: _money,
        ),
        contains('36 veces más barato'),
      );
    });

    test('sin costo de referencia o línea gratis: no hay contra qué comparar', () {
      expect(checkPurchaseLineCost(baseUnitCost: 0.43, referenceCost: 0), isNull);
      expect(checkPurchaseLineCost(baseUnitCost: 0, referenceCost: 36.31), isNull);
    });

    test('las veces con decimal por debajo de 10', () {
      final w = checkPurchaseLineCost(baseUnitCost: 150, referenceCost: 40);
      expect(
        w!.describe(
          qty: 1,
          packSize: 1,
          purchaseUnit: '',
          baseUnit: 'lb',
          money: _money,
        ),
        contains('3.8 veces más caro'),
      );
    });
  });
}

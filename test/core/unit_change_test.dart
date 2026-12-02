import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/inventory/unit_change.dart';

void main() {
  group('suggestUnitFactor', () {
    test('lb → oz = 16 (la onza toma el peso de la libra)', () {
      expect(suggestUnitFactor(from: 'lb', to: 'oz'), closeTo(16, 1e-9));
    });

    test('g → oz = 1/28.35 (el parmesano de Penda)', () {
      expect(
        suggestUnitFactor(from: 'g', to: 'oz'),
        closeTo(1 / 28.349523125, 1e-12),
      );
    });

    test('la misma unidad escrita de otra forma es factor 1', () {
      expect(suggestUnitFactor(from: 'LIBRA', to: 'lb'), 1);
      expect(suggestUnitFactor(from: 'gr', to: 'g'), 1);
    });

    test('unidad → g sin equivalencia: hay que preguntarlo', () {
      expect(suggestUnitFactor(from: 'unidad', to: 'g'), isNull);
    });

    test('unidad → g con equivalencia propia (1 ea = 226.8 g)', () {
      expect(
        suggestUnitFactor(
          from: 'unidad',
          to: 'g',
          conversionUnit: 'g',
          conversionFactor: 226.796185,
        ),
        closeTo(226.796185, 1e-9),
      );
    });

    test('unidad → oz con equivalencia en g pasa por la conversión', () {
      expect(
        suggestUnitFactor(
          from: 'unidad',
          to: 'oz',
          conversionUnit: 'g',
          conversionFactor: 226.796185,
        ),
        closeTo(8, 1e-6),
      );
    });

    test('peso ↔ volumen no se adivina (L → lb)', () {
      expect(suggestUnitFactor(from: 'L', to: 'lb'), isNull);
    });
  });

  group('UnitChangePreview', () {
    final map = {
      'unit': 'lb',
      'cost': 173.6,
      'stock': [
        {'warehouse': 'Cocina', 'quantity': 3},
        {'warehouse': 'Principal', 'quantity': 62},
      ],
      'recipe_lines': 18,
      'recipe_lines_other_unit': 1,
      'open_purchase_lines': 1,
      'direct_products': 0,
      'blockers': <String>[],
    };

    test('lee la vista previa del servidor', () {
      final p = UnitChangePreview.fromMap(map);
      expect(p.stock, hasLength(2));
      expect(p.stock.last.quantity, 62);
      expect(p.recipeLines, 18);
      expect(p.recipeLinesOtherUnit, 1);
      expect(p.blockerFor(16), isNull);
    });

    test('un bloqueo del servidor manda', () {
      final p = UnitChangePreview.fromMap({
        ...map,
        'blockers': ['1 traslado(s) en camino: recíbelos o anúlalos primero'],
      });
      expect(p.blockerFor(16), contains('traslado'));
    });

    test('capas de costo: se cuentan y no bloquean (20261201_0001)', () {
      final p = UnitChangePreview.fromMap({...map, 'cost_layers': 4});
      expect(p.costLayers, 4);
      expect(p.blockerFor(16), isNull);
      expect(UnitChangePreview.fromMap(map).costLayers, 0);
    });

    test('producto ligado directo: solo factor 1', () {
      final p = UnitChangePreview.fromMap({...map, 'direct_products': 1});
      expect(p.blockerFor(16), isNotNull);
      expect(p.blockerFor(1), isNull);
    });
  });

  group('UnitChangeResult', () {
    test('lee la ficha convertida y arma el resumen', () {
      final r = UnitChangeResult.fromMap({
        'old_unit': 'lb',
        'new_unit': 'oz',
        'factor': 16,
        'stock_adjustments': 2,
        'recipe_lines': 18,
        'open_purchase_lines': 1,
        'item': {
          'unit': 'oz',
          'cost': 10.85,
          'min_stock': 160,
          'max_stock': null,
          'purchase_unit': 'lb',
          'pack_size': 16,
        },
      });
      expect(r.unit, 'oz');
      expect(r.cost, 10.85);
      expect(r.maxStock, isNull);
      expect(r.packSize, 16);
      expect(r.summary, contains('18 línea(s) de receta'));
      expect(r.summary, startsWith('lb → oz'));
    });
  });

  group('unitChangeErrorMessage', () {
    test('saca la explicación del código', () {
      expect(
        unitChangeErrorMessage(
          'PostgrestException(message: INVENTORY_UNIT_CHANGE_BLOCKED: 1 traslado(s) en camino: recíbelos o anúlalos primero, code: P0001)',
        ),
        '1 traslado(s) en camino: recíbelos o anúlalos primero',
      );
    });

    test('sin la migración avisa qué falta', () {
      expect(
        unitChangeErrorMessage(
          'PostgrestException(message: Could not find the function public.fn_inventory_item_change_unit, code: PGRST202)',
        ),
        contains('20261123_0001'),
      );
    });

    test('otro error: null (lo maneja FriendlyError)', () {
      expect(unitChangeErrorMessage('SocketException: Failed host lookup'), isNull);
    });
  });
}

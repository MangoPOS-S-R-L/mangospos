// Fusión de insumos duplicados (mig 20261123_0003, DH P4): vista previa,
// factor sugerido, costo que queda y mensajes.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/inventory/item_merge.dart';

Map<String, dynamic> _preview({
  Map<String, dynamic> keep = const {},
  Map<String, dynamic> drop = const {},
  bool sameUnit = false,
  List<String> blockers = const [],
  int directProducts = 0,
}) =>
    {
      'keep': {
        'id': 'k',
        'name': 'QUESO DE FREIR',
        'unit': 'lb',
        'cost': 173.6,
        'stock': 65,
        'last_purchase_at': '2026-11-01T10:00:00-04:00',
        ...keep,
      },
      'drop': {
        'id': 'd',
        'name': 'QUESO FREIR 16 OZ',
        'unit': 'oz',
        'cost': 11.5,
        'stock': 32,
        'barcode': '0742000111222',
        'last_purchase_at': '2026-11-20T10:00:00-04:00',
        ...drop,
      },
      'same_unit': sameUnit,
      'drop_stock': [
        {'warehouse': 'Principal', 'warehouse_id': 'w1', 'quantity': 32},
      ],
      'recipe_lines': 2,
      'modifier_lines': 1,
      'direct_products': directProducts,
      'open_purchase_lines': 1,
      'blockers': blockers,
      'warnings': const [],
    };

void main() {
  group('ItemMergePreview', () {
    test('lee los dos lados y lo que pasa', () {
      final p = ItemMergePreview.fromMap(_preview());
      expect(p.keep.name, 'QUESO DE FREIR');
      expect(p.drop.unit, 'oz');
      expect(p.drop.barcode, '0742000111222');
      expect(p.dropStock.single.quantity, 32);
      expect(p.recipeLines, 2);
      expect(p.openPurchaseLines, 1);
      expect(p.sameUnit, isFalse);
    });

    test('factor sugerido: oz → lb, misma unidad y por la equivalencia', () {
      expect(ItemMergePreview.fromMap(_preview()).suggestedFactor, 0.0625);
      expect(
        ItemMergePreview.fromMap(_preview(sameUnit: true)).suggestedFactor,
        1,
      );
      // 1 unidad del que sale = 226.796 g = 0.5 lb.
      final viaConversion = ItemMergePreview.fromMap(_preview(drop: {
        'unit': 'unidad',
        'conversion_unit': 'g',
        'conversion_factor': 226.796185,
      }));
      expect(viaConversion.suggestedFactor, closeTo(0.5, 1e-6));
      // Sin forma de saberlo: se pregunta.
      final unknown =
          ItemMergePreview.fromMap(_preview(drop: {'unit': 'unidad'}));
      expect(unknown.suggestedFactor, isNull);
    });

    test('costo: el del que se compró más reciente, convertido', () {
      final p = ItemMergePreview.fromMap(_preview());
      expect(p.costFromDrop, isTrue);
      expect(p.costAfter(0.0625), 184);

      final older = ItemMergePreview.fromMap(
          _preview(drop: {'last_purchase_at': '2026-10-01T10:00:00-04:00'}));
      expect(older.costFromDrop, isFalse);
      expect(older.costAfter(0.0625), 173.6);

      final keepWithoutCost = ItemMergePreview.fromMap(
          _preview(keep: {'cost': 0, 'last_purchase_at': null}));
      expect(keepWithoutCost.costFromDrop, isTrue);
    });

    test('bloqueos: los del servidor y producto directo con otro factor', () {
      final blocked = ItemMergePreview.fromMap(
          _preview(blockers: ['Hay un conteo abierto con estos insumos (PC-9)']));
      expect(blocked.blockerFor(0.0625), contains('PC-9'));

      final direct = ItemMergePreview.fromMap(_preview(directProducts: 1));
      expect(direct.blockerFor(0.0625), contains('se vende directo'));
      expect(direct.blockerFor(1), isNull);
      expect(ItemMergePreview.fromMap(_preview()).blockerFor(0.0625), isNull);
    });
  });

  test('resumen de lo que hizo el servidor', () {
    final r = ItemMergeResult.fromMap({
      'keep_id': 'k',
      'drop_id': 'd',
      'unit_converted': true,
      'stock_moves': 1,
      'recipe_lines': 1,
      'recipe_lines_summed': 1,
      'open_purchase_lines': 1,
      'cost_from': 'drop',
      'item': {'name': 'QUESO DE FREIR'},
    });
    expect(r.costFromDrop, isTrue);
    expect(
      r.summary,
      'Fusionado en «QUESO DE FREIR»: pasaron existencia, 2 línea(s) de '
      'receta y 1 compra(s) pendiente(s).',
    );
  });

  test('mensajes de error', () {
    expect(
      itemMergeErrorMessage(
          'PostgrestException(message: INVENTORY_MERGE_BLOCKED: Uno de los dos '
          'lleva lotes: la fusión no reparte existencia en lotes, code: P0001)'),
      'Uno de los dos lleva lotes: la fusión no reparte existencia en lotes',
    );
    expect(itemMergeErrorMessage('INVENTORY_MERGE_DENIED'),
        'No tienes permiso para editar insumos.');
    expect(
      itemMergeErrorMessage(
          'Could not find the function public.fn_inventory_items_merge_preview'),
      contains('20261123_0003'),
    );
    // La conversión de unidad corre por dentro y explica lo suyo.
    expect(
      itemMergeErrorMessage(
          'INVENTORY_UNIT_CHANGE_BLOCKED: «QUESO Y» se vende directo como producto'),
      '«QUESO Y» se vende directo como producto',
    );
  });
}

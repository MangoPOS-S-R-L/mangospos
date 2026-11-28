// «Fusionar con otro insumo» (DH P4): elegir el duplicado, cuál se queda,
// factor sugerido y bloqueos.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/inventory/item_merge.dart';
import 'package:mangopos/data/repositories/inventory_repository.dart';
import 'package:mangopos/presentation/inventory/view/widgets/merge_items_dialog.dart';

class _FakeRepo implements InventoryRepository {
  _FakeRepo({this.blockers = const [], this.directProducts = 0});

  final List<String> blockers;
  final int directProducts;
  final previews = <({String keep, String drop})>[];
  final merges = <({String keep, String drop, double factor, String? reason})>[];

  static const _items = {
    'e1': {'name': 'QUESO DE FREIR', 'unit': 'lb', 'cost': 173.6,
           'last_purchase_at': '2026-11-01T10:00:00-04:00'},
    'd1': {'name': 'QUESO FREIR 16 OZ', 'unit': 'oz', 'cost': 11.5,
           'last_purchase_at': '2026-11-20T10:00:00-04:00'},
  };

  @override
  Future<List<({String id, String name, String unit, String sku, String barcode})>>
      getMergeCandidates(String businessId) async => [
            (id: 'e1', name: 'QUESO DE FREIR', unit: 'lb', sku: 'Q-001', barcode: ''),
            (id: 'd1', name: 'QUESO FREIR 16 OZ', unit: 'oz', sku: '', barcode: '0742000111222'),
            (id: 'x9', name: 'SALSA CASA', unit: 'oz', sku: '', barcode: ''),
          ];

  @override
  Future<ItemMergePreview> getItemMergePreview({
    required String keepId,
    required String dropId,
  }) async {
    previews.add((keep: keepId, drop: dropId));
    return ItemMergePreview.fromMap({
      'keep': {'id': keepId, ..._items[keepId]!},
      'drop': {'id': dropId, ..._items[dropId]!},
      'same_unit': false,
      'drop_stock': [
        {'warehouse': 'Principal', 'quantity': dropId == 'd1' ? 32 : 4},
      ],
      'recipe_lines': 2,
      'open_purchase_lines': 1,
      'direct_products': directProducts,
      'blockers': blockers,
      'warnings': const [],
    });
  }

  @override
  Future<ItemMergeResult> mergeItems({
    required String keepId,
    required String dropId,
    required double factor,
    String? reason,
  }) async {
    merges.add((keep: keepId, drop: dropId, factor: factor, reason: reason));
    return ItemMergeResult.fromMap({
      'keep_id': keepId,
      'drop_id': dropId,
      'stock_moves': 1,
      'item': {'name': _items[keepId]!['name']},
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<ItemMergeResult?>> _pump(
  WidgetTester tester,
  _FakeRepo repo, {
  String itemId = 'e1',
  String itemName = 'QUESO DE FREIR',
}) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final results = <ItemMergeResult?>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(await showMergeItemsDialog(
            context,
            repo: repo,
            businessId: 'biz',
            itemId: itemId,
            itemName: itemName,
          )),
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> _pick(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(TextField, 'El otro insumo'));
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'El otro insumo'), 'queso');
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, name));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('elige el duplicado, sugiere el factor y fusiona', (tester) async {
    final repo = _FakeRepo();
    final results = await _pump(tester, repo);

    // El propio insumo no aparece como candidato.
    await tester.tap(find.widgetWithText(TextField, 'El otro insumo'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'QUESO DE FREIR'), findsNothing);

    await _pick(tester, 'QUESO FREIR 16 OZ');
    expect(repo.previews.single, (keep: 'e1', drop: 'd1'));
    expect(find.widgetWithText(TextField, '0.0625'), findsOneWidget);
    expect(find.text('· Principal: 32 oz = 2 lb'), findsOneWidget);
    expect(find.textContaining('Costo: 184 por lb'), findsOneWidget);

    await tester.tap(find.text('Fusionar'));
    await tester.pumpAndSettle();
    expect(repo.merges.single.keep, 'e1');
    expect(repo.merges.single.drop, 'd1');
    expect(repo.merges.single.factor, 0.0625);
    expect(results.single?.summary, 'Fusionado en «QUESO DE FREIR»: pasaron existencia.');
  });

  testWidgets('«¿Cuál se queda?» invierte la fusión', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);
    await _pick(tester, 'QUESO FREIR 16 OZ');

    await tester.tap(find.descendant(
      of: find.byType(SegmentedButton<bool>),
      matching: find.text('QUESO FREIR 16 OZ'),
    ));
    await tester.pumpAndSettle();
    expect(repo.previews.last, (keep: 'd1', drop: 'e1'));
    // 1 lb = 16 oz.
    expect(find.widgetWithText(TextField, '16'), findsOneWidget);
  });

  testWidgets('con un bloqueo no deja fusionar', (tester) async {
    final repo = _FakeRepo(blockers: [
      'Hay un conteo abierto con estos insumos (PC-9): termínalo o anúlalo primero',
    ]);
    await _pump(tester, repo);
    await _pick(tester, 'QUESO FREIR 16 OZ');

    expect(find.textContaining('PC-9'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Fusionar'));
    expect(button.onPressed, isNull);
  });

  testWidgets('producto directo en otra unidad: bloqueado', (tester) async {
    final repo = _FakeRepo(directProducts: 1);
    await _pump(tester, repo);
    await _pick(tester, 'QUESO FREIR 16 OZ');

    expect(find.textContaining('se vende directo como producto'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Fusionar'));
    expect(button.onPressed, isNull);
    expect(repo.merges, isEmpty);
  });
}

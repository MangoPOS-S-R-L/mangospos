// «Eliminar pedido» en el detalle del producto: si el servidor rechaza el
// retiro, el cajero tiene que enterarse. Antes la excepción salía del
// handler, el modal quedaba abierto sin decir nada y el producto seguía en la
// cuenta (video TE0117, 31-oct).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/presentation/sales/view/widgets/product_detail_modal.dart';
import 'package:mangopos/services/session/session_controller.dart';

/// Sin negocio activo el diálogo de motivo usa los motivos de fábrica.
class _Session extends SessionController {
  @override
  SessionState build() => const SessionState();
}

/// Una sola unidad ya enviada: el diálogo de motivo dice «QUITAR PRODUCTO».
OrderItem _sentItem() => OrderItem(
  id: 'item-1',
  orderId: 'order-1',
  productId: 'menu-item-1',
  productName: 'Costilla BBQ',
  quantity: 1,
  unitPrice: 708,
  subtotal: 600,
  discounts: 0,
  tax: 108,
  total: 708,
  isTakeout: false,
  status: 'pending',
  createdAt: DateTime(2026, 10, 31),
);

Future<void> _openAndDelete(
  WidgetTester tester,
  Future<void> Function() onDelete,
) async {
  tester.view.physicalSize = const Size(1400, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sessionProvider.overrideWith(_Session.new)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => ProductDetailModal(
                  item: _sentItem(),
                  onSave: (_) async {},
                  onDelete: (_) => onDelete(),
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Eliminar pedido'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Error de digitación'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('QUITAR PRODUCTO'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('el servidor rechaza el retiro: se avisa y el modal sigue', (
    tester,
  ) async {
    await _openAndDelete(
      tester,
      () async => throw StateError('No tienes permiso para eliminar.'),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('No tienes permiso para eliminar.'), findsOneWidget);
    expect(find.text('Eliminar pedido'), findsOneWidget);
  });

  testWidgets('retiro aplicado: el modal se cierra', (tester) async {
    var deletes = 0;
    await _openAndDelete(tester, () async => deletes++);

    expect(deletes, 1);
    expect(find.text('Eliminar pedido'), findsNothing);
  });
}

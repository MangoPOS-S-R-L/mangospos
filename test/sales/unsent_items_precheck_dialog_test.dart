// 17-oct: el servidor todavía tenía una ronda como «por enviar» (salió por LAN
// desde otra tablet, confirmación pendiente). La Pre-Cuenta invitaba a
// «Enviar a cocina» como acción principal, el cajero la tocó al final de la
// comida y la cocina recibió la comanda entera otra vez. Ahora la principal
// es «Imprimir igual», enviar pide confirmación y se ve hace cuánto se
// agregó cada producto.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/presentation/sales/widgets/precheck/unsent_items_precheck_dialog.dart';

final _now = DateTime(2026, 10, 17, 22, 0);

OrderItem _item(String name, Duration age) => OrderItem(
  id: 'item-$name',
  orderId: 'order-1',
  productId: name,
  productName: name,
  quantity: 2,
  unitPrice: 100,
  subtotal: 200,
  discounts: 0,
  tax: 0,
  total: 200,
  isTakeout: false,
  status: 'draft',
  // Como llega del servidor: en UTC.
  createdAt: _now.subtract(age).toUtc(),
);

class _Probe {
  bool done = false;
  UnsentPrecheckChoice? choice;
}

Future<_Probe> _open(
  WidgetTester tester,
  List<OrderItem> unsent, {
  bool canSend = true,
}) async {
  final probe = _Probe();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              probe.choice = await showUnsentItemsPrecheckDialog(
                context,
                unsent,
                canSend: canSend,
                now: () => _now,
              );
              probe.done = true;
            },
            child: const Text('Pre-Cuenta'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Pre-Cuenta'));
  await tester.pumpAndSettle();
  return probe;
}

void main() {
  testWidgets(
    '«Imprimir igual» es la acción principal y enviar la secundaria',
    (tester) async {
      final probe = await _open(tester, [
        _item('Pizza', const Duration(minutes: 3)),
      ]);

      expect(
        find.widgetWithText(FilledButton, 'Imprimir igual'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Enviar a cocina'),
        findsNothing,
      );
      expect(
        find.widgetWithText(TextButton, 'Enviar a cocina'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, 'Cancelar'), findsOneWidget);

      await tester.tap(find.text('Imprimir igual'));
      await tester.pumpAndSettle();
      expect(probe.done, isTrue);
      expect(probe.choice, UnsentPrecheckChoice.printAnyway);
    },
  );

  testWidgets('«Enviar a cocina» pide confirmación antes de enviar', (
    tester,
  ) async {
    final probe = await _open(tester, [
      _item('Pizza', const Duration(minutes: 3)),
    ]);

    await tester.tap(find.text('Enviar a cocina'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Si estos productos ya salieron desde otro equipo, la cocina los '
        'recibirá dos veces. ¿Enviar de todas formas?',
      ),
      findsOneWidget,
    );
    expect(probe.done, isFalse);

    // Arrepentirse vuelve al aviso, sin enviar nada.
    await tester.tap(find.text('No enviar'));
    await tester.pumpAndSettle();
    expect(probe.done, isFalse);
    expect(find.text('Hay productos sin enviar a cocina'), findsOneWidget);

    await tester.tap(find.text('Enviar a cocina'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar de todas formas'));
    await tester.pumpAndSettle();
    expect(probe.done, isTrue);
    expect(probe.choice, UnsentPrecheckChoice.send);
    expect(find.text('Hay productos sin enviar a cocina'), findsNothing);
  });

  testWidgets(
    'muestra hace cuánto se agregó cada producto y avisa a los 10 min',
    (tester) async {
      await _open(tester, [
        _item('Mofongo', const Duration(minutes: 58)),
        _item('Jugo', const Duration(minutes: 3)),
      ]);

      expect(find.text('2 × Mofongo · hace 58 min'), findsOneWidget);
      expect(find.text('2 × Jugo · hace 3 min'), findsOneWidget);
      expect(
        find.text(
          'Llevan más de 10 minutos: es probable que ya hayan salido desde '
          'otro equipo.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('recién agregados: sin el aviso de los 10 minutos', (
    tester,
  ) async {
    await _open(tester, [_item('Jugo', const Duration(minutes: 4))]);

    expect(find.textContaining('Llevan más de 10 minutos'), findsNothing);
  });

  testWidgets('sin cocina no se ofrece enviar; Cancelar no imprime', (
    tester,
  ) async {
    final probe = await _open(tester, [
      _item('Jugo', const Duration(minutes: 30)),
    ], canSend: false);

    expect(find.text('Enviar a cocina'), findsNothing);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(probe.choice, UnsentPrecheckChoice.cancel);
  });

  test('etiqueta de antigüedad', () {
    expect(
      unsentItemAgeLabel(const Duration(seconds: 30)),
      'hace menos de 1 min',
    );
    expect(
      unsentItemAgeLabel(const Duration(minutes: -5)),
      'hace menos de 1 min',
    );
    expect(unsentItemAgeLabel(const Duration(minutes: 58)), 'hace 58 min');
    expect(unsentItemAgeLabel(const Duration(minutes: 60)), 'hace 1 h');
    expect(unsentItemAgeLabel(const Duration(minutes: 65)), 'hace 1 h 5 min');
  });
}

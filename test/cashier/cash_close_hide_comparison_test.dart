// business_settings.cash_close_show_comparison = false (20261104_0004): el que
// cierra caja solo ve e imprime lo que contó. Nada del esperado, la
// diferencia, el sobrante/faltante, el total de ventas ni las ventas por área,
// porque con eso se saca el cuadre. Encendida (default), el ticket es el de
// siempre.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';
import 'package:mangopos/presentation/cashier/services/print_service.dart';
import 'package:mangopos/presentation/cashier/state/blind_cash_close_models.dart';
import 'package:mangopos/presentation/cashier/widgets/close_summary_table.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_DO');
  });

  final service = CashClosePrintService(
    SupabaseClient('https://example.supabase.co', 'anon-key'),
  );

  // Sobran RD$ 200 en efectivo: el caso del pedido.
  final input = CashCloseInput(
    expectedCash: 12500,
    expectedCard: 8300,
    expectedTransfer: 2200,
    totalSales: 23000,
    transactionCount: 47,
    cashierName: 'Juana Martínez',
    businessName: 'La Esquina',
    startAmount: 2000,
    cashSalesNet: 10000,
    totalExpenses: 500,
    movements: [
      CashMovementEntry(
        type: 'expense',
        amount: 500,
        reasonLabel: 'Hielo',
        createdAt: DateTime(2026, 11, 4, 15, 0),
      ),
    ],
  );
  final hidden = input.withShowComparison(false);

  const result = CashCloseResult(
    totalCounted: 12700,
    numericCard: 8300,
    numericTransfer: 2200,
    totalReported: 23200,
    expectedTotal: 23000,
    cashDifference: 200,
    cardDifference: 0,
    transferDifference: 0,
    totalDifference: 200,
  );

  const denominations = [
    DenominationCount(value: 2000, label: '2000', count: 6),
    DenominationCount(value: 100, label: '100', count: 7),
  ];

  final salesByArea = [
    {'label': 'Cocina', 'amount': 15000.0, 'quantity': 42.0, 'count': 20},
  ];
  final productsByArea = [
    {
      'label': 'Cocina',
      'products': [
        {'product': 'Mofongo', 'quantity': 12.0},
      ],
    },
  ];

  String ticket(CashCloseInput i, {int paperWidth = 80}) => service
      .buildEscPos(
        input: i,
        result: result,
        denominations: denominations,
        printedAt: DateTime(2026, 11, 4, 22, 30),
        recountCount: 1,
        salesByArea: salesByArea,
        productsByArea: productsByArea,
        paperWidth: paperWidth,
      )
      .plainText;

  group('ticket con la comparación oculta', () {
    for (final width in [80, 58]) {
      test('$width mm: no dice nada del sistema', () {
        final text = ticket(hidden, paperWidth: width);
        for (final leak in [
          'COMPARACION',
          'Esperado',
          'ESPERADO',
          'Diferencia',
          'SOBRANTE',
          'FALTANTE',
          'CAJA CUADRADA',
          'ESTADISTICAS DEL TURNO',
          'Total Ventas',
          'Transacciones',
          'VENTAS POR AREA',
          '23,000',
        ]) {
          expect(text, isNot(contains(leak)), reason: leak);
        }
      });

      test('$width mm: trae lo que contó el cajero', () {
        final text = ticket(hidden, paperWidth: width);
        expect(text, contains('CONTEO DE EFECTIVO'));
        expect(text, contains('REPORTADO POR EL CAJERO'));
        expect(text, contains('TOTAL REPORTADO'));
        expect(text, contains('23,200'));
        expect(text, contains('MONTO INICIAL'));
        expect(text, contains('MONTO A DEPOSITAR'));
        expect(text, contains('10,700'));
        expect(text, contains('Reconteos'));
        // Lo que hizo el cajero en el turno y las unidades siguen.
        expect(text, contains('GASTOS DEL TURNO'));
        expect(text, contains('DESGLOSE POR AREA'));
        expect(text, contains('Firma Cajero'));
      });
    }
  });

  test('con la comparación encendida el ticket es el de siempre', () {
    final text = ticket(input);
    expect(text, contains('COMPARACION'));
    expect(text, contains('TOTAL ESPERADO'));
    expect(text, contains('SOBRANTE'));
    expect(text, contains('Total Ventas'));
    expect(text, contains('VENTAS POR AREA'));
    expect(text, isNot(contains('REPORTADO POR EL CAJERO')));
  });

  test('withShowComparison solo cambia la bandera', () {
    expect(input.showComparison, isTrue);
    expect(hidden.showComparison, isFalse);
    expect(hidden.withShowComparison(true), input);
  });

  test('columna ausente o null = comparación visible', () {
    expect(PosSettingsRepository.parseShowComparison(null), isTrue);
    expect(PosSettingsRepository.parseShowComparison(true), isTrue);
    expect(PosSettingsRepository.parseShowComparison(false), isFalse);
  });

  group('pantalla de resultado', () {
    Future<void> pump(WidgetTester tester, CashCloseInput i) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CloseSummaryTable(input: i, result: result),
              ),
            ),
          ),
        );

    testWidgets('oculta: solo lo reportado', (tester) async {
      await pump(tester, hidden);
      expect(find.text('Esperado'), findsNothing);
      expect(find.text('Diferencia'), findsNothing);
      expect(find.text('Cómo se calcula el efectivo esperado'), findsNothing);
      expect(find.text('Reportado'), findsOneWidget);
      expect(find.text('TOTAL REPORTADO'), findsOneWidget);
      expect(find.text('Movimientos manuales del turno'), findsOneWidget);
    });

    testWidgets('visible: la comparación de siempre', (tester) async {
      await pump(tester, input);
      expect(find.text('Esperado'), findsOneWidget);
      expect(find.text('Diferencia'), findsOneWidget);
      expect(find.text('Cómo se calcula el efectivo esperado'), findsOneWidget);
    });
  });
}

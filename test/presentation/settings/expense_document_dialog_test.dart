// Diálogo del comprobante de compras / gasto menor: lo que se manda al servidor.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/presentation/settings/expense_documents/expense_document_dialog.dart';
import 'package:mangopos/presentation/settings/expense_documents/expense_document_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRepo extends SalesRepository {
  // Sin auto-refresco: su timer quedaría vivo al terminar el test.
  _FakeRepo()
    : super(
        SupabaseClient(
          'http://localhost:54321',
          'test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> issueExpenseDocument({
    required String businessId,
    required String kind,
    required List<Map<String, dynamic>> lines,
    String? supplierName,
    String? supplierRnc,
    String? purchaseOrderId,
    int paymentType = 1,
    double itbisWithheldPct = 0,
    double isrWithheldPct = 0,
    required String requestId,
  }) async {
    calls.add({
      'kind': kind,
      'lines': lines,
      'name': supplierName,
      'rnc': supplierRnc,
      'po': purchaseOrderId,
      'pay': paymentType,
      'itbis': itbisWithheldPct,
      'isr': isrWithheldPct,
    });
    return {
      'status': 'issued',
      'document_id': 'n1',
      'ncf_number': 'E410000000001',
      'is_electronic': true,
    };
  }
}

String _money(Object? v) => 'RD ${((v as num?) ?? 0).toStringAsFixed(2)}';

Future<ExpenseDocumentDialogResult?> _run(
  WidgetTester tester,
  _FakeRepo repo,
  ExpenseDocumentKind kind,
  ExpenseDocumentPrefill prefill,
  Future<void> Function() steps,
) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  ExpenseDocumentDialogResult? result;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [salesRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showDialog<ExpenseDocumentDialogResult>(
                    context: context,
                    builder: (_) => ExpenseDocumentDialog(
                      businessId: 'b1',
                      kind: kind,
                      money: _money,
                      prefill: prefill,
                    ),
                  );
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  await steps();
  return result;
}

void main() {
  testWidgets('desde la compra: llega lleno, retiene al servicio y emite', (
    tester,
  ) async {
    final repo = _FakeRepo();
    final result = await _run(
      tester,
      repo,
      ExpenseDocumentKind.purchase,
      const ExpenseDocumentPrefill(
        supplierName: 'Juan Pérez',
        supplierRnc: '001-1234567-8',
        purchaseOrderId: 'po1',
        purchaseLabel: 'Compra OC-0012',
        onCredit: true,
        lines: [
          ExpenseLine(concept: 'Pescado', quantity: 2.5, unitPrice: 300),
          ExpenseLine(concept: 'Limpieza', unitPrice: 1000, itbisRate: 18),
        ],
      ),
      () async {
        expect(find.textContaining('Compra OC-0012'), findsOneWidget);
        // Sin servicios no se piden los % de retención.
        expect(find.text('Retención a los servicios'), findsNothing);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Servicio').last);
        await tester.pumpAndSettle();
        expect(find.text('Retención a los servicios'), findsOneWidget);
        // 750 + 1,000 + 180 = 1,930; retiene 180 + 100.
        expect(find.text('Neto a pagar al proveedor'), findsOneWidget);
        expect(find.text('RD 1650.00'), findsOneWidget);
        await tester.tap(find.text('Emitir comprobante de RD 1930.00'));
        await tester.pumpAndSettle();
      },
    );
    expect(repo.calls, hasLength(1));
    final call = repo.calls.single;
    expect(call['kind'], 'purchase');
    expect(call['rnc'], '00112345678');
    expect(call['po'], 'po1');
    expect(call['pay'], 2);
    expect(call['itbis'], 100);
    expect(call['isr'], 10);
    expect(call['lines'], [
      {
        'concept': 'Pescado',
        'quantity': 2.5,
        'unit_price': 300.0,
        'itbis_rate': 0,
        'good_service': 1,
      },
      {
        'concept': 'Limpieza',
        'quantity': 1.0,
        'unit_price': 1000.0,
        'itbis_rate': 18,
        'good_service': 2,
      },
    ]);
    expect(result?.onCredit, isTrue);
    expect(result?.documentId, 'n1');
  });

  testWidgets('sin RNC/cédula válido no deja emitir', (tester) async {
    final repo = _FakeRepo();
    await _run(
      tester,
      repo,
      ExpenseDocumentKind.purchase,
      const ExpenseDocumentPrefill(
        supplierName: 'Juan',
        supplierRnc: '123',
        lines: [ExpenseLine(concept: 'Pescado', unitPrice: 300)],
      ),
      () async {
        ElevatedButton emit() =>
            tester.widget<ElevatedButton>(find.byType(ElevatedButton).last);
        expect(emit().onPressed, isNull);
        expect(find.textContaining('cédula (11)'), findsOneWidget);
      },
    );
    expect(repo.calls, isEmpty);
  });

  testWidgets('gasto menor: sin proveedor ni ITBIS', (tester) async {
    final repo = _FakeRepo();
    await _run(
      tester,
      repo,
      ExpenseDocumentKind.minorExpense,
      const ExpenseDocumentPrefill(),
      () async {
        expect(find.text('RNC o cédula del proveedor'), findsNothing);
        expect(find.text('ITBIS 18 %'), findsNothing);
        await tester.enterText(
          find.widgetWithText(TextField, 'Concepto'),
          'Parqueo',
        );
        await tester.enterText(find.widgetWithText(TextField, 'Precio'), '150');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Emitir comprobante de RD 150.00'));
        await tester.pumpAndSettle();
      },
    );
    final call = repo.calls.single;
    expect(call['kind'], 'minor_expense');
    expect(call['rnc'], isNull);
    expect(call['po'], isNull);
    expect(call['pay'], 1);
    expect(call['lines'], [
      {
        'concept': 'Parqueo',
        'quantity': 1.0,
        'unit_price': 150.0,
        'itbis_rate': 0,
        'good_service': 1,
      },
    ]);
  });
}

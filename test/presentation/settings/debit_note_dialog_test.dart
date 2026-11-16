// Diálogo de nota de débito: buscar la factura, escribir el cargo y emitir.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/presentation/settings/credit_notes/debit_note_dialog.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRepo extends SalesRepository {
  // Sin auto-refresco: su timer quedaría vivo al terminar el test.
  _FakeRepo(this.found)
    : super(
        SupabaseClient(
          'http://localhost:54321',
          'test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  final Map<String, dynamic>? found;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>?> findFiscalDocumentForCreditNote(
    String businessId,
    String ncfNumber,
  ) async => found;

  @override
  Future<Map<String, dynamic>> issueDebitNote({
    required String fiscalDocumentId,
    required List<Map<String, dynamic>> lines,
    required String reason,
    required String requestId,
  }) async {
    calls.add({
      'id': fiscalDocumentId,
      'lines': lines,
      'reason': reason,
      'request': requestId,
    });
    return {
      'status': 'issued',
      'debit_note_id': 'n1',
      'ncf_number': 'E330000000001',
      'is_electronic': true,
    };
  }
}

const _invoice = <String, dynamic>{
  'id': 'd1',
  'ncf_type': 'E31',
  'ncf_number': 'E310000000010',
  'status': 'active',
  'is_electronic': true,
  'ecf_status': 'accepted',
  'alanube_document_id': '01ALANUBE',
  'customer_name': 'CLIENTE SRL',
  'customer_rnc': '131999999',
  'total': 1180,
};

String _money(Object? v) => 'RD ${((v as num?) ?? 0).toStringAsFixed(2)}';

Future<DebitNoteDialogResult?> _run(
  WidgetTester tester,
  _FakeRepo repo,
  Future<void> Function() steps,
) async {
  tester.view.physicalSize = const Size(1200, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  DebitNoteDialogResult? result;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [salesRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showDialog<DebitNoteDialogResult>(
                    context: context,
                    builder: (_) =>
                        const DebitNoteDialog(businessId: 'b1', money: _money),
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
  testWidgets('busca, escribe el cargo y emite', (tester) async {
    final repo = _FakeRepo(_invoice);
    final result = await _run(tester, repo, () async {
      await tester.enterText(
        find.widgetWithText(TextField, 'NCF de la factura'),
        'e310000000010',
      );
      await tester.tap(find.byTooltip('Buscar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('CLIENTE SRL'), findsOneWidget);

      ElevatedButton emit() =>
          tester.widget<ElevatedButton>(find.byType(ElevatedButton).last);
      // Sin cargo ni motivo no se puede emitir.
      expect(emit().onPressed, isNull);

      await tester.enterText(
        find.widgetWithText(TextField, 'Concepto'),
        'Servicio adicional',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Monto sin ITBIS'),
        '100',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Motivo (va a la DGII)'),
        'No se facturó',
      );
      await tester.pumpAndSettle();
      expect(find.text('Emitir nota de RD 118.00'), findsOneWidget);
      expect(emit().onPressed, isNotNull);

      await tester.tap(find.text('Emitir nota de RD 118.00'));
      await tester.pumpAndSettle();
    });
    expect(repo.calls, hasLength(1));
    expect(repo.calls.single['lines'], [
      {'concept': 'Servicio adicional', 'amount': 100.0, 'itbis_rate': 18},
    ]);
    expect(repo.calls.single['reason'], 'No se facturó');
    expect(result?.server['ncf_number'], 'E330000000001');
    expect(find.text('Nueva nota de débito'), findsNothing);
  });

  testWidgets('una factura que no admite nota no deja seguir', (tester) async {
    final repo = _FakeRepo({..._invoice, 'ecf_status': 'pending'});
    await _run(tester, repo, () async {
      await tester.enterText(
        find.widgetWithText(TextField, 'NCF de la factura'),
        'E310000000010',
      );
      await tester.tap(find.byTooltip('Buscar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('todavía no aceptó'), findsOneWidget);
      expect(find.text('Cargos'), findsNothing);
    });
    expect(repo.calls, isEmpty);
  });
}

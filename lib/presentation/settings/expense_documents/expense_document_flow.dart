// Emitir e imprimir un comprobante de compras (E41/B11) o gasto menor
// (E43/B13). Un solo camino para los dos lugares desde donde sale: la pantalla
// de Ajustes y el detalle de la compra (20261116_0006).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mangopos/core/utils/app_toast.dart';
import 'package:mangopos/core/utils/friendly_error.dart';
import 'package:mangopos/presentation/cashier/utils/credit_note_printing.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/services/printing/expense_document_ticket.dart';

import 'expense_document_dialog.dart';
import 'expense_document_rules.dart';

/// Abre el diálogo y, si se emitió, lo manda a la DGII e imprime. Devuelve el
/// resultado del servidor, o null si se cerró sin emitir.
Future<ExpenseDocumentDialogResult?> showExpenseDocumentFlow(
  BuildContext context,
  WidgetRef ref, {
  required String businessId,
  required ExpenseDocumentKind kind,
  required String Function(Object?) money,
  ExpenseDocumentPrefill prefill = const ExpenseDocumentPrefill(),
}) async {
  final result = await showDialog<ExpenseDocumentDialogResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ExpenseDocumentDialog(
      businessId: businessId,
      kind: kind,
      money: money,
      prefill: prefill,
    ),
  );
  if (result == null || !context.mounted) return result;

  final id = result.documentId;
  // Mismo patrón que las notas: empujarlo ya a la DGII para que el papel salga
  // con el QR. Si no alcanza, el cron de respaldo lo manda.
  if (result.isElectronic && id.isNotEmpty) {
    try {
      await Supabase.instance.client.functions
          .invoke('emit-document', body: {'fiscal_document_id': id})
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Queda en la cola de emisión.
    }
  }
  if (id.isNotEmpty && context.mounted) {
    await printExpenseDocument(
      context,
      ref,
      documentId: id,
      onCredit: result.onCredit,
      itbisWithheld: _num(result.server['itbis_withheld']),
      isrWithheld: _num(result.server['isr_withheld']),
    );
  }
  if (context.mounted) {
    AppToast.success(context, expenseDocumentResultMessage(result.server));
  }
  return result;
}

/// Imprime (o reimprime) el comprobante leyendo sus líneas guardadas. No lanza.
Future<void> printExpenseDocument(
  BuildContext context,
  WidgetRef ref, {
  required String documentId,
  required bool onCredit,
  required double itbisWithheld,
  required double isrWithheld,
  bool isReprint = false,
}) async {
  try {
    final repo = ref.read(salesRepositoryProvider);
    final docFuture = repo.getFiscalDocumentById(documentId);
    final itemsFuture = repo.getExpenseDocumentItems(documentId);
    final doc = await docFuture;
    final items = await itemsFuture;
    if (doc == null || !context.mounted) return;
    await CreditNotePrinting.printExpenseThermal(
      context,
      ref,
      doc: doc,
      lines: [for (final r in items) ExpenseTicketLine.fromRow(r)],
      onCredit: onCredit,
      itbisWithheld: itbisWithheld,
      isrWithheld: isrWithheld,
      isReprint: isReprint,
    );
  } catch (e) {
    if (!context.mounted) return;
    AppToast.info(
      context,
      FriendlyError.humanize('El comprobante se emitió, pero no se pudo imprimir: $e'),
    );
  }
}

double _num(Object? v) => (v as num?)?.toDouble() ?? 0;

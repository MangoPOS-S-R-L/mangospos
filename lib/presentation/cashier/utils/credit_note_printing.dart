// Impresión de la nota de crédito.
//
// Un solo camino para las dos salidas del mismo documento: la impresora
// térmica del POS y la pantalla (modo sin impresora). Vive acá y no dentro
// del diálogo de anulación porque la nota se imprime desde DOS lugares —al
// anular la venta y al reimprimirla desde el historial— y dos copias de esta
// lógica se desincronizan en el primer cambio de formato.
//
// Copiado en estructura de `CreditPaymentPrinting` a propósito: mismo
// encabezado, mismo fallback a pantalla, misma regla de idempotencia en la
// reimpresión.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/currency/business_currency_provider.dart';
import '../../../core/printing/printerless_mode.dart';
import '../../../data/models/sales_models.dart';
import '../../../data/repositories/business_profile_repository.dart';
import '../../../core/currency/business_currency.dart';
import '../../../data/models/printing.dart';
import '../../../services/printing/credit_note_ticket.dart';
import '../../../services/printing/debit_note_ticket.dart';
import '../../../services/printing/expense_document_ticket.dart';
import '../../../services/printing/qr_esc_pos_builder.dart';
import '../../../services/session/session_controller.dart';
import '../../printing/widgets/ticket_preview_dialog.dart';
import '../../settings/more settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/core/utils/app_snackbar.dart';

class CreditNotePrinting {
  const CreditNotePrinting._();

  /// Imprime la nota de crédito.
  ///
  /// NO lanza. Un fallo de impresión no puede tumbar una anulación que YA
  /// ocurrió y una nota que YA se emitió a la DGII: avisa y sigue. Devuelve
  /// `true` si el trabajo salió (o se mostró en pantalla).
  static Future<bool> printThermal(
    BuildContext context,
    WidgetRef ref, {
    required FiscalDocument note,
    required String originalNcf,
    DateTime? originalIssuedAt,
    String? reason,
    bool isReprint = false,
  }) => _print(
    context,
    ref,
    note: note,
    isReprint: isReprint,
    label: 'nota de crédito',
    kind: 'credit_note',
    idempotencyPrefix: 'nota-credito',
    screenSubtitle: 'Anula $originalNcf',
    build: (header, currency, paperWidth, qrBytes, cashier) =>
        CreditNoteTicket.build(
          note: note,
          originalNcf: originalNcf,
          originalIssuedAt: originalIssuedAt,
          reason: reason,
          businessName: header.name,
          businessBranch: header.branch,
          businessAddress: header.address,
          businessPhone: header.phone,
          businessRnc: header.rnc,
          currency: currency,
          paperWidth: paperWidth,
          isReprint: isReprint,
          cashierName: cashier,
          qrBytes: qrBytes,
        ),
  );

  /// Imprime la nota de débito (E33/B03) con sus líneas de cargo. Mismas
  /// reglas que [printThermal]: no lanza.
  static Future<bool> printDebitThermal(
    BuildContext context,
    WidgetRef ref, {
    required FiscalDocument note,
    required String originalNcf,
    DateTime? originalIssuedAt,
    String? reason,
    required List<DebitNoteTicketLine> lines,
    bool isReprint = false,
  }) => _print(
    context,
    ref,
    note: note,
    isReprint: isReprint,
    label: 'nota de débito',
    kind: 'debit_note',
    idempotencyPrefix: 'nota-debito',
    screenSubtitle: 'Modifica $originalNcf',
    build: (header, currency, paperWidth, qrBytes, cashier) =>
        DebitNoteTicket.build(
          note: note,
          originalNcf: originalNcf,
          originalIssuedAt: originalIssuedAt,
          reason: reason,
          lines: lines,
          businessName: header.name,
          businessBranch: header.branch,
          businessAddress: header.address,
          businessPhone: header.phone,
          businessRnc: header.rnc,
          currency: currency,
          paperWidth: paperWidth,
          isReprint: isReprint,
          cashierName: cashier,
          qrBytes: qrBytes,
        ),
  );

  /// Imprime un comprobante de compras (E41/B11) o de gastos menores
  /// (E43/B13) con sus líneas y lo retenido (20261116_0006). No lanza.
  static Future<bool> printExpenseThermal(
    BuildContext context,
    WidgetRef ref, {
    required FiscalDocument doc,
    required List<ExpenseTicketLine> lines,
    required bool onCredit,
    required double itbisWithheld,
    required double isrWithheld,
    bool isReprint = false,
  }) {
    final purchase = ExpenseDocumentTicket.isPurchaseType(doc.ncfType);
    return _print(
      context,
      ref,
      note: doc,
      isReprint: isReprint,
      label: purchase ? 'comprobante de compras' : 'comprobante de gasto menor',
      kind: purchase ? 'purchase_document' : 'minor_expense',
      idempotencyPrefix: purchase ? 'comprobante-compras' : 'gasto-menor',
      screenSubtitle: purchase ? doc.customerName : 'Gastos menores',
      build: (header, currency, paperWidth, qrBytes, cashier) =>
          ExpenseDocumentTicket.build(
            doc: doc,
            lines: lines,
            onCredit: onCredit,
            itbisWithheld: itbisWithheld,
            isrWithheld: isrWithheld,
            businessName: header.name,
            businessBranch: header.branch,
            businessAddress: header.address,
            businessPhone: header.phone,
            businessRnc: header.rnc,
            currency: currency,
            paperWidth: paperWidth,
            isReprint: isReprint,
            cashierName: cashier,
            qrBytes: qrBytes,
          ),
    );
  }

  static Future<bool> _print(
    BuildContext context,
    WidgetRef ref, {
    required FiscalDocument note,
    required bool isReprint,
    required String label,
    required String kind,
    required String idempotencyPrefix,
    required String screenSubtitle,
    required PrintTicket Function(
      _NoteHeader header,
      BusinessCurrency currency,
      int paperWidth,
      List<int>? qrBytes,
      String? cashierName,
    )
    build,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final session = ref.read(sessionProvider);
      final businessId = session.activeBusinessId;
      if (businessId == null || businessId.isEmpty) return false;

      final header = await _header(ref);
      final currency = currentBusinessCurrencyOrFallback(ref);
      final printerless = await PrinterlessMode.isEnabled(businessId);

      final repo = ref.read(printingPrintersRepositoryProvider);
      // Las notas se hacen en el mostrador: salen por donde salen las
      // facturas.
      final printer = printerless
          ? null
          : await repo.getAssignedPrinterForType(
              businessId: businessId,
              preferredAreaCodes: const ['cashier', 'fiscal'],
              printsReceipts: true,
            );

      // QR solo cuando la DGII ya devolvió la URL de verificación. Si todavía
      // está en proceso, el ticket lo dice en texto.
      List<int>? qrBytes;
      final publicUrl = note.publicUrl ?? '';
      if (note.isElectronic && publicUrl.isNotEmpty) {
        qrBytes = await QrEscPosBuilder.build(data: publicUrl);
      }

      final ticket = build(
        header,
        currency,
        printer?.paperWidth ?? 80,
        qrBytes,
        session.userName,
      );

      if (printerless || printer == null) {
        if (!context.mounted) return false;
        final title = label[0].toUpperCase() + label.substring(1);
        await showPrintTicketOnScreen(
          context,
          ticket: ticket,
          title: '$title ${note.ncfNumber}',
          subtitle: screenSubtitle,
          fileNamePrefix: idempotencyPrefix,
        );
        return true;
      }

      await repo.printEscPos(
        printer: printer,
        data: ticket.escPosCommands,
        kind: kind,
        areaCode: 'cashier',
        // La reimpresión lleva sufijo propio: con la misma clave que el
        // original, la cola la descarta por idempotente y el cajero se queda
        // esperando un papel que nunca sale.
        idempotencyKey: isReprint
            ? '$idempotencyPrefix-${note.id}-reprint-'
                  '${DateTime.now().millisecondsSinceEpoch}'
            : '$idempotencyPrefix-${note.id}',
      );
      return true;
    } catch (e) {
      messenger?.showAppSnackBar(
        SnackBar(content: Text('No se pudo imprimir ($label): $e')),
      );
      return false;
    }
  }

  static Future<_NoteHeader> _header(WidgetRef ref) async {
    final session = ref.read(sessionProvider);
    final businessId = session.activeBusinessId;
    final sessionName = (session.activeBusinessName ?? '').trim();

    if (businessId == null || businessId.isEmpty) {
      return _NoteHeader(name: sessionName);
    }
    try {
      final profile = await BusinessProfileRepository(
        Supabase.instance.client,
      ).getProfile(businessId);
      if (profile == null) return _NoteHeader(name: sessionName);

      final commercial = (profile.businessName ?? '').trim();
      return _NoteHeader(
        name: commercial.isNotEmpty ? commercial : sessionName,
        branch: (profile.branchName ?? '').trim(),
        address: profile.address,
        phone: profile.phone,
        rnc: profile.fiscalRnc,
      );
    } catch (_) {
      // La nota vale con el nombre del negocio: no se deja de imprimir porque
      // el perfil no cargue.
      return _NoteHeader(name: sessionName);
    }
  }
}

class _NoteHeader {
  final String name;
  final String branch;
  final String? address;
  final String? phone;
  final String? rnc;

  const _NoteHeader({
    required this.name,
    this.branch = '',
    this.address,
    this.phone,
    this.rnc,
  });
}

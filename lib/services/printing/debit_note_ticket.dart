// Nota de débito — versión térmica (ESC/POS). 20261116_0003.
//
// Mismo esqueleto que [CreditNoteTicket] (encabezado, par de NCF, motivo,
// montos, QR de la DGII), con lo propio de la de débito: SUMA un cargo a una
// factura que sigue viva, así que se imprimen las líneas del cargo y la
// condición: a crédito, el cobro se registra aparte.

import '../../core/currency/business_currency.dart';
import '../../core/fiscal/ncf_types.dart';
import '../../core/utils/app_time.dart';
import '../../data/models/printing.dart';
import '../../data/models/sales_models.dart';
import 'esc_pos_generator.dart';

/// Una línea del cargo, tal como quedó en fiscal_document_items.
class DebitNoteTicketLine {
  const DebitNoteTicketLine({
    required this.concept,
    required this.amount,
    required this.itbisRate,
  });

  final String concept;

  /// Base sin ITBIS.
  final double amount;
  final double itbisRate;

  factory DebitNoteTicketLine.fromRow(Map<String, dynamic> row) =>
      DebitNoteTicketLine(
        concept: row['product_name']?.toString() ?? 'Cargo',
        amount: (row['unit_price'] as num?)?.toDouble() ?? 0,
        itbisRate: (row['tax_rate'] as num?)?.toDouble() ?? 0,
      );
}

class DebitNoteTicket {
  const DebitNoteTicket._();

  static PrintTicket build({
    required FiscalDocument note,
    required String originalNcf,
    DateTime? originalIssuedAt,
    String? reason,
    required List<DebitNoteTicketLine> lines,
    required String businessName,
    String? businessBranch,
    String? businessAddress,
    String? businessPhone,
    String? businessRnc,
    BusinessCurrency? currency,
    int paperWidth = 80,
    bool isReprint = false,
    String? cashierName,
    List<int>? qrBytes,
  }) {
    final money = currency ?? BusinessCurrency.fallbackDop;
    final gen = EscPosGenerator(paperWidth: paperWidth);
    final narrow = gen.paperWidth <= 58;
    final width = gen.maxChars;

    gen.initialize();
    gen.lineFeed();

    // ── Encabezado del negocio ──
    if (businessName.trim().isNotEmpty) {
      gen.setTextSize(width: narrow ? 1 : 2, height: 2);
      gen.setBold(true);
      gen.textCenteredWrapped(businessName.trim());
      gen.setBold(false);
      gen.setTextSize();
    }
    for (final line in [
      businessBranch,
      businessAddress,
      businessPhone,
      businessRnc == null || businessRnc.trim().isEmpty
          ? null
          : 'RNC: ${businessRnc.trim()}',
    ]) {
      final value = line?.trim() ?? '';
      if (value.isEmpty) continue;
      gen.textCenteredWrapped(value);
    }
    gen.doubleSeparator();

    // ── Título ──
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.setBold(true);
    gen.textCentered(narrow ? 'NOTA DEBITO' : 'NOTA DE DEBITO');
    gen.setTextSize();
    gen.textCentered(
      note.isElectronic ? 'CARGO ADICIONAL (e-CF 33)' : 'CARGO ADICIONAL (NCF B03)',
    );
    gen.setBold(false);
    if (isReprint) gen.textCentered('*** REIMPRESION ***');
    gen.separator();

    // ── Identificación fiscal ──
    gen.setBold(true);
    gen.textRow('NCF Nota:', note.ncfNumber);
    gen.setBold(false);
    gen.textRow('Tipo:', ncfTypeName(note.ncfType));
    gen.setBold(true);
    gen.textRow('Modifica NCF:', originalNcf);
    gen.setBold(false);
    if (originalIssuedAt != null) {
      gen.textRow('Fecha factura:', _formatDate(originalIssuedAt));
    }
    gen.textRow('Fecha nota:', _formatDateTime(note.issuedAt));
    gen.textRow('Condicion:', 'Credito');
    gen.separator();

    // ── Cliente ──
    if (note.customerName.trim().isNotEmpty) {
      gen.textRow('Cliente:', _fit(note.customerName.trim(), width - 10));
    }
    if ((note.customerRnc ?? '').trim().isNotEmpty) {
      gen.textRow('RNC/Cédula:', note.customerRnc!.trim());
    }
    if ((cashierName ?? '').trim().isNotEmpty) {
      gen.textRow('Emitida por:', _fit(cashierName!.trim(), width - 14));
    }

    // ── Motivo ── (el mismo texto que viaja a la DGII)
    final motivo = (reason ?? '').trim();
    if (motivo.isNotEmpty) {
      gen.separator();
      gen.text('Motivo:');
      gen.textWrapped(motivo);
    }

    // ── Cargos ──
    gen.separator();
    for (final l in lines) {
      gen.textWrapped(l.itbisRate > 0 ? l.concept : '${l.concept} (E)');
      gen.dotRow('', money.formatAmount(l.amount));
    }

    // ── El dinero ──
    final exempt = note.subtotal - note.taxableAmount;
    gen.separator();
    if (note.taxableAmount.abs() >= 0.005) {
      gen.dotRow('Gravado', money.formatAmount(note.taxableAmount));
    }
    if (exempt.abs() >= 0.005) {
      gen.dotRow('Exento', money.formatAmount(exempt));
    }
    if (note.itbisAmount.abs() >= 0.005) {
      gen.dotRow('ITBIS 18%', money.formatAmount(note.itbisAmount));
    }
    gen.doubleSeparator();
    gen.setBold(true);
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.textRow('TOTAL:', money.formatAmount(note.total));
    gen.setTextSize();
    gen.setBold(false);
    gen.textCentered('MONTO ADICIONAL A PAGAR');

    // ── DGII ──
    if (note.isElectronic) {
      gen.separator();
      if (qrBytes != null && qrBytes.isNotEmpty) {
        gen.lineFeed();
        gen.appendRaw(
          qrBytes,
          plainPlaceholder: '[ Código QR de verificación DGII ]',
        );
        gen.setAlignment(Alignment.center);
        gen.setBold(true);
        if ((note.ecfSecurityCode ?? '').isNotEmpty) {
          gen.text('Código de Seguridad: ${note.ecfSecurityCode}');
        }
        final signed = note.ecfSignedAt;
        if (signed != null) {
          gen.text('Fecha de Firma Digital: ${_formatDateTime(signed)}');
        }
        gen.setBold(false);
        gen.setAlignment(Alignment.left);
      } else {
        gen.setAlignment(Alignment.center);
        gen.text(_ecfStatusMessage(note.ecfStatus));
        gen.setAlignment(Alignment.left);
      }
    }

    gen.doubleSeparator();
    gen.textCentered('Conserve esta nota junto a su factura');
    gen.textCentered(_formatDateTime(DateTime.now()));
    gen.lineFeed();
    gen.cut();

    return PrintTicket(
      type: 'debit_note',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  static String _ecfStatusMessage(String status) {
    switch (status) {
      case 'accepted':
        return 'Aceptada por la DGII';
      case 'rejected':
        return 'RECHAZADA POR LA DGII - revisar';
      case 'sent':
        return 'Enviada a la DGII, en proceso';
      default:
        return 'En proceso de envio a la DGII';
    }
  }

  static String _fit(String value, int max) {
    if (max <= 1 || value.length <= max) return value;
    return '${value.substring(0, max - 1)}…';
  }

  static String _formatDate(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    return '${ast.day.toString().padLeft(2, '0')}/'
        '${ast.month.toString().padLeft(2, '0')}/${ast.year}';
  }

  static String _formatDateTime(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    final h = '${ast.hour.toString().padLeft(2, '0')}:'
        '${ast.minute.toString().padLeft(2, '0')}';
    return '${_formatDate(dt)} $h';
  }
}

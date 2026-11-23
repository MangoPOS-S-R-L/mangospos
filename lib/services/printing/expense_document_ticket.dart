// Comprobante de compras (E41 / B11) y gastos menores (E43 / B13) — versión
// térmica (ESC/POS). 20261116_0006.
//
// Mismo esqueleto que la nota de débito (encabezado, NCF, líneas, montos, QR
// de la DGII). Lo propio: el negocio es quien COMPRA, así que en vez de
// cliente va el proveedor, y en compras se imprime lo retenido y el neto que
// se le paga al proveedor.

import '../../core/currency/business_currency.dart';
import '../../core/fiscal/ncf_types.dart';
import '../../core/utils/app_time.dart';
import '../../data/models/printing.dart';
import '../../data/models/sales_models.dart';
import 'esc_pos_generator.dart';

/// Una línea tal como quedó en fiscal_document_items.
class ExpenseTicketLine {
  const ExpenseTicketLine({
    required this.concept,
    required this.quantity,
    required this.unitPrice,
    required this.amount,
    required this.itbisRate,
    required this.isService,
  });

  final String concept;
  final double quantity;
  final double unitPrice;

  /// Base sin ITBIS.
  final double amount;
  final double itbisRate;
  final bool isService;

  factory ExpenseTicketLine.fromRow(Map<String, dynamic> row) {
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    return ExpenseTicketLine(
      concept: row['product_name']?.toString() ?? 'Concepto',
      quantity: n(row['quantity']),
      unitPrice: n(row['unit_price']),
      amount: ((n(row['total']) - n(row['tax_amount'])) * 100).roundToDouble() /
          100,
      itbisRate: n(row['tax_rate']),
      isService: (row['good_service'] as num?)?.toInt() == 2,
    );
  }
}

class ExpenseDocumentTicket {
  const ExpenseDocumentTicket._();

  static bool isPurchaseType(String type) =>
      type == 'E41' || type == 'B11';

  static PrintTicket build({
    required FiscalDocument doc,
    required List<ExpenseTicketLine> lines,
    required bool onCredit,
    required double itbisWithheld,
    required double isrWithheld,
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
    final purchase = isPurchaseType(doc.ncfType);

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
    gen.textCenteredWrapped(
      purchase
          ? (narrow ? 'COMPRAS' : 'COMPROBANTE DE COMPRAS')
          : 'GASTOS MENORES',
    );
    gen.setTextSize();
    gen.textCentered(
      doc.isElectronic
          ? 'e-CF ${purchase ? '41' : '43'}'
          : 'NCF ${purchase ? 'B11' : 'B13'}',
    );
    gen.setBold(false);
    if (isReprint) gen.textCentered('*** REIMPRESION ***');
    gen.separator();

    // ── Identificación fiscal ──
    gen.setBold(true);
    gen.textRow('NCF:', doc.ncfNumber);
    gen.setBold(false);
    gen.textRow('Tipo:', ncfTypeName(doc.ncfType));
    gen.textRow('Fecha:', _formatDateTime(doc.issuedAt));
    if (purchase) gen.textRow('Condicion:', onCredit ? 'Credito' : 'Contado');
    gen.separator();

    // ── Proveedor ──
    if (purchase) {
      if (doc.customerName.trim().isNotEmpty) {
        gen.textRow('Proveedor:', _fit(doc.customerName.trim(), width - 12));
      }
      if ((doc.customerRnc ?? '').trim().isNotEmpty) {
        gen.textRow('RNC/Cédula:', doc.customerRnc!.trim());
      }
    } else if (doc.customerName.trim().isNotEmpty &&
        doc.customerName.trim() != 'Gastos menores') {
      gen.textRow('Referencia:', _fit(doc.customerName.trim(), width - 12));
    }
    if ((cashierName ?? '').trim().isNotEmpty) {
      gen.textRow('Emitido por:', _fit(cashierName!.trim(), width - 14));
    }

    // ── Conceptos ──
    gen.separator();
    for (final l in lines) {
      final tags = [
        if (l.isService) 'S',
        if (l.itbisRate <= 0) 'E',
      ];
      gen.textWrapped(
        tags.isEmpty ? l.concept : '${l.concept} (${tags.join(',')})',
      );
      final qty = l.quantity == l.quantity.roundToDouble()
          ? l.quantity.toStringAsFixed(0)
          : l.quantity.toString();
      gen.dotRow(
        l.quantity == 1 ? '' : '$qty x ${money.formatAmount(l.unitPrice)}',
        money.formatAmount(l.amount),
      );
    }

    // ── El dinero ──
    final exempt = doc.subtotal - doc.taxableAmount;
    gen.separator();
    if (doc.taxableAmount.abs() >= 0.005) {
      gen.dotRow('Gravado', money.formatAmount(doc.taxableAmount));
    }
    if (exempt.abs() >= 0.005) {
      gen.dotRow('Exento', money.formatAmount(exempt));
    }
    if (doc.itbisAmount.abs() >= 0.005) {
      gen.dotRow('ITBIS 18%', money.formatAmount(doc.itbisAmount));
    }
    gen.doubleSeparator();
    gen.setBold(true);
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.textRow('TOTAL:', money.formatAmount(doc.total));
    gen.setTextSize();
    gen.setBold(false);
    if (itbisWithheld >= 0.005 || isrWithheld >= 0.005) {
      if (itbisWithheld >= 0.005) {
        gen.dotRow('ITBIS retenido', '-${money.formatAmount(itbisWithheld)}');
      }
      if (isrWithheld >= 0.005) {
        gen.dotRow('ISR retenido', '-${money.formatAmount(isrWithheld)}');
      }
      gen.setBold(true);
      gen.dotRow(
        'NETO A PAGAR',
        money.formatAmount(doc.total - itbisWithheld - isrWithheld),
      );
      gen.setBold(false);
    }
    if (lines.any((l) => l.isService) || exempt.abs() >= 0.005) {
      gen.textCentered('S = servicio  E = exento');
    }

    // ── DGII ──
    if (doc.isElectronic) {
      gen.separator();
      if (qrBytes != null && qrBytes.isNotEmpty) {
        gen.lineFeed();
        gen.appendRaw(
          qrBytes,
          plainPlaceholder: '[ Código QR de verificación DGII ]',
        );
        gen.setAlignment(Alignment.center);
        gen.setBold(true);
        if ((doc.ecfSecurityCode ?? '').isNotEmpty) {
          gen.text('Código de Seguridad: ${doc.ecfSecurityCode}');
        }
        final signed = doc.ecfSignedAt;
        if (signed != null) {
          gen.text('Fecha de Firma Digital: ${_formatDateTime(signed)}');
        }
        gen.setBold(false);
        gen.setAlignment(Alignment.left);
      } else {
        gen.setAlignment(Alignment.center);
        gen.text(_ecfStatusMessage(doc.ecfStatus));
        gen.setAlignment(Alignment.left);
      }
    }

    if (purchase) {
      gen.lineFeed();
      gen.lineFeed();
      gen.textCentered('______________________________');
      gen.textCentered('Recibido conforme (proveedor)');
    }

    gen.doubleSeparator();
    gen.textCentered(_formatDateTime(DateTime.now()));
    gen.lineFeed();
    gen.cut();

    return PrintTicket(
      type: purchase ? 'purchase_document' : 'minor_expense',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  static String _ecfStatusMessage(String status) {
    switch (status) {
      case 'accepted':
        return 'Aceptado por la DGII';
      case 'rejected':
        return 'RECHAZADO POR LA DGII - revisar';
      case 'sent':
        return 'Enviado a la DGII, en proceso';
      default:
        return 'En proceso de envio a la DGII';
    }
  }

  static String _fit(String value, int max) {
    if (max <= 1 || value.length <= max) return value;
    return '${value.substring(0, max - 1)}…';
  }

  static String _formatDateTime(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    final d = '${ast.day.toString().padLeft(2, '0')}/'
        '${ast.month.toString().padLeft(2, '0')}/${ast.year}';
    final h = '${ast.hour.toString().padLeft(2, '0')}:'
        '${ast.minute.toString().padLeft(2, '0')}';
    return '$d $h';
  }
}

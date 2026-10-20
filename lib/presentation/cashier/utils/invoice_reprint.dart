// Reimpresión de la factura de una venta.
//
// EXTRAÍDO TAL CUAL de sales_history_view.dart (era `_reprintInvoice`). El
// cuerpo NO se tocó: resuelve el scope fiscal del documento (full-order vs
// sub-cuenta), rearma el desglose de impuestos, el QR y el estado del e-CF, y
// humaniza el error de impresora. Son ~450 líneas de reglas fiscales que no
// se pueden reescribir de memoria en una segunda copia.
//
// Vive acá porque ahora se imprime desde DOS módulos: el historial de ventas
// y Cuentas por Cobrar —donde la factura que originó la deuda es justo el
// papel que el cliente viene a reclamar—. Dos copias de esto se
// desincronizarían en el primer cambio de la DGII.
//
// El único acoplamiento que tenía con la pantalla era ninguno: no usaba
// `setState`, ni `widget`, ni estado del State. Recibe (context, ref, payment)
// y ya.
//
// FORMA DE `payment` (lo que necesita de verdad):
//   order_id             — obligatorio; sin él no hace nada
//   check_id             — NULL = factura full-order; con valor = sub-cuenta
//   fiscal_document_id   — el comprobante a reimprimir
//   ncf_number, ncf_type_name, customer_name, customer_tax_id, table_code

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangopos/core/currency/business_currency_provider.dart';
import 'package:mangopos/core/printing/print_error_humanizer.dart';
import 'package:mangopos/core/printing/printerless_mode.dart';
import 'package:mangopos/core/utils/app_toast.dart';
import 'package:mangopos/data/models/printing.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/ecf_documents_repository.dart';
import 'package:mangopos/data/repositories/business_profile_repository.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';
import 'package:mangopos/data/repositories/table_deposit_repository.dart';
import 'package:mangopos/data/utils/issued_receipt_order.dart';
import 'package:mangopos/data/utils/virtual_sale_table_name.dart';
import 'package:mangopos/presentation/printing/widgets/ticket_preview_dialog.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/presentation/settings/more%20settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/services/printing/print_ticket_service.dart';
import 'package:mangopos/services/printing/qr_esc_pos_builder.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [permissionCode] es el permiso que se exige para reimprimir. Por defecto
/// `pagos.reimprimir_recibo`, el del historial de ventas. Cuentas por Cobrar
/// pasa `creditos.reimprimir`: quien cobra fiao no necesariamente tiene
/// acceso al historial de caja, y al revés — son dos puertas distintas al
/// mismo papel.
Future<void> reprintInvoiceFromPayment(
  BuildContext context,
  WidgetRef ref,
  Map<String, dynamic> payment, {
  String permissionCode = 'pagos.reimprimir_recibo',
}) async {
  if (!ref.read(sessionProvider.notifier).hasPermission(permissionCode)) {
    AppToast.info(context, 'No tienes permiso para reimprimir recibos.');
    return;
  }
  final orderId = payment['order_id']?.toString() ?? '';
  if (orderId.isEmpty) return;

  // El scope del fd: si tiene check_id, la factura es de una sub-cuenta;
  // si es NULL, es full-order (puede ser cobro simple sin split, o el
  // remainder de una orden con sub-cuentas ya cobradas).
  final requestedDocumentId = payment['fiscal_document_id']?.toString();

  // NOTA DE VENTA: la fila del historial viene de la vista `sales_documents`,
  // donde `ncf_number` es el número de la nota. Reimprimirla como NCF sería
  // imprimir un comprobante fiscal que esta venta nunca emitió. `doc_kind`
  // falta en servidores sin la vista; ahí nunca hay notas, así que el fallback
  // por tipo solo sirve de cinturón.
  final isSalesNote =
      payment['doc_kind']?.toString() == 'sales_note' ||
      payment['ncf_type']?.toString() == 'NV';

  // Pre-declarada para que el catch pueda mencionar la impresora
  // específica en el mensaje de error humano (humanizePrintError).
  PrinterConfig? assignedPrinter;
  try {
    AppToast.info(context, 'Generando impresión...');

    final salesRepo = ref.read(salesRepositoryProvider);
    final businessId = ref.read(sessionProvider).activeBusinessId;
    if (businessId == null || businessId.isEmpty) {
      throw StateError('No se pudo resolver el negocio activo.');
    }
    // Resolver el documento exacto ANTES de elegir productos y pagos. El
    // check del pago representativo puede estar desactualizado en el listado.
    var documentQuery = Supabase.instance.client
        .from(isSalesNote ? 'sales_notes' : 'fiscal_documents')
        .select()
        .eq('business_id', businessId)
        .eq('order_id', orderId);
    if (requestedDocumentId != null && requestedDocumentId.isNotEmpty) {
      documentQuery = documentQuery.eq('id', requestedDocumentId);
    } else {
      final number = payment['ncf_number']?.toString();
      if (number == null || number.isEmpty) {
        throw StateError(
          'No se identificó el comprobante original. Recarga el historial.',
        );
      }
      documentQuery = documentQuery.eq(
        isSalesNote ? 'note_number' : 'ncf_number',
        number,
      );
    }
    final issuedDocument = await documentQuery.maybeSingle();
    if (issuedDocument == null) {
      throw StateError(
        'No se encontró el comprobante original. Recarga el historial.',
      );
    }
    final fdId = issuedDocument['id']?.toString();
    final fdCheckId = issuedDocument['check_id']?.toString();
    final bundle = await salesRepo.getOrderBundle(
      orderId,
      businessId: businessId,
    );
    if (bundle.order == null) throw Exception('No se encontró la orden.');

    // Para historial/reimpresión necesitamos TODOS los productos de la venta,
    // incluidos los ya pagados. El bundle del order detail excluye items paid
    // para no reinyectar subcuentas cerradas en la UI de la mesa.
    final allItems = await salesRepo.getAllOrderItems(
      orderId,
      businessId: businessId,
    );

    // Fetch payments for this order
    final paymentsRaw = await Supabase.instance.client
        .from('payments')
        .select('*, payment_methods(name, code)')
        .eq('order_id', orderId)
        .inFilter('status', ['completed', 'void', 'cancelled'])
        .order('created_at', ascending: false);

    final payments = List<Map<String, dynamic>>.from(paymentsRaw)
        .where((p) {
          final documentId =
              p[isSalesNote ? 'sales_note_id' : 'fiscal_document_id']
                  ?.toString();
          return documentId == fdId ||
              (documentId == null && p['check_id']?.toString() == fdCheckId);
        })
        .map((p) {
          final map = p;
          final method = map['payment_methods'] as Map<String, dynamic>?;
          return Payment.fromMap({
            ...map,
            'payment_method_name': method?['name'],
            'payment_method_code': method?['code'],
          });
        })
        .toList();

    // FILTRO POR SCOPE DEL FD:
    //   - fd.check_id != NULL (sub-cuenta): items y payments del check.
    //   - fd.check_id == NULL (full-order o remainder): items con
    //     check_id IS NULL O items en sub-cuentas SIN fd propio (caso:
    //     sub-cuenta auto-cerrada por items que pasaron a paid via un
    //     cobro full-order, donde el check no emitió fd propio).
    List<OrderItem> printItems;
    List<Payment> printPayments;
    Order printOrder;

    if (fdCheckId != null && fdCheckId.isNotEmpty) {
      printItems = allItems
          .where((item) => item.checkId == fdCheckId)
          .toList(growable: false);
      printPayments = payments
          .where((payment) => payment.checkId == fdCheckId)
          .toList(growable: false);
    } else {
      // Full-order: cargar otros fds de la orden para saber qué checks
      // ya tienen su propio fd. Items de esos checks NO pertenecen a
      // este fd full-order; el resto (check_id NULL o checks sin fd) sí.
      final allFdsRaw = await Supabase.instance.client
          .from('fiscal_documents')
          .select('check_id, status')
          .eq('order_id', orderId);
      final otherCheckFdIds = List<Map<String, dynamic>>.from(allFdsRaw)
          .where((f) => f['check_id'] != null && f['status'] == 'active')
          .map((f) => f['check_id'].toString())
          .toSet();
      // Una sub-cuenta cobrada con NOTA DE VENTA no deja fiscal_document, así
      // que sin esto sus ítems se colarían en la reimpresión del documento
      // full-order — mezclar dos documentos en un papel. Best-effort: un
      // servidor sin la migración de notas simplemente no aporta nada.
      try {
        final notesRaw = await Supabase.instance.client
            .from('sales_notes')
            .select('check_id, status')
            .eq('order_id', orderId);
        otherCheckFdIds.addAll(
          List<Map<String, dynamic>>.from(notesRaw)
              .where((n) => n['check_id'] != null && n['status'] == 'active')
              .map((n) => n['check_id'].toString()),
        );
      } on PostgrestException catch (e) {
        // Solo la ausencia de esta tabla en servidores antiguos permite
        // continuar. Red/RLS/error del servidor no acreditan el ámbito.
        if (e.code != '42P01' && e.code != 'PGRST205') rethrow;
      }

      printItems = allItems
          .where((item) {
            if (item.status == 'void') return false;
            if (item.checkId == null) return true;
            return !otherCheckFdIds.contains(item.checkId);
          })
          .toList(growable: false);

      printPayments = payments
          .where((payment) => payment.checkId == null)
          .toList(growable: false);
    }
    // Las líneas solo informan el descuento que la venta REGISTRÓ cuando el
    // NCF lo dejó en su cero por defecto; nunca se deduce de la diferencia
    // entre partes y total (un abono o un pago de más no son descuento).
    printOrder = issuedReceiptOrder(
      bundle.order!,
      issuedDocument,
      items: printItems,
    );
    validateIssuedReceiptItems(printOrder, printItems);
    // Un documento emitido que no cuadra consigo mismo (NCF del motor viejo
    // con lo cobrado como total) se reimprime igual, tal cual se guardó. Solo
    // se registra para poder revisarlo.
    final partsGap = issuedReceiptPartsGap(printOrder);
    if (partsGap.abs() > 0.01) {
      debugPrint(
        '[invoice_reprint] comprobante con partes que no suman su total '
        'order_id=$orderId document_id=${fdId ?? 'unresolved'} '
        'diferencia=${partsGap.toStringAsFixed(2)}',
      );
    }
    if (printItems.isEmpty) {
      throw StateError(
        'Faltan los productos del comprobante original. '
        'No se envió papel: recarga el historial antes de reimprimir.',
      );
    }

    final profileRaw = await Supabase.instance.client
        .from('businesses')
        .select()
        .eq('id', businessId)
        .maybeSingle();

    // Era el getter `_waiterNameFromPayment` del mixin de la pantalla: lee
    // exactamente el mismo campo, ahora del parámetro.
    final waiterName = payment['waiter_name']?.toString() ?? 'Servicio';

    // Modo sin impresora: la reimpresion se muestra en pantalla (con
    // compartir PDF) en vez de salir por papel.
    final printerless = await PrinterlessMode.isEnabled(businessId);

    final printRepo = ref.read(printingPrintersRepositoryProvider);
    if (!printerless) {
      // Asigna la variable outer (declarada antes del try) para que el
      // catch pueda referenciarla en el mensaje de error humano.
      assignedPrinter = await printRepo.getAssignedPrinterForType(
        businessId: businessId,
        preferredAreaCodes: const ['fiscal', 'cashier'],
        printsReceipts: true,
      );

      if (assignedPrinter == null) {
        throw Exception('No hay impresora configurada para recibos.');
      }
    }

    final receiptItemDisplayMode = await ref
        .read(posSettingsRepositoryProvider)
        .getReceiptItemDisplayMode(businessId);
    final discountDisplayMode = await ref
        .read(posSettingsRepositoryProvider)
        .getDiscountDisplayMode(businessId);
    final invoiceTpl = await ref
        .read(posSettingsRepositoryProvider)
        .getInvoiceTemplate(businessId);

    final reprintTaxBreakdown = issuedReceiptTaxBreakdown(
      printOrder,
      printItems,
    );

    // e-CF: fresh fetch del fiscal_document. Crítico en re-impresión porque
    // el estado puede haber cambiado desde el cobro original (sent → accepted
    // vía webhook DGII async). NO usamos los datos históricos del payment;
    // siempre consultamos el estado más actual antes de imprimir.
    List<int>? ecfQrBytes;
    String? ecfStatusMsg;
    bool isElectronicCf = false;
    String? ecfSecurityCode;
    DateTime? ecfSignedAt;
    try {
      // Una nota de venta no tiene fd: saltamos todo el bloque e-CF. Sin esto
      // el id de la nota se consultaría contra fiscal_documents y, además de
      // ser un viaje inútil, un id repetido sería un match falso.
      if (isSalesNote) throw const _SkipFiscalLookup();
      // Cargar el fd EXACTO del payment, no "el último de la orden".
      // En split bill una orden tiene N fds; getOrderFiscalDocument
      // devolvería cualquiera. Usar el id del fd (el `payment['id']`
      // del listado, que es el fd.id, no payment.id).
      final fiscalDoc = FiscalDocument.fromMap(issuedDocument);
      if (fiscalDoc.isElectronic) {
        isElectronicCf = true;
        ecfSecurityCode = fiscalDoc.ecfSecurityCode;
        ecfSignedAt = fiscalDoc.ecfSignedAt;
        if (fiscalDoc.hasQrData) {
          // Preferimos publicUrl si Alanube/DGII ya nos lo dio. Si aún
          // estamos en estado `sent` (publicUrl null), construimos la
          // URL DGII localmente con security_code + RNC + NCF + fecha
          // + total — el QR sigue siendo válido.
          //
          // RNC del emisor: source of truth es fiscal_settings.rnc.
          // businesses puede tener tax_id en lugar de rnc, o estar
          // vacio en setups legacy. Cascade: businesses.rnc →
          // businesses.tax_id → fiscal_settings.rnc.
          String emitterRnc = (profileRaw?['rnc'] as String?)?.trim() ?? '';
          if (emitterRnc.isEmpty) {
            emitterRnc = (profileRaw?['tax_id'] as String?)?.trim() ?? '';
          }
          if (emitterRnc.isEmpty) {
            try {
              final fs = await Supabase.instance.client
                  .from('fiscal_settings')
                  .select('rnc')
                  .eq('business_id', businessId)
                  .maybeSingle();
              emitterRnc = ((fs?['rnc'] as String?)?.trim()) ?? '';
            } catch (_) {}
          }

          final qrUrl = fiscalDoc.publicUrl?.isNotEmpty == true
              ? fiscalDoc.publicUrl!
              : (fiscalDoc.buildDgiiVerifyUrl(
                      emitterRnc: emitterRnc,
                      // Ambiente real del negocio: con `true` fijo el QR
                      // de respaldo apuntaba a las pruebas de la DGII.
                      sandbox: await ref
                          .read(ecfDocumentsRepositoryProvider)
                          .isSandbox(businessId),
                    ) ??
                    '');
          if (qrUrl.isNotEmpty) {
            ecfQrBytes = await QrEscPosBuilder.build(data: qrUrl);
          } else {
            ecfStatusMsg = fiscalDoc.ecfStatusMessage;
          }
        } else {
          ecfStatusMsg = fiscalDoc.ecfStatusMessage;
        }
      }
    } catch (_) {
      // Fail-soft: si la consulta o el QR fallan, imprimimos sin ellos.
    }

    // BusinessProfile (slogan, footer, toggles) + logo pre-rasterizado.
    // Si el negocio no configuro logo o printLogoOnInvoice=false,
    // logoBytes viene null y no se imprime nada de logo.
    final businessProfileRepo = BusinessProfileRepository(
      Supabase.instance.client,
    );
    final profileForPrint = await businessProfileRepo.prepareForInvoicePrinting(
      businessId,
    );

    // Abono de la mesa: la reimpresión tiene que sacar el MISMO saldo que el
    // ticket original, no el de hoy. Por eso se lee por pago (el movimiento
    // guarda el balance_after del momento), no el saldo actual de la mesa.
    double? tableDepositBalanceAfter;
    try {
      final repo = TableDepositRepository(Supabase.instance.client);
      for (final p in printPayments) {
        final application = await repo.getApplicationForPayment(p.id);
        if (application != null) {
          tableDepositBalanceAfter = application.balanceAfter;
          break;
        }
      }
    } catch (_) {
      // Fail-soft: la reimpresión sale sin la línea de saldo.
    }

    final ticket = PrintTicketService.generateInvoice(
      order: printOrder,
      items: printItems,
      payments: printPayments,
      // Venta rápida/manual: su mesa virtual se imprime por su etiqueta
      // ("Venta rapida 2"), no por el código interno ("quick#2").
      tableName:
          virtualSaleTableName(
            code: payment['table_code']?.toString(),
            label: payment['table_label']?.toString(),
          ) ??
          payment['table_code']?.toString() ??
          'Mesa',
      waiterName: waiterName,
      businessName: profileRaw?['name'] ?? profileRaw?['business_name'],
      legalName: profileRaw?['legal_name'],
      businessAddress: profileRaw?['address'],
      businessPhone: profileRaw?['phone'],
      businessRnc: profileRaw?['rnc'],
      fiscalNcf: isSalesNote ? null : issuedDocument['ncf_number']?.toString(),
      fiscalType: isSalesNote ? null : issuedDocument['ncf_type']?.toString(),
      salesNoteNumber: isSalesNote
          ? issuedDocument['note_number']?.toString()
          : null,
      customerName:
          issuedDocument['customer_name']?.toString() ??
          payment['customer_name']?.toString(),
      customerTaxId: isSalesNote
          ? null
          : issuedDocument['customer_rnc']?.toString(),
      title: '*** REIMPRESION ***',
      issuedAt: DateTime.tryParse(
        (issuedDocument['issued_at'] ?? issuedDocument['created_at'] ?? '')
            .toString(),
      ),
      currency: currentBusinessCurrencyOrFallback(ref),
      receiptItemDisplayMode: receiptItemDisplayMode,
      taxBreakdown: reprintTaxBreakdown,
      preferStoredOrderTotals: true,
      // Branding desde BusinessProfile.
      logoBytes: profileForPrint.logoEscPosBytes,
      slogan: profileForPrint.profile?.slogan,
      branchName: profileForPrint.profile?.branchName,
      businessEmail: profileForPrint.profile?.email,
      footerMessage: profileForPrint.profile?.ticketFooterMessage,
      headerBlocks: profileForPrint.profile?.effectiveHeaderBlocks,
      footerBlocks: profileForPrint.profile?.effectiveFooterBlocks,
      preferStoredItemTotals: true,
      qrBytes: ecfQrBytes,
      ecfStatusMessage: ecfStatusMsg,
      isElectronicCf: isElectronicCf,
      ecfSecurityCode: ecfSecurityCode,
      ecfSignedAt: ecfSignedAt,
      tableDepositBalanceAfter: tableDepositBalanceAfter,
      discountDisplayMode: discountDisplayMode,
      template: invoiceTpl,
      // Layout segun el papel de la impresora destino (58 u 80mm). Sin
      // impresora (modo sin impresora) se arma a 80mm para pantalla/PDF.
      paperWidth: assignedPrinter?.paperWidth ?? 80,
    );

    if (printerless) {
      if (context.mounted) {
        await showPrintTicketOnScreen(
          context,
          ticket: ticket,
          title: 'Reimpresión de factura',
          fileNamePrefix: 'factura',
        );
      }
      return;
    }

    await printRepo.printEscPos(
      printer: assignedPrinter!,
      data: ticket.escPosCommands,
      preferRaster: ticket.preferRaster,
    );

    if (context.mounted) {
      AppToast.success(context, 'Impresión enviada correctamente.');
    }
  } catch (e, stack) {
    // Registrar identificadores y el error técnico, sin volcar el documento,
    // los productos, el cliente ni las filas de pagos.
    debugPrint(
      '[invoice_reprint] order_id=$orderId '
      'document_id=${requestedDocumentId ?? 'unresolved'} error=$e',
    );
    debugPrintStack(stackTrace: stack);
    if (context.mounted) {
      final friendly = humanizePrintError(
        e,
        printerName: assignedPrinter?.name,
      );
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(friendly.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(friendly.message),
              if (friendly.hint != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFFD7B0)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.lightbulb_outline,
                        size: 16,
                        color: Color(0xFFB45309),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          friendly.hint!,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF7C2D12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
    }
  }
}

/// Marca interna para saltar la búsqueda del comprobante fiscal en la
/// reimpresión de una nota de venta. Se lanza y se atrapa en el mismo bloque
/// try/catch fail-soft que ya envolvía esa consulta.
class _SkipFiscalLookup implements Exception {
  const _SkipFiscalLookup();
}

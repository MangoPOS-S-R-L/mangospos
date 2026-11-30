// Resumen fiscal del reporte de Impuestos: comprobantes + notas de venta del
// período → totales, ITBIS/LEY, base y desglose por tipo.
//
// COPIA IDÉNTICA en las dos apps:
//   mangospos       lib/core/fiscal/fiscal_summary.dart          (web/POS)
//   mango_dashboard lib/data/dashboard/fiscal_summary.dart       (app del dueño)
// Las dos pantallas muestran los mismos números porque corren este mismo
// cálculo sobre las mismas filas. Si se cambia una copia, se cambia la otra, y
// su test (`fiscal_summary_test.dart`, mismo caso y mismos números en los dos).
//
// Sin dependencias a propósito: solo Dart, para que la copia sea literal.

/// Tipo con el que entran las notas de venta (`sales_notes`, NV-000123). No es
/// un código DGII: es venta cobrada sin NCF, que no va al 607.
const String fiscalSummarySalesNoteType = 'NV';

/// Órdenes de los documentos de VENTA activos de [documents]: las que
/// necesitan sus `order_items` y `orders` en [summarizeFiscalDocuments]. Fuera
/// anulados, notas de crédito/débito y compras/gastos.
Set<String> fiscalSummarySaleOrderIds(List<Map<String, dynamic>> documents) => {
      for (final d in documents)
        if (_status(d) == 'active' &&
            !_isNote(d['ncf_type']) &&
            !_isExpenseType(d['ncf_type']) &&
            (d['order_id']?.toString() ?? '').isNotEmpty)
          d['order_id'].toString(),
    };

/// Resume [documents] del período.
///
///  - [documents]: filas de `fiscal_documents` (todas, de cualquier estado) y
///    `sales_notes` con la forma de un comprobante y tipo
///    [fiscalSummarySalesNoteType] (`itbis_amount` = tax, `taxable_amount` =
///    subtotal). Usa: id, order_id, check_id, ncf_type, ncf_number, subtotal,
///    taxable_amount, itbis_amount, service_fee, total, status. Compras y
///    gastos (11/13/17/41/43/47) se descartan aquí.
///  - [taxConfigs]: `taxes` del negocio (id, name, rate, is_active).
///  - [excludedFromEcfTaxIds]: ids de `taxes` con `include_in_ecf = false` (la
///    propina de ley / cargo de servicio).
///  - [orderItems]: `order_items` (order_id, tax, tax_rate, subtotal, status)
///    de, al menos, las órdenes con un documento de venta activo.
///  - [orders]: `orders` (id, service_fee, status_ext) de esas órdenes.
///
/// Por cada documento de venta activo:
///  - ITBIS/LEY: de las líneas de su orden (`order_items.tax`, partido por la
///    config). Si el documento es de una SUBCUENTA (tiene `check_id`, o su orden
///    tiene más de un documento), lo guardado en el documento, que está
///    calculado por subcuenta: las líneas de la orden incluyen lo de las otras
///    subcuentas, cobradas con otro documento o sin ninguno.
///  - Descuento: la POS lo calcula sobre el precio CON impuestos y lo resta
///    del total, pero lo guardado (líneas y documento) queda del precio lleno.
///    ITBIS, LEY y base se llevan a lo COBRADO en la misma proporción: la LEY
///    es 10% de la base con descuento, y base + ITBIS + LEY = total.
///    `total_discounts` es lo descontado (precio lleno con impuestos − total)
///    y `total_gross_base` la base antes del descuento, solo informativos.
Map<String, dynamic> summarizeFiscalDocuments({
  required List<Map<String, dynamic>> documents,
  required List<Map<String, dynamic>> taxConfigs,
  required Set<String> excludedFromEcfTaxIds,
  required List<Map<String, dynamic>> orderItems,
  required List<Map<String, dynamic>> orders,
}) {
  final rows = documents
      .where((d) => !_isExpenseType(d['ncf_type']))
      .toList(growable: false);

  final taxNameByRate = <String, String>{};
  double configuredServiceFeeRate = 0;
  double configuredTaxOnlyRate = 0;
  String configuredServiceFeeName = 'Cargo de servicio';
  for (final t in taxConfigs) {
    final rate = _toDouble(t['rate']);
    final name = t['name']?.toString().trim() ?? '';
    if (name.isNotEmpty) {
      taxNameByRate[rate.toStringAsFixed(4)] = name;
    }
    // Señal PRIMARIA (config-driven): el negocio marcó este impuesto como NO
    // incluido en el e-CF → es la propina de ley / cargo de servicio.
    final excludedFromEcf =
        excludedFromEcfTaxIds.contains(t['id']?.toString());
    // Fallback TRANSITORIO por nombre+tasa (10%): cubre negocios que todavía
    // no apagaron "Incluir en e-CF DGII" en su propina. Ya NO se usa
    // is_service_fee.
    final nameLower = name.toLowerCase();
    final isLeyByName = (rate - 10).abs() < 0.001 &&
        (nameLower.contains('propina') ||
            nameLower.contains('servicio') ||
            nameLower == 'ley' ||
            nameLower.contains(' ley') ||
            nameLower.startsWith('ley '));
    if (t['is_active'] == true) {
      if (excludedFromEcf || isLeyByName) {
        configuredServiceFeeRate = rate;
        if (name.isNotEmpty) configuredServiceFeeName = name;
      } else {
        configuredTaxOnlyRate += rate;
      }
    }
  }

  // Las notas de crédito/débito no son ventas: reversan un comprobante que ya
  // está anulado.
  final orderIds = fiscalSummarySaleOrderIds(rows);

  final serviceFeeByOrder = <String, double>{};
  for (final o in orders) {
    final oid = o['id']?.toString() ?? '';
    final status = o['status_ext']?.toString().trim().toLowerCase() ?? '';
    if (status == 'void' || status == 'cancelled') continue;
    final fee = _toDouble(o['service_fee']);
    if (fee > 0 && oid.isNotEmpty) serviceFeeByOrder[oid] = fee;
  }

  // Por orden: impuesto por tasa (sin la porción de servicio/LEY), LEY
  // derivada y base bruta de sus líneas.
  final taxBreakdownByOrder = <String, List<Map<String, dynamic>>>{};
  final derivedServiceFeeByOrder = <String, double>{};
  final grossBaseByOrder = <String, double>{};
  for (final item in orderItems) {
    if (item['status']?.toString() == 'void') continue;
    final oid = item['order_id']?.toString() ?? '';
    if (oid.isEmpty) continue;

    var taxAmount = _toDouble(item['tax']);
    var taxRate = _toDouble(item['tax_rate']);
    final subtotal = _toDouble(item['subtotal']);
    grossBaseByOrder[oid] = (grossBaseByOrder[oid] ?? 0) + subtotal;

    if (taxRate <= 0 && taxAmount <= 0) continue;

    // Líneas con tax_rate ≈ servicio: propina metida en items.tax (motor
    // viejo). Va a la LEY derivada, no al desglose de impuestos.
    if (configuredServiceFeeRate > 0 &&
        (taxRate - configuredServiceFeeRate).abs() < 0.01) {
      derivedServiceFeeByOrder[oid] =
          (derivedServiceFeeByOrder[oid] ?? 0) + taxAmount;
      continue;
    }

    // Tasa combinada (28 = 18% ITBIS + 10% LEY): se parte proporcional.
    if (configuredServiceFeeRate > 0 &&
        configuredTaxOnlyRate > 0 &&
        (taxRate - configuredTaxOnlyRate - configuredServiceFeeRate).abs() <
            0.01) {
      final combined = configuredTaxOnlyRate + configuredServiceFeeRate;
      final propinaPortion = taxAmount * (configuredServiceFeeRate / combined);
      derivedServiceFeeByOrder[oid] =
          (derivedServiceFeeByOrder[oid] ?? 0) + propinaPortion;
      taxRate = configuredTaxOnlyRate;
      taxAmount -= propinaPortion;
    }

    final rateKey = taxRate.toStringAsFixed(4);
    final list = taxBreakdownByOrder.putIfAbsent(oid, () => []);
    final existing = list.where((b) => b['rate_key'] == rateKey);
    if (existing.isNotEmpty) {
      final bucket = existing.first;
      bucket['tax_amount'] = _toDouble(bucket['tax_amount']) + taxAmount;
      bucket['base'] = _toDouble(bucket['base']) + subtotal;
    } else {
      list.add({
        'rate_key': rateKey,
        'label':
            taxNameByRate[rateKey] ?? 'Impuesto ${taxRate.toStringAsFixed(2)}%',
        'rate': taxRate,
        'tax_amount': taxAmount,
        'base': subtotal,
      });
    }
  }

  final derivedItbisByOrder = <String, double>{
    for (final oid in orderIds)
      oid: (taxBreakdownByOrder[oid] ?? const [])
          .fold<double>(0, (s, b) => s + _toDouble(b['tax_amount'])),
  };

  // Cuántos documentos tiene cada orden. Más de uno = cuenta dividida: cada
  // documento es una subcuenta.
  final docCountByOrder = <String, int>{};
  for (final doc in rows) {
    final oid = doc['order_id']?.toString() ?? '';
    if (oid.isEmpty) continue;
    docCountByOrder[oid] = (docCountByOrder[oid] ?? 0) + 1;
  }

  final detailRate = configuredTaxOnlyRate > 0 ? configuredTaxOnlyRate : 18.0;
  final detailRateKey = detailRate.toStringAsFixed(4);

  double totalSubtotal = 0;
  double totalGrossBase = 0;
  double totalDiscounts = 0;
  double totalItbis = 0;
  double totalServiceFee = 0;
  double totalAmount = 0;
  int activeCount = 0;
  int voidCount = 0;
  int creditNoteCount = 0;
  double creditNoteAmount = 0;
  int debitNoteCount = 0;
  double debitNoteAmount = 0;
  int salesNoteCount = 0;
  double salesNoteAmount = 0;
  final byType = <String, Map<String, dynamic>>{};
  final globalTaxBreakdown = <String, Map<String, dynamic>>{};
  final enrichedDocs = <Map<String, dynamic>>[];

  for (final doc in rows) {
    final status = _status(doc);
    final subtotal = _toDouble(doc['subtotal']);
    final itbis = _toDouble(doc['itbis_amount']);
    final docServiceFee = _toDouble(doc['service_fee']);
    final total = _toDouble(doc['total']);
    final ncfType = doc['ncf_type']?.toString() ?? 'B02';
    final oid = doc['order_id']?.toString() ?? '';
    final checkId = doc['check_id']?.toString() ?? '';

    final orderLevelServiceFee =
        docServiceFee > 0 ? docServiceFee : (serviceFeeByOrder[oid] ?? 0);
    final derivedSvc = derivedServiceFeeByOrder[oid] ?? 0;
    final derivedItbis = derivedItbisByOrder[oid] ?? 0;
    final itemTaxTotal = derivedItbis + derivedSvc;
    final isSubaccountDoc =
        checkId.isNotEmpty || (docCountByOrder[oid] ?? 0) > 1;
    final linesGross = grossBaseByOrder[oid];
    final looksCombined = configuredServiceFeeRate > 0 &&
        configuredTaxOnlyRate > 0 &&
        subtotal > 0 &&
        (((itbis / subtotal) * 100) -
                    (configuredTaxOnlyRate + configuredServiceFeeRate))
                .abs() <
            0.5;

    double pureItbis;
    double serviceFee;
    var fromOrderLines = false;
    if (isSubaccountDoc) {
      // Subcuenta: el documento trae SU ITBIS/LEY (fn_recompute_fd_for_scope
      // y la nota de venta prorratean por subcuenta). Las líneas de la orden
      // incluyen las otras subcuentas. La LEY vive en service_fee.
      pureItbis = itbis;
      serviceFee = docServiceFee;
      // Documentos viejos con el combinado (28 = 18+10) en itbis_amount y
      // sin LEY aparte: partir por las tasas configuradas.
      if (serviceFee.abs() < 0.005 && looksCombined) {
        final combined = configuredTaxOnlyRate + configuredServiceFeeRate;
        final svcPortion = itbis * (configuredServiceFeeRate / combined);
        pureItbis = itbis - svcPortion;
        serviceFee = svcPortion;
      }
    } else if (itemTaxTotal > 0.005) {
      // Las líneas cargan el impuesto: el split sale de la config. La LEY de
      // las líneas no se suma TAMBIÉN a la del documento (es la misma); si
      // las líneas solo traen ITBIS, la LEY es la de la orden/documento.
      pureItbis = derivedItbis;
      serviceFee = derivedSvc > 0 ? derivedSvc : orderLevelServiceFee;
      fromOrderLines = true;
    } else if (looksCombined) {
      // Sin impuesto en las líneas pero itbis_amount trae el combinado.
      final combined = configuredTaxOnlyRate + configuredServiceFeeRate;
      final svcPortion = itbis * (configuredServiceFeeRate / combined);
      pureItbis = itbis - svcPortion;
      serviceFee = orderLevelServiceFee + svcPortion;
    } else {
      // Legacy: las columnas del documento tal cual.
      pureItbis = (itbis - derivedSvc).clamp(0.0, double.infinity);
      serviceFee = orderLevelServiceFee + derivedSvc;
    }

    // Documento de subcuenta (o sin líneas) guardado sin impuesto pero con
    // total > subtotal (split-bill del trigger 0007): repartir esa diferencia
    // por las tasas configuradas (subtotal + itbis + ley = total). Nunca más
    // del impuesto que cabe en el total: con el subtotal también en 0 la
    // diferencia era el total entero y salía TODO como impuesto (30-nov: 18
    // subcuentas, 30,810 cobrados = 30,810 de ITBIS+LEY). Una mesa cuyas
    // líneas no llevan impuesto es exenta: lo que sobra es propina o
    // excedente, no impuesto.
    final combinedRate = configuredTaxOnlyRate + configuredServiceFeeRate;
    if ((isSubaccountDoc || linesGross == null) &&
        pureItbis.abs() < 0.005 &&
        serviceFee.abs() < 0.005 &&
        total > subtotal + 0.005 &&
        combinedRate > 0) {
      final maxTax = total * combinedRate / (100 + combinedRate);
      final rawGap = total - subtotal;
      final gap = ((rawGap < maxTax ? rawGap : maxTax) * 100).roundToDouble() /
          100;
      final itbisShare = configuredTaxOnlyRate / combinedRate;
      pureItbis = (gap * itbisShare * 100).roundToDouble() / 100;
      serviceFee = gap - pureItbis;
      fromOrderLines = false;
    }

    // Base bruta (antes de descuentos): la de las líneas de la orden, o la
    // guardada en el documento de subcuenta.
    final storedGross = _toDouble(doc['taxable_amount']) > 0
        ? _toDouble(doc['taxable_amount'])
        : subtotal;
    final grossBase =
        !isSubaccountDoc && linesGross != null ? linesGross : storedGross;

    // DESCUENTO: la POS lo calcula sobre el precio CON impuestos
    // (discountKeepingLoyaltyReward: % de subtotal + tax) y cobra
    // (base + ITBIS + LEY) − descuento. Pero order_items.tax y lo guardado en
    // el documento quedan del precio lleno. Lo cobrado lleva cada parte en la
    // misma proporción: 100 + 18 + 10 con 50% → base 50, ITBIS 9, LEY 5. Así
    // la LEY es 10% de la base con descuento (30-nov: el reporte daba LEY
    // 205,931 sobre lo guardado). Cortesía (total <= 0): todo es descuento.
    final preDiscountTotal = grossBase + pureItbis + serviceFee;
    final paidShare = total <= 0.005
        ? 0.0
        : (preDiscountTotal > total ? total / preDiscountTotal : 1.0);
    final discount = total <= 0.005
        ? preDiscountTotal
        : (preDiscountTotal > total ? preDiscountTotal - total : 0.0);
    pureItbis *= paidShare;
    serviceFee *= paidShare;

    // Base cobrada: lo cobrado menos los impuestos (base + itbis + ley = total).
    final taxableBase =
        (total - pureItbis - serviceFee).clamp(0.0, double.infinity);

    final docRates = <Map<String, dynamic>>[
      if (fromOrderLines && paidShare > 0)
        for (final b in taxBreakdownByOrder[oid] ?? const [])
          {
            ...b,
            'tax_amount': _toDouble(b['tax_amount']) * paidShare,
            'base': _toDouble(b['base']) * paidShare,
          }
      else if (pureItbis.abs() > 0.005)
        {
          'rate_key': detailRateKey,
          'label': taxNameByRate[detailRateKey] ?? 'ITBIS',
          'rate': detailRate,
          'tax_amount': pureItbis,
          'base': taxableBase,
        },
    ];

    final isNote = _isNote(ncfType);
    final countsAsSale = status == 'active' && !isNote;
    if (countsAsSale) {
      activeCount += 1;
      totalSubtotal += taxableBase;
      totalGrossBase += grossBase;
      totalDiscounts += discount;
      totalItbis += pureItbis;
      totalServiceFee += serviceFee;
      totalAmount += total;
      if (ncfType == fiscalSummarySalesNoteType) {
        salesNoteCount += 1;
        salesNoteAmount += total;
      }
      for (final r in docRates) {
        final bucket = globalTaxBreakdown.putIfAbsent(
          r['rate_key'] as String,
          () => {
            'label': r['label'],
            'rate': r['rate'],
            'tax_amount': 0.0,
            'base': 0.0,
            'count': 0,
          },
        );
        bucket['tax_amount'] =
            _toDouble(bucket['tax_amount']) + _toDouble(r['tax_amount']);
        bucket['base'] = _toDouble(bucket['base']) + _toDouble(r['base']);
        bucket['count'] = (bucket['count'] as int) + 1;
      }
      final number = doc['ncf_number']?.toString().trim() ?? '';
      final type = byType.putIfAbsent(
        ncfType,
        () => {
          'ncf_type': ncfType,
          'amount': 0.0,
          'subtotal': 0.0,
          'gross_base': 0.0,
          'discounts': 0.0,
          'itbis': 0.0,
          'service_fee': 0.0,
          'count': 0,
          'first_number': null,
          'last_number': null,
        },
      );
      type['amount'] = _toDouble(type['amount']) + total;
      type['subtotal'] = _toDouble(type['subtotal']) + taxableBase;
      type['gross_base'] = _toDouble(type['gross_base']) + grossBase;
      type['discounts'] = _toDouble(type['discounts']) + discount;
      type['itbis'] = _toDouble(type['itbis']) + pureItbis;
      type['service_fee'] = _toDouble(type['service_fee']) + serviceFee;
      type['count'] = (type['count'] as int) + 1;
      if (number.isNotEmpty) {
        type['first_number'] ??= number;
        type['last_number'] = number;
      }
    } else if (isNote) {
      if (status == 'active') {
        if (_isDebitNote(ncfType)) {
          debitNoteCount += 1;
          debitNoteAmount += total;
        } else {
          creditNoteCount += 1;
          creditNoteAmount += total;
        }
      }
    } else {
      voidCount += 1;
    }

    // El detalle muestra el MISMO ITBIS/LEY/base que el resumen.
    enrichedDocs.add({
      ...doc,
      'subtotal': taxableBase,
      'gross_base': grossBase,
      'discount': discount,
      'itbis_amount': pureItbis,
      'service_fee': serviceFee,
      'tax_breakdown': docRates,
    });
  }

  if (totalServiceFee > 0) {
    globalTaxBreakdown['__service_fee__'] = {
      'label': configuredServiceFeeName,
      'rate': configuredServiceFeeRate,
      'tax_amount': totalServiceFee,
      'base': configuredServiceFeeRate > 0
          ? totalServiceFee / (configuredServiceFeeRate / 100.0)
          : totalSubtotal,
      'count': activeCount,
    };
  }

  return {
    'documents_count': rows.length,
    'active_count': activeCount,
    'void_count': voidCount,
    'credit_note_count': creditNoteCount,
    'credit_note_amount': creditNoteAmount,
    'debit_note_count': debitNoteCount,
    'debit_note_amount': debitNoteAmount,
    'sales_note_count': salesNoteCount,
    'sales_note_amount': salesNoteAmount,
    'total_subtotal': totalSubtotal,
    'total_gross_base': totalGrossBase,
    'total_discounts': totalDiscounts,
    'total_itbis': totalItbis,
    'total_amount': totalAmount,
    'total_service_fee': totalServiceFee,
    'service_fee_label': configuredServiceFeeName,
    'service_fee_rate': configuredServiceFeeRate,
    'by_type': byType.values.toList(growable: false)
      ..sort((a, b) =>
          _toDouble(b['amount']).compareTo(_toDouble(a['amount']))),
    'tax_breakdown': globalTaxBreakdown.values.toList(growable: false)
      ..sort((a, b) =>
          _toDouble(b['tax_amount']).compareTo(_toDouble(a['tax_amount']))),
    'documents': enrichedDocs,
  };
}

String _status(Map<String, dynamic> doc) =>
    doc['status']?.toString() ?? 'active';

String _suffix(Object? code) {
  final c = code?.toString().trim().toUpperCase() ?? '';
  return c.length < 2 ? c : c.substring(c.length - 2);
}

/// Notas de débito (03/33) y de crédito (04/34): modifican otro comprobante.
bool _isNote(Object? code) =>
    const {'03', '04', '33', '34'}.contains(_suffix(code));

bool _isDebitNote(Object? code) => const {'03', '33'}.contains(_suffix(code));

/// Compras y gastos que emite el negocio (11/13/17/41/43/47): no son ventas.
bool _isExpenseType(Object? code) =>
    const {'11', '13', '17', '41', '43', '47'}.contains(_suffix(code));

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

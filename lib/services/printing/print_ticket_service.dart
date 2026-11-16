import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../data/models/bank_account.dart';
import '../../data/models/business_profile.dart';
import '../../data/models/printing_models.dart';
import '../../data/models/order_item_tax_line.dart';
import '../../data/models/sales_models.dart';
import '../../data/models/table_deposit_coverage.dart';
import '../../data/models/payment_models.dart';
import '../../core/utils/app_time.dart';
import '../../core/utils/order_number_utils.dart';
import '../../core/currency/business_currency.dart';
import '../../core/currency/usd_conversion.dart';
import '../../core/currency/usd_display_settings.dart';
import '../../data/utils/order_pricing_utils.dart';
import 'esc_pos_generator.dart';
import 'modern_invoice_layout.dart';

/// 🖨️ Servicio de generación de tickets
class PrintTicketService {
  /// Moneda activa del negocio para formatear montos en los tickets. Se fija
  /// al inicio de cada método público de generación (síncrono, sin await entre
  /// el set y su uso, así que no hay carrera dentro de una misma generación).
  /// Default DOP preserva el comportamiento legacy (`RD$`).
  static BusinessCurrency _currency = BusinessCurrency.fallbackDop;

  /// Total base de la línea (sin impuestos) para impresión de tickets.
  /// Usar este en lugar de `itemDisplayTotal` para que la suma de líneas
  /// coincida con el SUBTOTAL y el desglose de impuestos aparezca una sola
  /// vez en el footer. `preferStoredItemTotals` se ignora aquí porque
  /// `item.total` es gross (con impuestos) y rompería la consistencia.
  static double _resolvePrintableItemTotal(
    Order? order,
    OrderItem item, {
    bool preferStoredItemTotals = false,
  }) {
    return itemDisplayBaseTotal(order, item);
  }

  static double _resolvePrintableItemUnitPrice(
    Order? order,
    OrderItem item, {
    bool preferStoredItemTotals = false,
  }) {
    return itemDisplayBaseUnitPrice(order, item);
  }

  /// Base imprimible por línea, consistente con el SUBTOTAL recomputado del
  /// ticket. Cuando el ticket recomputa el SUBTOTAL desde el TOTAL (tasa
  /// uniforme conocida) y el ítem es inclusive, derivamos la base de la línea
  /// con la MISMA fórmula para que la suma de líneas cuadre con el SUBTOTAL:
  ///   - post_discount: base = (gross - descuento) / (1 + tasa)
  ///   - pre_discount:  base = gross / (1 + tasa)  (descuento sale aparte)
  /// Necesario porque `item.subtotal` del backend resta el descuento
  /// tax-inclusive a la base pre-impuestos (ej. 230.47 - 59 = 171.47), valor
  /// que no cuadra con el SUBTOTAL recomputado (236/1.28 = 184.38). Fuera de
  /// ese caso (exclusive, tasas mixtas o sin tasa) usamos la base nativa.
  static double _printableItemBaseTotal(
    Order? order,
    OrderItem item, {
    required bool canRecompute,
    required bool isPostDiscountMode,
    required double declaredRate,
  }) {
    if (canRecompute && item.taxMode == 'inclusive' && declaredRate > 0) {
      // itemDisplayTotal (inclusive) = gross catálogo - descuento.
      final grossAfterDiscount = itemDisplayTotal(order, item);
      final gross = isPostDiscountMode
          ? grossAfterDiscount
          : grossAfterDiscount + item.discounts;
      return gross / (1 + declaredRate);
    }
    return itemDisplayBaseTotal(order, item);
  }

  /// Detección de tasa uniforme + modo de descuento, compartida entre la
  /// línea por ítem y el bloque de totales para que ambos usen exactamente
  /// el mismo criterio de recomputación.
  static _RecomputeContext _resolveRecomputeContext({
    required double subtotal,
    required double tax,
    required double serviceFee,
    required List<({String label, double amount})> taxBreakdown,
    required String discountDisplayMode,
    // false = imprimir los importes nativos aunque las tasas sean uniformes
    // (reimpresión de un documento cuyas partes no cuadran con su total).
    bool allowRecompute = true,
  }) {
    final isPostDiscountMode = discountDisplayMode == 'post_discount';
    final lineRates = <double?>[];
    for (final entry in taxBreakdown) {
      lineRates.add(_parseInvoiceRatePercent(entry.label));
    }
    final allRatesKnown = taxBreakdown.isNotEmpty && !lineRates.contains(null);
    final declaredRate = allRatesKnown
        ? lineRates.fold<double>(0, (s, r) => s + (r ?? 0)) / 100.0
        : 0.0;
    final actualRate = subtotal > 0.005 ? (tax + serviceFee) / subtotal : 0.0;
    final ratesAreUniform = (actualRate - declaredRate).abs() < 0.001;
    final canRecompute =
        allowRecompute && allRatesKnown && declaredRate > 0 && ratesAreUniform;
    return _RecomputeContext(
      isPostDiscountMode: isPostDiscountMode,
      lineRates: lineRates,
      declaredRate: declaredRate,
      canRecompute: canRecompute,
    );
  }

  static _PrintableReceiptTotals _resolvePrintableTotals({
    required Order order,
    required Iterable<OrderItem> items,
    bool preferStoredOrderTotals = false,
  }) {
    final summary = summarizeOrderPricing(order, items);
    final hasStoredTotals =
        order.subtotal > 0 ||
        order.tax > 0 ||
        order.serviceFee > 0 ||
        order.total > 0 ||
        order.discounts > 0;

    // Una reimpresión usa los importes del documento emitido incluso si la
    // diferencia con el catálogo actual es menor a un peso.
    //
    // Y NUNCA se bloquea porque sus partes no cuadren: el papel es copia de
    // un comprobante ya emitido (y declarado). Los NCF del motor viejo (v6)
    // guardaron como total lo COBRADO (venta 6,800 + pago 6,900 → total
    // 6,900 con partes que suman 6,800); negarse a reimprimirlos dejaba al
    // cliente sin su copia legal. Se imprime tal cual se guardó, sin inventar
    // líneas que cuadren la diferencia, y solo se registra en el log.
    if (preferStoredOrderTotals && hasStoredTotals) {
      _requireFiniteStoredTotals(order);
      final gapCents = _storedReceiptPartsGapCents(order);
      final partsMismatch = gapCents.abs() > 1;
      if (partsMismatch) {
        debugPrint(
          '[print_ticket] reimpresión con partes que no cuadran '
          'order_id=${order.id} '
          'partes=${_storedReceiptPartsSum(order).toStringAsFixed(2)} '
          'total=${order.total.toStringAsFixed(2)} '
          'diferencia=${(gapCents / 100).toStringAsFixed(2)}: '
          'se imprime el documento tal cual se emitió',
        );
      }
      return _PrintableReceiptTotals(
        subtotal: order.subtotal,
        discounts: order.discounts,
        serviceFee: order.serviceFee,
        tax: order.tax,
        total: order.total,
        deliveryFee: order.deliveryFee,
        storedPartsMismatch: partsMismatch,
      );
    }

    // Fuera de reimpresión, solo se usa el respaldo guardado si faltan los
    // impuestos en las líneas. No alterar los valores del documento emitido.
    final useStoredTotals = hasStoredTotals && summary.tax <= 0 && order.tax > 0;

    if (!useStoredTotals) {
      return _PrintableReceiptTotals(
        subtotal: summary.subtotal,
        discounts: summary.discounts,
        serviceFee: summary.serviceFee,
        tax: summary.tax,
        total: summary.total,
        deliveryFee: summary.deliveryFee,
      );
    }

    // Factura NUEVA (cobro, copia post-pago, cola offline): aquí sí se exige
    // que las partes cuadren, porque todavía se puede corregir la venta antes
    // de entregar un papel con un total equivocado.
    _validateStoredReceiptTotals(order);
    return _PrintableReceiptTotals(
      subtotal: order.subtotal,
      discounts: order.discounts,
      serviceFee: order.serviceFee,
      tax: order.tax,
      total: order.total,
      deliveryFee: order.deliveryFee,
    );
  }

  /// Un importe no finito no se puede imprimir (saldría «NaN» en un papel
  /// fiscal): esto sí detiene también la reimpresión.
  static void _requireFiniteStoredTotals(Order order) {
    final amounts = [
      order.subtotal,
      order.tax,
      order.serviceFee,
      order.deliveryFee,
      order.discounts,
      order.total,
    ];
    if (amounts.any((amount) => !amount.isFinite)) {
      throw StateError(
        'Factura inconsistente: el comprobante contiene importes inválidos. '
        'Recarga el comprobante original antes de reimprimir.',
      );
    }
  }

  /// Subtotal + impuestos + servicio + delivery − descuento del documento.
  static double _storedReceiptPartsSum(Order order) =>
      order.subtotal +
      order.tax +
      order.serviceFee +
      order.deliveryFee -
      order.discounts;

  /// Diferencia en centavos entre la suma de las partes y el total guardado.
  /// Comparar en centavos evita falsos rechazos por punto flotante.
  static int _storedReceiptPartsGapCents(Order order) =>
      (_storedReceiptPartsSum(order) * 100).round() -
      (order.total * 100).round();

  /// Una factura NUEVA armada con los importes guardados debe cuadrar consigo
  /// misma antes de imprimirse. Los pagos no corrigen el valor del documento.
  /// La reimpresión de un documento ya emitido NO pasa por aquí (ver
  /// [_resolvePrintableTotals]).
  static void _validateStoredReceiptTotals(Order order) {
    _requireFiniteStoredTotals(order);
    // Se admite un centavo de diferencia por el redondeo de las partes.
    if (_storedReceiptPartsGapCents(order).abs() > 1) {
      throw StateError(
        'Factura inconsistente: el subtotal, impuestos, servicio, delivery '
        'y descuento suman '
        '${_storedReceiptPartsSum(order).toStringAsFixed(2)}, pero el total '
        'guardado es ${order.total.toStringAsFixed(2)}. '
        'Recarga el comprobante original antes de reimprimir.',
      );
    }
  }

  /// ============================================================
  /// COMANDA DE COCINA
  /// ============================================================
  ///
  /// Diseño: header con CAJERO; titulo "COMANDA / DE <AREA>"; bloque
  /// 2 columnas (ORDEN/MESA, MESERO/HORA, FECHA); items en cards
  /// separadas por dashed; recuadro inverse "PARA LLEVAR" si aplica;
  /// footer dashed con timestamp + cajero.
  ///
  /// [areaCode] controla el subtitulo (DE COCINA / DE BAR / DE CAJA).
  /// [cashierName] aparece en header y footer; si null, se omiten.
  static PrintTicket generateKitchenTicket({
    required Order order,
    required List<OrderItem> items,
    required String tableName,
    String? waiterName,
    String? cashierName,
    String? customerName,
    String? businessName, // ya no se usa en el nuevo diseño, se ignora.
    String? areaCode,
    bool isReprint = false,
    String receiptItemDisplayMode = 'grouped',

    /// Flags de franjas (banners inversos) por sección. Cada uno
    /// controla si SU sección lleva la franja arriba:
    ///   - [showDineInBanner]  → franja "PARA COMER AQUI" para items dine-in.
    ///   - [showTakeoutBanner] → franja "PARA LLEVAR" para items takeout.
    /// Los items siempre se separan por isTakeout; los flags solo
    /// deciden si cada sección imprime su banner. Default: ambos true
    /// (comportamiento histórico).
    bool showDineInBanner = true,
    bool showTakeoutBanner = true,

    /// Este envío se fusionó con la comanda anterior de la misma orden (ver
    /// `SalesRepository.sendToKitchen`): en el KDS los platos aparecen en la
    /// tarjeta que ya estaba, pero en papel sale un segundo ticket. La franja
    /// "AGREGADO A COMANDA" le avisa al cocinero que esto va JUNTO con lo que
    /// ya tiene en la barra, no que es un pedido nuevo.
    bool isAddition = false,

    /// Ancho del papel de la impresora del área (58 u 80). Viene de
    /// `printers.paper_width`. El caller genera un ticket POR impresora, así
    /// que un área con una térmica de 58mm y otra de 80mm recibe cada una su
    /// layout. Default 80 = comportamiento histórico.
    int paperWidth = 80,
  }) {
    final gen = EscPosGenerator(paperWidth: paperWidth);
    // A 58mm el ancho útil es 32ch (16 a doble ancho): el título, las franjas
    // y los nombres de plato NO entran en 2x. Bajamos solo el factor
    // horizontal y dejamos la altura doble — cocina sigue leyendo grande y
    // nada se trunca. A 80mm todo queda byte-idéntico a antes.
    final narrow = gen.paperWidth <= 58;
    void bigText() => gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    final printableItems = _buildPrintableItems(
      items,
      receiptItemDisplayMode: receiptItemDisplayMode,
    );

    // Particionar por isTakeout. Mantener orden relativo dentro de cada
    // grupo igual al orden original. Cuando el sectionMode fuerza una
    // sola franja, las listas regular/takeout se ignoran y se usa una
    // única lista combinada bajo el label correspondiente.
    final regularItems = printableItems.where((i) => !i.isTakeout).toList();
    final takeoutItems = printableItems.where((i) => i.isTakeout).toList();

    gen.initialize();
    // Double-strike para la comanda: imprime cada línea 2 veces — texto
    // mas nítido/oscuro y la mecánica avanza más lento (calidad > velocidad
    // para que cocina lea sin esfuerzo).
    gen.setDoubleStrike(true);

    final resolvedCashier = cashierName?.trim();

    // ─── TITULO en una sola linea ───────────────────────────────────
    // "COMANDA DE COCINA" (17ch) en width:2 height:2 bold. A 2x width el
    // line max es 24ch — entra holgado y se ve proporcional (no estirado
    // como 1x2).
    final (titleMain, titleSub) = _kitchenTitleParts(areaCode);
    final titleSingle = isReprint ? 'REIMPRESIÓN' : '$titleMain $titleSub';
    bigText();
    gen.setBold(true);
    // "COMANDA DE COCINA" son 17ch: entra en las 24 de 80mm y en las 32 de
    // 58mm (que imprime a ancho simple). Si un área custom da un título más
    // largo, se parte en dos líneas en vez de dejar que el firmware lo corte.
    if (titleSingle.length <= gen.maxChars) {
      gen.textCentered(titleSingle);
    } else {
      gen.textCentered(titleMain);
      gen.textCentered(titleSub);
    }
    gen.setBold(false);
    gen.setTextSize();

    // Franja inversa de agregado, justo bajo el titulo: es lo primero que
    // el cocinero ve al arrancar el papel. Misma banda 2x2 con padding a
    // 24ch que usan "PARA LLEVAR"/"PARA COMER AQUI" (ver _renderItemsList).
    // La reimpresión ya se anuncia sola en el titulo, no se duplica.
    if (isAddition && !isReprint) {
      gen.setInverse(true);
      bigText();
      gen.setBold(true);
      gen.text(_centerInWidth('AGREGADO A', gen.maxChars));
      gen.text(_centerInWidth('COMANDA', gen.maxChars));
      gen.setBold(false);
      gen.setTextSize();
      gen.setInverse(false);
    }
    gen.doubleSeparator();

    // ─── INFO DE ORDEN ──────────────────────────────────────────────
    // La MESA ya NO va aquí: baja al bloque del CLIENTE y se imprime
    // como "Mesa: NU01" en la misma linea, para que cocina identifique
    // comensal + mesa de un solo vistazo. Aqui queda solo la ORDEN.
    gen.setBold(true);
    gen.text('ORDEN: #${shortOrderNumber(order.id)}');
    gen.setBold(false);

    // MESERO de la comanda = quien DIGITÓ estos platos (el PIN multimesero
    // que estaba activo al agregarlos), NO quien abrió la mesa. Regla del
    // dueño (2026-09-06): "para eso ponen el PIN". Precuenta y factura
    // siguen imprimiendo al opener — son documentos de la CUENTA y su
    // responsable no cambia; la comanda es del PEDIDO que acaba de entrar.
    // [waiterName] (el opener, que resuelve el caller vía
    // `fn_order_opener_name`) queda de respaldo para ítems sin atribución.
    final headerWaiter = _resolveItemsAuthorName(items) ?? waiterName;

    if ((headerWaiter != null && headerWaiter.isNotEmpty) ||
        order.createdAt.year > 1970) {
      gen.textRow('MESERO', 'HORA');
      gen.setBold(true);
      gen.textRow(
        (headerWaiter?.isNotEmpty ?? false) ? headerWaiter! : '-',
        _formatTime(order.createdAt),
      );
      gen.setBold(false);
    }

    gen.text(_formatDate(order.createdAt));
    // CAJERO baja al bloque de datos de orden (antes estaba en el top
    // separado). Queda como linea propia abajo de la fecha.
    if (resolvedCashier != null && resolvedCashier.isNotEmpty) {
      gen.text('CAJERO: ${resolvedCashier.toUpperCase()}');
    }
    // CLIENTE + MESA en la MISMA linea. El nombre lo captura el mesero
    // al abrir la mesa (table_sessions.customer_name); la mesa va a la
    // derecha como "Mesa: NU01". Si la mesa no tiene cliente asignado
    // (walk-in sin registro previo), igual imprimimos la linea con solo
    // la mesa para no perderla nunca.
    final resolvedCustomer = customerName?.trim();
    final mesaLabel = 'MESA: ${tableName.isNotEmpty ? tableName : '-'}';
    gen.setBold(true);
    if (resolvedCustomer == null || resolvedCustomer.isEmpty) {
      gen.text(mesaLabel);
    } else if (narrow) {
      // En 32 columnas cliente + mesa no caben juntos: el nombre se cortaba
      // a la mitad ("CLIENTE: CLIENT   MESA: TERRAZA 12"). Cada dato va en
      // su renglón, el nombre envuelto por palabras.
      _writeWrappedLine(
        gen,
        'CLIENTE: ${resolvedCustomer.toUpperCase()}',
        gen.maxChars,
      );
      gen.text(mesaLabel);
    } else {
      gen.textRow('CLIENTE: ${resolvedCustomer.toUpperCase()}', mesaLabel);
    }
    gen.setBold(false);
    gen.doubleSeparator();

    // ─── BLOQUES DE FRANJAS ─────────────────────────────────────────
    // Los items siempre se separan por isTakeout. Cada flag decide si
    // SU sección lleva la franja inversa arriba:
    //   showDineInBanner=true,  showTakeoutBanner=true  → ambas franjas (legacy).
    //   showDineInBanner=true,  showTakeoutBanner=false → solo franja dine-in.
    //   showDineInBanner=false, showTakeoutBanner=true  → solo franja takeout.
    //   showDineInBanner=false, showTakeoutBanner=false → todo pelado.
    if (regularItems.isNotEmpty) {
      _renderItemsList(
        gen,
        label: 'PARA COMER AQUI',
        items: regularItems,
        showBanner: showDineInBanner,
      );
    }
    if (takeoutItems.isNotEmpty) {
      _renderItemsList(
        gen,
        label: 'PARA LLEVAR',
        items: takeoutItems,
        showBanner: showTakeoutBanner,
      );
    }

    // ─── FOOTER ─────────────────────────────────────────────────────
    // Sin separador propio: el `doubleSeparator` que cierra el último
    // bloque de items ya provee la división visual con el footer.
    //
    // HORA + MESA en grande (width:2 height:2 bold): es la linea que
    // cocina/despacho mira de reojo para saber cuándo entró el pedido y
    // a qué mesa va. El CAJERO baja a su propia linea en tamaño normal
    // para no robarle espacio a la mesa.
    gen.lineFeed();
    final hms = _formatTime(DateTime.now());
    final mesaFooter = tableName.trim().isNotEmpty
        ? 'MESA ${tableName.trim().toUpperCase()}'
        : '';
    bigText();
    gen.setBold(true);
    if (mesaFooter.isEmpty) {
      gen.textCentered(hms);
    } else {
      // A width:2 el line max es 24ch (32 en 58mm, que va a ancho simple).
      // Si hora + mesa no entran juntas (nombres de mesa largos tipo
      // "TERRAZA 12"), se parten en dos lineas grandes en vez de truncar
      // la mesa.
      final joined = '$hms  $mesaFooter';
      if (joined.length <= gen.maxChars) {
        gen.textCentered(joined);
      } else {
        gen.textCentered(hms);
        gen.textCentered(mesaFooter);
      }
    }
    gen.setBold(false);
    gen.setTextSize();
    if (resolvedCashier != null && resolvedCashier.isNotEmpty) {
      gen.textCentered(resolvedCashier);
    }

    // Avance antes del corte. Con 1 solo linefeed la comanda salia bien en
    // unas impresoras y CORTADA en otras: la cuchilla va por delante del
    // cabezal y esa distancia cambia por modelo, asi que en las de gap
    // grande el corte se comia la linea de MESA (justo el dato que cocina
    // necesita). Se avanza el margen seguro para que la mesa salga completa
    // en todos los modelos.
    gen.cut(feedLines: EscPosGenerator.safeCutFeedLines);

    return PrintTicket(
      type: 'kitchen_order',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  /// Nombre del mesero que DIGITÓ los ítems de una comanda.
  ///
  /// Sale de `order_items.created_by_employee_id` — poblado con el PIN
  /// multimesero activo al agregar cada ítem (ver
  /// `SalesViewModel._resolveItemEmployeeId`) — y llega ya resuelto a
  /// nombre en `OrderItem.createdByEmployeeName` vía el embed a
  /// `employees` del repository.
  ///
  /// Una ronda normal la digita una sola persona → ese nombre. Si la ronda
  /// mezcla autores (dos meseras agregaron a la misma mesa antes de que
  /// alguien pulsara Enviar) devolvemos el del ítem MÁS RECIENTE: es quien
  /// tiene el device en la mano y manda el papel a cocina.
  ///
  /// `null` cuando ningún ítem trae atribución (órdenes legacy, envíos sin
  /// PIN activo) — ahí el caller cae al opener de la mesa.
  static String? _resolveItemsAuthorName(List<OrderItem> items) {
    final distinct = <String>{};
    String? latestName;
    DateTime? latestAt;
    for (final item in items) {
      final name = item.createdByEmployeeName?.trim();
      if (name == null || name.isEmpty) continue;
      distinct.add(name);
      if (latestAt == null || !item.createdAt.isBefore(latestAt)) {
        latestAt = item.createdAt;
        latestName = name;
      }
    }
    if (distinct.isEmpty) return null;
    if (distinct.length == 1) return distinct.first;
    return latestName;
  }

  /// Separador entre items. Linea solida `-----` en lugar de dashed
  /// disperso `- - - -` para que se imprima nitida en termicas
  /// economicas. Sin linefeed extra — el wrapping de los items ya
  /// deja el espaciado correcto.
  static void _kitchenDashedSeparator(EscPosGenerator gen) {
    gen.text('-' * gen.maxChars);
  }

  /// Mapea un areaCode a su titulo de comanda. Casos especiales que la
  /// app distingue hoy: kitchen_hot/kitchen_cold/kitchen → "COCINA";
  /// bar → "BAR"; cashier → "CAJA"; fiscal → "CAJA". Cualquier otro
  /// codigo (custom: "pizza", "sushi", etc) se uppercase y se inserta
  /// como esta.
  /// Devuelve (titulo grande, subtitulo) para imprimir en 2 lineas.
  /// kitchen* → ("COMANDA", "DE COCINA"); bar → ("COMANDA", "DE BAR");
  /// cashier/fiscal → ("COMANDA", "DE CAJA"); custom → ("COMANDA", "DE
  /// CUSTOM_AREA").
  static (String, String) _kitchenTitleParts(String? areaCode) {
    final code = (areaCode ?? '').trim().toLowerCase();
    if (code.isEmpty || code.startsWith('kitchen')) {
      return ('COMANDA', 'DE COCINA');
    }
    if (code == 'bar') return ('COMANDA', 'DE BAR');
    if (code == 'cashier' || code == 'fiscal') {
      return ('COMANDA', 'DE CAJA');
    }
    return ('COMANDA', 'DE ${code.replaceAll('_', ' ').toUpperCase()}');
  }

  /// Renderiza items bajo una **banda inversa full-ancho** con el label
  /// centrado en `width:2 height:2` (`GS B 1` blanco-sobre-negro). Items
  /// también en 2x2 bold — mismo "tipo de texto" que el label, lo único
  /// que los diferencia es el fondo invertido. Modificadores/notas
  /// indentados a tamaño normal, separador thin entre items con aire
  /// vertical, y `doubleSeparator` (`===`) cerrando la sección.
  ///
  /// [showBanner] permite renderizar solo los items, sin la franja
  /// inversa — usado por el modo `takeout_banner_only` para emitir los
  /// items dine-in "pelados" antes del banner de takeout.
  static void _renderItemsList(
    EscPosGenerator gen, {
    required String label,
    required List<OrderItem> items,
    bool showBanner = true,
  }) {
    // 58mm: mismo criterio que el resto de la comanda — altura doble, ancho
    // simple. A 2x quedarían 16 columnas y "PARA COMER AQUI" (15ch) no
    // dejaría aire para la banda ni entrarían los nombres de plato.
    final narrow = gen.paperWidth <= 58;
    void bigText() => gen.setTextSize(width: narrow ? 1 : 2, height: 2);

    if (showBanner) {
      // Banda inversa: padding al ancho de línea vigente (24 chars a 80mm,
      // 32 a 58mm). El padding hace que el fondo negro se extienda
      // full-ancho. Sin padding solo se invertiria sobre los chars del
      // label dando una banda flaca.
      gen.setInverse(true);
      bigText();
      gen.setBold(true);
      gen.text(_centerInWidth(label.toUpperCase(), gen.maxChars));
      gen.setBold(false);
      gen.setTextSize();
      gen.setInverse(false);
      gen.lineFeed();
    }

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final qty = _formatQty(item.quantity);

      // Items grandes (2x2 a 80mm, 1x2 a 58mm). El wrap usa el ancho de
      // línea vigente: 24 chars a 80mm, 32 a 58mm.
      bigText();
      gen.setBold(true);
      _writeWrappedLine(gen, '$qty  ${item.productName}', gen.maxChars);
      gen.setBold(false);
      gen.setTextSize();

      if (item.modifiers.isNotEmpty) {
        for (final mod in item.modifiers) {
          final isComboChoice = mod.name.contains(': ');
          // Costo total que suma este modifier a la línea (alineado con
          // catalogGrossAmount): qty_item × qty_modifier × precio_unitario.
          final itemQty = item.quantity <= 0 ? 1.0 : item.quantity;
          final modTotal = mod.price * itemQty * mod.qty;
          final priceSuffix = modTotal > 0
              ? ' (+${_formatMoney(modTotal)})'
              : '';
          final prefix = isComboChoice ? '   • ' : '   + ';
          _writeWrappedLine(
            gen,
            '$prefix${mod.name}$priceSuffix',
            gen.maxChars,
          );
        }
      }

      final cleanNote = cleanOrderItemNote(item.notes);
      if (cleanNote.isNotEmpty) {
        gen.setBold(true);
        _writeWrappedLine(gen, '   NOTA: $cleanNote', gen.maxChars);
        gen.setBold(false);
      }

      // Separador thin entre items con aire vertical antes/después
      // (no después del último: ahí cierra el doubleSeparator).
      if (i < items.length - 1) {
        gen.lineFeed();
        _kitchenDashedSeparator(gen);
        gen.lineFeed();
      }
    }

    // Cierre de sección con doble separador thick + aire arriba.
    gen.lineFeed();
    gen.doubleSeparator();
  }

  /// Padea [text] con espacios laterales para centrarlo en una línea de
  /// [width] chars. Necesario cuando un fondo (e.g. inverse video) debe
  /// extenderse full-ancho con el texto centrado adentro.
  static String _centerInWidth(String text, int width) {
    if (text.length >= width) return text.substring(0, width);
    final pad = (width - text.length) ~/ 2;
    final right = width - pad - text.length;
    return '${' ' * pad}$text${' ' * right}';
  }

  /// Word-wrap por espacios. Escribe cada linea via `gen.text` directamente.
  ///
  /// La sangría inicial (los espacios con que arrancan modificadores y notas)
  /// se repite en cada linea continuada: sin esto el wrap las pegaba al
  /// margen y en 58mm —donde casi todo se envuelve— dejaban de leerse como
  /// sub-detalle del plato.
  static void _writeWrappedLine(EscPosGenerator gen, String text, int width) {
    if (text.length <= width) {
      gen.text(text);
      return;
    }
    final indent = text.substring(0, text.length - text.trimLeft().length);
    // Sangría absurda para el ancho disponible: se ignora antes de dejar 0
    // columnas útiles.
    final prefix = indent.length < width ? indent : '';
    final words = text.trimLeft().split(' ');
    final available = width - prefix.length;
    var current = '';
    for (final w in words) {
      final candidate = current.isEmpty ? w : '$current $w';
      if (candidate.length <= available) {
        current = candidate;
      } else {
        if (current.isNotEmpty) gen.text('$prefix$current');
        current = w;
      }
    }
    if (current.isNotEmpty) gen.text('$prefix$current');
  }

  /// El precio de la selección ya está incluido en el importe del producto.
  /// En el ticket del cliente solo se describe el modificador: repetir su
  /// importe lo presenta como otro cargo y mezcla precios brutos con la base
  /// sin impuestos del producto.
  static void _writeCustomerModifiers(
    EscPosGenerator gen,
    List<OrderItemModifier> modifiers, {
    String prefix = '  + ',
  }) {
    for (final modifier in modifiers) {
      _writeWrappedLine(gen, '$prefix${modifier.name}', gen.maxChars);
    }
  }

  /// El modelo simple conserva nombre, unitario e importe completos cuando
  /// la fila no cabe, especialmente con papel de 58mm.
  static void _writeSimpleCustomerItem(
    EscPosGenerator gen, {
    required int number,
    required String name,
    required String quantity,
    required String unitPrice,
    required String amount,
  }) {
    final description = '# $number: $name';
    final unit = '$quantity X $unitPrice';
    final label = '$description $unit';
    if (label.length + amount.length + 1 <= gen.maxChars) {
      gen.dotRow(label, amount);
      return;
    }
    _writeWrappedLine(gen, description, gen.maxChars);
    gen.dotRow(unit, amount);
  }

  /// ============================================================
  /// PRECUENTA - DISEÑO TÉRMICO MEJORADO
  /// ============================================================
  static PrintTicket generatePrecheck({
    required Order order,
    required List<OrderItem> items,
    required String tableName,
    String? waiterName,
    String? customerName,
    String? businessName,
    String? legalName,
    String? businessAddress,
    String? businessPhone,
    String? businessRnc,
    // PRD 6: settings de moneda secundaria USD. Si está null o
    // `enabled = false`, no se imprime nada relacionado a USD.
    UsdDisplaySettings? usdSettings,
    String title = 'PRECUENTA',
    String receiptItemDisplayMode = 'grouped',
    List<({String label, double amount})> taxBreakdown = const [],

    /// Branding compartido con la factura (mismas listas de bloques).
    List<int>? logoBytes,
    String? slogan,
    String? branchName,
    String? businessEmail,
    String? footerMessage,
    List<TicketBlock>? headerBlocks,
    List<TicketBlock>? footerBlocks,

    /// Modo de presentación del descuento. Ver `generateInvoice` para
    /// la semántica completa de `'pre_discount'` vs `'post_discount'`.
    /// Default `'pre_discount'` (comportamiento histórico).
    String discountDisplayMode = 'pre_discount',

    /// Modelo de impresión (mismo setting `invoice_print_template` que la
    /// factura): 'standard', 'compact' (1 línea + blanco) o 'simple' (estilo
    /// KAELUS: "# N:" con líneas seguidas). La pre-cuenta sigue el modo elegido.
    String template = 'standard',

    /// Moneda base del negocio. Default DOP preserva el formato `RD$` legacy.
    BusinessCurrency? currency,

    /// Ancho del papel de la impresora destino (58 u 80). Viene de
    /// `printers.paper_width`. Default 80 = comportamiento histórico.
    int paperWidth = 80,

    /// Saldo abonado que tiene la mesa. Con esto la precuenta dice cuánto
    /// cubre el abono y cuánto es la DIFERENCIA que paga el cliente. Null o 0
    /// = la mesa no tiene abono y la precuenta sale como siempre.
    double? tableDepositAvailable,
  }) {
    _currency = currency ?? BusinessCurrency.fallbackDop;
    final gen = EscPosGenerator(paperWidth: paperWidth);
    // 58mm = 32 columnas: título y TOTAL bajan a ancho simple (altura doble)
    // y los textos largos se envuelven por palabras. Ver `generateInvoice`.
    final narrow = gen.paperWidth <= 58;
    final consolidatedItems = _buildPrintableItems(
      items,
      receiptItemDisplayMode: receiptItemDisplayMode,
    );
    // La pre-cuenta sigue el MISMO ajuste que la factura
    // (`invoice_print_template`): si el negocio eligió "Moderna", las dos
    // tienen que salir iguales. Si no, el cliente ve una pre-cuenta con un
    // diseño y a los cinco minutos una factura con otro.
    final modern = template == 'modern';
    final compact = !modern && template != 'standard';
    final simple = template == 'simple';

    gen.initialize();
    if (modern) ModernInvoiceLayout.begin(gen);
    // Mismo criterio que la factura: la familia compacta aprieta el
    // interlineado. La pre-cuenta se rige por el MISMO ajuste
    // (`invoice_print_template`), así que tiene que verse igual — si no, el
    // cajero elige "Compacta" y recibe una pre-cuenta con el aire de fábrica
    // y una factura sin él.
    if (compact) gen.setLineSpacing(EscPosGenerator.tightLineSpacing);

    // El avance de papel ES el interlineado vigente: una línea en doble
    // altura (48 puntos de glifo) con el del cuerpo se solapa con la
    // siguiente. Ver `generateInvoice`.
    void beginBigText() {
      if (compact) gen.setLineSpacing(EscPosGenerator.doubleHeightLineSpacing);
    }

    void endBigText() {
      if (compact) gen.setLineSpacing(EscPosGenerator.tightLineSpacing);
    }

    // En compacto se omiten los saltos en blanco decorativos (los separadores
    // se conservan) para que la pre-cuenta salga tan apretada como la factura.
    void gap([int n = 1]) {
      if (compact || modern) return;
      gen.lineFeed(n);
    }

    gen.lineFeed(compact || modern ? 1 : 2);

    // ════════════════════════════════════════════
    // HEADER (mismo orden/visibilidad que la factura)
    // ════════════════════════════════════════════
    _renderHeaderBlocks(
      gen,
      blocks: headerBlocks ?? TicketBlocks.defaultHeader,
      logoBytes: logoBytes,
      businessName: businessName,
      slogan: slogan,
      legalName: legalName,
      branchName: branchName,
      address: businessAddress,
      phone: businessPhone,
      email: businessEmail,
      rnc: businessRnc,
      wrapLongLines: narrow || modern,
      modern: modern,
    );

    if (!compact && !modern) {
      gen.lineFeed();
      _thinSeparator(gen);
      gen.lineFeed();
    }

    // ════════════════════════════════════════════
    // TÍTULO DEL DOCUMENTO (en compacto sin asteriscos: "*** X ***" → "X").
    // En 58mm también: a 16 columnas los asteriscos no caben.
    // ════════════════════════════════════════════
    final cleanTitle = (compact || narrow || modern)
        ? title.replaceAll('*', '').trim()
        : title;
    // El moderno no grita: "PRECUENTA - CUENTA 1" sale como "Precuenta -
    // Cuenta 1", igual que el nombre del comprobante en la factura.
    final displayTitle = modern ? _titleCase(cleanTitle) : cleanTitle;
    final dateStr = _formatDate(order.createdAt);
    final timeStr = _formatTime(order.createdAt);

    if (modern) {
      // El MISMO bloque que la factura, sin comprobante fiscal: la pre-cuenta
      // no lo tiene todavía. Reusarlo es lo que garantiza que las dos hojas
      // se lean como el mismo documento.
      _renderModernDocumentBlock(
        gen,
        order: order,
        displayTitle: displayTitle,
        fiscalNcf: null,
        fiscalType: null,
        isElectronicCf: false,
        customerName: customerName,
        customerLegalName: null,
        customerTaxId: null,
        deliveryAddress: null,
        tableName: tableName,
        waiterName: waiterName,
        dateStr: dateStr,
        timeStr: timeStr,
      );
    } else {
      beginBigText();
      gen.setTextSize(width: narrow ? 1 : 2, height: 2);
      gen.setBold(true);
      gen.textCentered(displayTitle);
      gen.setBold(false);
      gen.setTextSize();
      endBigText();

      gap();
      _thickSeparator(gen);
      gap();

      // ════════════════════════════════════════════
      // INFORMACIÓN DE LA ORDEN
      // ════════════════════════════════════════════
      gen.setBold(true);
      gen.textRow('ORDEN:', shortOrderNumber(order.id));
      gen.setBold(false);

      if (tableName.isNotEmpty) {
        gen.textRow('MESA:', tableName);
      }

      // Separar fecha y hora en líneas diferentes
      gen.textRow('FECHA:', dateStr);
      gen.textRow('HORA:', timeStr);

      if (waiterName != null && waiterName.isNotEmpty) {
        gen.textRow('MESERO:', waiterName);
      }

      // Nombre del cliente cuando esté disponible (capturado al abrir la
      // mesa o asignado en el modal de cobro). Va después de MESERO para
      // mantener el orden visual de la precuenta en pantalla.
      final trimmedCustomer = customerName?.trim();
      if (trimmedCustomer != null && trimmedCustomer.isNotEmpty) {
        gen.textRow('CLIENTE:', trimmedCustomer);
      }

      gap();
      _thinSeparator(gen);
    }

    // ════════════════════════════════════════════
    // ITEMS - PRODUCTOS (SIN QTY)
    // ════════════════════════════════════════════
    if (!simple && !modern) {
      gen.setBold(true);
      gen.textRow(
        compact ? 'Cant. Descripción' : 'DESCRIPCIÓN',
        compact ? 'Precio' : 'TOTAL',
      );
      gen.setBold(false);
      _thinSeparator(gen);
    }
    gap(); // línea en blanco debajo del encabezado

    // Criterio de recomputación (tasa uniforme + modo de descuento). Se
    // calcula ANTES del loop para que la base por línea y el SUBTOTAL de los
    // totales usen exactamente la misma fórmula y cuadren al centavo.
    final printableSummary = summarizeOrderPricing(order, items);
    final recompute = _resolveRecomputeContext(
      subtotal: printableSummary.subtotal,
      tax: printableSummary.tax,
      serviceFee: printableSummary.serviceFee,
      taxBreakdown: taxBreakdown,
      discountDisplayMode: discountDisplayMode,
    );

    for (int i = 0; i < consolidatedItems.length; i++) {
      final item = consolidatedItems[i];
      // Impuestos por item: NO se muestran aquí (solo consolidados en TOTALES);
      // el snapshot en `order_item_tax_lines` se mantiene para la factura.
      // Las notas del ítem (instrucciones para cocina y marcadores internos
      // como [REDUCCION:motivo]) NO salen aquí: solo los modificadores.
      final displayQty = _formatQty(item.quantity);
      final baseTotal = _printableItemBaseTotal(
        order,
        item,
        canRecompute: recompute.canRecompute,
        isPostDiscountMode: recompute.isPostDiscountMode,
        declaredRate: recompute.declaredRate,
      );
      // El unitario y el total del producto incluyen las selecciones y usan
      // la misma base sin impuestos que el SUBTOTAL.
      final qtyForUnit = item.quantity <= 0 ? 1.0 : item.quantity;
      final baseUnitPrice = baseTotal / qtyForUnit;

      if (modern) {
        // Mismo renglón de producto que la factura: cantidad, nombre, monto,
        // y debajo el precio unitario solo cuando aporta.
        final showUnit = (item.quantity - 1).abs() > 0.001;
        ModernInvoiceLayout.item(
          gen,
          qty: displayQty,
          name: item.productName,
          amount: _formatMoney(baseTotal),
          unitPrice: showUnit ? _formatMoney(baseUnitPrice) : null,
          isTakeout: item.isTakeout,
          modifiers: [
            for (final mod in item.modifiers)
              (name: mod.name, amount: ''),
          ],
        );
      } else if (compact && simple) {
        // v3 SIMPLE (estilo KAELUS): "# N: Nombre qty X precio …… total",
        // líneas SEGUIDAS (sin blanco), modificadores solo descriptivos.
        _writeSimpleCustomerItem(
          gen,
          number: i + 1,
          name: item.productName,
          quantity: displayQty,
          unitPrice: _formatMoney(baseUnitPrice),
          amount: _formatMoney(baseTotal),
        );
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('   [PARA LLEVAR]');
          gen.setBold(false);
        }
        _writeCustomerModifiers(
          gen,
          item.modifiers,
          prefix: '   Modificador: ',
        );
        // Líneas seguidas: sin renglón en blanco entre ítems.
      } else if (compact) {
        // Una sola línea: "1x Nombre …………… total" (sin "#"). Modificadores
        // descriptivos indentados debajo; un renglón en blanco separa cada
        // ítem.
        gen.dotRow(
          '${displayQty}x ${item.productName}',
          _formatMoney(baseTotal),
        );
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('   [PARA LLEVAR]');
          gen.setBold(false);
        }
        _writeCustomerModifiers(
          gen,
          item.modifiers,
          prefix: '   Modificador: ',
        );
        gen.lineFeed(); // espacio entre ítems
      } else {
        // Nombre del producto en negrita. En 58mm (32 columnas) se envuelve
        // por palabras en vez de dejar que el firmware lo parta.
        gen.setBold(true);
        if (narrow) {
          _writeWrappedLine(gen, item.productName, gen.maxChars);
        } else {
          gen.text(item.productName);
        }
        gen.setBold(false);

        // Cantidad x precio unitario ......... TOTAL CON MODIFICADORES
        final leftPart = '$displayQty x ${_formatMoney(baseUnitPrice)}';
        final rightPart = _formatMoney(baseTotal);
        gen.dotRow(leftPart, rightPart);

        // Indicador para llevar (takeout)
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('  [PARA LLEVAR]');
          gen.setBold(false);
        }

        _writeCustomerModifiers(gen, item.modifiers);

        // Espacio ligero entre items
        if (i < consolidatedItems.length - 1) {
          gen.lineFeed();
        }
      }
    }

    if (modern) {
      ModernInvoiceLayout.gap(
        gen,
        spacing: ModernInvoiceLayout.itemsEndGapSpacing,
      );
      ModernInvoiceLayout.rule(gen);
    } else {
      _thinSeparator(gen);
    }

    // ════════════════════════════════════════════
    // TOTALES
    // ════════════════════════════════════════════
    gap();

    // Una sola puerta para las filas de monto, igual que en la factura: en el
    // modelo moderno van en el bloque pegado al margen derecho.
    void amountRow(String label, String value) {
      if (modern) {
        ModernInvoiceLayout.amountRow(gen, label, value);
        return;
      }
      gen.textRow('$label:', value);
    }

    // Totales salen de los items ORIGINALES (no consolidados) para que el
    // subtotal absorba el centavo de redondeo por-item y coincida exactamente
    // con lo que ve el cajero en pantalla. Los items consolidados se usan solo
    // para el render de las lineas del ticket. `printableSummary` y el criterio
    // de recompute (`recompute`) ya se calcularon antes del loop de ítems para
    // que la base por línea y este SUBTOTAL usen la misma fórmula.
    final printableDiscounts = printableSummary.discounts;
    final double printableGrandTotal = printableSummary.total;

    // Recomputamos subtotal/impuestos según el modo elegido por el negocio
    // para que la math del precheck siempre cierre visualmente (misma
    // lógica que generateInvoice). Default `pre_discount`. Si las tasas son
    // mixtas o no parseables, `canRecompute` es false y caemos al path legacy.
    final isPostDiscountMode = recompute.isPostDiscountMode;
    final lineRates = recompute.lineRates;
    final declaredRate = recompute.declaredRate;
    final canRecompute = recompute.canRecompute;

    if (canRecompute) {
      final discountForBase = isPostDiscountMode ? 0.0 : printableDiscounts;
      // El fee de delivery es EXENTO: fuera de la base gravable.
      final subtotalBase =
          (printableGrandTotal -
              printableSummary.deliveryFee +
              discountForBase) /
          (1 + declaredRate);
      amountRow(modern ? 'Subtotal' : 'SUBTOTAL', _formatMoney(subtotalBase));
      for (var i = 0; i < taxBreakdown.length; i++) {
        final rate = lineRates[i] ?? 0;
        final amount = subtotalBase * (rate / 100);
        if (amount.abs() < 0.005) continue;
        amountRow(taxBreakdown[i].label, _formatMoney(amount));
      }
      if (!isPostDiscountMode && printableDiscounts > 0) {
        amountRow(
          modern ? 'Descuento' : 'DESCUENTO',
          '-${_formatMoney(printableDiscounts)}',
        );
      }
    } else {
      // Fallback legacy (sin tasa parseable o sin tax breakdown).
      final double printableSubtotal = printableSummary.subtotal;
      amountRow(
        modern ? 'Subtotal' : 'SUBTOTAL',
        _formatMoney(printableSubtotal),
      );
      if (taxBreakdown.isNotEmpty) {
        for (final entry in taxBreakdown) {
          if (entry.amount.abs() < 0.005) continue;
          amountRow(entry.label, _formatMoney(entry.amount));
        }
      } else {
        final printableTax = printableSummary.tax;
        final printableServiceFee = printableSummary.serviceFee;
        if (printableServiceFee > 0) {
          final servicePct = printableSubtotal > 0
              ? ((printableServiceFee / printableSubtotal) * 100)
                    .toStringAsFixed(0)
              : '0';
          amountRow(
            modern ? 'Servicio ($servicePct%)' : 'SERVICIO ($servicePct%)',
            _formatMoney(printableServiceFee),
          );
        }
        if (printableTax > 0.005) {
          amountRow('ITBIS', _formatMoney(printableTax));
        }
      }
      if (printableDiscounts > 0) {
        amountRow(
          modern ? 'Descuento' : 'DESCUENTO',
          '-${_formatMoney(printableDiscounts)}',
        );
      }
    }

    // Post-discount mode: el descuento se muestra como línea informativa
    // justo debajo de los impuestos (no sustractiva: el total ya lo incluye).
    if (canRecompute && isPostDiscountMode && printableDiscounts > 0) {
      amountRow('Descuento incluido', _formatMoney(printableDiscounts));
    }

    // Fee de delivery propio: cargo exento, parte del total.
    if (printableSummary.deliveryFee > 0) {
      amountRow(
        modern ? 'Delivery' : 'DELIVERY',
        _formatMoney(printableSummary.deliveryFee),
      );
    }

    // ════════════════════════════════════════════
    // TOTAL FINAL - Tamaño grande
    // ════════════════════════════════════════════
    if (modern) {
      ModernInvoiceLayout.amountRule(gen);
      ModernInvoiceLayout.total(
        gen,
        'TOTAL',
        _formatMoney(printableGrandTotal),
        narrow: narrow,
      );
    } else {
      gap();
      _thickSeparator(gen);
      gap();

      if (compact) gen.lineFeed(); // espacio (reducido) arriba del TOTAL
      beginBigText();
      gen.setBold(true);
      // A 58mm el doble ancho deja 16 columnas: "TOTAL:" + monto no caben.
      gen.setTextSize(width: narrow ? 1 : 2, height: 2);
      gen.textRow('TOTAL:', _formatMoney(printableGrandTotal));
      gen.setTextSize();
      gen.setBold(false);
      endBigText();
      if (compact) gen.lineFeed(); // espacio (reducido) abajo del TOTAL
    }

    // PRD 6: equivalente USD debajo del TOTAL si está activo.
    // Decisión del cliente: la tasa NO sale en ningún ticket (ni
    // pre-cuenta ni factura). El cliente ve solo el equivalente USD
    // como referencia.
    _renderUsdEquivalent(
      gen,
      printableGrandTotal,
      usdSettings,
      showRate: false,
      leadingGap: !modern,
      modern: modern,
    );

    // ════════════════════════════════════════════
    // ABONO DE LA MESA
    // ════════════════════════════════════════════
    // El cliente ve cuánto tiene abonado y paga solo la diferencia. El TOTAL
    // de arriba no cambia: es lo que consumió y lo que se va a facturar.
    final coverage = TableDepositCoverage.of(
      total: printableGrandTotal,
      available: tableDepositAvailable,
    );
    if (coverage != null) {
      _renderTableDepositCoverage(gen, coverage, modern: modern);
    }

    // ════════════════════════════════════════════
    // DATOS DE COMPROBANTE FISCAL
    // ════════════════════════════════════════════
    if (!modern) gen.lineFeed();
    // Renglones para llenar a mano. En 58mm el largo fijo (34 chars) se
    // pasaba del papel: la raya se recorta al ancho disponible.
    void blankFieldLine(String label) {
      if (!narrow) {
        gen.text(label);
        return;
      }
      final prefix = label.replaceAll(RegExp(r'_+$'), '');
      final fill = gen.maxChars - prefix.length;
      gen.text(fill > 0 ? '$prefix${'_' * fill}' : prefix);
    }

    if (modern) {
      ModernInvoiceLayout.rule(gen);
      blankFieldLine('RNC/Cédula: ______________________');
      blankFieldLine('Razón social: ____________________');
      ModernInvoiceLayout.rule(gen);
      // Última sección: conserva el interlineado del cuerpo y el aire
      // alrededor del aviso (el dueño pidió dejarla igual).
      ModernInvoiceLayout.closingSection(gen);
      ModernInvoiceLayout.gap(gen);
      // Sin gritar y sin caja de `====`: en el modelo moderno el peso lo da
      // la negrita, y el aviso pesa por lo que dice.
      ModernInvoiceLayout.emphasisCentered(
        gen,
        'Este documento es solo una precuenta',
      );
      ModernInvoiceLayout.gap(gen);
    } else {
      blankFieldLine('RNC/CÉDULA: ______________________');
      gen.lineFeed();
      blankFieldLine('RAZÓN SOCIAL: _____________________');
      gen.lineFeed();

      // ════════════════════════════════════════════
      // AVISO DE PRECUENTA
      // ════════════════════════════════════════════
      gen.lineFeed();

      // Caja de aviso
      _thickSeparator(gen);
      gen.setBold(true);
      gen.textCentered('AVISO: ESTE DOCUMENTO ES SOLO');
      gen.textCentered('UNA PRECUENTA');
      gen.setBold(false);
    }

    // ════════════════════════════════════════════
    // FOOTER (mismas listas que la factura)
    // ════════════════════════════════════════════
    if (!modern) gen.lineFeed();
    _renderFooterBlocks(
      gen,
      blocks: footerBlocks ?? TicketBlocks.defaultFooter,
      footerMessage: footerMessage,
      thankYouText: modern
          ? 'Gracias por su preferencia'
          : 'GRACIAS POR SU PREFERENCIA',
      separateBlocks: !modern,
    );
    if (!modern) gen.lineFeed();
    // Aviso especifico de pre-cuenta — fijo, no parte de los bloques
    // configurables (es disclaimer, no branding).
    if (modern) {
      gen.textCentered('Por favor verifique los datos antes de pagar');
    } else {
      gen.textCentered('Por favor verifique los datos');
      gen.textCentered('antes de proceder al pago');
    }

    // Restaurar ANTES de avanzar: si no, los renglones de avance miden lo
    // apretado y la cuchilla llega a morder el pie del ticket.
    if (modern) {
      ModernInvoiceLayout.end(gen);
      gen.lineFeed(EscPosGenerator.safeCutFeedLines);
    } else {
      if (compact) gen.resetLineSpacing();
      gen.lineFeed(compact ? 2 : 4);
    }
    gen.cut();

    return PrintTicket(
      type: 'precheck',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
      // Igual que la factura: el modelo moderno solo se ve como se diseñó si
      // sale rasterizado.
      preferRaster: modern,
    );
  }

  /// ============================================================
  /// FACTURA (RECIBO DE PAGO)
  /// ============================================================
  static PrintTicket generateInvoice({
    required Order order,
    required List<OrderItem> items,
    required List<Payment> payments,
    required String tableName,
    String? waiterName,
    String? businessName,
    String? legalName,
    String? businessAddress,
    String? businessPhone,
    String? businessRnc,
    String? fiscalNcf,
    String? fiscalType,
    String? customerName,
    String? customerLegalName,
    String? customerTaxId,

    /// Dirección de entrega (delivery). Si viene non-null/no-vacía se
    /// imprime una línea "DIRECCIÓN:" debajo del cliente. Solo aplica a
    /// pedidos de delivery con dirección capturada.
    String? deliveryAddress,
    DateTime? issuedAt,
    // PRD 6: settings de moneda secundaria USD (mismo patrón que
    // generatePrecheck). Si null o disabled, no imprime nada de USD.
    UsdDisplaySettings? usdSettings,
    String title = 'FACTURA',
    String receiptItemDisplayMode = 'grouped',
    List<({String label, double amount})> taxBreakdown = const [],
    bool preferStoredOrderTotals = false,
    bool preferStoredItemTotals = false,

    /// Bytes ESC/POS pre-generados del QR del e-CF (centrados). Cuando es
    /// non-null se imprimen después de la sección de pagos. Generar con
    /// `QrEscPosBuilder.build(data: fiscalDoc.publicUrl!)`.
    List<int>? qrBytes,

    /// Mensaje de estado del e-CF a imprimir cuando aún no hay QR
    /// (ej. "Pendiente de aprobacion DGII", "Rechazado por DGII: ...").
    /// Solo aplica para e-CF; ignorado en NCF físico.
    String? ecfStatusMessage,

    /// `true` si el documento es e-CF (Exx). Cambia las etiquetas a
    /// formato DGII: "Factura de Consumo Electrónica", "e-NCF:", etc.
    bool isElectronicCf = false,

    /// Código de seguridad alfanumérico DGII (campo `ecf_security_code`).
    /// Se imprime debajo del QR en e-CF aceptados.
    String? ecfSecurityCode,

    /// Fecha de firma digital DGII (campo `ecf_signed_at`).
    /// Se imprime debajo del Código de Seguridad en e-CF aceptados.
    DateTime? ecfSignedAt,

    /// Bytes ESC/POS pre-generados del logo (centrados). Se imprimen al
    /// inicio del header si vienen non-null. Generar con
    /// `LogoEscPosBuilder.build(bytes: <pngOrJpgBytes>)`. El caller decide
    /// si carga o no el logo segun `BusinessProfile.printLogoOnInvoice`
    /// y `BusinessProfile.logoUrl`.
    List<int>? logoBytes,

    /// Eslogan del negocio. Se imprime via el bloque `slogan` del header
    /// (orden controlado por [headerBlocks]).
    String? slogan,

    /// Nombre de la sucursal. Se imprime via el bloque `branch_name`.
    String? branchName,

    /// Email del negocio. Bloque `email`, off por default.
    String? businessEmail,

    /// Mensaje opcional al pie del ticket. Se imprime via el bloque
    /// `footer_message` del footer.
    String? footerMessage,

    /// Saldo que le queda a la mesa después de este cobro, cuando la venta
    /// se pagó (total o parcialmente) con el abono prepagado de la mesa.
    /// Null = esta venta no tocó saldo y el ticket no imprime nada de abono.
    double? tableDepositBalanceAfter,

    /// Lista ordenada + on/off de los bloques del header. Si null usa
    /// [TicketBlocks.defaultHeader] (orden canonico legacy).
    List<TicketBlock>? headerBlocks,

    /// Idem para el footer. Si null usa [TicketBlocks.defaultFooter].
    List<TicketBlock>? footerBlocks,

    /// Mapa opcional `payment.id → BankAccount` para imprimir el banco
    /// destino cuando el pago fue por transferencia. Si no se pasa o
    /// no contiene el id, simplemente se omite la línea — el ticket
    /// sigue funcionando como antes (graceful degradation).
    Map<String, BankAccount>? bankAccountsByPaymentId,

    /// Modo de presentación del descuento en el bloque de totales del
    /// ticket. `'pre_discount'` (default, comportamiento histórico):
    /// subtotal pre-descuento, ITBIS al % real, descuento como línea
    /// sustractiva. `'post_discount'`: subtotal y ITBIS derivados del
    /// total post-descuento, descuento se imprime como nota informativa
    /// debajo del TOTAL. Match exacto con el modal del historial cuando
    /// ambos leen el mismo `business_settings.discount_display_mode`.
    String discountDisplayMode = 'pre_discount',

    /// Si `true`, después del corte de papel se apenda el comando
    /// ESC/POS de apertura de gaveta (`ESC p 0 25 250`). El caller debe
    /// pasar `true` solo cuando el método de pago fue efectivo Y el
    /// business tiene `open_drawer_on_cash = true`. Si la impresora no
    /// tiene gaveta RJ-11 conectada, el comando se ignora silenciosamente.
    bool openCashDrawer = false,

    /// Modelo de impresión: 'standard' (detallado, espaciado amplio),
    /// 'compact' (1 línea por ítem "1x Nombre …… precio" + renglón en blanco
    /// entre ítems) o 'simple' (estilo KAELUS: "# N: Nombre qty X precio ……
    /// total" con líneas seguidas, sin blanco). Las tres conservan TODOS los
    /// datos fiscales (NCF/e-NCF, RNC, desglose de impuestos, QR).
    String template = 'standard',

    /// Moneda base del negocio. Default DOP preserva el formato `RD$` legacy.
    BusinessCurrency? currency,

    /// Ancho del papel de la impresora que va a recibir la factura (58 u 80).
    /// Viene de `printers.paper_width`. Default 80 = comportamiento histórico.
    int paperWidth = 80,

    /// Número de la NOTA DE VENTA (`NV-000123`) cuando el cobro se hizo con
    /// documento NO fiscal. Reemplaza el bloque NCF por "NOTA No." y agrega la
    /// leyenda de que el papel no tiene valor fiscal. Excluyente con
    /// [fiscalNcf]: una venta emite nota o comprobante, nunca los dos.
    String? salesNoteNumber,
  }) {
    // ── CANDADO: los ítems TIENEN que ser de esta orden ──────────────────
    // Una factura es un documento fiscal: el encabezado (nº de orden, NCF,
    // hora) y los productos deben salir del MISMO pedido. Si un caller arma
    // el ticket con una `order` y unos `items` de orígenes distintos, sale un
    // comprobante que ampara mercancía que ese NCF no vendió — y como los
    // totales se recalculan desde los ítems, ni siquiera cuadra consigo
    // mismo. Pasó de verdad el 2026-08-30 (MESA4: encabezado, NCF y pagos de
    // una orden ya cobrada sobre los productos de la cuenta siguiente).
    //
    // `generateInvoice` es el único punto por el que pasa TODA factura
    // (cobro, copia post-pago, reimpresión del historial, replay de la cola
    // offline, fan-out a impresoras extra), así que el candado va aquí y no
    // en cada call site. Rompe fuerte a propósito: es preferible no imprimir
    // a imprimir un comprobante fiscal falso.
    //
    // Tolerante con lo que legítimamente no trae orden: los ítems locales aún
    // sin sincronizar y los snapshots armados a mano llevan `orderId` vacío.
    if (order.id.isNotEmpty) {
      final ajenos = items
          .where((i) => i.orderId.isNotEmpty && i.orderId != order.id)
          .toList(growable: false);
      if (ajenos.isNotEmpty) {
        final muestra = ajenos
            .take(3)
            .map((i) => '${i.productName} (orden ${i.orderId})')
            .join(', ');
        throw StateError(
          'Factura inconsistente: ${ajenos.length} de ${items.length} '
          'productos no pertenecen a la orden ${order.id}. $muestra. '
          'No se imprime: el comprobante ampararía mercancía de otra cuenta.',
        );
      }
    }

    final hasRecordedPayment = payments.any(
      (payment) =>
          payment.status == 'completed' && payment.amount > 0.005,
    );
    if (!items.any((item) => item.status != 'void') &&
        (order.total > 0.005 || hasRecordedPayment)) {
      throw StateError(
        'No se puede imprimir la factura: faltan los productos '
        'del comprobante. Recarga la venta antes de reimprimir.',
      );
    }
    if (preferStoredOrderTotals && order.total <= 0.005 && hasRecordedPayment) {
      throw StateError(
        'No se puede reimprimir una factura en cero con un '
        'cobro registrado. Recarga el comprobante original.',
      );
    }

    _currency = currency ?? BusinessCurrency.fallbackDop;
    final gen = EscPosGenerator(paperWidth: paperWidth);
    // 58mm = 32 columnas (16 a doble ancho). Los bloques que van en 2x
    // (título y TOTAL) pasan a ancho simple con altura doble: siguen
    // destacando pero ya no se salen del papel. A 80mm nada cambia.
    final narrow = gen.paperWidth <= 58;
    // `modern` = modelo estilo Square: fuente B, interlineado apretado y
    // layout sin reglas `====` (ver `modern_invoice_layout.dart`). Va por
    // fuera de la familia compact/simple porque no comparte ni métricas ni
    // separadores con ellos.
    final modern = template == 'modern';
    // `compact` = familia de layout apretado (compact + simple): sin
    // asteriscos, espaciado mínimo, TOTAL con poco aire. `simple` además usa
    // el formato de ítem "# N:" con líneas seguidas (sin blanco entre ítems).
    final compact = !modern && template != 'standard';
    final simple = template == 'simple';

    gen.initialize();
    if (modern) ModernInvoiceLayout.begin(gen);
    // La familia compacta (compact + simple) usa el MISMO interlineado que el
    // moderno. Su descripción en Ajustes siempre prometió "espaciado mínimo"
    // pero el código solo quitaba renglones en blanco: el aire de fábrica
    // seguía intacto. Con esto la promesa se cumple.
    if (compact) gen.setLineSpacing(EscPosGenerator.tightLineSpacing);

    // El avance de papel ES el interlineado vigente, así que una línea en
    // doble altura (48 puntos de glifo) con el del cuerpo se solapa con la
    // siguiente. Estas dos envuelven los bloques grandes del layout clásico.
    void beginBigText() {
      if (compact) gen.setLineSpacing(EscPosGenerator.doubleHeightLineSpacing);
    }

    void endBigText() {
      if (compact) gen.setLineSpacing(EscPosGenerator.tightLineSpacing);
    }

    // En el modelo compacto, los saltos en blanco puramente decorativos se
    // omiten (las líneas separadoras se conservan, pero sin espacio alrededor)
    // para que el ticket salga tan apretado como un recibo simple.
    //
    // En el moderno se omiten por otra razón: su interlineado ya deja el aire
    // a los dos lados de CADA elemento, reglas incluidas. Sumar un renglón
    // encima abría agujeros de 2cm y rompía el ritmo único del ticket.
    void gap([int n = 1]) {
      if (compact || modern) return;
      gen.lineFeed(n);
    }

    gen.lineFeed(compact || modern ? 1 : 2);

    _renderHeaderBlocks(
      gen,
      blocks: headerBlocks ?? TicketBlocks.defaultHeader,
      logoBytes: logoBytes,
      businessName: businessName,
      slogan: slogan,
      legalName: legalName,
      branchName: branchName,
      address: businessAddress,
      phone: businessPhone,
      email: businessEmail,
      rnc: businessRnc,
      // A 64 columnas (fuente B) el envoltorio por palabras vale igual que
      // a 58mm: sin él, una dirección larga se parte a mitad de palabra.
      wrapLongLines: narrow || modern,
      modern: modern,
    );

    if (!compact && !modern) {
      gen.lineFeed();
      _thinSeparator(gen);
      gen.lineFeed();
    }

    // Title. En compacto quitamos los asteriscos decorativos del título
    // ("*** FACTURA ***" → "FACTURA"). En 58mm también: a 16 columnas los
    // asteriscos se comen el ancho y "*** REIMPRESION ***" (19ch) se partía.
    final displayTitle = (compact || narrow || modern)
        ? title.replaceAll('*', '').trim()
        : title;

    final effectiveIssuedAt = issuedAt ?? DateTime.now();
    final dateStr = _formatDate(effectiveIssuedAt);
    final timeStr = _formatTime(effectiveIssuedAt);

    if (modern) {
      _renderModernDocumentBlock(
        gen,
        order: order,
        displayTitle: displayTitle,
        salesNoteNumber: salesNoteNumber,
        fiscalNcf: fiscalNcf,
        fiscalType: fiscalType,
        isElectronicCf: isElectronicCf,
        customerName: customerName,
        customerLegalName: customerLegalName,
        customerTaxId: customerTaxId,
        deliveryAddress: deliveryAddress,
        tableName: tableName,
        waiterName: waiterName,
        dateStr: dateStr,
        timeStr: timeStr,
      );
    } else {
      beginBigText();
      gen.setTextSize(width: narrow ? 1 : 2, height: 2);
      gen.setBold(true);
      gen.textCentered(displayTitle);
      gen.setBold(false);
      gen.setTextSize();
      endBigText();

      gap();
      _thickSeparator(gen);
      gap();

      // Bloque del comprobante fiscal:
      // - e-CF (Exx): VA PRIMERO (estandar DGII Norma General 01-2020).
      //   Titulo descriptivo centrado en negrita + "e-NCF:" + separador.
      //   Despues va el ORDEN como dato interno secundario.
      // - NCF fisico (Bxx): TIPO/NCF van DESPUES del ORDEN (formato tradicional).
      if (isElectronicCf &&
          fiscalNcf != null &&
          fiscalNcf.isNotEmpty &&
          fiscalType != null) {
        gen.setBold(true);
        gen.textCentered(_getNcfTypeName(fiscalType));
        gen.textRow('e-NCF:', fiscalNcf);
        gen.setBold(false);
        // Sin lineFeed extra: ORDEN queda inmediatamente debajo de e-NCF, con
        // el mismo espaciado que el resto de filas de datos (MESA, FECHA...).
      }

      // Order Info
      gen.setBold(true);
      gen.textRow('ORDEN:', shortOrderNumber(order.id));
      gen.setBold(false);

      // NOTA DE VENTA: ocupa el lugar del bloque fiscal. No lleva TIPO (no hay
      // tipo DGII que nombrar) ni NCF — precisamente porque no consumió uno.
      if (salesNoteNumber != null && salesNoteNumber.isNotEmpty) {
        gen.setBold(true);
        gen.textRow('NOTA No.:', salesNoteNumber);
        gen.setBold(false);
      } else if (!isElectronicCf) {
        // Para NCF fisico, TIPO/NCF van DESPUES de ORDEN (orden tradicional).
        if (fiscalNcf != null && fiscalNcf.isNotEmpty) {
          if (fiscalType != null) {
            gen.textRow('TIPO:', _getNcfTypeName(fiscalType));
          }
          gen.textRow('NCF:', fiscalNcf);
        } else if (fiscalType != null) {
          gen.textRow('TIPO:', _getNcfTypeName(fiscalType));
        }
      }

      if (customerName != null && customerName != 'Cliente') {
        gen.textRow('CLIENTE:', customerName.toUpperCase());
      }
      if (customerLegalName != null &&
          customerLegalName.isNotEmpty &&
          customerLegalName != customerName) {
        gen.textRow('RAZÓN SOCIAL:', customerLegalName.toUpperCase());
      }
      if (customerTaxId != null && customerTaxId.isNotEmpty) {
        gen.textRow('RNC/CÉDULA:', customerTaxId);
      }

      // Dirección de entrega (delivery). Puede ser larga → etiqueta + valor
      // envuelto a ancho de papel (mismo patrón que las notas de item).
      if (deliveryAddress != null && deliveryAddress.trim().isNotEmpty) {
        _writeWrappedLine(
          gen,
          'DIRECCIÓN: ${deliveryAddress.trim()}',
          gen.maxChars,
        );
      }

      if (tableName.isNotEmpty) {
        gen.textRow('MESA:', tableName);
      }

      gen.textRow('FECHA:', dateStr);
      gen.textRow('HORA:', timeStr);

      if (waiterName != null && waiterName.isNotEmpty) {
        gen.textRow('MESERO:', waiterName);
      }

      gap();
      _thinSeparator(gen);
    }

    // Items
    if (!simple && !modern) {
      gen.setBold(true);
      gen.textRow(
        compact ? 'Cant. Descripción' : 'DESCRIPCIÓN',
        compact ? 'Precio' : 'TOTAL',
      );
      gen.setBold(false);
      _thinSeparator(gen);
    }
    gap();

    final consolidatedItems = _buildPrintableItems(
      items,
      receiptItemDisplayMode: receiptItemDisplayMode,
    );

    // Totales + criterio de recompute calculados ANTES del loop para que la
    // base por línea y el SUBTOTAL del bloque de totales usen la misma fórmula
    // y cuadren al centavo (ver `_printableItemBaseTotal`).
    final effectiveTotals = _resolvePrintableTotals(
      order: order,
      items: items,
      preferStoredOrderTotals: preferStoredOrderTotals,
    );
    final recompute = _resolveRecomputeContext(
      subtotal: effectiveTotals.subtotal,
      tax: effectiveTotals.tax,
      serviceFee: effectiveTotals.serviceFee,
      taxBreakdown: taxBreakdown,
      discountDisplayMode: discountDisplayMode,
      // Recomputar desde el TOTAL un documento que no cuadra inventaría un
      // subtotal y unos impuestos que el comprobante no tiene: se imprimen
      // sus importes guardados tal cual.
      allowRecompute: !effectiveTotals.storedPartsMismatch,
    );

    for (int i = 0; i < consolidatedItems.length; i++) {
      final item = consolidatedItems[i];
      // Las notas del ítem (instrucciones para cocina y marcadores internos
      // como [REDUCCION:motivo]) NO salen aquí: solo los modificadores.
      final displayQty = _formatQty(item.quantity);
      // Base de la línea consistente con el SUBTOTAL recomputado (en
      // post_discount ya trae el descuento descontado del gross). El precio
      // unitario se deriva de esa base para que `qty x unit ≈ total`.
      final lineTotal = recompute.canRecompute
          ? _printableItemBaseTotal(
              order,
              item,
              canRecompute: recompute.canRecompute,
              isPostDiscountMode: recompute.isPostDiscountMode,
              declaredRate: recompute.declaredRate,
            )
          : _resolvePrintableItemTotal(
              order,
              item,
              preferStoredItemTotals: preferStoredItemTotals,
            );
      final qtyForUnit = item.quantity <= 0 ? 1.0 : item.quantity;
      final unitPrice = recompute.canRecompute
          ? lineTotal / qtyForUnit
          : _resolvePrintableItemUnitPrice(
              order,
              item,
              preferStoredItemTotals: preferStoredItemTotals,
            );

      if (modern) {
        // El precio unitario solo cuando aporta: en una línea de 1 unidad,
        // repetir el mismo número debajo del total es ruido.
        final showUnit = (item.quantity - 1).abs() > 0.001;
        ModernInvoiceLayout.item(
          gen,
          qty: displayQty,
          name: item.productName,
          amount: _formatMoney(lineTotal),
          unitPrice: showUnit ? _formatMoney(unitPrice) : null,
          isTakeout: item.isTakeout,
          modifiers: [
            for (final mod in item.modifiers)
              (name: mod.name, amount: ''),
          ],
        );
      } else if (compact && simple) {
        // v3 SIMPLE (estilo KAELUS): "# N: Nombre qty X precio …… total",
        // líneas SEGUIDAS (sin blanco entre ítems), modificadores descriptivos.
        _writeSimpleCustomerItem(
          gen,
          number: i + 1,
          name: item.productName,
          quantity: displayQty,
          unitPrice: _formatMoney(unitPrice),
          amount: _formatMoney(lineTotal),
        );
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('   [PARA LLEVAR]');
          gen.setBold(false);
        }
        _writeCustomerModifiers(
          gen,
          item.modifiers,
          prefix: '   Modificador: ',
        );
        // Líneas seguidas: sin renglón en blanco entre ítems.
      } else if (compact) {
        // Una sola línea: "1x Nombre …………… total" (sin "#"). Los
        // modificadores descriptivos van indentados debajo, y un renglón en
        // blanco separa cada ítem.
        gen.dotRow(
          '${displayQty}x ${item.productName}',
          _formatMoney(lineTotal),
        );
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('   [PARA LLEVAR]');
          gen.setBold(false);
        }
        _writeCustomerModifiers(
          gen,
          item.modifiers,
          prefix: '   Modificador: ',
        );
        gen.lineFeed(); // espacio entre ítems
      } else {
        gen.setBold(true);
        // En 58mm (32 columnas) los nombres largos se partían a mitad de
        // palabra por firmware; aquí se envuelven por espacios.
        if (narrow) {
          _writeWrappedLine(gen, item.productName, gen.maxChars);
        } else {
          gen.text(item.productName);
        }
        gen.setBold(false);

        final leftPart = '$displayQty x ${_formatMoney(unitPrice)}';
        final rightPart = _formatMoney(lineTotal);
        gen.dotRow(leftPart, rightPart);

        // Indicador para llevar (takeout)
        if (item.isTakeout) {
          gen.setBold(true);
          gen.text('  [PARA LLEVAR]');
          gen.setBold(false);
        }

        _writeCustomerModifiers(gen, item.modifiers);

        if (i < consolidatedItems.length - 1) {
          gen.lineFeed();
        }
      }
    }

    if (modern) {
      ModernInvoiceLayout.gap(
        gen,
        spacing: ModernInvoiceLayout.itemsEndGapSpacing,
      );
      ModernInvoiceLayout.rule(gen);
    } else {
      _thinSeparator(gen);
      gap();
    }

    // Totals
    // Ver comentario en generatePrecheck: usamos los items ORIGINALES para
    // que la absorcion del centavo quede en el subtotal y el papel coincida
    // con la pantalla al centavo. `effectiveTotals` y `recompute` ya se
    // calcularon antes del loop de ítems (misma fórmula que la base por línea).
    final effectiveDiscounts = effectiveTotals.discounts;
    final double effectiveTotal = effectiveTotals.total;

    // Recomputamos subtotal/impuestos según el modo elegido por el negocio
    // para que la math del ticket siempre cierre visualmente.
    //
    //   pre_discount (default):
    //     subtotalBase = (total + descuento) / (1 + tasa)
    //     SUBTOTAL + impuestos − DESCUENTO = TOTAL
    //
    //   post_discount:
    //     subtotalBase = total / (1 + tasa)
    //     SUBTOTAL + impuestos = TOTAL; descuento como nota informativa.
    //
    // Si las tasas son mixtas o no parseables, `canRecompute` es false y
    // caemos al path legacy (valores nativos del summary).
    final isPostDiscountMode = recompute.isPostDiscountMode;
    final lineRates = recompute.lineRates;
    final declaredRate = recompute.declaredRate;
    final canRecompute = recompute.canRecompute;

    // Etiquetas DGII para e-CF (Norma General 01-2020):
    // - "Subtotal Gravado" en lugar de "SUBTOTAL"
    // - "Total ITBIS" en lugar de "ITBIS (18%)"
    final subtotalLabel = isElectronicCf
        ? 'Subtotal Gravado'
        : (modern ? 'Subtotal' : 'SUBTOTAL');
    final discountLabel = modern ? 'Descuento' : 'DESCUENTO';

    // Una sola puerta para las filas de monto. En el modelo moderno van en
    // un bloque pegado al margen derecho (a 64 columnas, etiqueta a la
    // izquierda y cifra a la derecha quedan demasiado separadas para que el
    // ojo las asocie); en el resto, a lo ancho del papel como siempre.
    void amountRow(String label, String value, {bool bold = false}) {
      if (modern) {
        ModernInvoiceLayout.amountRow(gen, label, value, bold: bold);
        return;
      }
      if (bold) gen.setBold(true);
      gen.textRow('$label:', value);
      if (bold) gen.setBold(false);
    }

    if (canRecompute) {
      final discountForBase = isPostDiscountMode ? 0.0 : effectiveDiscounts;
      // El fee de delivery es EXENTO: fuera de la base gravable.
      final subtotalBase =
          (effectiveTotal - effectiveTotals.deliveryFee + discountForBase) /
          (1 + declaredRate);
      amountRow(subtotalLabel, _formatMoney(subtotalBase));
      for (var i = 0; i < taxBreakdown.length; i++) {
        final rate = lineRates[i] ?? 0;
        final amount = subtotalBase * (rate / 100);
        if (amount.abs() < 0.005) continue;
        var label = taxBreakdown[i].label;
        if (isElectronicCf && label.toLowerCase().contains('itbis')) {
          label = 'Total ITBIS';
        }
        amountRow(label, _formatMoney(amount));
      }
      if (!isPostDiscountMode && effectiveDiscounts > 0) {
        amountRow(discountLabel, '-${_formatMoney(effectiveDiscounts)}');
      }
    } else {
      // Fallback legacy: imprimimos los valores del summary directo,
      // como antes. Aplica cuando no hay tax_lines parseables.
      final double effectiveSubtotal = effectiveTotals.subtotal;
      amountRow(subtotalLabel, _formatMoney(effectiveSubtotal));
      if (taxBreakdown.isNotEmpty) {
        for (final entry in taxBreakdown) {
          if (entry.amount.abs() < 0.005) continue;
          var label = entry.label;
          if (isElectronicCf && label.toLowerCase().contains('itbis')) {
            label = 'Total ITBIS';
          }
          amountRow(label, _formatMoney(entry.amount));
        }
      } else {
        final effectiveTax = effectiveTotals.tax;
        final effectiveServiceFee = effectiveTotals.serviceFee;
        if (effectiveServiceFee > 0) {
          final servicePct = effectiveSubtotal > 0
              ? ((effectiveServiceFee / effectiveSubtotal) * 100)
                    .toStringAsFixed(0)
              : '0';
          amountRow(
            modern ? 'Servicio ($servicePct%)' : 'SERVICIO ($servicePct%)',
            _formatMoney(effectiveServiceFee),
          );
        }
        if (effectiveTax > 0.005) {
          if (isElectronicCf) {
            amountRow('Total ITBIS', _formatMoney(effectiveTax));
          } else {
            final taxPct = effectiveSubtotal > 0
                ? ((effectiveTax / effectiveSubtotal) * 100).toStringAsFixed(0)
                : '18';
            amountRow('ITBIS ($taxPct%)', _formatMoney(effectiveTax));
          }
        }
      }
      if (effectiveDiscounts > 0) {
        amountRow(discountLabel, '-${_formatMoney(effectiveDiscounts)}');
      }
    }

    // Post-discount mode: el descuento se muestra como línea informativa
    // justo debajo de los impuestos (no sustractiva: el total ya lo incluye).
    if (canRecompute && isPostDiscountMode && effectiveDiscounts > 0) {
      amountRow(
        modern ? 'Descuento' : 'Descuento ',
        _formatMoney(effectiveDiscounts),
      );
    }

    // Fee de delivery propio: cargo exento, parte del total.
    if (effectiveTotals.deliveryFee > 0) {
      amountRow(
        modern ? 'Delivery' : 'DELIVERY',
        _formatMoney(effectiveTotals.deliveryFee),
      );
    }

    if (modern) {
      ModernInvoiceLayout.amountRule(gen);
      ModernInvoiceLayout.total(
        gen,
        'TOTAL',
        _formatMoney(effectiveTotal),
        narrow: narrow,
      );
    } else {
      gap();
      _thickSeparator(gen);
      gap();

      if (compact) gen.lineFeed(); // espacio (reducido) arriba del TOTAL
      beginBigText();
      gen.setBold(true);
      // A 58mm el 2x deja 16 columnas y "TOTAL:" + el monto no caben juntos
      // (se truncaba la etiqueta). Ancho simple + altura doble = 32 columnas.
      gen.setTextSize(width: narrow ? 1 : 2, height: 2);
      gen.textRow('TOTAL:', _formatMoney(effectiveTotal));
      gen.setTextSize();
      gen.setBold(false);
      endBigText();
      if (compact) gen.lineFeed(); // espacio (reducido) abajo del TOTAL
    }

    // PRD 6: equivalente USD debajo del TOTAL si toggle está activo.
    // En la factura NO mostramos la tasa (showRate=false): el cliente
    // pagó en DOP, basta con el equivalente USD como referencia. La
    // tasa sí sale en pre-cuenta para transparencia previa al pago.
    _renderUsdEquivalent(
      gen,
      effectiveTotal,
      usdSettings,
      showRate: false,
      leadingGap: !modern,
      modern: modern,
    );

    if (modern) {
      // Sin renglón en blanco antes de los pagos: el interlineado del modelo
      // ya los separa, y este bloque es el que el dueño puso de referencia
      // para el resto del ticket — si le sumamos aire, deja de serlo.
    } else {
      gap();
      _thickSeparator(gen);
      gap();
    }

    // Payments
    if (payments.isNotEmpty) {
      if (!modern) {
        gen.setBold(true);
        gen.text('PAGOS REALIZADOS:');
        gen.setBold(false);
      }

      double totalChange = 0;

      for (final p in payments) {
        final method = _getPaymentMethodName(p);
        if (modern) {
          // Los pagos comparten el bloque derecho con los totales: el ojo
          // sigue UNA columna de cifras de arriba a abajo del ticket.
          ModernInvoiceLayout.amountRow(
            gen,
            _titleCase(method),
            _formatMoney(p.amount),
          );
        } else {
          gen.textRow(method, _formatMoney(p.amount));
        }
        // Línea adicional cuando es transferencia y tenemos info del
        // banco destino — útil para que el cliente confirme y el
        // contador audite. Indentado 2 espacios para que se note como
        // sub-detalle del pago, no como otro pago.
        final BankAccount? bank;
        if (p.bankAccountId != null && bankAccountsByPaymentId != null) {
          bank = bankAccountsByPaymentId[p.id];
        } else {
          bank = null;
        }
        if (bank != null) {
          final tail = bank.accountTail;
          final holder = (bank.accountHolder ?? '').trim();
          final detail = holder.isEmpty
              ? '  ${bank.bankName} · ····$tail'
              : '  ${bank.bankName} · ····$tail · $holder';
          gen.text(detail);
        }
        totalChange += p.changeAmount;
      }

      if (totalChange > 0) {
        if (modern) {
          ModernInvoiceLayout.amountRow(
            gen,
            'Cambio',
            _formatMoney(totalChange),
            bold: true,
          );
        } else {
          gen.lineFeed();
          gen.setBold(true);
          gen.textRow('CAMBIO:', _formatMoney(totalChange));
          gen.setBold(false);
        }
      }
    }

    // ── SALDO DE LA MESA ──
    // Lo que el cliente quiere ver: abonó 10,000, consumió 1,000, le quedan
    // 9,000. Va después de los pagos porque es la consecuencia de haber
    // pagado con el saldo, no otro pago.
    if (tableDepositBalanceAfter != null) {
      if (modern) {
        ModernInvoiceLayout.amountRow(
          gen,
          'Saldo restante de la mesa',
          _formatMoney(tableDepositBalanceAfter),
          bold: true,
        );
      } else {
        gen.lineFeed();
        gen.setBold(true);
        gen.textRow('SALDO RESTANTE:', _formatMoney(tableDepositBalanceAfter));
        gen.setBold(false);
      }
    }

    // ============================================================
    // QR e-CF (DGII) — debajo de pagos
    // ============================================================
    // Si el e-CF fue aceptado por DGII tenemos public_url codificado en
    // qrBytes. Debajo del QR van Codigo de Seguridad y Fecha de Firma
    // Digital, formato exigido por DGII (ver imagen oficial Norma General).
    // Si está pending/sent/rejected, se muestra el mensaje de estado.
    // Para NCF físico (B0x), todo es no-op.
    if (qrBytes != null && qrBytes.isNotEmpty) {
      // En el moderno no lleva renglón de separación: el rasterizador ya deja
      // medio interlineado a cada lado del gráfico.
      if (!modern) gen.lineFeed();
      gen.appendRaw(
        qrBytes,
        plainPlaceholder: '[ Código QR de verificación DGII ]',
      );

      // Codigo de Seguridad + Fecha de Firma Digital, centrados, en negrita.
      // Solo si tenemos los datos (e-CF aceptado vía webhook).
      if ((ecfSecurityCode != null && ecfSecurityCode.isNotEmpty) ||
          ecfSignedAt != null) {
        gen.setAlignment(Alignment.center);
        gen.setBold(true);
        if (ecfSecurityCode != null && ecfSecurityCode.isNotEmpty) {
          gen.text('Código de Seguridad: $ecfSecurityCode');
        }
        if (ecfSignedAt != null) {
          final astSigned = AppTime.astFromInstant(ecfSignedAt);
          final signedDate =
              '${astSigned.day.toString().padLeft(2, '0')}-'
              '${astSigned.month.toString().padLeft(2, '0')}-'
              '${astSigned.year}';
          final signedTime =
              '${astSigned.hour.toString().padLeft(2, '0')}:'
              '${astSigned.minute.toString().padLeft(2, '0')}:'
              '${astSigned.second.toString().padLeft(2, '0')}';
          gen.text('Fecha de Firma Digital: $signedDate $signedTime');
        }
        gen.setBold(false);
        gen.setAlignment(Alignment.left);
      }
    } else if (ecfStatusMessage != null && ecfStatusMessage.isNotEmpty) {
      if (!modern) gen.lineFeed();
      gen.setAlignment(Alignment.center);
      gen.setBold(true);
      gen.text(ecfStatusMessage);
      gen.setBold(false);
      gen.setAlignment(Alignment.left);
    }

    // NOTA DE VENTA: la leyenda va ANTES del pie comercial y centrada. Es lo
    // que separa este papel de una factura a los ojos de un cliente o de una
    // inspección: sin ella, un ticket con el mismo layout que la factura pasa
    // por comprobante fiscal.
    if (salesNoteNumber != null && salesNoteNumber.isNotEmpty) {
      if (!modern) gen.lineFeed();
      gen.setAlignment(Alignment.center);
      gen.setBold(true);
      gen.text('DOCUMENTO SIN VALOR FISCAL');
      gen.setBold(false);
      gen.text('No válido para crédito fiscal');
      gen.text('Pendiente de emisión de la DGII');
      gen.setAlignment(Alignment.left);
    }

    // Footer: bloques en orden segun footerBlocks (o defaults canonicos
    // si null). El renderer skipea bloques sin contenido.
    if (!modern) gen.lineFeed(compact ? 1 : 2);
    // El pie es la última sección: conserva el interlineado del cuerpo.
    if (modern) ModernInvoiceLayout.closingSection(gen);
    _renderFooterBlocks(
      gen,
      blocks: footerBlocks ?? TicketBlocks.defaultFooter,
      footerMessage: footerMessage,
      // Sin gritar: el resto del ticket moderno tampoco está en mayúsculas.
      thankYouText: modern
          ? 'Gracias por su preferencia'
          : 'GRACIAS POR SU PREFERENCIA',
      // El moderno no separa sus bloques con renglones en blanco.
      separateBlocks: !modern,
    );
    if (modern) {
      // Devolver la métrica de fábrica ANTES del avance final: con el
      // interlineado apretado las líneas de avance miden menos y la cuchilla
      // llegaría a morder el pie del ticket.
      ModernInvoiceLayout.end(gen);
      gen.lineFeed(EscPosGenerator.safeCutFeedLines);
    } else {
      // Mismo motivo en el compacto: se restaura ANTES de avanzar, así los
      // renglones de avance vuelven a medir lo de fábrica y el margen de
      // corte no se encoge por haber apretado el cuerpo. Se conserva el
      // número de líneas de cada modelo para no cambiarles el consumo.
      if (compact) gen.resetLineSpacing();
      gen.lineFeed(compact ? 2 : 4);
    }
    gen.cut();
    // Drawer kick va DESPUÉS del corte para que el cajero saque el
    // recibo y la gaveta se abra simultáneamente. Si la impresora no
    // tiene gaveta, el comando se ignora a nivel hardware.
    if (openCashDrawer) {
      gen.openCashDrawer();
    }

    return PrintTicket(
      type: 'invoice',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
      // El modelo moderno solo se ve como se diseño si sale rasterizado:
      // la tipografia proporcional no existe en el modo texto de ESC/POS.
      // Los demas modelos siguen saliendo como texto, que es mas rapido.
      preferRaster: modern,
    );
  }

  /// `EFECTIVO` → `Efectivo`. Los nombres de método de pago llegan en
  /// mayúsculas desde `_getPaymentMethodName` (formato del ticket clásico);
  /// el modelo moderno no grita.
  static String _titleCase(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return trimmed;
    return trimmed
        .split(' ')
        .map(
          (w) => w.isEmpty
              ? w
              : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
        )
        .join(' ');
  }

  /// Encabezado de documento del modelo moderno: qué comprobante es, su
  /// número, y los metadatos de la orden agrupados en pocas líneas.
  ///
  /// Frente al modelo clásico cambia la PRESENTACIÓN, no el contenido: se
  /// imprimen exactamente los mismos campos fiscales (tipo de comprobante,
  /// NCF/e-NCF, cliente, razón social, RNC/cédula, dirección de entrega),
  /// solo que sin la columna de etiquetas en mayúsculas que a 64 columnas
  /// deja tres cuartos del renglón vacío.
  static void _renderModernDocumentBlock(
    EscPosGenerator gen, {
    required Order order,
    required String displayTitle,
    required String? fiscalNcf,
    required String? fiscalType,
    required bool isElectronicCf,
    required String? customerName,
    required String? customerLegalName,
    required String? customerTaxId,
    required String? deliveryAddress,
    required String tableName,
    required String? waiterName,
    required String dateStr,
    required String timeStr,
    String? salesNoteNumber,
  }) {
    // Sin renglones sueltos alrededor de la regla: el interlineado ya la
    // separa de sus dos vecinos exactamente lo mismo que separa dos líneas de
    // texto. Es lo que hace que TODO el ticket tenga un solo ritmo.
    ModernInvoiceLayout.rule(gen);

    final hasNcf = fiscalNcf != null && fiscalNcf.isNotEmpty;
    final isSalesNote = salesNoteNumber != null && salesNoteNumber.isNotEmpty;

    // NOTA DE VENTA: el documento se nombra a sí mismo y lleva su número. No
    // hay tipo DGII ni NCF que imprimir.
    if (isSalesNote) {
      ModernInvoiceLayout.emphasisCentered(
        gen,
        displayTitle.isEmpty ? 'Nota de venta' : displayTitle,
      );
      ModernInvoiceLayout.centered(gen, 'No. $salesNoteNumber');
      ModernInvoiceLayout.metaLine(gen, [
        'Orden ${shortOrderNumber(order.id)}',
        if (tableName.isNotEmpty) 'Mesa $tableName',
        if (waiterName != null && waiterName.trim().isNotEmpty)
          waiterName.trim(),
      ]);
      ModernInvoiceLayout.metaLine(gen, ['$dateStr $timeStr']);
      if (customerName != null && customerName != 'Cliente') {
        ModernInvoiceLayout.field(gen, 'Cliente', customerName);
      }
      if (deliveryAddress != null && deliveryAddress.trim().isNotEmpty) {
        ModernInvoiceLayout.field(gen, 'Dirección', deliveryAddress.trim());
      }
      return;
    }

    // El nombre del comprobante ES el título del documento fiscal (DGII
    // Norma General 01-2020). Solo cuando no hay comprobante cae al título
    // genérico que pasó el caller ("FACTURA").
    if (fiscalType != null) {
      ModernInvoiceLayout.emphasisCentered(gen, _getNcfTypeName(fiscalType));
    } else if (displayTitle.isNotEmpty) {
      ModernInvoiceLayout.emphasisCentered(gen, displayTitle);
    }
    if (hasNcf) {
      ModernInvoiceLayout.centered(
        gen,
        '${isElectronicCf ? 'e-NCF' : 'NCF'} $fiscalNcf',
      );
    }
    // "REIMPRESIÓN" / "COPIA" no puede perderse detrás del nombre del
    // comprobante: es lo que distingue el original de un duplicado.
    final isPlainInvoiceTitle =
        displayTitle.isEmpty || displayTitle.toUpperCase() == 'FACTURA';
    if (fiscalType != null && !isPlainInvoiceTitle) {
      ModernInvoiceLayout.emphasisCentered(gen, displayTitle);
    }

    ModernInvoiceLayout.metaLine(gen, [
      'Orden ${shortOrderNumber(order.id)}',
      if (tableName.isNotEmpty) 'Mesa $tableName',
      if (waiterName != null && waiterName.trim().isNotEmpty) waiterName.trim(),
    ]);
    ModernInvoiceLayout.metaLine(gen, ['$dateStr $timeStr']);

    if (customerName != null && customerName != 'Cliente') {
      ModernInvoiceLayout.field(gen, 'Cliente', customerName);
    }
    if (customerLegalName != null &&
        customerLegalName.isNotEmpty &&
        customerLegalName != customerName) {
      ModernInvoiceLayout.field(gen, 'Razón social', customerLegalName);
    }
    if (customerTaxId != null && customerTaxId.isNotEmpty) {
      ModernInvoiceLayout.field(gen, 'RNC/Cédula', customerTaxId);
    }
    if (deliveryAddress != null && deliveryAddress.trim().isNotEmpty) {
      ModernInvoiceLayout.field(gen, 'Dirección', deliveryAddress);
    }

    ModernInvoiceLayout.rule(gen);
  }

  static List<OrderItem> _buildPrintableItems(
    List<OrderItem> items, {
    required String receiptItemDisplayMode,
  }) {
    final normalizedMode = receiptItemDisplayMode.trim().toLowerCase();
    final normalizedItems = _consolidatePrintableItems(items);

    if (normalizedMode == 'separate') {
      return _separatePrintableItems(normalizedItems);
    }
    return normalizedItems;
  }

  static List<OrderItem> _consolidatePrintableItems(List<OrderItem> items) {
    final consolidatedByKey = <String, OrderItem>{};

    for (final item in items) {
      final modifiersKey = item.modifiers
          .map((m) => '${m.name}|${m.qty}|${m.price}')
          .join('~');
      final key =
          '${item.productId ?? ''}|${item.productName}|'
          '${item.sku ?? ''}|${item.unitPrice}|${item.isTakeout}|'
          '${item.status}|${item.notes ?? ''}|$modifiersKey';

      final existing = consolidatedByKey[key];
      if (existing == null) {
        consolidatedByKey[key] = item;
        continue;
      }

      consolidatedByKey[key] = existing.copyWith(
        quantity: existing.quantity + item.quantity,
        subtotal: existing.subtotal + item.subtotal,
        discounts: existing.discounts + item.discounts,
        tax: existing.tax + item.tax,
        total: existing.total + item.total,
        modifiers: _sumMatchingModifiers(existing.modifiers, item.modifiers),
        taxLines: _sumMatchingTaxLines(existing.taxLines, item.taxLines),
      );
    }

    return consolidatedByKey.values.toList(growable: false);
  }

  /// Cuando 2 items con el mismo set de modificadores se fusionan en la
  /// consolidacion, mantenemos los modificadores de uno solo (no sumamos
  /// `qty`). La fmla nueva de `catalogGrossAmount` (qty * (unit + mods))
  /// ya multiplica los modifiers por el qty consolidado del parent, asi
  /// que no hay que pre-amplificarlos aqui.
  static List<OrderItemModifier> _sumMatchingModifiers(
    List<OrderItemModifier> a,
    List<OrderItemModifier> b,
  ) {
    if (a.length != b.length) {
      return [...a, ...b];
    }
    return List<OrderItemModifier>.from(a);
  }

  /// Suma los `amount` de tax lines por `taxId` cuando se consolidan items
  /// duplicados. Necesario para que el desglose por item en la precuenta
  /// muestre el ITBIS/LEY acumulado de las N filas que se fusionaron en una.
  static List<OrderItemTaxLine> _sumMatchingTaxLines(
    List<OrderItemTaxLine> a,
    List<OrderItemTaxLine> b,
  ) {
    if (a.isEmpty) return List<OrderItemTaxLine>.from(b);
    if (b.isEmpty) return List<OrderItemTaxLine>.from(a);

    final byId = <String, OrderItemTaxLine>{};
    for (final line in [...a, ...b]) {
      final existing = byId[line.taxId];
      if (existing == null) {
        byId[line.taxId] = line;
      } else {
        byId[line.taxId] = OrderItemTaxLine(
          id: existing.id,
          orderItemId: existing.orderItemId,
          taxId: existing.taxId,
          taxName: existing.taxName,
          taxRate: existing.taxRate,
          amount: existing.amount + line.amount,
          createdAt: existing.createdAt,
        );
      }
    }
    return byId.values.toList(growable: false);
  }

  static List<OrderItem> _separatePrintableItems(List<OrderItem> items) {
    final separated = <OrderItem>[];

    for (final item in items) {
      final roundedQty = item.quantity.roundToDouble();
      final isWholeQuantity = (item.quantity - roundedQty).abs() < 0.001;

      if (!isWholeQuantity || roundedQty <= 1) {
        separated.add(item);
        continue;
      }

      final parts = roundedQty.toInt();
      final baseSubtotal = item.subtotal / parts;
      final baseDiscount = item.discounts / parts;
      final baseTax = item.tax / parts;
      final baseTotal = item.total / parts;

      double subtotalAccum = 0;
      double discountAccum = 0;
      double taxAccum = 0;
      double totalAccum = 0;

      for (var idx = 0; idx < parts; idx++) {
        final isLast = idx == parts - 1;
        final lineSubtotal = isLast
            ? item.subtotal - subtotalAccum
            : baseSubtotal;
        final lineDiscount = isLast
            ? item.discounts - discountAccum
            : baseDiscount;
        final lineTax = isLast ? item.tax - taxAccum : baseTax;
        final lineTotal = isLast ? item.total - totalAccum : baseTotal;

        separated.add(
          item.copyWith(
            quantity: 1,
            subtotal: lineSubtotal,
            discounts: lineDiscount,
            tax: lineTax,
            total: lineTotal,
          ),
        );

        subtotalAccum += lineSubtotal;
        discountAccum += lineDiscount;
        taxAccum += lineTax;
        totalAccum += lineTotal;
      }
    }

    return separated;
  }

  static String _formatQty(double qty) {
    if ((qty - qty.roundToDouble()).abs() < 0.001) {
      return qty.toStringAsFixed(0);
    }
    if ((qty * 10 - (qty * 10).roundToDouble()).abs() < 0.001) {
      return qty.toStringAsFixed(1);
    }
    return qty.toStringAsFixed(2);
  }

  /// Bloque del abono en la precuenta:
  ///
  ///   ABONO DISPONIBLE:       9,000.00
  ///   DIFERENCIA A PAGAR:       500.00
  ///
  /// o, si el abono cubre toda la cuenta:
  ///
  ///   ABONO DISPONIBLE:      10,000.00
  ///   A PAGAR:                    0.00
  ///   SALDO QUE QUEDA:        9,000.00
  static void _renderTableDepositCoverage(
    EscPosGenerator gen,
    TableDepositCoverage coverage, {
    required bool modern,
  }) {
    final toPayLabel = coverage.coversAll ? 'A pagar' : 'Diferencia a pagar';
    if (modern) {
      ModernInvoiceLayout.amountRow(
        gen,
        'Abono disponible',
        _formatMoney(coverage.available),
      );
      ModernInvoiceLayout.amountRow(
        gen,
        toPayLabel,
        _formatMoney(coverage.toPay),
        bold: true,
      );
      if (coverage.coversAll) {
        ModernInvoiceLayout.amountRow(
          gen,
          'Saldo que queda',
          _formatMoney(coverage.remaining),
        );
      }
      return;
    }

    gen.lineFeed();
    gen.textRow('ABONO DISPONIBLE:', _formatMoney(coverage.available));
    gen.setBold(true);
    gen.textRow('${toPayLabel.toUpperCase()}:', _formatMoney(coverage.toPay));
    gen.setBold(false);
    if (coverage.coversAll) {
      gen.textRow('SALDO QUE QUEDA:', _formatMoney(coverage.remaining));
    }
  }

  static String _getPaymentMethodName(Payment payment) {
    final explicitName = payment.paymentMethodName?.trim();
    if (explicitName != null && explicitName.isNotEmpty) {
      return explicitName.toUpperCase();
    }

    final explicitCode =
        payment.paymentMethodCode?.toLowerCase().trim() ??
        payment.paymentMethodId.toLowerCase().trim();
    // `table_deposit` va antes que 'cash'/'card': el código no los contiene,
    // pero dejarlo explícito evita que un rename futuro lo mande a 'OTRO'.
    if (explicitCode.contains('table_deposit')) return 'SALDO DE MESA';
    if (explicitCode.contains('cash')) return 'EFECTIVO';
    if (explicitCode.contains('card')) return 'TARJETA';
    if (explicitCode.contains('transfer')) return 'TRANSFERENCIA';
    return 'OTRO';
  }

  /// ============================================================
  /// FACTURA FISCAL
  /// ============================================================
  static PrintTicket generateFiscalInvoice({
    required Order order,
    required List<OrderItem> items,
    required FiscalDocument fiscalDoc,
    required Payment payment,
    required PaymentMethod paymentMethod,
    String? tableName,
    String? waiterName,
    required String businessName,
    String? businessAddress,
    String? businessPhone,
    required String businessRnc,
    String receiptItemDisplayMode = 'grouped',
    List<({String label, double amount})> taxBreakdown = const [],
    bool preferStoredOrderTotals = false,
    bool preferStoredItemTotals = false,

    /// Ancho del papel de la impresora destino (58 u 80). Viene de
    /// `printers.paper_width`. Default 80 = comportamiento histórico.
    int paperWidth = 80,
  }) {
    final gen = EscPosGenerator(paperWidth: paperWidth);
    final narrow = gen.paperWidth <= 58;

    gen.ticketHeader(
      businessName: businessName,
      address: businessAddress,
      phone: businessPhone,
      rnc: businessRnc,
    );

    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.setBold(true);
    gen.textCentered('FACTURA');
    gen.setBold(false);
    gen.setTextSize();
    gen.separator();

    gen.fiscalInfo(
      ncf: fiscalDoc.ncfNumber,
      ncfType: _getNcfTypeName(fiscalDoc.ncfType),
      customerName: fiscalDoc.customerName,
      customerRnc: fiscalDoc.customerRnc,
    );

    gen.orderInfo(
      orderNumber: shortOrderNumber(order.id),
      tableName: tableName ?? 'N/A',
      dateTime: fiscalDoc.issuedAt,
      waiterName: waiterName,
    );

    final printableItems = _buildPrintableItems(
      items,
      receiptItemDisplayMode: receiptItemDisplayMode,
    );
    // Totales desde items ORIGINALES para paridad al centavo con la pantalla.
    final effectiveTotals = _resolvePrintableTotals(
      order: order,
      items: items,
      preferStoredOrderTotals: preferStoredOrderTotals,
    );

    for (final item in printableItems) {
      gen.orderItem(
        name: item.productName,
        quantity: item.quantity,
        price: _resolvePrintableItemTotal(
          order,
          item,
          preferStoredItemTotals: preferStoredItemTotals,
        ),
        modifiers: item.modifiers.map((modifier) => modifier.name).toList(),
      );
      // Indicador para llevar (takeout)
      if (item.isTakeout) {
        gen.setBold(true);
        gen.text('  [PARA LLEVAR]');
        gen.setBold(false);
      }
    }

    // SUBTOTAL/TOTAL: usamos el summary directo, igual que la UI.
    // Ver comentario en generatePrecheck.
    final double displaySubtotal = effectiveTotals.subtotal;

    gen.separator();
    // Estructura: Subtotal → impuestos → Descuentos → TOTAL (matchea la UI).
    gen.textRow('Subtotal:', _formatMoney(displaySubtotal));

    // Tax breakdown — labels normales.
    if (taxBreakdown.isNotEmpty) {
      for (final entry in taxBreakdown) {
        if (entry.amount.abs() < 0.005) continue;
        gen.textRow(entry.label, _formatMoney(entry.amount));
      }
    } else {
      if (effectiveTotals.serviceFee > 0) {
        final servicePct = displaySubtotal > 0
            ? ((effectiveTotals.serviceFee / displaySubtotal) * 100)
                  .toStringAsFixed(0)
            : '0';
        gen.textRow(
          'Servicio ($servicePct%):',
          _formatMoney(effectiveTotals.serviceFee),
        );
      }
      if (effectiveTotals.tax > 0.005) {
        final taxPct = displaySubtotal > 0
            ? ((effectiveTotals.tax / displaySubtotal) * 100).toStringAsFixed(0)
            : '18';
        gen.textRow('ITBIS ($taxPct%):', _formatMoney(effectiveTotals.tax));
      }
    }

    if (effectiveTotals.discounts > 0) {
      gen.textRow('Descuentos:', '-${_formatMoney(effectiveTotals.discounts)}');
    }

    // Fee de delivery propio: cargo exento, parte del total.
    if (effectiveTotals.deliveryFee > 0) {
      gen.textRow('Delivery:', _formatMoney(effectiveTotals.deliveryFee));
    }

    final double displayTotal = effectiveTotals.total;

    gen.doubleSeparator();
    gen.setBold(true);
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.textRow('TOTAL:', _formatMoney(displayTotal));
    gen.setTextSize();
    gen.setBold(false);

    gen.paymentInfo(
      method: paymentMethod.name,
      amount: payment.amount,
      change: payment.changeAmount > 0 ? payment.changeAmount : null,
      reference: payment.reference,
    );

    gen.ticketFooter();
    gen.cut();

    return PrintTicket(
      type: 'fiscal_invoice',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  /// ============================================================
  /// CIERRE DE CAJA
  /// ============================================================
  static PrintTicket generateCashCloseTicket({
    required CashRegisterSession session,
    required Map<String, double> summary,
    required String businessName,
    String? cashierName,
  }) {
    final gen = EscPosGenerator(paperWidth: 80);

    gen.initialize();
    gen.lineFeed();
    gen.setTextSize(width: 2, height: 2);
    gen.setBold(true);
    gen.textCentered(businessName);
    gen.setBold(false);
    gen.setTextSize();
    gen.lineFeed();
    gen.doubleSeparator();

    gen.setTextSize(width: 2, height: 2);
    gen.setBold(true);
    gen.textCentered('CIERRE DE CAJA');
    gen.setBold(false);
    gen.setTextSize();
    gen.separator();

    gen.text('Sesión: ${session.id.substring(0, 8).toUpperCase()}');
    if (cashierName != null) gen.text('Cajero: $cashierName');
    gen.text('Apertura: ${_formatDateTime(session.openedAt)}');
    if (session.closedAt != null) {
      gen.text('Cierre: ${_formatDateTime(session.closedAt!)}');
    }
    gen.separator();

    gen.lineFeed();
    gen.setBold(true);
    gen.text('RESUMEN DE EFECTIVO:');
    gen.setBold(false);
    gen.lineFeed();

    gen.textRow('Monto inicial:', _formatMoney(summary['start_amount']!));
    gen.textRow('Ventas:', _formatMoney(summary['sales']!));
    gen.textRow('Depósitos:', _formatMoney(summary['deposits']!));
    gen.textRow('Gastos:', '-${_formatMoney(summary['expenses']!)}');
    gen.textRow('Retiros:', '-${_formatMoney(summary['withdrawals']!)}');

    gen.doubleSeparator();

    gen.setBold(true);
    gen.setTextSize(width: 2, height: 2);
    gen.textRow('ESPERADO:', _formatMoney(summary['expected_cash']!));
    gen.setTextSize();
    gen.setBold(false);

    if (session.endAmount != null) {
      gen.lineFeed();
      gen.textRow('Contado:', _formatMoney(session.endAmount!));

      final diff = session.endAmount! - summary['expected_cash']!;
      if (diff != 0) {
        gen.setBold(true);
        gen.textRow(
          'Diferencia:',
          '${diff > 0 ? '+' : ''}${_formatMoney(diff.abs())}',
        );
        gen.setBold(false);
      }
    }

    gen.lineFeed(3);
    gen.cut();

    return PrintTicket(
      type: 'cash_close',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  // ============================================================
  // UTILIDADES
  // ============================================================

  static String _getNcfTypeName(String code) {
    // Nombres oficiales segun DGII (Norma General 01-2020 y siguientes).
    // Se mantienen los aliases sin prefijo letra ('01', '32', etc.) por
    // compat con call sites que pasan solo el codigo numerico.
    switch (code) {
      case 'B01':
      case '01':
        return 'Crédito Fiscal';
      case 'B02':
      case '02':
        return 'Consumidor Final';
      case 'B14':
      case '14':
        return 'Régimen Especial';
      case 'B15':
      case '15':
        return 'Gubernamental';
      case 'E31':
      case '31':
        return 'Factura de Crédito Fiscal Electrónica';
      case 'E32':
      case '32':
        return 'Factura de Consumo Electrónica';
      case 'E33':
      case '33':
        return 'Nota de Débito Electrónica';
      case 'E34':
      case '34':
        return 'Nota de Crédito Electrónica';
      case 'E44':
      case '44':
        return 'Factura de Régimen Especial Electrónica';
      case 'E45':
      case '45':
        return 'Factura Gubernamental Electrónica';
      default:
        return code;
    }
  }

  /// Sprint Caja Pro — Recibo de movimiento manual de caja
  /// (ingreso, retiro o gasto). Se imprime al confirmar el movimiento
  /// para que el cajero entregue copia física a quien recibe/firma.
  static PrintTicket generateCashMovementReceipt({
    required String businessName,
    required String movementType, // 'deposit' | 'withdrawal' | 'expense'
    required double amount,
    required String reasonLabel,
    String? description,
    String? cashierName,
    String? approvedByName,
    String? sessionId,
    DateTime? when,

    /// Moneda base del negocio. Default DOP preserva el formato `RD$` legacy.
    BusinessCurrency? currency,

    /// Ancho del papel de la impresora destino (58 u 80). Viene de
    /// `printers.paper_width`. Default 80 = comportamiento histórico.
    int paperWidth = 80,

    /// Reimpresión desde el historial de movimientos. Estampa la marca
    /// bajo el título para que no se confunda con el volante original
    /// (el papel es idéntico y los dos se firman).
    bool isReprint = false,
  }) {
    _currency = currency ?? BusinessCurrency.fallbackDop;
    final gen = EscPosGenerator(paperWidth: paperWidth);
    // 58mm = 32 columnas: lo que iba en doble ancho (nombre, título, MONTO)
    // pasa a ancho simple con altura doble. Ver `generateInvoice`.
    final narrow = gen.paperWidth <= 58;
    gen.initialize();

    gen.lineFeed();
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.setBold(true);
    gen.textCentered(businessName);
    gen.setBold(false);
    gen.setTextSize();
    gen.lineFeed();
    gen.doubleSeparator();

    final (title, prefix) = switch (movementType) {
      'deposit' => ('INGRESO A CAJA', '+ '),
      'withdrawal' => ('RETIRO DE CAJA', '- '),
      'expense' => ('GASTO DE CAJA', '- '),
      _ => ('MOVIMIENTO', ''),
    };

    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.setBold(true);
    gen.textCentered(title);
    gen.setBold(false);
    gen.setTextSize();
    if (isReprint) {
      gen.setBold(true);
      gen.textCentered('** REIMPRESIÓN **');
      gen.setBold(false);
    }
    gen.separator();

    final now = when ?? DateTime.now();
    gen.text('Fecha: ${_formatDate(now)}');
    gen.text('Hora:  ${_formatTime(now)}');
    if (sessionId != null && sessionId.isNotEmpty) {
      gen.text('Sesión: ${sessionId.substring(0, 8).toUpperCase()}');
    }
    // Texto libre (razón, nota, nombres): en 58mm se envuelve por palabras
    // en vez de dejar que el firmware lo parta a mitad de palabra.
    void freeText(String value) {
      if (narrow) {
        _writeWrappedLine(gen, value, gen.maxChars);
      } else {
        gen.text(value);
      }
    }

    if (cashierName != null && cashierName.isNotEmpty) {
      freeText('Cajero: ${cashierName.toUpperCase()}');
    }
    if (approvedByName != null && approvedByName.isNotEmpty) {
      freeText('Autorizado por: ${approvedByName.toUpperCase()}');
    }
    gen.separator();

    gen.setBold(true);
    gen.text('RAZÓN:');
    gen.setBold(false);
    freeText(reasonLabel);
    if (description != null && description.isNotEmpty) {
      gen.lineFeed();
      gen.setBold(true);
      gen.text('Nota:');
      gen.setBold(false);
      freeText(description);
    }
    gen.doubleSeparator();

    gen.setBold(true);
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.textRow('MONTO:', '$prefix ${_formatMoney(amount)}');
    gen.setTextSize();
    gen.setBold(false);
    gen.lineFeed();

    // Espacio real para firmar. Antes la raya salía pegada al monto y no
    // quedaba papel donde apoyar la mano: el volante se firmaba encima del
    // texto. Estos renglones en blanco son el "aire" del volante.
    gen.lineFeed(4);

    // Raya de firma al ancho del papel (30 chars en 80mm; en 58mm se
    // recorta a las 32 columnas disponibles).
    gen.text('_' * (narrow ? gen.maxChars : 30));
    gen.textCentered('Firma');
    gen.lineFeed(2);

    gen.textCentered(_formatDateTime(now));
    gen.lineFeed();
    gen.cut();

    return PrintTicket(
      type: 'cash_movement',
      escPosCommands: gen.getCommands(),
      rawText: gen.getPlainText(),
    );
  }

  /// Formatear fecha (solo día/mes/año)
  static String _formatDate(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    return '${ast.day.toString().padLeft(2, '0')}/${ast.month.toString().padLeft(2, '0')}/${ast.year}';
  }

  /// Formatear hora (solo hora:minuto:segundo)
  static String _formatTime(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    return '${ast.hour.toString().padLeft(2, '0')}:${ast.minute.toString().padLeft(2, '0')}:${ast.second.toString().padLeft(2, '0')}';
  }

  /// Formatear fecha y hora completa (para otros usos)
  static String _formatDateTime(DateTime dt) {
    final ast = AppTime.astFromInstant(dt);
    return '${_formatDate(ast)} ${ast.hour.toString().padLeft(2, '0')}:${ast.minute.toString().padLeft(2, '0')}';
  }

  /// Regex compartido para extraer el porcentaje de una label tipo
  /// "ITBIS (18%)" / "Propina Ley (10%)" / "ITBIS (16.5%)". Si la label
  /// no encaja, el caller cae al path heurístico legacy.
  static final RegExp _invoiceRateRegex = RegExp(r'\((\d+(?:[.,]\d+)?)\s*%\)');

  static double? _parseInvoiceRatePercent(String label) {
    final match = _invoiceRateRegex.firstMatch(label);
    if (match == null) return null;
    final raw = match.group(1)?.replaceAll(',', '.') ?? '';
    return double.tryParse(raw);
  }

  /// Formatear dinero con comas como separador de miles y punto para decimales
  /// Formatea un monto con la moneda activa del negocio: símbolo, decimales
  /// y agrupación de miles según [_currency]. (Antes asumía siempre `RD$` y 2
  /// decimales; el símbolo se prefijaba en cada call site — ahora va aquí.)
  static String _formatMoney(double amount) {
    return _currency.formatAmount(amount);
  }

  /// Separador delgado (líneas simples). El largo sale del ancho real del
  /// papel (48 a 80mm, 32 a 58mm) — antes era 48 fijo y en 58mm se doblaba
  /// a una segunda línea.
  static void _thinSeparator(EscPosGenerator gen) {
    gen.textCentered('-' * gen.maxChars);
  }

  /// Separador grueso (líneas dobles)
  static void _thickSeparator(EscPosGenerator gen) {
    gen.textCentered('=' * gen.maxChars);
  }

  /// PRD 6 — Renderiza el equivalente USD debajo del TOTAL.
  ///
  /// Aparece SOLO si `usdSettings.isUsable` (toggle activo + tasa > 0).
  /// Salida (ejemplo):
  /// ```
  /// ≈ US$ 89.26
  /// Tasa: RD$ 60.5000
  /// ```
  ///
  /// PRD §6.2/§6.3: posición debajo del total, tipografía menor, sin
  /// negrita. El símbolo respeta `usd_symbol_position` (before/after).
  static void _renderUsdEquivalent(
    EscPosGenerator gen,
    double dopTotal,
    UsdDisplaySettings? usdSettings, {
    bool showRate = true,

    /// Renglón en blanco por encima. El modelo moderno lo apaga: su
    /// interlineado ya separa los renglones, y encima de eso el bloque del
    /// TOTAL quedaba con el doble de aire que el resto del ticket.
    bool leadingGap = true,

    /// Modelo moderno: va en el bloque de montos de la derecha, como el resto
    /// de los totales, y SIN negrita (PRD §6.3). A todo el ancho y en negrita
    /// se veía desalineado y competía con el TOTAL.
    bool modern = false,
  }) {
    // Blindaje: cualquier error (formato de número, símbolo raro, etc.)
    // se silencia. PRD 6 es DISPLAY-ONLY — nunca debe romper la
    // impresión del ticket fiscal/precuenta.
    try {
      if (usdSettings == null || !usdSettings.isUsable) return;
      final rate = usdSettings.rate;
      if (rate == null) return;
      if (!dopTotal.isFinite) return;

      final equivalent = calculateUsdEquivalent(
        dopTotal: Decimal.parse(dopTotal.toStringAsFixed(2)),
        usdRate: rate,
      );
      if (equivalent == null) return;

      final sym = usdSettings.symbol;
      final equivFormatted = equivalent.toStringAsFixed(2);
      final equivLabel = usdSettings.symbolPosition == 'after'
          ? '$equivFormatted $sym'
          : '$sym $equivFormatted';

      // Nota: usamos `~` (ASCII 0x7E) en lugar de `≈` (U+2248). El char
      // unicode `≈` no está en Latin-1 y `Latin1Codec.encode` lanza
      // excepción con cualquier codepoint > 0xFF (`allowInvalid: true`
      // solo aplica al decoder), lo que tumbaba todo el bloque USD.
      if (modern) {
        ModernInvoiceLayout.amountRow(gen, 'Total USD', '~ $equivLabel');
      } else {
        if (leadingGap) gen.lineFeed();
        gen.setBold(true);
        gen.textRow('Total USD:', '~ $equivLabel');
        gen.setBold(false);
      }
      if (showRate) {
        gen.textRow('Tasa:', '${_currency.symbol} ${rate.toStringAsFixed(4)}');
      }
    } catch (_) {
      // Silencioso: el ticket sigue saliendo sin el bloque USD.
    }
  }

  /// Itera la lista [blocks] en orden y renderiza solo los enabled cuyo
  /// valor asociado no sea null/vacio. Usado por factura y pre-cuenta
  /// (mismos bloques disponibles, mismo orden).
  ///
  /// Skip silencioso cuando un bloque enabled no tiene contenido (e.g.
  /// `email` enabled pero el negocio no configuro email): NO imprime
  /// nada en su lugar para no dejar lineas en blanco.
  static void _renderHeaderBlocks(
    EscPosGenerator gen, {
    required List<TicketBlock> blocks,
    List<int>? logoBytes,
    String? businessName,
    String? slogan,
    String? legalName,
    String? branchName,
    String? address,
    String? phone,
    String? email,
    String? rnc,

    /// Envuelve por palabras las líneas que exceden el ancho de papel en vez
    /// de dejar que el firmware las corte a la mitad. Se activa en 58mm,
    /// donde nombre/dirección casi siempre pasan de 32 chars. En 80mm queda
    /// en false para no alterar tickets que hoy salen bien.
    bool wrapLongLines = false,

    /// Modelo `modern`: el nombre del negocio sale en doble tamaño con doble
    /// golpe (única línea grande del encabezado) y SIN pasarlo a mayúsculas
    /// — se imprime tal como el dueño lo escribió. El resto de los bloques
    /// van igual que siempre. La lista de bloques y su orden se respetan sin
    /// cambios, así que la configuración del negocio sigue mandando.
    bool modern = false,
  }) {
    // A doble ancho el papel da la mitad de columnas, así que a 58mm el
    // nombre del negocio se queda en ancho simple (igual que el TOTAL).
    final narrow = gen.paperWidth <= 58;

    void centered(String value) {
      if (wrapLongLines) {
        gen.textCenteredWrapped(value);
      } else {
        gen.textCentered(value);
      }
    }

    for (final block in blocks) {
      if (!block.enabled) continue;
      switch (block.key) {
        case 'logo':
          if (logoBytes != null && logoBytes.isNotEmpty) {
            gen.appendRaw(logoBytes, plainPlaceholder: '[ logo ]');
            // En el moderno no lleva nada: el rasterizador ya le pone medio
            // interlineado a cada lado de la imagen, el mismo que separa dos
            // líneas de texto.
            if (!modern) gen.lineFeed();
          }
          break;
        case 'business_name':
          if (businessName != null && businessName.isNotEmpty) {
            if (modern) {
              ModernInvoiceLayout.businessName(
                gen,
                businessName,
                narrow: narrow,
              );
            } else {
              gen.setBold(true);
              centered(businessName.toUpperCase());
              gen.setBold(false);
            }
          }
          break;
        case 'slogan':
          if (slogan != null && slogan.isNotEmpty) {
            centered(slogan);
          }
          break;
        case 'legal_name':
          if (legalName != null &&
              legalName.isNotEmpty &&
              legalName != businessName) {
            centered(legalName);
          }
          break;
        case 'branch_name':
          if (branchName != null && branchName.isNotEmpty) {
            centered('Sucursal: $branchName');
          }
          break;
        case 'address':
          if (address != null && address.isNotEmpty) {
            centered(address);
          }
          break;
        case 'phone':
          if (phone != null && phone.isNotEmpty) {
            centered('Tel: $phone');
          }
          break;
        case 'email':
          if (email != null && email.isNotEmpty) {
            centered(email);
          }
          break;
        case 'rnc':
          if (rnc != null && rnc.isNotEmpty) {
            centered('RNC: $rnc');
          }
          break;
        // Keys desconocidas: skip. Defensivo para que clientes con
        // listas de bloques de versiones futuras no rompan el ticket.
        default:
          break;
      }
    }
  }

  /// Idem para el footer. Renderiza linefeed entre bloques visibles para
  /// que queden separados visualmente.
  static void _renderFooterBlocks(
    EscPosGenerator gen, {
    required List<TicketBlock> blocks,
    String? footerMessage,
    String thankYouText = 'GRACIAS POR SU PREFERENCIA',

    /// Renglón en blanco entre bloques visibles. El modelo moderno lo apaga:
    /// su interlineado ya separa los renglones y un blanco encima le daría al
    /// pie el doble de aire que al resto del ticket.
    bool separateBlocks = true,
  }) {
    var first = true;
    for (final block in blocks) {
      if (!block.enabled) continue;
      String? text;
      switch (block.key) {
        case 'footer_message':
          text = (footerMessage != null && footerMessage.trim().isNotEmpty)
              ? footerMessage.trim()
              : null;
          break;
        case 'thank_you':
          text = thankYouText;
          break;
        default:
          text = null;
      }
      if (text == null) continue;
      if (!first && separateBlocks) gen.lineFeed();
      gen.textCentered(text);
      first = false;
    }
  }
}

class _PrintableReceiptTotals {
  final double subtotal;
  final double discounts;
  final double serviceFee;
  final double tax;
  final double total;

  /// Fee de delivery propio: cargo EXENTO ya incluido en [total].
  final double deliveryFee;

  /// Reimpresión de un documento cuyas partes no suman su total (NCF del
  /// motor viejo, que guardó lo cobrado como total). Se imprime con sus
  /// importes guardados, sin recomputar subtotal/impuestos desde el TOTAL:
  /// esa recomputación inventaría cifras que el documento no tiene.
  final bool storedPartsMismatch;

  const _PrintableReceiptTotals({
    required this.subtotal,
    required this.discounts,
    required this.serviceFee,
    required this.tax,
    required this.total,
    this.deliveryFee = 0,
    this.storedPartsMismatch = false,
  });
}

/// Resultado de [PrintTicketService._resolveRecomputeContext]: criterio
/// compartido por la línea por ítem y el bloque de totales para recomputar
/// el SUBTOTAL/impuestos del ticket de forma consistente.
class _RecomputeContext {
  /// Descuento como nota informativa (no sustractiva) bajo los impuestos.
  final bool isPostDiscountMode;

  /// Tasa por línea del breakdown (paralelo a `taxBreakdown`); `null` si la
  /// label no era parseable.
  final List<double?> lineRates;

  /// Suma de tasas declaradas (ej. 0.28 = 10% Ley + 18% ITBIS).
  final double declaredRate;

  /// `true` solo si todas las tasas son conocidas, uniformes y > 0; habilita
  /// la recomputación inversa desde el TOTAL.
  final bool canRecompute;

  const _RecomputeContext({
    required this.isPostDiscountMode,
    required this.lineRates,
    required this.declaredRate,
    required this.canRecompute,
  });
}

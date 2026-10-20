import '../models/sales_models.dart';
import 'order_pricing_utils.dart';

/// Importes del documento emitido, independientes del saldo actual del check.
/// Las notas guardan `tax`/`discount`; los NCF, `itbis_amount` y (en algunos
/// servidores) dejan `discount` en su cero por defecto aunque la venta tuvo
/// ofertas.
///
/// [items] son las líneas del documento (su scope). Solo se usan para el
/// descuento: un NCF con `discount` = 0 (o sin la columna) toma el descuento
/// que REGISTRAN sus líneas. Nunca se deduce de la diferencia entre las
/// partes y el total: esa diferencia también la produce un abono, un pago de
/// más guardado como total (NCF del motor viejo) o un prorrateo, y
/// presentarla como «Descuento» imprimía un descuento que la venta no tuvo.
Order issuedReceiptOrder(
  Order source,
  Map<String, dynamic> document, {
  Iterable<OrderItem>? items,
}) {
  double amount(String key, {String? alternative, bool required = false}) {
    final raw = document[key] ?? document[alternative];
    final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
    if ((required && value == null) ||
        (value != null && (!value.isFinite || value < 0))) {
      throw StateError(
        'El comprobante emitido tiene importes incompletos. '
        'Recarga el historial antes de reimprimir.',
      );
    }
    return value ?? 0;
  }

  final subtotal = amount('subtotal', required: true);
  final tax = amount('itbis_amount', alternative: 'tax', required: true);
  final service = amount('service_fee');
  final delivery = amount('delivery_fee');
  final total = amount('total', required: true);
  final hasDiscount =
      document['discounts'] != null || document['discount'] != null;
  final storedDiscount = hasDiscount
      ? amount('discounts', alternative: 'discount')
      : null;
  final isFiscalDocument =
      (document['ncf_number']?.toString().trim().isNotEmpty ?? false) ||
      (document['ncf_type']?.toString().trim().isNotEmpty ?? false);
  // Las notas de venta y los descuentos fiscales explícitos se respetan tal
  // cual. Solo el cero por defecto de un NCF (o la columna ausente) cede ante
  // lo que registran las líneas del documento.
  final double discount;
  if (storedDiscount != null && (!isFiscalDocument || storedDiscount > 0)) {
    discount = storedDiscount;
  } else {
    discount = _recordedItemsDiscount(
      items,
      documentGap: subtotal + tax + service + delivery - total,
    );
  }
  return source.copyWith(
    subtotal: subtotal,
    tax: tax,
    serviceFee: service,
    deliveryFee: delivery,
    discounts: double.parse(discount.toStringAsFixed(2)),
    total: total,
  );
}

/// Descuento que registran las líneas activas del documento; 0 si ninguna lo
/// tiene o no se conocen las líneas. Si coincide con la diferencia entre las
/// partes y el total del documento (dentro del redondeo por línea), se usa
/// esa diferencia para que el papel cuadre al centavo con lo emitido.
double _recordedItemsDiscount(
  Iterable<OrderItem>? items, {
  required double documentGap,
}) {
  if (items == null) return 0;
  final rows = items.where((i) => i.status != 'void').toList();
  final recorded = rows.fold<double>(
    0,
    (sum, i) => sum + (i.discounts.isFinite ? i.discounts : 0),
  );
  if (recorded <= 0.005) return 0;
  final tolerance = _issuedRowsTolerance(rows.length);
  if ((documentGap - recorded).abs() <= tolerance) return documentGap;
  return recorded;
}

/// Los componentes de filas históricas pueden estar redondeados por línea.
double _issuedRowsTolerance(int rowCount) => 0.02 + rowCount * 0.005;

/// Diferencia entre la suma de las partes del documento (subtotal +
/// impuestos + servicio + delivery − descuento) y su total guardado. Cero si
/// cuadra. Un documento emitido que no cuadra se reimprime igual, tal cual
/// (ver `PrintTicketService._resolvePrintableTotals`): esto solo sirve para
/// registrarlo.
double issuedReceiptPartsGap(Order document) =>
    document.subtotal +
    document.tax +
    document.serviceFee +
    document.deliveryFee -
    document.discounts -
    document.total;

/// Una lista no vacía no acredita un comprobante completo. Contrastar los
/// componentes almacenados de cada línea con los importes emitidos permite
/// detectar detalle parcial, cantidades alteradas y descuentos desaparecidos.
///
/// NO compara el total del documento con sus partes: que el documento emitido
/// no cuadre consigo mismo (NCF del motor viejo con lo cobrado como total) no
/// dice nada de sus productos, y bloquear por eso dejaba sin copia legal al
/// cliente. Esa diferencia solo se registra ([issuedReceiptPartsGap]).
void validateIssuedReceiptItems(Order document, Iterable<OrderItem> items) {
  final rows = items.where((i) => i.status != 'void').toList();
  final subtotal = rows.fold<double>(0, (s, i) => s + i.subtotal);
  final tax = rows.fold<double>(0, (s, i) => s + i.tax);
  final discount = rows.fold<double>(0, (s, i) => s + i.discounts);
  final tolerance = _issuedRowsTolerance(rows.length);
  if (rows.isEmpty ||
      rows.any(
        (i) =>
            i.quantity <= 0 ||
            !i.quantity.isFinite ||
            [
              i.unitPrice,
              i.subtotal,
              i.tax,
              i.discounts,
              i.total,
            ].any((v) => !v.isFinite),
      ) ||
      rows.map((i) => i.id).toSet().length != rows.length ||
      (subtotal - document.subtotal).abs() > tolerance ||
      (tax - document.tax - document.serviceFee).abs() > tolerance ||
      (discount - document.discounts).abs() > tolerance) {
    throw StateError(
      'El detalle está incompleto o no coincide con el comprobante emitido. '
      'No se imprimió: revisa los productos originales antes de reimprimir.',
    );
  }
}

/// Conservar las tasas de la venta solo si sus snapshots cuadran con el
/// documento. Las tasas actuales del negocio no reconstruyen una factura vieja.
List<({String label, double amount})> issuedReceiptTaxBreakdown(
  Order document,
  Iterable<OrderItem> items,
) {
  final snapshot = buildBreakdownFromTaxLines(items);
  if (snapshot != null &&
      (snapshot.fold<double>(0, (sum, line) => sum + line.amount) -
                  document.tax -
                  document.serviceFee)
              .abs() <=
          0.02) {
    return snapshot;
  }
  return [
    if (document.tax > 0.005) (label: 'ITBIS', amount: document.tax),
    if (document.serviceFee > 0.005)
      (label: 'Servicio', amount: document.serviceFee),
  ];
}

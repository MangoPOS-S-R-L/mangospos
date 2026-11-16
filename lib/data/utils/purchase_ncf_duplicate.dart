// Un comprobante fiscal (NCF / e-CF) de un proveedor se registra UNA sola
// vez: mismo proveedor + mismo NCF = la misma factura, diga lo que diga el
// número de factura. Regla del dueño, 2026-11-06.
//
// Sin NCF no hay nada que comparar: muchas compras informales llevan la fecha
// como número de factura y varias por día al mismo proveedor son legítimas.
//
// Espejo exacto del índice `uq_purchase_orders_supplier_ncf`
// (20261106_0001): la app avisa ANTES de guardar diciendo cuál compra ya lo
// tiene, y el índice cubre la carrera entre dos equipos. Si una de las dos
// reglas cambia, la otra tiene que cambiar igual.

/// Nombre del índice que hace cumplir la regla en la base.
const String purchaseNcfUniqueIndex = 'uq_purchase_orders_supplier_ncf';

/// Clave con la que se compara el NCF: sin espacios a los lados y en
/// mayúsculas, igual que `upper(btrim(ncf))` en el índice.
String purchaseNcfKey(Object? value) =>
    (value ?? '').toString().trim().toUpperCase();

/// La compra viva que ya tiene ese NCF del proveedor, o null si se puede
/// registrar.
///
/// [candidates] son filas de `purchase_orders` del mismo proveedor (traen
/// `id`, `order_number`, `invoice_number`, `ncf`, `status`, `created_at` y
/// `idempotency_key`). No cuentan:
///   - las canceladas (anular libera el comprobante),
///   - [excludeOrderId]: la misma compra que se está corrigiendo,
///   - la que creó [idempotencyKey]: es el reintento del mismo registro, y el
///     servidor la devuelve en vez de crear otra.
Map<String, dynamic>? findDuplicatePurchaseNcf(
  Iterable<Map<String, dynamic>> candidates, {
  required String? ncf,
  String? excludeOrderId,
  String? idempotencyKey,
}) {
  final ncfKey = purchaseNcfKey(ncf);
  if (ncfKey.isEmpty) return null;
  final key = (idempotencyKey ?? '').trim();
  for (final row in candidates) {
    if (row['status']?.toString() == 'cancelled') continue;
    if (excludeOrderId != null && row['id']?.toString() == excludeOrderId) {
      continue;
    }
    if (key.isNotEmpty && row['idempotency_key']?.toString() == key) continue;
    if (purchaseNcfKey(row['ncf']) != ncfKey) continue;
    return row;
  }
  return null;
}

/// El aviso para quien registra: qué compra ya tiene el comprobante, para que
/// la busque en vez de cargarla otra vez.
String duplicatePurchaseNcfMessage({
  required String ncf,
  Map<String, dynamic>? existing,
}) {
  final number = existing?['order_number']?.toString().trim() ?? '';
  final invoice = existing?['invoice_number']?.toString().trim() ?? '';
  final created = DateTime.tryParse(existing?['created_at']?.toString() ?? '');
  final when = created == null
      ? ''
      : ' del ${_two(created.toLocal().day)}/${_two(created.toLocal().month)}/'
            '${created.toLocal().year}';
  final where = number.isEmpty
      ? 'en otra compra'
      : 'en la compra $number$when'
            '${invoice.isEmpty ? '' : ' (factura $invoice)'}';
  return 'El comprobante ${purchaseNcfKey(ncf)} de este proveedor ya está '
      'registrado $where. Búscala en el listado de compras; si está mal, '
      'corrígela o anúlala antes de registrarla otra vez.';
}

String _two(int v) => v.toString().padLeft(2, '0');

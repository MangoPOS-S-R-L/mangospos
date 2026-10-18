/// Llave de idempotencia del papel de caja (factura o precuenta) para cuando
/// la impresión directa falla y escala a la cola del servidor. Null sin orden.
///
/// La precuenta lleva además [tapId], uno por toque: una segunda precuenta con
/// otro total que pasaba por la cola chocaba con la primera («ya encolada») y
/// salía la VIEJA (17-oct). Los reintentos internos de un mismo toque reciben
/// la misma llave, así que siguen sin duplicar. La factura no lo lleva:
/// reintentarla tras una impresión incierta no debe sacar dos facturas.
///
/// La subcuenta y el toque van EN MEDIO a propósito: los diagnósticos
/// (scripts/DIAGNOSTICO_cola_atascada_mesa.sql) leen la primera uuid como la
/// orden y la última como la impresora.
String? cashierPrintIdempotencyKey({
  required String type,
  required String? orderId,
  required String? checkId,
  required String printerId,
  required int tapId,
}) {
  if (orderId == null || orderId.isEmpty) return null;
  return 'print-$type-$orderId'
      '${checkId == null ? '' : '-$checkId'}'
      '${type == 'precheck' ? '-t$tapId' : ''}'
      '-$printerId';
}

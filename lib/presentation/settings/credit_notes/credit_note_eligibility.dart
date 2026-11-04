// Qué factura puede recibir una nota de crédito desde Gestión de Notas de
// Crédito. Espejo de las reglas de `fn_issue_credit_note`
// (20261104_0002): se revisa ANTES de anular la venta, porque una vez
// anulada ya no hay vuelta atrás y el servidor solo diría "no aplica".

/// Null si la factura [doc] (fila de `findFiscalDocumentForCreditNote`)
/// puede anularse con nota de crédito; si no, el motivo para el usuario.
String? creditNoteBlockReason(Map<String, dynamic> doc) {
  final type = doc['ncf_type']?.toString().trim().toUpperCase() ?? '';
  final ncf = doc['ncf_number']?.toString() ?? '';
  // Decisión del dueño (04-nov): solo crédito fiscal lleva nota.
  if (type != 'B01' && type != 'E31') {
    return '$ncf no es de crédito fiscal: solo las facturas B01 y E31 llevan '
        'nota de crédito. Para anularla usa Anular en el Historial de ventas.';
  }
  if (doc['status']?.toString() != 'active') {
    return '$ncf ya está anulada. Si le falta la nota de crédito, aparece en '
        'Pendientes.';
  }
  if (doc['is_electronic'] == true) {
    if (doc['ecf_status']?.toString() == 'rejected') {
      return 'La DGII rechazó $ncf: para ella no existe y no lleva nota.';
    }
    final sent = doc['alanube_document_id']?.toString() ?? '';
    if (sent.isEmpty) {
      return '$ncf todavía no llegó a la DGII. Espera a que se envíe para '
          'emitirle la nota de crédito.';
    }
  }
  final paymentId = doc['payment_id']?.toString() ?? '';
  if (paymentId.isEmpty || doc['payment_completed'] != true) {
    return 'No se encontró el cobro de $ncf: no se puede anular desde aquí.';
  }
  return null;
}

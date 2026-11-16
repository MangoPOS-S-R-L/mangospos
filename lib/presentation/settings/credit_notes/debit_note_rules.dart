// Nota de débito (E33 electrónica / B03 papel) — reglas del lado de la app.
//
// La regla de verdad vive en el servidor (fn_issue_debit_note, 20261116_0003);
// esto la repite para avisar ANTES de escribir el cargo, y arma los totales
// que el cajero ve mientras escribe. Si cambian allá, cambian aquí.
//
// Decisiones del dueño (16-nov-2026): se le puede hacer a cualquier
// comprobante de venta (E31/E32/E44/E45 aceptado o B01/B02/B14/B15/B16), es
// SOLO el documento (el cargo queda a crédito y se cobra aparte) y una
// factura puede tener varias.

/// Comprobantes de venta a los que se les puede hacer nota de débito.
const Set<String> debitNoteTargetTypes = {
  'E31', 'E32', 'E44', 'E45',
  'B01', 'B02', 'B14', 'B15', 'B16',
};

/// Tasas que acepta una línea: 18 % de ITBIS o exenta (0).
const List<int> debitNoteRates = [18, 0];

/// Motivo por el que [doc] (fila de fiscal_documents) NO admite nota de débito,
/// o null si se puede. Mismo orden que el servidor.
String? debitNoteBlockReason(Map<String, dynamic> doc) {
  final type = doc['ncf_type']?.toString().toUpperCase() ?? '';
  final ncf = doc['ncf_number']?.toString().trim() ?? '';
  if (ncf.isEmpty) return 'El comprobante no tiene NCF.';
  if (const {'E33', 'E34', 'B03', 'B04'}.contains(type)) {
    return 'Es una nota: la nota de débito se hace sobre la factura original.';
  }
  if (!debitNoteTargetTypes.contains(type)) {
    return 'El $type no es un comprobante de venta: no lleva nota de débito.';
  }
  if ((doc['status']?.toString() ?? 'active') != 'active') {
    return 'La factura está anulada.';
  }
  if (doc['is_electronic'] == true &&
      ((doc['alanube_document_id']?.toString() ?? '').isEmpty ||
          doc['ecf_status']?.toString() != 'accepted')) {
    return 'La DGII todavía no aceptó esta factura: la nota de débito tiene '
        'que referenciar un e-CF aceptado.';
  }
  return null;
}

/// Una línea del cargo: concepto y monto SIN ITBIS.
class DebitNoteLine {
  const DebitNoteLine({
    required this.concept,
    required this.amount,
    this.itbisRate = 18,
  });

  final String concept;

  /// Base, sin ITBIS.
  final double amount;

  /// 18 o 0 (exenta).
  final int itbisRate;

  /// ITBIS de la línea, redondeado al centavo como el servidor.
  double get itbis => _r2(amount * itbisRate / 100);

  double get total => _r2(amount + itbis);

  bool get isValid =>
      concept.trim().isNotEmpty &&
      amount > 0 &&
      debitNoteRates.contains(itbisRate);

  /// Lo que recibe fn_issue_debit_note.
  Map<String, dynamic> toRpc() => {
    'concept': concept.trim(),
    'amount': _r2(amount),
    'itbis_rate': itbisRate,
  };
}

/// Totales de la nota, sumando línea por línea igual que el servidor.
class DebitNoteTotals {
  const DebitNoteTotals({
    required this.taxable,
    required this.exempt,
    required this.itbis,
  });

  factory DebitNoteTotals.of(Iterable<DebitNoteLine> lines) {
    var taxable = 0.0, exempt = 0.0, itbis = 0.0;
    for (final l in lines.where((l) => l.isValid)) {
      final base = _r2(l.amount);
      if (l.itbisRate > 0) {
        taxable += base;
      } else {
        exempt += base;
      }
      itbis += l.itbis;
    }
    return DebitNoteTotals(
      taxable: _r2(taxable),
      exempt: _r2(exempt),
      itbis: _r2(itbis),
    );
  }

  final double taxable;
  final double exempt;
  final double itbis;

  double get subtotal => _r2(taxable + exempt);
  double get total => _r2(taxable + exempt + itbis);
}

/// Texto para el resultado de fn_issue_debit_note que NO es 'issued'.
String debitNoteResultMessage(Map<String, dynamic> result) {
  final status = result['status']?.toString();
  final reason = result['reason']?.toString();
  final type = result['ncf_type']?.toString() ?? 'E33/B03';
  switch (status) {
    case 'issued':
    case 'already_issued':
      return 'Nota de débito ${result['ncf_number']} emitida.';
    case 'no_sequence':
      return 'No hay secuencia $type activa con números. Cárgala en '
          'Ajustes → Comprobantes fiscales.';
    case 'no_sequence_due_date':
      return 'La secuencia $type no tiene la fecha de vencimiento de la '
          'autorización de la DGII. Cárgala y vuelve a intentar: sin ella la '
          'DGII la rechaza.';
    case 'not_found':
      return 'No se encontró la factura.';
    case 'not_applicable':
      switch (reason) {
        case 'no_aceptado':
          return 'La DGII todavía no aceptó esta factura.';
        case 'anulado':
          return 'La factura está anulada.';
        case 'es_nota':
          return 'No se le hace nota de débito a otra nota.';
        default:
          return 'Esta factura no admite nota de débito.';
      }
    case 'invalid':
      switch (reason) {
        case 'sin_motivo':
          return 'Escribe el motivo de la nota.';
        case 'sin_lineas':
          return 'Agrega al menos un concepto con monto.';
        case 'demasiadas_lineas':
          return 'Máximo 50 conceptos por nota.';
        default:
          return 'Revisa los conceptos: cada uno necesita nombre y un monto '
              'mayor que cero.';
      }
    default:
      return 'No se pudo emitir la nota de débito.';
  }
}

double _r2(double v) => (v * 100).roundToDouble() / 100;

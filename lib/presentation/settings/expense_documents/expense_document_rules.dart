// Comprobante de Compras (E41 / B11) y Gastos Menores (E43 / B13) — reglas del
// lado de la app (20261116_0006).
//
// La regla de verdad vive en el servidor (fn_issue_expense_document); esto la
// repite para que el usuario vea los totales y lo retenido mientras escribe.
// Si cambian allá, cambian aquí.
//
// Decisiones del dueño (16-nov-2026):
//   · Compras: se emite desde la compra (le pone el NCF) o suelto desde
//     Ajustes. Cada línea es Bien o Servicio; a los SERVICIOS se les retiene
//     el ITBIS y el ISR (valores típicos 100 % y 10 %, se pueden cambiar). Los
//     bienes no llevan retención.
//   · Gastos menores: desde Ajustes. Sin proveedor en el e-CF y todo exento.

/// Qué comprobante se emite.
enum ExpenseDocumentKind {
  /// Comprobante de compras (E41 / B11).
  purchase('purchase', 'Comprobante de compras'),

  /// Gastos menores (E43 / B13).
  minorExpense('minor_expense', 'Gasto menor');

  const ExpenseDocumentKind(this.rpc, this.label);

  /// Valor de `p_kind` en fn_issue_expense_document.
  final String rpc;
  final String label;
}

/// Retención típica a un servicio de persona física: 100 % del ITBIS.
const double defaultItbisWithheldPct = 100;

/// Retención típica a un servicio de persona física: 10 % de ISR.
const double defaultIsrWithheldPct = 10;

/// Máximo de líneas que acepta el servidor.
const int maxExpenseLines = 200;

/// RNC (9 dígitos) o cédula (11) del proveedor, solo números; null si no es
/// ninguno de los dos.
String? supplierTaxIdDigits(String? raw) {
  final digits = (raw ?? '').replaceAll(RegExp(r'\D'), '');
  return digits.length == 9 || digits.length == 11 ? digits : null;
}

/// Una línea: concepto, cantidad, precio SIN ITBIS, ITBIS 18 % o exenta, y si
/// es bien o servicio.
class ExpenseLine {
  const ExpenseLine({
    required this.concept,
    this.quantity = 1,
    required this.unitPrice,
    this.itbisRate = 0,
    this.isService = false,
  });

  final String concept;
  final double quantity;

  /// Precio unitario sin ITBIS.
  final double unitPrice;

  /// 18 o 0 (exenta).
  final int itbisRate;
  final bool isService;

  /// Base de la línea, redondeada al centavo como el servidor.
  double get amount => _r2(quantity * unitPrice);

  double get itbis => _r2(amount * itbisRate / 100);

  double get total => _r2(amount + itbis);

  bool get isValid =>
      concept.trim().isNotEmpty &&
      quantity > 0 &&
      unitPrice >= 0 &&
      amount > 0 &&
      (itbisRate == 18 || itbisRate == 0);

  /// ITBIS retenido de esta línea (solo servicios).
  double itbisWithheld(double pct) => isService ? _r2(itbis * pct / 100) : 0;

  /// ISR retenido de esta línea (solo servicios).
  double isrWithheld(double pct) => isService ? _r2(amount * pct / 100) : 0;

  /// Lo que recibe fn_issue_expense_document.
  Map<String, dynamic> toRpc() => {
    'concept': concept.trim(),
    'quantity': quantity,
    'unit_price': unitPrice,
    'itbis_rate': itbisRate,
    'good_service': isService ? 2 : 1,
  };
}

/// Totales del comprobante, línea por línea igual que el servidor.
class ExpenseTotals {
  const ExpenseTotals({
    required this.taxable,
    required this.exempt,
    required this.itbis,
    required this.itbisWithheld,
    required this.isrWithheld,
  });

  /// [itbisPct] / [isrPct]: % retenido a los servicios (solo compras).
  factory ExpenseTotals.of(
    Iterable<ExpenseLine> lines, {
    double itbisPct = 0,
    double isrPct = 0,
  }) {
    var taxable = 0.0, exempt = 0.0, itbis = 0.0, wItbis = 0.0, wIsr = 0.0;
    for (final l in lines.where((l) => l.isValid)) {
      if (l.itbisRate > 0) {
        taxable += l.amount;
      } else {
        exempt += l.amount;
      }
      itbis += l.itbis;
      wItbis += l.itbisWithheld(itbisPct);
      wIsr += l.isrWithheld(isrPct);
    }
    return ExpenseTotals(
      taxable: _r2(taxable),
      exempt: _r2(exempt),
      itbis: _r2(itbis),
      itbisWithheld: _r2(wItbis),
      isrWithheld: _r2(wIsr),
    );
  }

  final double taxable;
  final double exempt;
  final double itbis;
  final double itbisWithheld;
  final double isrWithheld;

  double get total => _r2(taxable + exempt + itbis);

  /// Lo que de verdad se le paga al proveedor: el total menos lo retenido
  /// (eso se le paga a la DGII).
  double get netToPay => _r2(total - itbisWithheld - isrWithheld);
}

/// Texto para el resultado de fn_issue_expense_document que NO es emisión.
String expenseDocumentResultMessage(Map<String, dynamic> result) {
  final status = result['status']?.toString();
  final reason = result['reason']?.toString();
  final type = result['ncf_type']?.toString() ?? '';
  switch (status) {
    case 'issued':
    case 'already_issued':
      return 'Comprobante ${result['ncf_number']} emitido.';
    case 'no_sequence':
      return 'No hay secuencia $type activa con números. Cárgala en '
          'Ajustes → Comprobantes fiscales.';
    case 'no_sequence_due_date':
      return 'La secuencia $type no tiene la fecha de vencimiento de la '
          'autorización de la DGII. Cárgala y vuelve a intentar: sin ella la '
          'DGII la rechaza.';
    case 'not_found':
      return 'No se encontró la compra.';
    case 'not_applicable':
      switch (reason) {
        case 'compra_no_recibida':
          return 'La compra todavía no se ha recibido.';
        case 'compra_con_ncf':
          return 'La compra ya tiene NCF (${result['ncf'] ?? ''}).';
        case 'compra_con_comprobante':
          return 'La compra ya tiene su comprobante de compras.';
        default:
          return 'Esta compra no admite comprobante de compras.';
      }
    case 'invalid':
      switch (reason) {
        case 'sin_proveedor':
          return 'Escribe el nombre del proveedor.';
        case 'rnc_invalido':
          return 'El RNC (9 dígitos) o la cédula (11) del proveedor no es '
              'válido.';
        case 'retencion_invalida':
          return 'El % de retención va de 0 a 100.';
        case 'sin_lineas':
          return 'Agrega al menos un concepto con monto.';
        case 'demasiadas_lineas':
          return 'Máximo $maxExpenseLines conceptos por comprobante.';
        case 'gasto_con_itbis':
          return 'El gasto menor va todo exento: quita el ITBIS.';
        default:
          return 'Revisa los conceptos: cada uno necesita nombre, cantidad y '
              'un monto mayor que cero.';
      }
    default:
      return 'No se pudo emitir el comprobante.';
  }
}

double _r2(double v) => (v * 100).roundToDouble() / 100;

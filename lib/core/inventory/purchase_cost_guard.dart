/// Aviso al guardar una compra cuyo costo no cuadra con el del insumo.
///
/// El caso que lo motivó: una línea de «Caja x84» donde se escribieron las
/// UNIDADES sueltas (210) y el costo de UNA unidad (RD$36.31). El total de la
/// línea sale bien —por eso nadie lo nota contra la factura—, pero al
/// almacén entran 210 × 84 = 17,640 unidades a RD$0.43 cada una, y ese costo
/// pasa a ser el del insumo y el de cada plato que lo usa.
///
/// No bloquea: un costo que se triplica puede ser real. Se pregunta.
library;

import 'unit_catalog.dart';

/// Cuántas veces puede subir o bajar el costo antes de preguntar.
const double kPurchaseCostTolerance = 3;

enum PurchaseCostIssue {
  /// El costo por unidad base ≈ costo actual ÷ empaque: se escribieron
  /// unidades sueltas en una línea que se cuenta en empaques.
  unitsInPackField,

  /// Más de [kPurchaseCostTolerance] veces el costo actual.
  costTooHigh,

  /// Menos de 1/[kPurchaseCostTolerance] del costo actual.
  costTooLow,
}

class PurchaseCostWarning {
  final PurchaseCostIssue issue;

  /// Costo NETO por unidad base con el que va a entrar la línea.
  final double baseUnitCost;

  /// Costo actual del insumo, por unidad base.
  final double referenceCost;

  const PurchaseCostWarning({
    required this.issue,
    required this.baseUnitCost,
    required this.referenceCost,
  });

  double get ratio => baseUnitCost / referenceCost;

  /// Qué se ve en el diálogo. `qty` va en unidad de COMPRA (lo digitado).
  String describe({
    required double qty,
    required double packSize,
    required String purchaseUnit,
    required String baseUnit,
    required String Function(double) money,
  }) {
    final base = unitShortLabel(baseUnit.trim().isEmpty ? 'unidad' : baseUnit);
    final now = 'hoy cuesta ${money(referenceCost)} por $base';
    switch (issue) {
      case PurchaseCostIssue.unitsInPackField:
        final pack = purchaseUnit.trim();
        return '${_qty(qty)} $pack × ${_qty(packSize)} = '
            '${_qty(qty * packSize)} $base a ${money(baseUnitCost)} c/u, y '
            '$now. Parece que la cantidad y el costo se escribieron por '
            '$base, no por $pack.';
      case PurchaseCostIssue.costTooHigh:
        return 'Entra a ${money(baseUnitCost)} por $base y $now: '
            '${_times(ratio)} veces más caro.';
      case PurchaseCostIssue.costTooLow:
        return 'Entra a ${money(baseUnitCost)} por $base y $now: '
            '${_times(1 / ratio)} veces más barato.';
    }
  }

  static String _times(double v) =>
      v >= 10 ? v.round().toString() : _qty(double.parse(v.toStringAsFixed(1)));

  static String _qty(double v) {
    var s = v.toStringAsFixed(2);
    if (s.contains('.')) {
      while (s.endsWith('0')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    // Miles con coma, como el resto de la pantalla de compras.
    final parts = s.split('.');
    final digits = parts.first.replaceFirst('-', '');
    final buf = StringBuffer(parts.first.startsWith('-') ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    if (parts.length > 1) buf.write('.${parts[1]}');
    return buf.toString();
  }
}

/// null = el costo cuadra, o no hay contra qué compararlo (insumo nuevo o
/// sin costo, línea gratis).
PurchaseCostWarning? checkPurchaseLineCost({
  required double baseUnitCost,
  required double referenceCost,
  double packSize = 1,
}) {
  if (baseUnitCost <= 0 || referenceCost <= 0) return null;
  final ratio = baseUnitCost / referenceCost;
  if (ratio >= 1 / kPurchaseCostTolerance && ratio <= kPurchaseCostTolerance) {
    return null;
  }
  PurchaseCostIssue issue;
  if (packSize > 1 && (ratio * packSize - 1).abs() <= 0.35) {
    issue = PurchaseCostIssue.unitsInPackField;
  } else {
    issue = ratio > 1 ? PurchaseCostIssue.costTooHigh : PurchaseCostIssue.costTooLow;
  }
  return PurchaseCostWarning(
    issue: issue,
    baseUnitCost: baseUnitCost,
    referenceCost: referenceCost,
  );
}

import '../../../data/models/order_item_tax_line.dart';
import '../../../data/models/sales_models.dart';

// =============================================================================
// Unidades del modal «Dividir» (B1 / B7, 2026-10-20)
// =============================================================================
//
// Antes, ABRIR el modal llamaba a fn_explode_items_to_units (20261015_0004):
// el servidor partía cada línea de N unidades en N filas de 1 con IDs nuevos,
// aunque el operador cerrara sin dividir. Las demás pantallas y equipos se
// quedaban con IDs/cantidades viejas y su siguiente edición chocaba (MESA78).
//
// Ahora el modal muestra las unidades SOLO en pantalla (una fila visual por
// unidad, derivada de la línea) y la cuenta no se toca hasta Aplicar. Si al
// aplicar alguna línea quedó repartida entre cuentas distintas, recién ahí se
// separa en el servidor y cada unidad elegida se asigna a su fila real con
// [matchExplodedRows].

/// Una unidad visual de una línea real con cantidad N>1.
class SplitUnitRef {
  const SplitUnitRef({
    required this.lineId,
    required this.index,
    required this.units,
  });

  /// La línea real (order_items.id) de la que sale la unidad.
  final String lineId;

  /// 1..[units], el mismo orden en que el servidor reparte: la unidad 1
  /// conserva el ID original de la línea.
  final int index;
  final int units;
}

/// ID de la unidad [index] de [lineId]. Nunca viaja al servidor.
String splitUnitId(String lineId, int index) => '$lineId#u$index';

/// ¿El servidor separa esta línea en unidades? La misma regla que
/// fn_explode_items_to_units: cantidad entera > 1 y no es paquete de oferta
/// (`[DEAL:` en las notas). Las líneas de subcuentas protegidas (pago o
/// comprobante) se excluyen aparte: el servidor tampoco las separa.
bool splitsIntoUnits(OrderItem item) {
  final qty = item.quantity;
  if (!qty.isFinite || qty <= 1 || qty != qty.truncateToDouble()) return false;
  if (item.status == 'paid' || item.status == 'void') return false;
  return !(item.notes ?? '').contains('[DEAL:');
}

double _round2(double value) => double.parse(value.toStringAsFixed(2));

double _clean(double value) => double.parse(value.toStringAsFixed(6));

/// Parte [index] de [units] de un importe con el reparto acumulado del
/// servidor: round(x·i/N, 2) − round(x·(i−1)/N, 2); la última unidad se
/// queda el resto, así la suma de las partes es exactamente el importe.
double unitShare(double amount, int index, int units) {
  if (units <= 1) return amount;
  final previous = _round2(amount * (index - 1) / units);
  final upTo = index >= units ? amount : _round2(amount * index / units);
  return _clean(upTo - previous);
}

/// Las [SplitUnitRef.units] unidades visuales de [line] (cantidad 1 cada
/// una). Descuento e impuestos se reparten como lo hará el servidor; los
/// extras son por unidad y se copian tal cual.
List<OrderItem> expandLineIntoUnits(OrderItem line) {
  final units = line.quantity.toInt();
  return [
    for (var index = 1; index <= units; index++)
      line.copyWith(
        id: splitUnitId(line.id, index),
        quantity: 1,
        subtotal: line.subtotal / units,
        tax: line.tax / units,
        total: line.total / units,
        discounts: unitShare(line.discounts, index, units),
        taxLines: [
          for (final taxLine in line.taxLines)
            OrderItemTaxLine(
              id: '${taxLine.id}#u$index',
              orderItemId: splitUnitId(line.id, index),
              taxId: taxLine.taxId,
              taxName: taxLine.taxName,
              taxRate: taxLine.taxRate,
              amount: unitShare(taxLine.amount, index, units),
              createdAt: taxLine.createdAt,
            ),
        ],
      ),
  ];
}

/// Lo que fn_explode_items_to_units copia tal cual a cada fila nueva:
/// producto, precio, notas, para llevar, extras, cuenta, mesero y hora de
/// creación. Dos filas con la misma llave son la misma mercancía.
String splitUnitKey(OrderItem item) {
  final modifiers = [
    for (final m in item.modifiers)
      '${m.name}:${m.qty}:${m.price}:${m.menuItemId ?? ''}:${m.modifierId ?? ''}',
  ]..sort();
  return [
    item.productId ?? '',
    item.productName,
    item.unitPrice.toStringAsFixed(4),
    (item.notes ?? '').trim(),
    item.isTakeout,
    item.taxMode,
    item.checkId ?? '',
    item.createdByEmployeeId ?? '',
    item.createdAt.toUtc().microsecondsSinceEpoch,
    modifiers.join(','),
  ].join('|');
}

double _taxSum(OrderItem item) =>
    item.taxLines.fold<double>(0, (sum, line) => sum + line.amount);

int _byDiscountThenId(OrderItem a, OrderItem b) {
  final discount = a.discounts.compareTo(b.discounts);
  if (discount != 0) return discount;
  final tax = _taxSum(a).compareTo(_taxSum(b));
  if (tax != 0) return tax;
  return a.id.compareTo(b.id);
}

/// Las filas que hoy tiene el servidor para cada línea de [lineIds], tal como
/// estaba al abrir el modal ([snapshot], IDs reales).
///
/// * Línea que sigue entera: `[fila]`.
/// * Línea separada en unidades (por esta división o por otro equipo): la
///   fila original primero (el servidor le deja su ID a la unidad 1) y luego
///   las filas nuevas con su misma llave, ordenadas por descuento e ID.
/// * Línea que ya no existe: `[]`.
/// * `null`: no se puede saber con certeza qué filas nuevas son suyas (dos
///   líneas idénticas con cantidad o descuento distintos). Recargar.
Map<String, List<OrderItem>?> matchExplodedRows({
  required Map<String, OrderItem> snapshot,
  required List<OrderItem> current,
  required Iterable<String> lineIds,
}) {
  final currentById = {for (final row in current) row.id: row};
  final freshByKey = <String, List<OrderItem>>{};
  for (final row in current) {
    if (snapshot.containsKey(row.id)) continue;
    freshByKey.putIfAbsent(splitUnitKey(row), () => []).add(row);
  }
  for (final rows in freshByKey.values) {
    rows.sort(_byDiscountThenId);
  }
  // Líneas del snapshot que el servidor achicó, agrupadas por llave.
  final shrunkByKey = <String, List<OrderItem>>{};
  for (final line in snapshot.values) {
    final now = currentById[line.id];
    if (now == null || now.quantity >= line.quantity) continue;
    shrunkByKey.putIfAbsent(splitUnitKey(line), () => []).add(line);
  }
  for (final lines in shrunkByKey.values) {
    lines.sort((a, b) => a.id.compareTo(b.id));
  }

  final result = <String, List<OrderItem>?>{};
  for (final lineId in lineIds) {
    final line = snapshot[lineId];
    final now = currentById[lineId];
    if (line == null || now == null) {
      result[lineId] = const [];
      continue;
    }
    if (now.quantity >= line.quantity) {
      result[lineId] = [now];
      continue;
    }
    final key = splitUnitKey(line);
    final siblings = shrunkByKey[key] ?? [line];
    final pool = freshByKey[key] ?? const <OrderItem>[];
    if (siblings.length == 1) {
      result[lineId] = [now, ...pool];
      continue;
    }
    // Líneas gemelas (misma llave): sus unidades son intercambiables solo si
    // también coinciden cantidad y descuento. Cada una toma su tramo.
    final twins = siblings.every(
      (s) =>
          s.quantity == line.quantity &&
          (s.discounts - line.discounts).abs() < 0.005 &&
          currentById[s.id]?.quantity == now.quantity,
    );
    if (!twins) {
      result[lineId] = null;
      continue;
    }
    final share = (line.quantity - now.quantity).round();
    final position = siblings.indexWhere((s) => s.id == lineId);
    if (pool.length != share * siblings.length) {
      result[lineId] = null;
      continue;
    }
    result[lineId] = [now, ...pool.skip(position * share).take(share)];
  }
  return result;
}

/// ¿Las filas actuales de [line] son exactamente la línea que se veía al
/// abrir, solo que separada en unidades? (cantidad, descuento, notas, para
/// llevar y cuenta). Si no, otro equipo la cambió: conflicto.
bool rowsMatchLine(OrderItem line, List<OrderItem> rows) {
  if (rows.isEmpty) return false;
  final qty = rows.fold<double>(0, (sum, row) => sum + row.quantity);
  final discounts = rows.fold<double>(0, (sum, row) => sum + row.discounts);
  final notes = (line.notes ?? '').trim();
  return (qty - line.quantity).abs() < 0.0001 &&
      (discounts - line.discounts).abs() <= 0.01 &&
      rows.every(
        (row) =>
            (row.notes ?? '').trim() == notes &&
            row.isTakeout == line.isTakeout &&
            row.checkId == line.checkId,
      );
}

/// Una línea repartida por unidades que el servidor no separó (subcuenta con
/// pago o comprobante, o cuenta cambiada en otro equipo).
class SplitUnitsUnavailable implements Exception {
  const SplitUnitsUnavailable(this.productName);
  final String productName;

  String get message =>
      'No se pudo separar «$productName» por unidades en el servidor. '
      'Muévelo completo a una sola cuenta o recarga la división.';

  @override
  String toString() => message;
}

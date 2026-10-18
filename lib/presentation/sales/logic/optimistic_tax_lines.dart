import '../../../core/tax/tax_engine.dart';
import '../../../data/models/order_item_tax_line.dart';

/// Impuestos de un producto (`menu_item_taxes` → `taxes`) por nombre
/// normalizado, para la estimación de un ítem recién agregado.
///
/// `null` cuando no se conocen (quien agrega no los pasó y el catálogo
/// guardado no los trae): la estimación cae a los impuestos del negocio, como
/// antes. Vacío = el producto no lleva impuestos, igual que en el servidor
/// (sin vínculo no hay impuesto).
Set<String>? productTaxNameSet(List<Map<String, dynamic>>? productTaxes) {
  if (productTaxes == null) return null;
  return {
    for (final tax in productTaxes)
      if ((tax['name']?.toString().trim() ?? '').isNotEmpty)
        tax['name'].toString().trim().toLowerCase(),
  };
}

/// tax_lines provisionales de un ítem recién agregado, mientras llega la
/// respuesta del servidor (o mientras no hay red).
///
/// Solo los impuestos que el servidor le pondría: los del producto
/// ([productTaxNames]) que aplican al origen de la venta y, si es para
/// llevar, a takeout. Antes se usaban TODOS los impuestos del negocio: un
/// producto sin Ley mostraba Ley hasta que respondía el servidor y, sin
/// internet, la precuenta y el «Pagar» quedaban con ese total (17-oct,
/// MESA78: RD$13,309.50 en pantalla contra RD$13,140 del servidor).
List<OrderItemTaxLine> synthesizeOptimisticTaxLines({
  required List<TaxDef> businessTaxes,
  required Set<String>? productTaxNames,
  required SaleOrigin origin,
  required bool takeout,
  required double taxBase,
  required String orderItemId,
  required DateTime timestamp,
}) {
  final lines = <OrderItemTaxLine>[];
  for (var i = 0; i < businessTaxes.length; i++) {
    final taxDef = businessTaxes[i];
    if (!taxDef.isActive || taxDef.rate <= 0) continue;
    if (productTaxNames != null &&
        !productTaxNames.contains(taxDef.name.trim().toLowerCase())) {
      continue;
    }
    final appliesToOrigin = switch (origin) {
      SaleOrigin.zone => taxDef.applyOnZone,
      SaleOrigin.manual => taxDef.applyOnManual,
      SaleOrigin.quick => taxDef.applyOnQuick,
      SaleOrigin.delivery => taxDef.applyOnDelivery,
      SaleOrigin.unknown => true,
    };
    if (!appliesToOrigin) continue;
    if (takeout && !taxDef.applyOnTakeout) continue;
    final amount = double.parse(
      (taxBase * taxDef.rate / 100.0).toStringAsFixed(2),
    );
    if (amount <= 0.004) continue;
    lines.add(
      OrderItemTaxLine(
        id: 'tmp_tl_${timestamp.microsecondsSinceEpoch}_$i',
        orderItemId: orderItemId,
        taxId: 'tmp_tax_${taxDef.name}',
        taxName: taxDef.name,
        taxRate: taxDef.rate,
        amount: amount,
        createdAt: timestamp,
      ),
    );
  }
  return lines;
}

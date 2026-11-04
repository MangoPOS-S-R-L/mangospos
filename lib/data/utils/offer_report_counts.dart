/// Conteo de ofertas para el reporte "Ventas por oferta".
///
/// La cantidad de la FILA marcada no dice cuántas ofertas hubo. Depende de
/// cómo quedó guardada la venta:
///   - Oferta del tile (`[DEAL:]`): UNA fila con el paquete completo
///     (2x1 → qty 2 = una oferta).
///   - Oferta automática (`[PROMO_AUTO:]`): la marca va en la fila que recibió
///     el descuento. Si las cervezas se tocaron una a una (filas qty 1), solo
///     las gratis llevan marca; si entraron juntas (qty 4), la fila entera.
/// Sumando filas, 1 oferta del tile + 4 cervezas con 2x1 automático daba
/// 2 + 4 = 6 «ofertas» (3 reales); la misma venta en filas sueltas daba 4.
///
/// Aquí cada línea se traduce a ofertas aplicadas y productos que entraron en
/// ellas, con la regla de la oferta y el descuento guardado (no con la forma de
/// las filas). Puro: se testea sin Supabase.
library;

import 'offer_deal_pricing.dart';

/// Ofertas aplicadas en la línea y productos que entraron en esas ofertas.
typedef OfferLineCount = ({double offers, double units});

/// Cuenta una línea marcada como oferta.
///
/// [subtotal] y [tax] son los de `order_items` (base PRE-descuento:
/// `subtotal + tax` = bruto de la fila). [promoType], [buyQuantity],
/// [payQuantity] y [rewardQuantity] vienen de `promotions` (null si la oferta
/// se borró).
OfferLineCount countOfferLine({
  required bool isDeal,
  required String? notes,
  required String productName,
  required double quantity,
  required double subtotal,
  required double tax,
  required double discounts,
  String? promoType,
  int? buyQuantity,
  int? payQuantity,
  int? rewardQuantity,
}) {
  if (!quantity.isFinite || quantity <= 0) return (offers: 0, units: 0);
  final type = promoType?.trim().toLowerCase();

  if (isDeal) {
    final perOffer = _dealUnitsPerOffer(
      notes: notes,
      productName: productName,
      promoType: type,
      buyQuantity: buyQuantity,
    );
    // Oferta de una unidad (porcentaje, monto fijo, precio de paquete): cada
    // unidad es una oferta.
    if (perOffer <= 1) return (offers: quantity, units: quantity);
    // Solo cuentan paquetes completos: una unidad suelta de más en la fila
    // se cobró a precio normal (igual que OfferDealRule.discountFor).
    final offers = (quantity / perOffer + 0.0000001).floorToDouble();
    return (offers: offers, units: offers * perOffer);
  }

  // Automática que no es "lleva X paga Y" (o la oferta se borró y no sabemos
  // su regla): el descuento es por producto, cada unidad marcada cuenta.
  if (type != 'bogo') return (offers: quantity, units: quantity);

  // Mismos valores por defecto que el motor (_applyAutomaticPromotionsIfNeeded).
  final buy = buyQuantity ?? 2;
  final pay = payQuantity ?? 1;
  final free = (buy - pay) > 0 ? (buy - pay) : (rewardQuantity ?? 1);
  if (buy <= 1 || free <= 0) return (offers: quantity, units: quantity);

  // Unidades gratis = descuento / bruto por unidad (el motor descuenta
  // unidades enteras: allocateBogoDiscounts). Filas del modelo viejo guardaban
  // la unidad gratis aparte con subtotal negativo: ahí la fila entera es gratis.
  final gross = subtotal + tax;
  double freeUnits;
  if (gross > 0.009) {
    freeUnits = (discounts / (gross / quantity)).roundToDouble();
    if (freeUnits < 1 && discounts > 0.009) freeUnits = 1;
    freeUnits = freeUnits.clamp(0, quantity).toDouble();
  } else {
    freeUnits = quantity;
  }
  final offers = freeUnits / free;
  return (offers: offers, units: offers * buy);
}

/// Unidades de UN paquete de la oferta del tile: la regla guardada al vender,
/// luego la etiqueta del nombre (también se fija al vender, ej. «2x1
/// Presidente»), y por último la configuración actual de la oferta.
int _dealUnitsPerOffer({
  required String? notes,
  required String productName,
  required String? promoType,
  required int? buyQuantity,
}) {
  final rule = OfferDealRule.fromNotes(notes);
  if (rule != null) return rule.units;
  final label = RegExp(r'^\s*([0-9]+)[xX×]([0-9]+)\s+').firstMatch(productName);
  if (label != null) {
    final units = int.tryParse(label.group(1)!);
    final paid = int.tryParse(label.group(2)!);
    if (units != null && paid != null && units >= 2 && paid >= 1 && paid < units) {
      return units;
    }
  }
  if (promoType == 'bogo' && buyQuantity != null && buyQuantity >= 2) {
    return buyQuantity;
  }
  return 1;
}

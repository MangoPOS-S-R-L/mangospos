import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/utils/offer_report_counts.dart';

/// Precio de menú 250 + 28 % (ITBIS 18 + Ley 10): bruto 320 por unidad.
const _unitBase = 250.0;
const _unitTax = 70.0;
const _unitGross = _unitBase + _unitTax;

OfferLineCount _deal({
  required double qty,
  required String name,
  String? notes = '[DEAL:p1]',
  String? promoType = 'bogo',
  int? buy = 2,
}) => countOfferLine(
  isDeal: true,
  notes: notes,
  productName: name,
  quantity: qty,
  subtotal: _unitBase * qty,
  tax: _unitTax * qty,
  discounts: _unitGross,
  promoType: promoType,
  buyQuantity: buy,
  payQuantity: 1,
);

OfferLineCount _auto({
  required double qty,
  required double freeUnits,
  int buy = 2,
  int pay = 1,
  String? promoType = 'bogo',
}) => countOfferLine(
  isDeal: false,
  notes: '[PROMO_AUTO:p1]',
  productName: 'Presidente',
  quantity: qty,
  subtotal: _unitBase * qty,
  tax: _unitTax * qty,
  discounts: _unitGross * freeUnits,
  promoType: promoType,
  buyQuantity: buy,
  payQuantity: pay,
);

double _sumOffers(List<OfferLineCount> lines) =>
    lines.fold(0, (s, l) => s + l.offers);
double _sumUnits(List<OfferLineCount> lines) =>
    lines.fold(0, (s, l) => s + l.units);

void main() {
  group('caso reportado: 1 oferta del tile + 4 cervezas sueltas (2x1)', () {
    test('cervezas en UNA fila qty 4 → 3 ofertas, no 6', () {
      final lines = [
        _deal(qty: 2, name: '2x1 Presidente'),
        _auto(qty: 4, freeUnits: 2),
      ];
      expect(_sumOffers(lines), 3);
      expect(_sumUnits(lines), 6);
    });

    test('cervezas en filas sueltas (solo las gratis marcadas) → mismo total',
        () {
      final lines = [
        _deal(qty: 2, name: '2x1 Presidente'),
        _auto(qty: 1, freeUnits: 1),
        _auto(qty: 1, freeUnits: 1),
      ];
      expect(_sumOffers(lines), 3);
      expect(_sumUnits(lines), 6);
    });
  });

  group('4x3', () {
    test('tile + 4 sueltas: 2 ofertas, 8 productos, sin importar las filas',
        () {
      final oneRow = [
        _deal(qty: 4, name: '4x3 Presidente', buy: 4),
        _auto(qty: 4, freeUnits: 1, buy: 4, pay: 3),
      ];
      final splitRows = [
        _deal(qty: 4, name: '4x3 Presidente', buy: 4),
        _auto(qty: 1, freeUnits: 1, buy: 4, pay: 3),
      ];
      for (final lines in [oneRow, splitRows]) {
        expect(_sumOffers(lines), 2);
        expect(_sumUnits(lines), 8);
      }
    });

    test('8 cervezas en una fila → 2 ofertas', () {
      final c = _auto(qty: 8, freeUnits: 2, buy: 4, pay: 3);
      expect(c.offers, 2);
      expect(c.units, 8);
    });
  });

  group('oferta del tile', () {
    test('dos toques del 2x1 en una fila qty 4 → 2 ofertas', () {
      final c = _deal(qty: 4, name: '2x1 Presidente');
      expect(c.offers, 2);
      expect(c.units, 4);
    });

    test('la regla guardada al vender manda sobre la oferta actual', () {
      final c = _deal(
        qty: 4,
        name: 'Presidente',
        notes: '[DEAL:p1]\n[DEAL_RULE:4:250.00]',
        buy: 2,
      );
      expect(c.offers, 1);
      expect(c.units, 4);
    });

    test('sin etiqueta ni regla usa la oferta configurada', () {
      final c = _deal(qty: 3, name: 'Presidente', buy: 3);
      expect(c.offers, 1);
      expect(c.units, 3);
    });

    test('unidad suelta de más no cuenta como oferta', () {
      final c = _deal(qty: 3, name: '2x1 Presidente');
      expect(c.offers, 1);
      expect(c.units, 2);
    });

    test('oferta de una unidad (porcentaje): cada unidad es una oferta', () {
      final c = _deal(qty: 2, name: '20% Presidente', promoType: 'percentage');
      expect(c.offers, 2);
      expect(c.units, 2);
    });
  });

  group('automática', () {
    test('modelo viejo: unidad gratis aparte con subtotal negativo', () {
      final c = countOfferLine(
        isDeal: false,
        notes: '[PROMO_AUTO:p1]',
        productName: 'Mojito',
        quantity: 1,
        subtotal: -78.75,
        tax: -22.05,
        discounts: 360,
        promoType: 'bogo',
        buyQuantity: 2,
        payQuantity: 1,
      );
      expect(c.offers, 1);
      expect(c.units, 2);
    });

    test('porcentaje: cada producto con descuento cuenta una vez', () {
      final c = countOfferLine(
        isDeal: false,
        notes: '[PROMO_AUTO:p1]',
        productName: 'Presidente',
        quantity: 3,
        subtotal: _unitBase * 3,
        tax: _unitTax * 3,
        discounts: 96,
        promoType: 'percentage',
      );
      expect(c.offers, 3);
      expect(c.units, 3);
    });

    test('oferta borrada (sin regla): no inventa paquetes', () {
      final c = countOfferLine(
        isDeal: false,
        notes: '[PROMO_AUTO:gone]',
        productName: 'Presidente',
        quantity: 1,
        subtotal: _unitBase,
        tax: _unitTax,
        discounts: _unitGross,
      );
      expect(c.offers, 1);
      expect(c.units, 1);
    });

    test('cantidad 0 no cuenta', () {
      final c = _auto(qty: 0, freeUnits: 0);
      expect(c.offers, 0);
      expect(c.units, 0);
    });
  });
}

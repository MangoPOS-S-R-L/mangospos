// MISMO CASO Y MISMOS NÚMEROS en mango_dashboard
// (test/fiscal_summary_test.dart): si los dos pasan, la web y la app del dueño
// muestran lo mismo para los mismos datos.
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/fiscal/fiscal_summary.dart';

void main() {
  // ITBIS 18 + Propina legal 10 (fuera del e-CF).
  const taxes = [
    {'id': 't1', 'name': 'ITBIS', 'rate': 18, 'is_active': true},
    {'id': 't2', 'name': 'Propina legal', 'rate': 10, 'is_active': true},
  ];
  final documents = <Map<String, dynamic>>[
    // o1: mesa completa, 1,000 de base al 28% (1,280) con 25% de descuento:
    // la POS cobra 960; lo guardado sigue en 180/100 del precio lleno.
    {'id': 'd1', 'order_id': 'o1', 'ncf_type': 'E32', 'ncf_number': 'E320000000001',
     'subtotal': 1000, 'taxable_amount': 1000, 'itbis_amount': 180, 'service_fee': 100,
     'total': 960, 'status': 'active'},
    // o2: mesa dividida — C1 con E32, C2 con nota de venta.
    {'id': 'd2', 'order_id': 'o2', 'check_id': 'c1', 'ncf_type': 'E32', 'ncf_number': 'E320000000002',
     'subtotal': 500, 'taxable_amount': 500, 'itbis_amount': 90, 'service_fee': 50,
     'total': 640, 'status': 'active'},
    {'id': 'n1', 'order_id': 'o2', 'check_id': 'c2', 'ncf_type': fiscalSummarySalesNoteType,
     'ncf_number': 'NV-000001', 'subtotal': 250, 'taxable_amount': 250, 'itbis_amount': 45,
     'service_fee': 25, 'total': 320, 'status': 'active'},
    // o3: mesa con comprobante en UNA subcuenta (400); la otra se cobró sin
    // documento. Antes se llevaba el impuesto de la mesa entera (180/100).
    {'id': 'd3', 'order_id': 'o3', 'check_id': 'c3', 'ncf_type': 'E31', 'ncf_number': 'E310000000001',
     'subtotal': 400, 'taxable_amount': 400, 'itbis_amount': 72, 'service_fee': 40,
     'total': 512, 'status': 'active'},
    // o4: venta rápida, solo ITBIS.
    {'id': 'd4', 'order_id': 'o4', 'ncf_type': 'B02', 'ncf_number': 'B0200000001',
     'subtotal': 200, 'taxable_amount': 200, 'itbis_amount': 36, 'service_fee': 0,
     'total': 236, 'status': 'active'},
    // Nota de crédito: aparte, no suma.
    {'id': 'd5', 'order_id': 'o5', 'ncf_type': 'E34', 'ncf_number': 'E340000000009',
     'subtotal': 1406.25, 'itbis_amount': 253.13, 'service_fee': 140.62,
     'total': 1800, 'status': 'active'},
    // Anulado.
    {'id': 'd6', 'order_id': 'o6', 'ncf_type': 'E32', 'ncf_number': 'E320000000003',
     'subtotal': 500, 'itbis_amount': 90, 'total': 500, 'status': 'cancelled'},
    // Compra (E41): fuera del reporte.
    {'id': 'd7', 'ncf_type': 'E41', 'ncf_number': 'E410000000001',
     'subtotal': 999, 'itbis_amount': 0, 'total': 999, 'status': 'active'},
    // o8: cortesía (100% de descuento).
    {'id': 'd8', 'order_id': 'o8', 'ncf_type': 'B02', 'ncf_number': 'B0200000002',
     'subtotal': 300, 'taxable_amount': 300, 'itbis_amount': 0, 'service_fee': 0,
     'total': 0, 'status': 'active'},
  ];
  const items = [
    {'order_id': 'o1', 'subtotal': 1000, 'tax_rate': 28, 'tax': 280, 'status': 'served'},
    {'order_id': 'o1', 'subtotal': 50, 'tax_rate': 28, 'tax': 14, 'status': 'void'},
    {'order_id': 'o2', 'subtotal': 750, 'tax_rate': 28, 'tax': 210, 'status': 'served'},
    {'order_id': 'o3', 'subtotal': 1000, 'tax_rate': 28, 'tax': 280, 'status': 'served'},
    {'order_id': 'o4', 'subtotal': 200, 'tax_rate': 18, 'tax': 36, 'status': 'served'},
    {'order_id': 'o8', 'subtotal': 300, 'tax_rate': 28, 'tax': 84, 'status': 'served'},
  ];
  const orders = [
    {'id': 'o1', 'service_fee': 0, 'status_ext': 'paid'},
    {'id': 'o2', 'service_fee': 0, 'status_ext': 'paid'},
    {'id': 'o3', 'service_fee': 0, 'status_ext': 'paid'},
    {'id': 'o4', 'service_fee': 0, 'status_ext': 'paid'},
    {'id': 'o8', 'service_fee': 0, 'status_ext': 'paid'},
  ];

  final s = summarizeFiscalDocuments(
    documents: documents,
    taxConfigs: taxes,
    excludedFromEcfTaxIds: const {'t2'},
    orderItems: items,
    orders: orders,
  );
  double n(Object? v) => (v as num).toDouble();
  Map<String, dynamic> type(String t) => (s['by_type'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((r) => r['ncf_type'] == t);
  Map<String, dynamic> doc(String id) => (s['documents'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((d) => d['id'] == id);

  test('órdenes que se cargan: las de documentos de venta activos', () {
    expect(fiscalSummarySaleOrderIds(documents), {'o1', 'o2', 'o3', 'o4', 'o8'});
  });

  test('totales', () {
    expect(s['active_count'], 6);
    expect(s['documents_count'], 8); // sin la compra
    expect(s['void_count'], 1);
    expect(n(s['total_amount']), closeTo(2668, 1e-9));
    expect(n(s['total_itbis']), closeTo(378, 1e-9));
    expect(n(s['total_service_fee']), closeTo(190, 1e-9));
    expect(n(s['total_subtotal']), closeTo(2100, 1e-9));
    expect(n(s['total_gross_base']), closeTo(2650, 1e-9));
    expect(n(s['total_discounts']), closeTo(704, 1e-9));
    expect(s['service_fee_label'], 'Propina legal');
  });

  test('base + ITBIS + LEY = facturado', () {
    expect(
      n(s['total_subtotal']) + n(s['total_itbis']) + n(s['total_service_fee']),
      closeTo(n(s['total_amount']), 1e-9),
    );
  });

  test('notas aparte', () {
    expect(s['credit_note_count'], 1);
    expect(n(s['credit_note_amount']), closeTo(1800, 1e-9));
    expect(s['debit_note_count'], 0);
    expect(s['sales_note_count'], 1);
    expect(n(s['sales_note_amount']), closeTo(320, 1e-9));
  });

  test('comprobante de una subcuenta: su impuesto, no el de la mesa', () {
    final d3 = doc('d3');
    expect(n(d3['itbis_amount']), closeTo(72, 1e-9));
    expect(n(d3['service_fee']), closeTo(40, 1e-9));
    expect(n(d3['gross_base']), closeTo(400, 1e-9));
  });

  test('descuento: ITBIS y LEY de lo cobrado, LEY = 10% de la base con descuento', () {
    final d1 = doc('d1');
    expect(n(d1['itbis_amount']), closeTo(135, 1e-9));
    expect(n(d1['service_fee']), closeTo(75, 1e-9));
    expect(n(d1['subtotal']), closeTo(750, 1e-9));
    expect(n(d1['gross_base']), closeTo(1000, 1e-9));
    expect(n(d1['discount']), closeTo(320, 1e-9));
  });

  test('cortesía: sin impuesto, todo descuento', () {
    final d8 = doc('d8');
    expect(n(d8['itbis_amount']), 0);
    expect(n(d8['service_fee']), 0);
    expect(n(d8['subtotal']), 0);
    expect(n(d8['discount']), closeTo(384, 1e-9));
  });

  test('desglose por tasa suma lo mismo que el total', () {
    final rows = (s['tax_breakdown'] as List).cast<Map<String, dynamic>>();
    final itbis = rows.firstWhere((r) => n(r['rate']) == 18);
    final ley = rows.firstWhere((r) => r['label'] == 'Propina legal');
    expect(n(itbis['tax_amount']), closeTo(378, 1e-9));
    expect(n(itbis['base']), closeTo(2100, 1e-9));
    expect(n(ley['tax_amount']), closeTo(190, 1e-9));
    expect(n(ley['base']), closeTo(1900, 1e-9));
  });

  test('por tipo', () {
    expect(n(type('E32')['amount']), closeTo(1600, 1e-9));
    expect(type('E32')['count'], 2);
    expect(type('E32')['first_number'], 'E320000000001');
    expect(type('E32')['last_number'], 'E320000000002');
    expect(n(type(fiscalSummarySalesNoteType)['amount']), closeTo(320, 1e-9));
    expect(n(type('E31')['amount']), closeTo(512, 1e-9));
    expect(n(type('B02')['amount']), closeTo(236, 1e-9));
    expect(type('B02')['count'], 2);
    expect((s['by_type'] as List).map((r) => (r as Map)['ncf_type']),
        isNot(contains('E34')));
  });

  group('documentos sin impuesto guardado (regla de la brecha)', () {
    final r = summarizeFiscalDocuments(
      documents: [
        // Subcuenta con TODO en 0 menos el total: no puede salir todo como
        // impuesto; se reparte el total por las tasas (128 = 100 + 18 + 10).
        {'id': 'z1', 'order_id': 'oz', 'check_id': 'cz', 'ncf_type': fiscalSummarySalesNoteType,
         'ncf_number': 'NV-000009', 'subtotal': 0, 'itbis_amount': 0, 'service_fee': 0,
         'total': 128, 'status': 'active'},
        // Subcuenta con subtotal bien e impuesto en 0: la diferencia es el impuesto.
        {'id': 'z2', 'order_id': 'oy', 'check_id': 'cy', 'ncf_type': 'E32',
         'ncf_number': 'E320000000009', 'subtotal': 200, 'itbis_amount': 0, 'service_fee': 0,
         'total': 256, 'status': 'active'},
        // Mesa con líneas exentas y 10 de más (propina): no se inventa impuesto.
        {'id': 'z3', 'order_id': 'ox', 'ncf_type': 'B02', 'ncf_number': 'B0200000009',
         'subtotal': 100, 'itbis_amount': 0, 'service_fee': 0, 'total': 110, 'status': 'active'},
      ],
      taxConfigs: taxes,
      excludedFromEcfTaxIds: const {'t2'},
      orderItems: const [
        {'order_id': 'ox', 'subtotal': 100, 'tax_rate': 0, 'tax': 0, 'status': 'served'},
      ],
      orders: const [],
    );
    Map<String, dynamic> d(String id) => (r['documents'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((x) => x['id'] == id);

    test('subcuenta sin subtotal: impuesto que cabe en el total', () {
      expect(n(d('z1')['itbis_amount']), closeTo(18, 1e-9));
      expect(n(d('z1')['service_fee']), closeTo(10, 1e-9));
      expect(n(d('z1')['subtotal']), closeTo(100, 1e-9));
    });

    test('subcuenta con subtotal: la diferencia es el impuesto', () {
      expect(n(d('z2')['itbis_amount']), closeTo(36, 1e-9));
      expect(n(d('z2')['service_fee']), closeTo(20, 1e-9));
    });

    test('mesa exenta con propina: sin impuesto', () {
      expect(n(d('z3')['itbis_amount']), 0);
      expect(n(d('z3')['service_fee']), 0);
      expect(n(d('z3')['subtotal']), closeTo(110, 1e-9));
    });
  });
}

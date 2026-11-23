import { assertEquals } from "https://deno.land/std@0.208.0/assert/mod.ts";
import {
  alanubeEndpointForNcfType,
  buildAlanubePayload,
  buildExpenseDocumentPayload,
  cancelledBeforeSendError,
  ExpenseLine,
  FiscalDocument,
  isExpenseDocumentType,
  OrderItem,
  pickSequenceDueDate,
  Sender,
  TYPES_WITH_SEQUENCE_DUE_DATE,
} from "./ecf-payload.ts";
import { EcfTaxLine, summarizeEcfTaxLines } from "./ecf-tax-lines.ts";
import { r2 } from "./dgii-rounding.ts";

const ITBIS = { include_in_ecf: true, name: "ITBIS", rate: 18 };
const LEY = { include_in_ecf: true, name: "Ley 10%", rate: 10 };

const sender: Sender = {
  rnc: "133328828",
  companyName: "Tropella Coffee SRL",
  tradename: "Tropella Coffee",
  address: "GREGORIO LUPERON, No. B 4, GURABO",
};

function doc(over: Partial<FiscalDocument> = {}): FiscalDocument {
  return {
    id: "fd1",
    business_id: "b1",
    order_id: "o1",
    ncf_type: "E32",
    ncf_number: "E320000000002",
    customer_rnc: null,
    customer_name: "Consumidor Final",
    customer_address: null,
    subtotal: 100,
    discount: 0,
    tax_exempt: 0,
    taxable_amount: 100,
    itbis_amount: 18,
    service_fee: 10,
    tip: 0,
    total: 128,
    is_electronic: true,
    alanube_document_id: null,
    issued_at: "2026-08-29T14:00:00Z",
    idempotency_key: null,
    ...over,
  };
}

// Consumo en local: 2 cafes a RD$59 con ITBIS incluido.
// Base 50 c/u -> subtotal 100, ITBIS 18, Ley 10. El cliente paga 128.
// `order_items.tax_rate` guarda 28 = la tasa TOTAL: es la trampa.
const itemLocal: OrderItem = {
  id: "i1",
  product_id: "p1",
  product_name: "Cafe americano",
  sku: null,
  quantity: 2,
  unit_price: 59,
  tax_rate: 28,
  tax: 28,
  subtotal: 100,
  discounts: 0,
};

const lineasLocal: EcfTaxLine[] = [
  { order_item_id: "i1", tax_rate: 18, amount: 18, taxes: ITBIS },
  { order_item_id: "i1", tax_rate: 10, amount: 10, taxes: LEY },
];

type Line = {
  billingIndicator: number;
  quantityItem: number;
  unitPriceItem: number;
  itemAmount: number;
};

Deno.test("consumo en local: la linea se declara GRAVADA al 18, no exenta", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  const lines = payload.itemDetails as Line[];

  // Antes de arreglarlo esto era 4 (EXENTO) con itbis_amount > 0 en el
  // encabezado: el comprobante se contradecia a si mismo.
  assertEquals(lines[0].billingIndicator, 1);
});

Deno.test("cantidad x precio unitario == monto de linea", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  const l = (payload.itemDetails as Line[])[0];

  // Antes: unitPriceItem venia de unit_price (59, CON impuesto) mientras
  // itemAmount venia de subtotal (100, base) -> 2 x 59 = 118 != 100.
  assertEquals(l.quantityItem, 2);
  assertEquals(l.unitPriceItem, 50);
  assertEquals(l.itemAmount, 100);
  assertEquals(l.quantityItem * l.unitPriceItem, l.itemAmount);
});

Deno.test("la tasa declarada es 18, no 28", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  const totals = payload.totals as Record<string, number>;

  // 28 es una tasa que la DGII no acepta.
  assertEquals(totals.itbisS1, 18);
  assertEquals(totals.itbis1Total, 18);
  assertEquals(totals.totalTaxedAmount, 100);
  assertEquals(totals.totalAmount, 118);
});

Deno.test("para llevar (sin Ley): igual gravado al 18", () => {
  const item = { ...itemLocal, tax_rate: 18, tax: 18 };
  const breakdown = summarizeEcfTaxLines([item], [
    { order_item_id: "i1", tax_rate: 18, amount: 18, taxes: ITBIS },
  ]);
  const payload = buildAlanubePayload(doc(), sender, [item], breakdown);
  assertEquals((payload.itemDetails as Line[])[0].billingIndicator, 1);
  assertEquals((payload.totals as Record<string, number>).itbisS1, 18);
});

Deno.test("orden legacy sin lineas de impuesto: cae a tax_rate como antes", () => {
  const item = { ...itemLocal, tax_rate: 18, subtotal: 100 };
  const payload = buildAlanubePayload(doc(), sender, [item], null);
  assertEquals((payload.itemDetails as Line[])[0].billingIndicator, 1);
});

Deno.test("producto sin impuesto vinculado sale exento", () => {
  const item = { ...itemLocal, tax_rate: 0, tax: 0 };
  const payload = buildAlanubePayload(doc(), sender, [item], null);
  assertEquals((payload.itemDetails as Line[])[0].billingIndicator, 4);
});

// Tropella E310000000066 (11-nov-2026), rechazado por la DGII con el codigo
// 1960 «MontoExento no es valido»: «catering» RD$1 sin ningun impuesto
// vinculado, asi que la orden no tiene lineas de impuesto (desglose null). La
// linea salia exenta (tax_rate 0 -> 4) pero los totales salian de las columnas
// del documento: MontoGravado = taxable_amount (1.00, la POS lo llena con la
// base aunque no haya ITBIS) y MontoExento = tax_exempt (0: nadie la escribe).
// La DGII exige MontoExento = suma de las lineas con indicador 4.
Deno.test("E310000000066: sin lineas de impuesto, el exento sale de las lineas", () => {
  const catering: OrderItem = {
    id: "c1", product_id: "p9", product_name: "catering", sku: null,
    quantity: 1, unit_price: 1, tax_rate: 0, tax: 0, subtotal: 1, discounts: 0,
  };
  const payload = buildAlanubePayload(
    doc({
      ncf_type: "E31",
      ncf_number: "E310000000066",
      customer_rnc: "131999999",
      subtotal: 1,
      taxable_amount: 1,
      itbis_amount: 0,
      tax_exempt: 0,
      service_fee: 0,
      total: 1,
    }),
    sender,
    [catering],
    null,
  );
  const lines = payload.itemDetails as Line[];
  assertEquals(lines.length, 1);
  assertEquals(lines[0].billingIndicator, 4);
  const totals = payload.totals as Record<string, unknown>;
  assertEquals(totals.exemptAmount, 1);
  assertEquals(totals.totalTaxedAmount, undefined);
  assertEquals(totals.itbisTotal, undefined);
  assertEquals(totals.totalAmount, 1);
  // Sin ITBIS no va el indicador de monto gravado.
  assertEquals((payload.idDoc as Record<string, unknown>).taxAmountIndicator, undefined);
});

// Con desglose, un item sin linea de ITBIS no pago ITBIS (menu_item_taxes es
// la unica fuente: sin vinculo = ITBIS 0), aunque order_items.tax_rate diga
// 18. Antes la linea salia gravada (indicador 1, por tax_rate) mientras su
// monto se contaba como exento en el encabezado: el mismo 1960.
Deno.test("con desglose, un item sin ITBIS sale exento aunque tax_rate diga 18", () => {
  const cafe = { ...itemLocal, id: "g", product_name: "Cafe", subtotal: 100 };
  const sinVinculo = { ...itemLocal, id: "s", product_name: "Galleta", subtotal: 40, tax_rate: 18, tax: 0 };
  const breakdown = summarizeEcfTaxLines([cafe, sinVinculo], [
    { order_item_id: "g", tax_rate: 18, amount: 18, taxes: ITBIS },
  ]);
  const payload = buildAlanubePayload(
    doc({ subtotal: 140, taxable_amount: 140, itbis_amount: 18, tax_exempt: 0, service_fee: 0, total: 158 }),
    sender,
    [cafe, sinVinculo],
    breakdown,
  );
  const lines = payload.itemDetails as Line[];
  assertEquals(lines[0].billingIndicator, 1);
  assertEquals(lines[1].billingIndicator, 4);
  const totals = payload.totals as Record<string, unknown>;
  assertEquals(totals.totalTaxedAmount, 100);
  assertEquals(totals.exemptAmount, 40);
  assertEquals(totals.totalAmount, 158);
});

Deno.test("orden mixta: cada linea lleva SU indicador", () => {
  const gravado = { ...itemLocal, id: "g", product_name: "Cafe", subtotal: 100 };
  const exento = { ...itemLocal, id: "e", product_name: "Libro", subtotal: 50, tax_rate: 0, tax: 0 };
  const breakdown = summarizeEcfTaxLines([gravado, exento], [
    { order_item_id: "g", tax_rate: 18, amount: 18, taxes: ITBIS },
    { order_item_id: "g", tax_rate: 10, amount: 10, taxes: LEY },
  ]);
  const payload = buildAlanubePayload(
    doc({ taxable_amount: 100, itbis_amount: 18, tax_exempt: 50, total: 178 }),
    sender,
    [gravado, exento],
    breakdown,
  );
  const lines = payload.itemDetails as Line[];
  // 2 productos + la linea no facturable de la Ley del producto gravado.
  assertEquals(lines.length, 3);
  assertEquals(lines[0].billingIndicator, 1);
  assertEquals(lines[1].billingIndicator, 4);
  assertEquals(lines[2].billingIndicator, 0);
  // Cada linea sigue cuadrando cantidad x precio.
  for (const l of lines) {
    assertEquals(l.quantityItem * l.unitPriceItem, l.itemAmount);
  }
});

Deno.test("lineas negativas (unidad gratis de oferta) no se declaran", () => {
  const gratis = { ...itemLocal, id: "free", subtotal: -50, quantity: 1 };
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal, gratis], breakdown);
  const lines = payload.itemDetails as Line[];
  // La linea negativa no se declara; quedan el producto y la Ley no facturable.
  assertEquals(lines.filter((l) => l.billingIndicator !== 0).length, 1);
  assertEquals(lines.filter((l) => l.billingIndicator === 0).length, 1);
});

Deno.test("E32 no manda sequenceDueDate; E31 manda LA DE LA AUTORIZACION", () => {
  // E32 lo ignora aunque la secuencia tenga fecha: la DGII no le asigna una.
  const e32 = buildAlanubePayload(doc(), sender, [itemLocal], null, null, "2027-12-31");
  assertEquals((e32.idDoc as Record<string, unknown>).sequenceDueDate, undefined);

  const e31 = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "131234567", customer_name: "Cliente SRL" }),
    sender,
    [itemLocal],
    null,
    null,
    "2027-12-31",
  );
  assertEquals((e31.idDoc as Record<string, unknown>).sequenceDueDate, "2027-12-31");
});

Deno.test("sin fecha de secuencia el payload NO se la inventa", () => {
  // Inventarla (era "hoy + 1 anio") es exactamente lo que hacia que la DGII
  // devolviera el codigo 145. Mejor omitirla: emit-document ni siquiera manda.
  const e31 = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "131234567", customer_name: "Cliente SRL" }),
    sender,
    [itemLocal],
    null,
  );
  assertEquals((e31.idDoc as Record<string, unknown>).sequenceDueDate, undefined);
});

Deno.test("la fecha de secuencia se recorta a YYYY-MM-DD", () => {
  // Postgres puede devolver la fecha con hora si la columna cambia de tipo.
  const e31 = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "131234567", customer_name: "Cliente SRL" }),
    sender,
    [itemLocal],
    null,
    null,
    "2027-12-31T00:00:00.000Z",
  );
  assertEquals((e31.idDoc as Record<string, unknown>).sequenceDueDate, "2027-12-31");
});

// ── IndicadorMontoGravado (DGII 176) ────────────────────────────────────
Deno.test("E31 con ITBIS declara taxAmountIndicator = 0", () => {
  // 0 = las lineas NO llevan el impuesto adentro. Es lo que manda este
  // emisor: itemAmount es la base imponible.
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const e31 = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "131234567", customer_name: "Cliente SRL" }),
    sender,
    [itemLocal],
    breakdown,
    null,
    "2027-12-31",
  );
  assertEquals((e31.idDoc as Record<string, unknown>).taxAmountIndicator, 0);
});

Deno.test("E32 NO lleva taxAmountIndicator: en produccion pasa sin el", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const e32 = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  assertEquals((e32.idDoc as Record<string, unknown>).taxAmountIndicator, undefined);
});

Deno.test("sin ITBIS no se manda el indicador: es condicional", () => {
  // Venta 100% exenta: el campo no aplica.
  const e31 = buildAlanubePayload(
    doc({
      ncf_type: "E31",
      customer_rnc: "131234567",
      customer_name: "Cliente SRL",
      itbis_amount: 0,
      taxable_amount: 0,
    }),
    sender,
    [itemLocal],
    null,
    null,
    "2027-12-31",
  );
  assertEquals((e31.idDoc as Record<string, unknown>).taxAmountIndicator, undefined);
});

// ── Nota de credito (E34) ───────────────────────────────────────────────
const modificado = { ncf_number: "E320000000123", issued_at: "2026-08-29" };

Deno.test("E34 referencia el comprobante que anula", () => {
  const nota = buildAlanubePayload(
    doc({
      ncf_type: "E34",
      ncf_number: "E340000000001",
      modification_code: 1,
      modification_reason: "Cliente devolvio el pedido",
    }),
    sender,
    [itemLocal],
    null,
    null,
    null,
    modificado,
  );
  const ref = nota.informationReference as Record<string, unknown>;
  assertEquals(ref.ncfModified, "E320000000123");
  assertEquals(ref.ncfModifiedDate, "2026-08-29");
  assertEquals(ref.modificationCode, 1);
  // Nombre del campo en Alanube: `reasonForModification` (max 90).
  assertEquals(ref.reasonForModification, "Cliente devolvio el pedido");
  assertEquals(ref.modificationReason, undefined);
});

Deno.test("motivo de la nota: se recorta a 90 y sin saltos de linea", () => {
  const nota = buildAlanubePayload(
    doc({ ncf_type: "E34", ncf_number: "E340000000001", modification_reason: "x".repeat(120) + "\r\n" }),
    sender,
    [itemLocal],
    null,
    null,
    null,
    modificado,
  );
  const ref = nota.informationReference as Record<string, unknown>;
  assertEquals((ref.reasonForModification as string).length, 90);
});

Deno.test("E34 no manda sequenceDueDate: su esquema no lo tiene", () => {
  const nota = buildAlanubePayload(
    doc({ ncf_type: "E34", ncf_number: "E340000000001" }),
    sender,
    [itemLocal],
    null,
    null,
    "2027-12-31",
    modificado,
  );
  assertEquals((nota.idDoc as Record<string, unknown>).sequenceDueDate, undefined);
});

Deno.test("creditNoteIndicator: 0 dentro de 30 dias, 1 pasados", () => {
  // El doc de prueba se emite el 2026-08-29, mismo dia del comprobante.
  const aTiempo = buildAlanubePayload(
    doc({ ncf_type: "E34", ncf_number: "E340000000001" }),
    sender,
    [itemLocal],
    null,
    null,
    null,
    modificado,
  );
  assertEquals((aTiempo.idDoc as Record<string, unknown>).creditNoteIndicator, 0);

  // Pasados los 30 dias la DGII ya no deja rebajar el ITBIS.
  const tarde = buildAlanubePayload(
    doc({
      ncf_type: "E34",
      ncf_number: "E340000000001",
      issued_at: "2026-10-15T10:00:00Z",
    }),
    sender,
    [itemLocal],
    null,
    null,
    null,
    modificado,
  );
  assertEquals((tarde.idDoc as Record<string, unknown>).creditNoteIndicator, 1);
});

Deno.test("una factura normal no lleva informationReference", () => {
  const factura = buildAlanubePayload(doc(), sender, [itemLocal], null);
  assertEquals(factura.informationReference, undefined);
  assertEquals((factura.idDoc as Record<string, unknown>).creditNoteIndicator, undefined);
});

Deno.test("el emisor va con la razon social y el RNC del negocio", () => {
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], null);
  const s = payload.sender as Record<string, unknown>;
  assertEquals(s.rnc, "133328828");
  assertEquals(s.companyName, "Tropella Coffee SRL");
  assertEquals(s.stampDate, "2026-08-29");
});

// ── Limitacion conocida del redondeo ────────────────────────────────────
// Cuando la cantidad no divide exacto, `cantidad x precio unitario` queda a
// unos centavos del monto de linea, porque el precio se redondea a 2 decimales.
// Sigue siendo MUCHO mejor que antes (mandaba el precio CON impuesto, un
// descuadre del 18%), pero si Alanube o la DGII validan esa aritmetica al
// centavo hay que declarar la diferencia en el campo de descuento de la linea.
// Este test documenta el comportamiento actual para que el dia que reviente no
// sorprenda a nadie.
Deno.test("KNOWN: cantidad que no divide exacto deja centavos de descuadre", () => {
  const item = { ...itemLocal, quantity: 3, subtotal: 100, tax_rate: 18 };
  const payload = buildAlanubePayload(doc(), sender, [item], null);
  const l = (payload.itemDetails as Line[])[0];

  assertEquals(l.unitPriceItem, 33.33);
  assertEquals(l.itemAmount, 100);
  assertEquals(Number((l.quantityItem * l.unitPriceItem).toFixed(2)), 99.99);
});

// ── Porcion exenta: el caso real de Tropella (vende agua exenta) ────────
Deno.test("producto exento entra al total declarado", () => {
  // Cafe RD$250 inclusive (base 211.86 + ITBIS 38.14) + AGUA RD$100, que en
  // RD esta exenta de ITBIS pero lleva Ley 10%.
  const cafe: OrderItem = { ...itemLocal, id: "cafe", product_name: "Capuchino",
    quantity: 1, unit_price: 250, tax_rate: 28, subtotal: 211.86 };
  const agua: OrderItem = { ...itemLocal, id: "agua", product_name: "Agua",
    quantity: 1, unit_price: 100, tax_rate: 10, subtotal: 100 };

  const breakdown = summarizeEcfTaxLines([cafe, agua], [
    { order_item_id: "cafe", tax_rate: 18, amount: 38.14, taxes: ITBIS },
    { order_item_id: "cafe", tax_rate: 10, amount: 21.19, taxes: LEY },
    { order_item_id: "agua", tax_rate: 10, amount: 10, taxes: LEY },
  ]);

  // tax_exempt: 0 a proposito — es lo que SIEMPRE trae la columna.
  const payload = buildAlanubePayload(
    doc({ subtotal: 311.86, taxable_amount: 211.86, itbis_amount: 38.14, tax_exempt: 0, total: 350 }),
    sender,
    [cafe, agua],
    breakdown,
  );

  const lines = payload.itemDetails as Line[];
  const totals = payload.totals as Record<string, number>;

  assertEquals(lines[0].billingIndicator, 1); // cafe gravado
  assertEquals(lines[1].billingIndicator, 4); // agua exenta
  assertEquals(totals.exemptAmount, 100);

  // Lo que hacia rechazable el comprobante: la suma de lineas FACTURABLES
  // tiene que cuadrar con el total declarado. Antes daba 250 con lineas de
  // 311.86. Las no facturables (Ley) van aparte, en payValue.
  const facturables = lines
    .filter((l) => l.billingIndicator !== 0)
    .reduce((a, l) => a + l.itemAmount, 0);
  assertEquals(Number((facturables + totals.itbis1Total).toFixed(2)), totals.totalAmount);
  assertEquals(totals.totalAmount, 350);

  const todas = lines.reduce((a, l) => a + l.itemAmount, 0);
  assertEquals(Number((todas + totals.itbis1Total).toFixed(2)), totals.payValue);
});

Deno.test("todo gravado: no aparece exemptAmount", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], lineasLocal);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  assertEquals((payload.totals as Record<string, unknown>).exemptAmount, undefined);
});

// ── Empresa asociada: la causa del AP1016 ───────────────────────────────
Deno.test("el ULID de la empresa viaja en el CUERPO como company.id", () => {
  // Sin esto, Alanube emite contra la compañia principal de la cuenta
  // (MANGOPOS) y rechaza con AP1016 "Sender RNC not match with company
  // identification", porque el sender lleva el RNC del cliente.
  const payload = buildAlanubePayload(
    doc(), sender, [itemLocal], null, "01M11V7B6J4X6FQ5SRAFPVPATV",
  );
  assertEquals(payload.company, { id: "01M11V7B6J4X6FQ5SRAFPVPATV" });
  // Y el sender sigue siendo el del cliente, no el de la cuenta.
  assertEquals((payload.sender as Record<string, unknown>).rnc, "133328828");
});

Deno.test("sin ULID no se agrega company (emite contra la principal)", () => {
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], null);
  assertEquals(payload.company, undefined);
  assertEquals(buildAlanubePayload(doc(), sender, [itemLocal], null, "").company, undefined);
});

// ── Propina de ley: linea no facturable + valor cobrado ─────────────────
Deno.test("la Ley 10% se declara como linea NO FACTURABLE, no en la base", () => {
  // El ticket real: GOMITAS 23.44 (gravado) + AGUA 45.45 (exenta) + LEY 6.89.
  // El cliente pago 80.00; la DGII debe ver 73.11 de total fiscal y 80.00 cobrado.
  const gomitas: OrderItem = { ...itemLocal, id: "g", product_name: "Gomitas",
    quantity: 1, unit_price: 23.44, tax_rate: 28, subtotal: 23.44 };
  const agua: OrderItem = { ...itemLocal, id: "a", product_name: "Agua",
    quantity: 1, unit_price: 45.45, tax_rate: 10, subtotal: 45.45 };

  const breakdown = summarizeEcfTaxLines([gomitas, agua], [
    { order_item_id: "g", tax_rate: 18, amount: 4.22, taxes: ITBIS },
    { order_item_id: "g", tax_rate: 10, amount: 2.34, taxes: LEY },
    { order_item_id: "a", tax_rate: 10, amount: 4.55, taxes: LEY },
  ])!;

  assertEquals(breakdown.excludedTaxAmount, 6.89);
  assertEquals(breakdown.excludedTaxName, "Ley 10%");

  const payload = buildAlanubePayload(
    doc({ subtotal: 68.89, taxable_amount: 23.44, itbis_amount: 4.22, tax_exempt: 0, total: 80 }),
    sender, [gomitas, agua], breakdown, "01M11V7B6J4X6FQ5SRAFPVPATV",
  );
  const lines = payload.itemDetails as Line[];
  const totals = payload.totals as Record<string, number>;

  // Tres lineas: gravada, exenta y la no facturable.
  assertEquals(lines.length, 3);
  assertEquals(lines[0].billingIndicator, 1); // gomitas
  assertEquals(lines[1].billingIndicator, 4); // agua
  assertEquals(lines[2].billingIndicator, 0); // Ley: NO facturable
  assertEquals(lines[2].itemAmount, 6.89);

  // totalAmount NO se infla: gravado + exento + ITBIS.
  assertEquals(totals.totalAmount, 73.11);
  assertEquals(totals.totalTaxedAmount, 23.44);
  assertEquals(totals.exemptAmount, 45.45);
  assertEquals(totals.itbis1Total, 4.22);

  // Y el valor cobrado cuadra con el ticket. MontoPeriodo tiene que ir junto
  // a ValorPagar: sin el, la DGII cuadra contra MontoTotal y devuelve la
  // observacion 11153 (le sobra la propina).
  assertEquals(totals.nonBillableAmount, 6.89);
  assertEquals(totals.amountPeriod, 80);
  assertEquals(totals.payValue, 80);
  assertEquals(totals.amountPeriod, r2(totals.totalAmount + totals.nonBillableAmount));
});


Deno.test("sin impuestos excluidos no aparece nonBillableAmount ni payValue", () => {
  const breakdown = summarizeEcfTaxLines([itemLocal], [
    { order_item_id: "i1", tax_rate: 18, amount: 18, taxes: ITBIS },
  ]);
  const payload = buildAlanubePayload(doc(), sender, [itemLocal], breakdown);
  const totals = payload.totals as Record<string, unknown>;
  assertEquals(totals.nonBillableAmount, undefined);
  assertEquals(totals.payValue, undefined);
  assertEquals((payload.itemDetails as Line[]).length, 1);
  // MontoPeriodo viaja con ellos: sin monto no facturable no hay periodo
  // que declarar, y mandarlo igual al total es ruido que la DGII observa.
  assertEquals((payload.totals as Record<string, unknown>).amountPeriod, undefined);
});

Deno.test("venta de puro exento con Ley: ya no cae al camino legacy", () => {
  // Un agua sola: sin ITBIS pero con Ley. Antes devolvia null y se declaraba
  // `doc.total` con la Ley adentro.
  const agua: OrderItem = { ...itemLocal, id: "a", product_name: "Agua",
    quantity: 1, unit_price: 45.45, tax_rate: 10, subtotal: 45.45 };
  const breakdown = summarizeEcfTaxLines([agua], [
    { order_item_id: "a", tax_rate: 10, amount: 4.55, taxes: LEY },
  ])!;

  assertEquals(breakdown.itbisAmount, 0);
  assertEquals(breakdown.excludedTaxAmount, 4.55);

  const payload = buildAlanubePayload(
    doc({ subtotal: 45.45, taxable_amount: 0, itbis_amount: 0, tax_exempt: 0, total: 50 }),
    sender, [agua], breakdown,
  );
  const totals = payload.totals as Record<string, number>;
  assertEquals(totals.totalAmount, 45.45);   // todo exento
  assertEquals(totals.exemptAmount, 45.45);
  assertEquals(totals.totalTaxedAmount, undefined);
  assertEquals(totals.payValue, 50);         // lo que pago el cliente
});

// ---------------------------------------------------------------------------
// e-CF E310000000002 (Tropella, 02-09-2026): el ticket real que destapo el
// centavo. Cinco lineas cuyo desglose guardado NO reconstruye el precio de
// menu, porque cada pieza se redondeo por separado.
// ---------------------------------------------------------------------------

/** qty 1, con el desglose ya redondeado tal como lo guarda la BD. */
function linea(id: string, nombre: string, menu: number, base: number): OrderItem {
  return { id, product_id: id, product_name: nombre, sku: null, quantity: 1,
    unit_price: menu, tax_rate: 28, tax: r2(menu - base), subtotal: base, discounts: 0 };
}

const ticketTropella: OrderItem[] = [
  linea("c", "CACHAPA DE POLLO", 475, 371.09),
  linea("e", "EXPRESSO DOBLE", 125, 97.66),
  linea("a", "ALL INKLUSIVE", 100, 78.13),
  { ...linea("w1", "AGUA", 50, 45.45), tax_rate: 10 },
  { ...linea("w2", "AGUA", 50, 45.45), tax_rate: 10 },
];

const lineasTropella: EcfTaxLine[] = [
  { order_item_id: "c", tax_rate: 18, amount: 66.80, taxes: ITBIS },
  { order_item_id: "c", tax_rate: 10, amount: 37.11, taxes: LEY },
  { order_item_id: "e", tax_rate: 18, amount: 17.58, taxes: ITBIS },
  { order_item_id: "e", tax_rate: 10, amount: 9.77, taxes: LEY },
  { order_item_id: "a", tax_rate: 18, amount: 14.06, taxes: ITBIS },
  { order_item_id: "a", tax_rate: 10, amount: 7.81, taxes: LEY },
  { order_item_id: "w1", tax_rate: 10, amount: 4.55, taxes: LEY },
  { order_item_id: "w2", tax_rate: 10, amount: 4.55, taxes: LEY },
];

function docTropella(): FiscalDocument {
  return doc({ ncf_type: "E31", ncf_number: "E310000000002", customer_rnc: "132453131",
    customer_name: "FRANCO & ASOCIADOS CONSULTING", subtotal: 701.57,
    taxable_amount: 546.88, itbis_amount: 98.44, tax_exempt: 0, total: 800 });
}

Deno.test("E310000000002: payValue declara los 800.00 cobrados, no 800.01", () => {
  const breakdown = summarizeEcfTaxLines(ticketTropella, lineasTropella)!;

  // La BD suma 63.79 de Ley: el EXPRESSO de 125.00 quedo como
  // 97.66 + 17.58 + 9.77 = 125.01. Un centavo que no se cobro.
  assertEquals(breakdown.excludedTaxAmount, 63.79);
  assertEquals(breakdown.taxableAmount, 546.88);
  assertEquals(breakdown.itbisAmount, 98.44);

  const payload = buildAlanubePayload(
    docTropella(), sender, ticketTropella, breakdown, null, "2027-12-31",
  );
  const totals = payload.totals as Record<string, number>;
  const lines = payload.itemDetails as Line[];

  // Lo que la DGII liquida no se mueve ni un centavo.
  assertEquals(totals.totalTaxedAmount, 546.88);
  assertEquals(totals.exemptAmount, 90.90);
  assertEquals(totals.itbis1Total, 98.44);
  assertEquals(totals.itbisS1, 18);
  assertEquals(totals.totalAmount, 736.22);

  // El residuo se absorbe en la linea no facturable: 63.79 -> 63.78.
  assertEquals(totals.nonBillableAmount, 63.78);
  assertEquals(lines.length, 6);
  assertEquals(lines[5].billingIndicator, 0);
  assertEquals(lines[5].itemAmount, 63.78); // la linea cuadra con el total

  // Y ValorPagar es exactamente lo que pago el cliente.
  assertEquals(totals.payValue, 800);
  assertEquals(totals.amountPeriod, 800);
});

Deno.test("E310000000002: las 3 gravadas van con indicador 1, no exentas", () => {
  const breakdown = summarizeEcfTaxLines(ticketTropella, lineasTropella)!;
  const payload = buildAlanubePayload(
    docTropella(), sender, ticketTropella, breakdown, null, "2027-12-31",
  );
  const lines = payload.itemDetails as Line[];
  assertEquals(lines.slice(0, 3).map((l) => l.billingIndicator), [1, 1, 1]);
  assertEquals(lines.slice(3, 5).map((l) => l.billingIndicator), [4, 4]);
});

Deno.test("un descuadre grande NO se esconde en la propina de ley", () => {
  const breakdown = summarizeEcfTaxLines(ticketTropella, lineasTropella)!;
  // total 850 = 50 pesos que el desglose no explica (una propina voluntaria,
  // un concepto suelto). Absorberlos declararia mal la propina de ley.
  const payload = buildAlanubePayload(
    doc({ ncf_type: "E31", taxable_amount: 546.88, itbis_amount: 98.44, total: 850 }),
    sender, ticketTropella, breakdown, null, "2027-12-31",
  );
  const totals = payload.totals as Record<string, number>;
  assertEquals(totals.nonBillableAmount, 63.79); // sin tocar
  assertEquals(totals.payValue, 800.01);
});

Deno.test("sin doc.total utilizable el monto no facturable no se toca", () => {
  const breakdown = summarizeEcfTaxLines(ticketTropella, lineasTropella)!;
  const payload = buildAlanubePayload(
    doc({ ncf_type: "E31", taxable_amount: 546.88, itbis_amount: 98.44, total: 0 }),
    sender, ticketTropella, breakdown, null, "2027-12-31",
  );
  assertEquals((payload.totals as Record<string, number>).nonBillableAmount, 63.79);
});

// ── Anulado antes de enviarse ──────────────────────────────────────────────
// Tropella 2026-09-17: E320000000428/429 anulados el 09-08 con la emision
// pendiente salieron ACEPTADOS al correr la cola.

Deno.test("anulado antes de enviarse: no se envia y explica por que", () => {
  const msg = cancelledBeforeSendError({ status: "cancelled", ncf_number: "E320000000428" });
  assertEquals(typeof msg, "string");
  assertEquals(msg!.includes("E320000000428"), true);
});

Deno.test("activo o sin status (llamadores viejos): se envia", () => {
  assertEquals(cancelledBeforeSendError({ status: "active", ncf_number: "E320000000430" }), null);
  assertEquals(cancelledBeforeSendError({ status: undefined, ncf_number: "E320000000430" }), null);
});

// ── Largos maximos del esquema e-CF ──────────────────────────────────────
// 007 BAR & SNACK 2026-11-03: branch_name "007 BAR & SNACK, S.R.L" (22) en
// branchOffice (max 20) -> Alanube 400 "instance.sender.branchOffice does not
// meet maximum length of 20" en 27 comprobantes seguidos (E31 y E32).

const sender007: Sender = {
  rnc: "131831151",
  companyName: "007 BAR & SNACK, S.R.L",
  tradename: "007 BAR & SNACK, S.R.L",
  address: "Autopista Duarte Km 10 1/2, Punal, Santiago",
  branchOffice: "007 BAR & SNACK, S.R.L",
};

function senderOf(payload: Record<string, unknown>): Record<string, unknown> {
  return payload.sender as Record<string, unknown>;
}

Deno.test("007: sucursal igual a la razon social no se manda", () => {
  const s = senderOf(buildAlanubePayload(doc(), sender007, [itemLocal], null));
  assertEquals("branchOffice" in s, false);
  assertEquals(s.companyName, "007 BAR & SNACK, S.R.L");
});

Deno.test("sucursal igual al nombre comercial (sin importar mayusculas) no se manda", () => {
  const s = senderOf(
    buildAlanubePayload(doc(), { ...sender, branchOffice: " tropella coffee " }, [itemLocal], null),
  );
  assertEquals("branchOffice" in s, false);
});

Deno.test("sucursal de verdad mas larga que 20 se recorta, no se rechaza", () => {
  const s = senderOf(
    buildAlanubePayload(doc(), { ...sender, branchOffice: "Sucursal Autopista Duarte Km 10" }, [itemLocal], null),
  );
  assertEquals(s.branchOffice, "Sucursal Autopista D");
  assertEquals((s.branchOffice as string).length <= 20, true);
});

Deno.test("sucursal corta se manda tal cual", () => {
  const s = senderOf(buildAlanubePayload(doc(), { ...sender, branchOffice: "Real Food Park" }, [itemLocal], null));
  assertEquals(s.branchOffice, "Real Food Park");
});

Deno.test("direcciones y nombres largos se recortan al maximo del esquema", () => {
  const larga = "X".repeat(180);
  const payload = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "132634731", customer_name: larga, customer_address: larga }),
    { ...sender, companyName: larga, tradename: larga, address: larga },
    [itemLocal],
    null,
  );
  const s = senderOf(payload);
  const b = payload.buyer as Record<string, unknown>;
  assertEquals((s.companyName as string).length, 150);
  assertEquals((s.tradename as string).length, 150);
  assertEquals((s.address as string).length, 100);
  assertEquals((b.companyName as string).length, 150);
  assertEquals((b.address as string).length, 100);
});

// ── RNC y textos tal como se escribieron en la app (2026-11-11) ─────────
// ECOBAR AND LOUNGE: fiscal_settings.rnc = "132-96997-9" -> Alanube 400
// "instance.sender.rnc does not match pattern ^[0-9]+$" en sus 95 primeros
// e-CF. EL RINCON DE ADDA y PEPPER'S SITE: RNC y razon social con un "\r" al
// final (copiados de Excel).

Deno.test("ECOBAR: el RNC del emisor con guiones sale solo con numeros", () => {
  const s = senderOf(buildAlanubePayload(doc(), { ...sender, rnc: "132-96997-9" }, [itemLocal], null));
  assertEquals(s.rnc, "132969979");
});

Deno.test("PEPPER'S: RNC y razon social con salto de linea al final salen limpios", () => {
  const s = senderOf(
    buildAlanubePayload(
      doc(),
      { ...sender, rnc: "132202945\r", companyName: "The Pepper S site Bar Grill SRL\r" },
      [itemLocal],
      null,
    ),
  );
  assertEquals(s.rnc, "132202945");
  assertEquals(s.companyName, "The Pepper S site Bar Grill SRL");
});

Deno.test("saltos de linea y espacios repetidos dentro de la direccion quedan en un espacio", () => {
  const s = senderOf(
    buildAlanubePayload(doc(), { ...sender, address: "Calle 1,\r\nEnsanche   Naco\t" }, [itemLocal], null),
  );
  assertEquals(s.address, "Calle 1, Ensanche Naco");
});

Deno.test("E31: el RNC del comprador con guiones o espacios sale solo con numeros", () => {
  const payload = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: " 101-86939-9 ", customer_name: "ADMINISTRADORA AFP\r" }),
    sender,
    [itemLocal],
    null,
  );
  const b = payload.buyer as Record<string, unknown>;
  assertEquals(b.rnc, "101869399");
  assertEquals(b.companyName, "ADMINISTRADORA AFP");
});

Deno.test("RNC del comprador sin ningun numero: no se manda el campo", () => {
  const payload = buildAlanubePayload(
    doc({ ncf_type: "E31", customer_rnc: "--", customer_name: "Cliente X" }),
    sender,
    [itemLocal],
    null,
  );
  const b = payload.buyer as Record<string, unknown>;
  assertEquals("rnc" in b, false);
});

// ── Nota de debito (E33) — 20261116_0003 ───────────────────────────────
// Lineas del CARGO (fiscal_document_items), sin desglose de la orden.
const cargo: OrderItem[] = [
  { id: "l1", product_id: null, product_name: "Cargo por servicio adicional", sku: null,
    quantity: 1, unit_price: 100, tax_rate: 18, tax: 18, subtotal: 100, discounts: 0 },
  { id: "l2", product_id: null, product_name: "Agua (exenta)", sku: null,
    quantity: 1, unit_price: 50.5, tax_rate: 0, tax: 0, subtotal: 50.5, discounts: 0 },
];
const originalE31 = { ncf_number: "E310000000010", issued_at: "2026-11-10T15:00:00Z" };

function notaDebito(): Record<string, unknown> {
  return buildAlanubePayload(
    doc({
      ncf_type: "E33",
      ncf_number: "E330000000001",
      customer_rnc: "131999999",
      customer_name: "CLIENTE SRL",
      subtotal: 150.5,
      taxable_amount: 100,
      tax_exempt: 50.5,
      itbis_amount: 18,
      total: 168.5,
      modification_code: 3,
      modification_reason: "Falto cobrar el servicio",
    }),
    sender,
    cargo,
    null,
    "01COMPANY",
    "2027-12-31",
    originalE31,
  );
}

Deno.test("E33 va a /debit-notes y exige vencimiento de secuencia", () => {
  assertEquals(alanubeEndpointForNcfType("E33"), "/debit-notes");
  assertEquals(TYPES_WITH_SEQUENCE_DUE_DATE.includes("E33"), true);
  const idDoc = notaDebito().idDoc as Record<string, unknown>;
  assertEquals(idDoc.encf, "E330000000001");
  assertEquals(idDoc.sequenceDueDate, "2027-12-31");
  // Solo el documento: a credito, se cobra aparte.
  assertEquals(idDoc.paymentType, 2);
  // Obligatorio al modificar un E31/E32/E44/E45.
  assertEquals(idDoc.incomeType, 1);
  // Es de la nota de credito, no de la de debito.
  assertEquals(idDoc.creditNoteIndicator, undefined);
});

Deno.test("E33 referencia el original con codigo 3 (corrige montos)", () => {
  const ref = notaDebito().informationReference as Record<string, unknown>;
  assertEquals(ref.ncfModified, "E310000000010");
  assertEquals(ref.ncfModifiedDate, "2026-11-10");
  assertEquals(ref.modificationCode, 3);
  assertEquals(ref.reasonForModification, "Falto cobrar el servicio");
});

Deno.test("E33 declara SOLO las lineas del cargo, con su ITBIS y lo exento", () => {
  const p = notaDebito();
  const lines = p.itemDetails as Array<Record<string, unknown>>;
  assertEquals(lines.length, 2);
  assertEquals(lines[0].itemName, "Cargo por servicio adicional");
  assertEquals(lines[0].billingIndicator, 1); // ITBIS 18
  assertEquals(lines[0].itemAmount, 100);
  assertEquals(lines[1].billingIndicator, 4); // exento
  assertEquals(lines[1].itemAmount, 50.5);
  const t = p.totals as Record<string, unknown>;
  assertEquals(t.totalAmount, 168.5);
  assertEquals(t.totalTaxedAmount, 100);
  assertEquals(t.itbisTotal, 18);
  assertEquals(t.exemptAmount, 50.5);
  // El comprador del original (credito fiscal) va en la nota.
  assertEquals((p.buyer as Record<string, unknown>).rnc, "131999999");
  assertEquals((p.company as Record<string, unknown>).id, "01COMPANY");
});

// ── Compras (E41) y gastos menores (E43) — 20261116_0006 ───────────────────

const servicio: ExpenseLine = {
  name: "Mantenimiento de nevera",
  quantity: 1,
  unitPrice: 1000,
  amount: 1000,
  itbisRate: 18,
  itbis: 180,
  goodService: 2,
  itbisWithheld: 180,
  isrWithheld: 100,
};
const pescado: ExpenseLine = {
  name: "Pescado",
  quantity: 2.5,
  unitPrice: 300,
  amount: 750,
  itbisRate: 0,
  itbis: 0,
  goodService: 1,
  itbisWithheld: 0,
  isrWithheld: 0,
};

function compra(over: Partial<FiscalDocument> = {}): FiscalDocument {
  return doc({
    order_id: null,
    ncf_type: "E41",
    ncf_number: "E410000000001",
    customer_rnc: "001-1234567-8",
    customer_name: "Juan Perez",
    subtotal: 1750,
    tax_exempt: 750,
    taxable_amount: 1000,
    itbis_amount: 180,
    service_fee: 0,
    total: 1930,
    payment_type: 2,
    ...over,
  });
}

Deno.test("E41/E43: endpoints, vencimiento y tipo de documento", () => {
  assertEquals(alanubeEndpointForNcfType("E41"), "/purchases");
  assertEquals(alanubeEndpointForNcfType("E43"), "/minor-expenses");
  assertEquals(TYPES_WITH_SEQUENCE_DUE_DATE.includes("E41"), true);
  assertEquals(TYPES_WITH_SEQUENCE_DUE_DATE.includes("E43"), true);
  for (const t of ["E41", "B11", "E43", "B13"]) assertEquals(isExpenseDocumentType(t), true);
  for (const t of ["E31", "E32", "E33", "E34"]) assertEquals(isExpenseDocumentType(t), false);
});

Deno.test("E41: el comprador es el proveedor, con su cedula solo en numeros", () => {
  const p = buildExpenseDocumentPayload(compra(), sender, [servicio, pescado], "01COMPANY", "2027-12-31");
  assertEquals(p.buyer, { rnc: "00112345678", companyName: "Juan Perez" });
  assertEquals(p.company, { id: "01COMPANY" });
  const idDoc = p.idDoc as Record<string, unknown>;
  assertEquals(idDoc, {
    encf: "E410000000001",
    paymentType: 2,
    sequenceDueDate: "2027-12-31",
    taxAmountIndicator: 0,
  });
});

Deno.test("E41: retencion por linea; el bien lleva el indicador sin montos", () => {
  const p = buildExpenseDocumentPayload(compra(), sender, [servicio, pescado], null, "2027-12-31");
  const items = p.itemDetails as Array<Record<string, unknown>>;
  assertEquals(items[0], {
    lineNumber: 1,
    billingIndicator: 1,
    retention: { indicatorAgentWithholdingPerception: 1, itbisAmountWithheld: 180, isrAmountWithheld: 100 },
    itemName: "Mantenimiento de nevera",
    goodServiceIndicator: 2,
    quantityItem: 1,
    unitPriceItem: 1000,
    itemAmount: 1000,
  });
  assertEquals(items[1].billingIndicator, 4);
  assertEquals(items[1].retention, { indicatorAgentWithholdingPerception: 1 });
  assertEquals(items[1].goodServiceIndicator, 1);
  assertEquals(items[1].quantityItem, 2.5);
});

Deno.test("E41: totales con gravado, exento, ITBIS y lo retenido", () => {
  const p = buildExpenseDocumentPayload(compra(), sender, [servicio, pescado], null, "2027-12-31");
  assertEquals(p.totals, {
    totalAmount: 1930,
    totalTaxedAmount: 1000,
    i1AmountTaxed: 1000,
    itbisS1: 18,
    itbis1Total: 180,
    itbisTotal: 180,
    exemptAmount: 750,
    itbisTotalRetained: 180,
    isrTotalRetention: 100,
  });
});

Deno.test("E41 de contado y sin retenciones: sin totales retenidos ni ISR en bienes", () => {
  const bienConIsr = { ...pescado, isrWithheld: 15 };
  const p = buildExpenseDocumentPayload(compra({ payment_type: 1 }), sender, [bienConIsr], null, "2027-12-31");
  assertEquals((p.idDoc as Record<string, unknown>).paymentType, 1);
  assertEquals((p.idDoc as Record<string, unknown>).taxAmountIndicator, undefined);
  const items = p.itemDetails as Array<Record<string, unknown>>;
  assertEquals(items[0].retention, { indicatorAgentWithholdingPerception: 1 });
  assertEquals(p.totals, { totalAmount: 750, exemptAmount: 750 });
});

Deno.test("E43: sin comprador, todo exento, sin retencion ni incomeType", () => {
  const gasto = compra({
    ncf_type: "E43",
    ncf_number: "E430000000001",
    customer_rnc: null,
    customer_name: "Gastos menores",
    payment_type: 1,
  });
  const parqueo: ExpenseLine = { ...pescado, name: "Parqueo", quantity: 1, unitPrice: 150, amount: 150, goodService: 2 };
  const p = buildExpenseDocumentPayload(gasto, sender, [parqueo], "01COMPANY", "2027-12-31");
  assertEquals(p.buyer, undefined);
  assertEquals(p.idDoc, { encf: "E430000000001", paymentType: 1, sequenceDueDate: "2027-12-31" });
  assertEquals(p.totals, { totalAmount: 150, exemptAmount: 150 });
  assertEquals((p.itemDetails as Array<Record<string, unknown>>)[0], {
    lineNumber: 1,
    billingIndicator: 4,
    itemName: "Parqueo",
    goodServiceIndicator: 2,
    quantityItem: 1,
    unitPriceItem: 150,
    itemAmount: 150,
  });
});

Deno.test("refactor del sender: el payload de ventas sigue igual", () => {
  const p = buildAlanubePayload(doc(), { ...sender, branchOffice: "Sucursal Gurabo", mail: "a@b.do" }, [itemLocal], null);
  assertEquals(p.sender, {
    rnc: "133328828",
    companyName: "Tropella Coffee SRL",
    address: "GREGORIO LUPERON, No. B 4, GURABO",
    stampDate: "2026-08-29",
    tradename: "Tropella Coffee",
    branchOffice: "Sucursal Gurabo",
    mail: "a@b.do",
  });
});


// ── Vencimiento por tramo (20261116_0007) ───────────────────────────────────

Deno.test("pickSequenceDueDate: un e-CF del tramo viejo lleva SU vencimiento", () => {
  const row = { range_start: 10001, range_end: 14000, expiration_date: "2027-12-31", is_active: true };
  const retired = { range_start: 1, range_end: 5000, expiration_date: "2026-12-31" };
  assertEquals(pickSequenceDueDate([row], [retired], "E320000004999"), "2026-12-31");
  assertEquals(pickSequenceDueDate([row], [retired], "E320000010500"), "2027-12-31");
});

Deno.test("pickSequenceDueDate: fila de la POS «desde 1» no tapa al tramo exacto", () => {
  const posRow = { range_start: 1, range_end: 14000, expiration_date: "2027-12-31", is_active: true };
  const retired = { range_start: 1, range_end: 5000, expiration_date: "2026-12-31" };
  const promoted = { range_start: 10001, range_end: 14000, expiration_date: "2027-06-30" };
  assertEquals(pickSequenceDueDate([posRow], [retired, promoted], "E320000004999"), "2026-12-31");
  assertEquals(pickSequenceDueDate([posRow], [retired, promoted], "E320000010001"), "2027-06-30");
});

Deno.test("pickSequenceDueDate: empate gana la fila viva; nadie lo cubre, la activa", () => {
  const row = { range_start: 10001, range_end: 14000, expiration_date: "2027-12-31", is_active: true };
  const promoted = { range_start: 10001, range_end: 14000, expiration_date: "2027-01-01" };
  assertEquals(pickSequenceDueDate([row], [promoted], "E320000010002"), "2027-12-31");
  assertEquals(pickSequenceDueDate([row], [], "E320000099999"), "2027-12-31");
  assertEquals(pickSequenceDueDate([], [], "E320000000001"), null);
  assertEquals(pickSequenceDueDate([{ ...row, expiration_date: null }], [], "E320000010002"), null);
});

Deno.test("pickSequenceDueDate: lee la secuencia sin el tipo (papel también)", () => {
  const a = { range_start: 1, range_end: 100, expiration_date: "2026-12-31", is_active: false };
  const b = { range_start: 101, range_end: 200, expiration_date: "2027-12-31", is_active: true };
  assertEquals(pickSequenceDueDate([a, b], [], "E310000000050"), "2026-12-31");
  assertEquals(pickSequenceDueDate([a, b], [], "B0100000150"), "2027-12-31");
});

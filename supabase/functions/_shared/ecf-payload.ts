// Construccion del payload e-CF que se le manda a Alanube (y de ahi a la DGII).
// Logica PURA: recibe el documento, el emisor, los items y el desglose de
// impuestos, y devuelve el JSON. Vive aparte de `emit-document` para que el
// contenido exacto de lo que se declara sea verificable con tests — es una
// declaracion fiscal, no un detalle de implementacion.

import { r2, roundAndReconcile } from "./dgii-rounding.ts";
import { billingIndicatorFromTaxRate } from "./ecf-tax-lines.ts";

export interface FiscalDocument {
  id: string;
  business_id: string;
  order_id: string | null;
  ncf_type: string;
  ncf_number: string;
  customer_rnc: string | null;
  customer_name: string;
  customer_address: string | null;
  subtotal: number | null;
  discount: number | null;
  tax_exempt: number | null;
  taxable_amount: number | null;
  itbis_amount: number | null;
  service_fee: number | null;
  tip: number | null;
  total: number | null;
  is_electronic: boolean;
  /** `active | cancelled`. Opcional para no romper llamadores que no lo leen. */
  status?: string | null;
  alanube_document_id: string | null;
  issued_at: string | null;
  idempotency_key: string | null;
  /** Cuenta dividida: la subcuenta que cobro este comprobante (20260513_0002). */
  check_id?: string | null;
  /** Solo en notas de credito/debito: el comprobante que modifican. */
  related_document_id?: string | null;
  modification_code?: number | null;
  modification_reason?: string | null;
  /** Compras/gastos menores (20261116_0006): TipoPago elegido (1 contado, 2 credito). */
  payment_type?: number | null;
  itbis_withheld?: number | null;
  isr_withheld?: number | null;
}

/**
 * El comprobante que una nota de credito (E34) reversa. La DGII exige
 * referenciarlo: sin este bloque la nota no dice QUE anula.
 */
export interface ModifiedDocumentRef {
  ncf_number: string;
  issued_at: string | null;
}

/**
 * Tipos que llevan `sequenceDueDate`. E32 y la nota de credito E34 NO lo
 * llevan; la nota de debito E33 SI (en Alanube es obligatorio), y tambien
 * compras E41 y gastos menores E43.
 */
export const TYPES_WITH_SEQUENCE_DUE_DATE = ["E31", "E33", "E41", "E43", "E44", "E45"];

/** Una fila de `ncf_sequences` o un tramo de `ncf_sequence_tranches`. */
export interface SequenceDueDateRow {
  range_start: number;
  range_end: number;
  expiration_date: string | null;
  is_active?: boolean | null;
}

/**
 * Fecha de vencimiento de la autorizacion que emitio ESE e-NCF. La DGII la
 * valida contra la autorizacion del rango (145 si no cuadra).
 *
 * Con tramos en cola (20261116_0007) la fila del tipo pasa de un tramo a otro;
 * un e-CF del tramo viejo que salga despues (cola, reintento) debe llevar la
 * fecha de SU tramo, que queda en el historial (`retired`). Se toma el rango
 * mas ajustado que cubre el numero (la POS guarda filas «desde 1» que cubren
 * de mas); empate: la fila viva. Si ninguno lo cubre, la fila activa.
 */
export function pickSequenceDueDate(
  sequences: SequenceDueDateRow[],
  tranches: SequenceDueDateRow[],
  ncfNumber: string | null | undefined,
): string | null {
  if (sequences.length === 0 && tranches.length === 0) return null;
  // Solo la secuencia: sin la serie ni el tipo (E32|0000004999). Antes se
  // leia /(\d+)$/, que se lleva el «32» y nunca cuadraba con ningun rango.
  const digits = /^[A-Z]\d{2}(\d+)$/i.exec((ncfNumber ?? "").trim());
  const n = digits ? Number(digits[1]) : NaN;
  const candidates = [
    ...sequences.map((r) => ({ r, live: true })),
    ...tranches.map((r) => ({ r, live: false })),
  ].filter(({ r }) => Number.isFinite(n) && Number(r.range_start) <= n && n <= Number(r.range_end));
  candidates.sort((a, b) => {
    const span = (Number(a.r.range_end) - Number(a.r.range_start)) - (Number(b.r.range_end) - Number(b.r.range_start));
    if (span !== 0) return span;
    return a.live === b.live ? 0 : a.live ? -1 : 1;
  });
  const row = candidates[0]?.r ?? sequences.find((r) => r.is_active === true) ?? sequences[0] ?? null;
  const raw = row?.expiration_date;
  return raw ? String(raw).slice(0, 10) : null;
}

/**
 * Un comprobante anulado ANTES de llegar a la DGII no se envia: para la DGII
 * nunca existio, y mandarlo lo deja aceptado y obliga a reversarlo con una nota
 * de credito. Paso con Tropella el 2026-09-17: E320000000428 y 429, anulados el
 * 09-08 con la emision pendiente, salieron aceptados al correr la cola.
 *
 * Devuelve el motivo para `last_error`, o null si se puede enviar.
 */
export function cancelledBeforeSendError(
  doc: Pick<FiscalDocument, "status" | "ncf_number">,
): string | null {
  if (doc.status !== "cancelled") return null;
  return `El comprobante ${doc.ncf_number} se anulo antes de enviarse a la DGII: ` +
    `no se envia. Para la DGII no existe, asi que no lleva nota de credito.`;
}

/**
 * Recurso de Alanube por tipo de e-CF. El mismo sirve para emitir
 * (`POST /invoices`) y para consultar (`GET /invoices/{id}/idCompany/{idCompany}`).
 */
export function alanubeEndpointForNcfType(ncfType: string): string | null {
  switch (ncfType) {
    case "E31": return "/fiscal-invoices";
    case "E32": return "/invoices";
    case "E44": return "/special-regimes";
    case "E45": return "/gubernamentals";
    // Nota de credito: es como se anula un e-CF que la DGII ya acepto.
    case "E34": return "/credit-notes";
    // Nota de debito: suma un cargo a un e-CF ya aceptado (20261116_0003).
    case "E33": return "/debit-notes";
    // Los que emite el negocio cuando compra o gasta (20261116_0006).
    case "E41": return "/purchases";
    case "E43": return "/minor-expenses";
    default: return null;
  }
}

/** Nota de credito: anula el comprobante de referencia. */
export function isCreditNoteType(ncfType: string): boolean {
  return ncfType === "E34" || ncfType === "B04";
}

/**
 * Nota de debito: suma un cargo a un comprobante ya emitido. Sus lineas son
 * las del cargo (fiscal_document_items), no las de la orden.
 */
export function isDebitNoteType(ncfType: string): boolean {
  return ncfType === "E33" || ncfType === "B03";
}

/** Notas de credito y debito: llevan informationReference. */
export function isNoteType(ncfType: string): boolean {
  return isCreditNoteType(ncfType) || isDebitNoteType(ncfType);
}

/**
 * Comprobante de compras (E41/B11) y gastos menores (E43/B13): los emite el
 * negocio cuando compra o gasta. No tienen orden: sus lineas viven en
 * fiscal_document_items y se arman con `buildExpenseDocumentPayload`.
 */
export function isExpenseDocumentType(ncfType: string): boolean {
  return ncfType === "E41" || ncfType === "B11" || ncfType === "E43" || ncfType === "B13";
}

/** Largo maximo de `informationReference.reasonForModification` en Alanube. */
export const MAX_MODIFICATION_REASON = 90;

/** Recorta un texto al largo maximo que admite su campo en el e-CF. */
function clip(value: string, max: number): string {
  return cleanText(value).slice(0, max).trim();
}

/**
 * Texto apto para el esquema e-CF: sin saltos de linea ni caracteres de control
 * (un RNC o una razon social copiados de Excel traen un `\r` al final: EL
 * RINCON DE ADDA y PEPPER'S SITE, 2026-11-11), y sin espacios repetidos.
 */
function cleanText(value: string): string {
  return value.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim();
}

/**
 * RNC o cedula solo con numeros: Alanube los valida contra `^[0-9]+$` y
 * rechaza el comprobante entero (400) si traen guiones o espacios. ECOBAR AND
 * LOUNGE (2026-11-11): `fiscal_settings.rnc` = "132-96997-9" tumbo sus 95
 * primeros e-CF. La app y el alta e-CF guardan el RNC tal como se escribe, asi
 * que se limpia aqui, para el emisor y para el comprador.
 */
export function onlyDigits(value: string | null | undefined): string {
  return (value ?? "").replace(/\D/g, "");
}

/**
 * Sucursal del emisor (DGII `Sucursal`, max 20). Sale de `branch_name`, que
 * muchos negocios llenan con la misma razon social o nombre comercial: eso no
 * identifica ninguna sucursal, asi que no se manda (el campo es opcional). Si
 * es un nombre de sucursal de verdad, se recorta a 20 en vez de dejar que
 * Alanube rechace el comprobante.
 */
export function branchOfficeFor(sender: Sender): string | undefined {
  const branch = cleanText(sender.branchOffice ?? "");
  if (!branch) return undefined;
  const same = (other: string | undefined) =>
    cleanText(other ?? "").toLowerCase() === branch.toLowerCase();
  if (same(sender.companyName) || same(sender.tradename)) return undefined;
  return clip(branch, 20);
}

export interface Sender {
  rnc: string;
  companyName: string;
  tradename?: string;
  address: string;
  branchOffice?: string;
  mail?: string;
}

export interface OrderItem {
  id: string;
  product_id: string | null;
  product_name: string | null;
  sku: string | null;
  quantity: number;
  unit_price: number;
  tax_rate: number;
  tax: number | null;
  subtotal: number | null;
  discounts: number | null;
}

export interface EcfTaxBreakdown {
  itbisAmount: number;
  taxableAmount: number;
  effectiveRatePct: number;
  /** Tasa e-CF por item: alimenta el billingIndicator de cada linea. */
  ratePctByItem: Map<string, number>;
  /** Impuestos cobrados que NO entran al e-CF (Ley 10%). */
  excludedTaxAmount?: number;
  excludedTaxName?: string | null;
}

/** Dias calendario entre dos fechas YYYY-MM-DD. 0 si alguna no es fecha. */
function daysBetween(fromIso: string, toIso: string): number {
  const from = Date.parse(`${fromIso}T00:00:00Z`);
  const to = Date.parse(`${toIso}T00:00:00Z`);
  if (Number.isNaN(from) || Number.isNaN(to)) return 0;
  return Math.round((to - from) / 86_400_000);
}

/**
 * Cuadra el monto NO facturable (la propina de ley) contra el total que de
 * verdad se le cobro al cliente.
 *
 * Por que hace falta: el desglose se guarda ya redondeado al centavo POR LINEA
 * de impuesto, y esas piezas no siempre reconstruyen el precio de menu. Caso
 * real, e-CF E310000000002 de Tropella: un EXPRESSO DOBLE de RD$125.00 con
 * tasa inclusiva 28% queda como 97.66 + 17.58 + 9.77 = 125.01. El comprobante
 * declaraba `payValue` 800.01 contra 800.00 cobrados, y la DGII cuadra el
 * ValorPagar contra MontoPeriodo (observacion 11153).
 *
 * El residuo se absorbe AQUI a proposito: es la unica linea del comprobante
 * que no se declara como base gravada ni como ITBIS, asi que moverla un
 * centavo no altera nada de lo que la DGII liquida.
 *
 * Solo absorbe residuo de redondeo — a lo sumo un centavo por linea. Una
 * diferencia mayor no es redondeo sino un concepto que el desglose no modela
 * (una propina voluntaria, un descuento suelto); meterla en la propina de ley
 * la declararia mal, asi que se deja el descuadre a la vista.
 */
export function reconcileNonBillable(
  nonBillable: number,
  declaredTotal: number,
  chargedTotal: number,
  lineCount: number,
): number {
  if (nonBillable <= 0 || !(chargedTotal > 0)) return nonBillable;

  const drift = r2(chargedTotal - declaredTotal - nonBillable);
  if (drift === 0) return nonBillable;

  // +1 para el redondeo del propio total, ademas de un centavo por linea.
  const tolerance = r2((lineCount + 1) * 0.01);
  if (Math.abs(drift) > tolerance) return nonBillable;

  const ajustado = r2(nonBillable + drift);
  return ajustado > 0 ? ajustado : nonBillable;
}

/**
 * Bloque `sender` del e-CF. Los textos van recortados al largo maximo del
 * esquema e-CF. Alanube valida ese largo ANTES de mandar a la DGII y responde
 * 400: el documento muere como rechazado y el e-NCF queda sin usar. Paso con
 * 007 BAR & SNACK (2026-11-03): `businesses.branch_name` = "007 BAR & SNACK,
 * S.R.L" (22) en `branchOffice` (max 20) tumbo 27 comprobantes seguidos.
 */
function senderPayloadFor(sender: Sender, stampDate: string): Record<string, unknown> {
  const senderPayload: Record<string, unknown> = {
    rnc: onlyDigits(sender.rnc),
    companyName: clip(sender.companyName, 150),
    address: clip(sender.address, 100),
    stampDate,
  };
  if (sender.tradename) senderPayload.tradename = clip(sender.tradename, 150);
  const branchOffice = branchOfficeFor(sender);
  if (branchOffice) senderPayload.branchOffice = branchOffice;
  const mail = cleanText(sender.mail ?? "");
  if (mail) senderPayload.mail = mail;
  return senderPayload;
}

export function buildAlanubePayload(
  doc: FiscalDocument,
  sender: Sender,
  items: OrderItem[],
  ecfBreakdown: EcfTaxBreakdown | null,
  /**
   * ULID de la empresa en Alanube. Va en el CUERPO como `company.id` — no en
   * un header ni en la ruta. Es lo que le dice a Alanube que emita por una
   * compañía distinta a la principal de la cuenta. Sin esto, una empresa
   * `associated` (cada cliente de MangoPOS lo es) se emite contra la principal
   * y Alanube devuelve AP1016 "Sender RNC not match with company
   * identification", porque el RNC del sender es el del cliente y el de la
   * compañía resuelta es el de MangoPOS.
   */
  alanubeCompanyId?: string | null,
  /**
   * Fecha de vencimiento de la secuencia e-NCF, tal como la autorizo la DGII
   * (`ncf_sequences.expiration_date`, formato YYYY-MM-DD). NO se inventa: la
   * DGII la valida contra la autorizacion del rango y devuelve el codigo 145
   * ("Fecha de vencimiento de secuencia invalida") si no cuadra. Si no viene,
   * el campo no se manda — `emit-document` bloquea antes la emision de los
   * tipos que la exigen para no quemar un e-NCF en un rechazo seguro.
   */
  sequenceDueDate?: string | null,
  /**
   * Comprobante que la nota de credito anula. Obligatorio para E34: la DGII
   * valida el e-NCF referenciado y Alanube retiene la nota hasta que ese
   * documento llegue a un estado final (AP3012 si fue rechazado).
   */
  modifiedDoc?: ModifiedDocumentRef | null,
): Record<string, unknown> {
  const stampDate = (doc.issued_at ?? new Date().toISOString()).slice(0, 10);
  const isE31OrCreditDoc = doc.ncf_type === "E31";
  const totalAbove250k = Number(doc.total ?? 0) >= 250_000;
  const buyerRequired = isE31OrCreditDoc || (doc.ncf_type === "E32" && totalAbove250k);

  const idDoc: Record<string, unknown> = {
    encf: doc.ncf_number,
    // La nota de debito es SOLO el documento: el cargo queda a credito y se
    // cobra aparte (decision del dueno, 16-nov-2026).
    paymentType: isDebitNoteType(doc.ncf_type) ? 2 : 1,
    incomeType: 1,
  };
  // E32 (consumo) va SIN fecha de vencimiento a proposito: la DGII no se la
  // asigna (la autorizacion dice "N/A"), y el esquema de notas de credito
  // tampoco tiene el campo. Donde SI va, tiene que ser LA DE LA AUTORIZACION,
  // no una calculada.
  if (TYPES_WITH_SEQUENCE_DUE_DATE.includes(doc.ncf_type) && sequenceDueDate) {
    idDoc.sequenceDueDate = sequenceDueDate.slice(0, 10);
  }

  // ── Nota de credito ────────────────────────────────────────────────────
  // creditNoteIndicator = 1 cuando la nota sale mas de 30 dias calendario
  // despues del comprobante que anula: pasado ese plazo la DGII no deja
  // rebajar el ITBIS. Se calcula, no se pregunta.
  let informationReference: Record<string, unknown> | undefined;
  if (isNoteType(doc.ncf_type)) {
    const modifiedDate = (modifiedDoc?.issued_at ?? "").slice(0, 10);
    // Solo la de credito: la de debito no tiene el indicador.
    if (isCreditNoteType(doc.ncf_type)) {
      idDoc.creditNoteIndicator = daysBetween(modifiedDate, stampDate) > 30 ? 1 : 0;
    }
    if (modifiedDoc) {
      informationReference = {
        ncfModified: modifiedDoc.ncf_number,
        ncfModifiedDate: modifiedDate,
        // Credito: 1 = anula el comprobante (la DGII exige total IGUAL al
        // original). Debito: 3 = corrige montos (suma el cargo).
        modificationCode: doc.modification_code ?? (isDebitNoteType(doc.ncf_type) ? 3 : 1),
      };
      // `reasonForModification` es el nombre en Alanube (max 90). Antes se
      // mandaba `modificationReason`, que Alanube ignora: el motivo de las
      // notas de credito nunca llegaba a la DGII.
      const reason = clip(doc.modification_reason ?? "", MAX_MODIFICATION_REASON);
      if (reason) informationReference.reasonForModification = reason;
    }
  }

  const senderPayload = senderPayloadFor(sender, stampDate);

  let buyer: Record<string, unknown> | undefined;
  if (buyerRequired || doc.customer_rnc || (doc.customer_name && doc.customer_name !== "Consumidor Final")) {
    buyer = { companyName: clip(doc.customer_name || "Consumidor Final", 150) };
    const buyerRnc = onlyDigits(doc.customer_rnc);
    if (buyerRnc) buyer.rnc = buyerRnc;
    if (doc.customer_address) buyer.address = clip(doc.customer_address, 100);
  }

  const amountOf = (it: OrderItem): number =>
    Number(it.subtotal ?? Number(it.quantity ?? 1) * Number(it.unit_price ?? 0));

  // DGII rechaza lineas en cero o negativas (AP10073). Las lineas negativas
  // vienen del modelo de ofertas, que mete la unidad gratis como linea en
  // negativo. Un descuento va en el campo de descuento de la linea, nunca
  // como una linea aparte, asi que aqui simplemente no se declaran.
  const billable = items.filter((it) => amountOf(it) > 0);

  const itbis = ecfBreakdown?.itbisAmount ?? Number(doc.itbis_amount ?? 0);
  const itbisRate = Math.round(ecfBreakdown?.effectiveRatePct ?? 18);

  // IndicadorMontoGravado (validacion 176 de la DGII: "el campo del area IdDoc
  // no es valido" cuando falta). Es condicional a que el comprobante lleve
  // ITBIS, y dice si el monto de CADA LINEA ya lo incluye.
  //
  // Va en 0 siempre: `itemAmount` es la base imponible y `unitPriceItem` se
  // deriva de ella, asi que las lineas NUNCA llevan el impuesto adentro (por
  // eso el ITBIS viaja aparte en `totals`). Mandar 1 haria que la DGII
  // recalculara la base sacandole el impuesto a lo que ya es base.
  //
  // E32 queda fuera A PROPOSITO: hoy pasa sin el campo en produccion y no se
  // toca lo que ya funciona; el 176 solo aparecio en E31.
  if (doc.ncf_type !== "E32" && itbis > 0) {
    idDoc.taxAmountIndicator = 0;
  }

  // Las lineas se reconcilian contra su propia suma redondeada, NO contra
  // `taxable`. Cuando todo el pedido esta gravado las dos cifras son la
  // misma (taxable es toFixed(2) de esa suma). Pero si el negocio tiene
  // productos sin impuesto vinculado en menu_item_taxes, `taxable` solo
  // cuenta los gravados y quedaria por debajo de la suma de lineas: forzar
  // el ajuste contra ese numero deformaria montos que estan bien. La
  // diferencia entre ambos es la porcion exenta y va en `exemptAmount`.
  const reconcileTarget = r2(
    billable.reduce((acc, it) => acc + amountOf(it), 0),
  );

  const amounts = roundAndReconcile(billable.map(amountOf), reconcileTarget);

  // El indicador sale de la tasa ITBIS que de verdad entra al e-CF, NO de
  // `order_items.tax_rate`: ese guarda la tasa TOTAL cobrada (ITBIS 18 +
  // Ley 10 = 28) y 28 no cae en ningun rango de ITBIS, asi que la linea
  // salia declarada EXENTA mientras el encabezado llevaba itbis_amount.
  // Con desglose, un item sin linea de ITBIS no pago ITBIS (menu_item_taxes
  // es la unica fuente: sin vinculo = ITBIS 0) y es exento aunque su tax_rate
  // diga otra cosa. Sin desglose (orden legacy, o ningun item con impuesto
  // vinculado) se cae a tax_rate como antes.
  const indicators = billable.map((it) =>
    billingIndicatorFromTaxRate(
      ecfBreakdown != null ? (ecfBreakdown.ratePctByItem.get(it.id) ?? 0) : it.tax_rate,
    )
  );

  // Base gravada y exento salen de las MISMAS lineas que se declaran: la DGII
  // exige MontoExento = suma de MontoItem con indicador 4 (codigo 1960) y la
  // base gravada = suma de las gravadas. Antes se tomaban de otro lado:
  //  - el exento se derivaba como (lineas - base) o, sin desglose, de
  //    `fiscal_documents.tax_exempt`, que NADIE escribe (default 0): un cafe
  //    211.86 + agua 100 declaraba totalAmount 250 con lineas de 311.86, y
  //    Tropella E310000000066 («catering» RD$1 sin impuesto) declaraba
  //    exento 0 con su unica linea exenta;
  //  - la base, sin desglose, salia de `taxable_amount`, que la POS llena con
  //    la base aunque no haya ITBIS (ese mismo E31 declaraba gravado 1.00).
  // Sin lineas declarables (se manda «Venta general») queda lo de antes.
  const sumLines = (taxed: boolean): number =>
    r2(amounts.reduce((acc, amt, idx) => ((indicators[idx] !== 4) === taxed ? acc + amt : acc), 0));
  const taxable = billable.length > 0
    ? sumLines(true)
    : ecfBreakdown?.taxableAmount ?? Number(doc.taxable_amount ?? 0);
  const exempt = billable.length > 0
    ? sumLines(false)
    : ecfBreakdown != null ? 0 : Number(doc.tax_exempt ?? 0);

  const itemDetails: Array<Record<string, unknown>> = billable.length > 0
    ? billable.map((it, idx) => {
        // `itemAmount` es la base imponible (subtotal). El precio unitario
        // tiene que ser coherente con ella: mandar `unit_price` crudo declara
        // el precio CON impuesto cuando tax_mode es inclusive, y entonces
        // cantidad x precio != monto de linea.
        const qty = Number(it.quantity ?? 1);
        const unitPrice = qty > 0 ? r2(amounts[idx] / qty) : r2(amounts[idx]);

        return {
          lineNumber: idx + 1,
          billingIndicator: indicators[idx],
          itemName: (it.product_name ?? "Producto").slice(0, 80),
          goodServiceIndicator: 1,
          quantityItem: qty,
          unitPriceItem: unitPrice,
          itemAmount: amounts[idx],
        };
      })
    : [{
        lineNumber: 1,
        billingIndicator: billingIndicatorFromTaxRate(0.18),
        itemName: "Venta general",
        goodServiceIndicator: 1,
        quantityItem: 1,
        unitPriceItem: r2(Number(doc.total ?? 0)),
        itemAmount: r2(Number(doc.total ?? 0)),
      }];

  const declaredTotal = ecfBreakdown != null
    ? r2(taxable + itbis + exempt)
    : Number(doc.total ?? 0);

  // La propina de ley se le cobro al cliente pero no forma parte de la base
  // gravada ni del ITBIS. DGII la recibe como linea NO FACTURABLE
  // (`billingIndicator: 0`), que es lo que alimenta `nonBillableAmount`; asi
  // `payValue` (valor cobrado) cuadra con el ticket que se lleva el cliente
  // sin deformar `totalAmount`, que Alanube define como
  // "Monto Gravado Total + Monto exento + Total ITBIS + Impuesto adicional".
  //
  // El monto se cuadra contra `doc.total` — lo que de verdad se cobro — porque
  // sumar las lineas de impuesto YA redondeadas no siempre da esa cifra.
  const nonBillable = reconcileNonBillable(
    r2(Number(ecfBreakdown?.excludedTaxAmount ?? 0)),
    declaredTotal,
    Number(doc.total ?? 0),
    billable.length,
  );
  if (nonBillable > 0) {
    itemDetails.push({
      lineNumber: itemDetails.length + 1,
      billingIndicator: 0,
      itemName: (ecfBreakdown?.excludedTaxName ?? "Propina legal").slice(0, 80),
      goodServiceIndicator: 2, // 2 = Servicio
      quantityItem: 1,
      unitPriceItem: nonBillable,
      itemAmount: nonBillable,
    });
  }

  const totals: Record<string, unknown> = {
    totalAmount: r2(declaredTotal),
  };
  if (nonBillable > 0) {
    totals.nonBillableAmount = nonBillable;
    // MontoPeriodo: Alanube lo define como "suma de Monto Total y Monto no
    // Facturable". Faltaba, y sin el la DGII cuadra el ValorPagar contra el
    // MontoTotal pelado — le sobra la propina y devuelve la observacion 11153
    // ("ValorPagar no coincide con SaldoAnterior + MontoAvancePago +
    // MontoTotal"). Con MontoPeriodo declarado, los tres numeros cierran:
    // 736.22 facturable + 63.78 de Ley = 800.00 cobrado.
    totals.amountPeriod = r2(declaredTotal + nonBillable);
    totals.payValue = r2(declaredTotal + nonBillable);
  }
  if (taxable > 0) {
    totals.totalTaxedAmount = r2(taxable);
    totals.i1AmountTaxed = r2(taxable);
    totals.itbisS1 = itbisRate;
    totals.itbis1Total = r2(itbis);
    totals.itbisTotal = r2(itbis);
  }
  if (exempt > 0) totals.exemptAmount = r2(exempt);

  const payload: Record<string, unknown> = {
    idDoc,
    sender: senderPayload,
    totals,
    itemDetails,
  };
  if (buyer) payload.buyer = buyer;
  if (informationReference) payload.informationReference = informationReference;
  if (alanubeCompanyId) payload.company = { id: alanubeCompanyId };

  return payload;
}

// ── Compras (E41) y gastos menores (E43) ────────────────────────────────────

/** Una linea de fiscal_document_items de un comprobante de compras o gasto. */
export interface ExpenseLine {
  name: string;
  quantity: number;
  unitPrice: number;
  /** Base, sin ITBIS. */
  amount: number;
  /** 18 o 0. */
  itbisRate: number;
  itbis: number;
  /** 1 bien, 2 servicio. */
  goodService: number;
  itbisWithheld: number;
  isrWithheld: number;
}

/**
 * Payload de `/purchases` (E41) y `/minor-expenses` (E43). Va aparte del de
 * ventas a proposito: los dos esquemas son distintos (Alanube DOM v1).
 *
 * E41: el `buyer` es el PROVEEDOR (rnc o cedula obligatorio); cada linea lleva
 * `retention` (indicador 1 = el negocio es agente de retencion) con el ITBIS y
 * el ISR retenidos de esa linea, y los totales `itbisTotalRetained` /
 * `isrTotalRetention`. Sin `incomeType`: no es un ingreso.
 *
 * E43: sin `buyer` y TODO exento (`billingIndicator` 4 obligatorio): los
 * totales son solo `totalAmount` y `exemptAmount`.
 *
 * Los montos salen de las lineas guardadas por fn_issue_expense_document, que
 * ya los calculo y redondeo: aqui solo se declaran.
 */
export function buildExpenseDocumentPayload(
  doc: FiscalDocument,
  sender: Sender,
  lines: ExpenseLine[],
  alanubeCompanyId?: string | null,
  sequenceDueDate?: string | null,
): Record<string, unknown> {
  const stampDate = (doc.issued_at ?? new Date().toISOString()).slice(0, 10);
  const isPurchase = doc.ncf_type === "E41";

  const taxable = r2(lines.filter((l) => l.itbisRate > 0).reduce((a, l) => a + l.amount, 0));
  const exempt = r2(lines.filter((l) => !(l.itbisRate > 0)).reduce((a, l) => a + l.amount, 0));
  const itbis = isPurchase ? r2(lines.reduce((a, l) => a + l.itbis, 0)) : 0;

  const idDoc: Record<string, unknown> = {
    encf: doc.ncf_number,
    paymentType: doc.payment_type === 2 ? 2 : 1,
  };
  if (sequenceDueDate) idDoc.sequenceDueDate = sequenceDueDate.slice(0, 10);
  // Mismo criterio que en ventas: las lineas declaran la base, sin ITBIS.
  if (isPurchase && itbis > 0) idDoc.taxAmountIndicator = 0;

  const itemDetails = lines.map((l, idx) => {
    const item: Record<string, unknown> = {
      lineNumber: idx + 1,
      billingIndicator: isPurchase && l.itbisRate > 0 ? 1 : 4,
    };
    if (isPurchase) {
      const retention: Record<string, unknown> = { indicatorAgentWithholdingPerception: 1 };
      if (l.itbisWithheld > 0) retention.itbisAmountWithheld = r2(l.itbisWithheld);
      // Alanube solo admite ISR retenido en lineas de servicio.
      if (l.isrWithheld > 0 && l.goodService === 2) retention.isrAmountWithheld = r2(l.isrWithheld);
      item.retention = retention;
    }
    item.itemName = clip(l.name || "Concepto", 80);
    item.goodServiceIndicator = l.goodService === 2 ? 2 : 1;
    item.quantityItem = l.quantity > 0 ? l.quantity : 1;
    item.unitPriceItem = l.unitPrice;
    item.itemAmount = r2(l.amount);
    return item;
  });

  const totals: Record<string, unknown> = {
    totalAmount: r2(taxable + exempt + itbis),
  };
  if (isPurchase) {
    if (taxable > 0) {
      totals.totalTaxedAmount = taxable;
      totals.i1AmountTaxed = taxable;
      totals.itbisS1 = 18;
      totals.itbis1Total = itbis;
      totals.itbisTotal = itbis;
    }
    if (exempt > 0) totals.exemptAmount = exempt;
    const itbisRetained = r2(lines.reduce((a, l) => a + l.itbisWithheld, 0));
    const isrRetained = r2(lines.reduce((a, l) => a + (l.goodService === 2 ? l.isrWithheld : 0), 0));
    if (itbisRetained > 0) totals.itbisTotalRetained = itbisRetained;
    if (isrRetained > 0) totals.isrTotalRetention = isrRetained;
  } else {
    // Obligatorio en el E43, y es todo el monto.
    totals.exemptAmount = exempt;
  }

  const payload: Record<string, unknown> = {
    idDoc,
    sender: senderPayloadFor(sender, stampDate),
    totals,
    itemDetails,
  };
  if (isPurchase) {
    // En el comprobante de compras el comprador del e-CF es el proveedor.
    payload.buyer = {
      rnc: onlyDigits(doc.customer_rnc),
      companyName: clip(doc.customer_name || "Proveedor", 150),
    };
  }
  if (alanubeCompanyId) payload.company = { id: alanubeCompanyId };
  return payload;
}

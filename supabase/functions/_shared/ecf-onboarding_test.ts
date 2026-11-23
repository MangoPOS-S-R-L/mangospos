import { assert, assertEquals } from "https://deno.land/std@0.208.0/assert/mod.ts";
import {
  buildCompanyPayload,
  buildWebhooks,
  companiesMatchingRnc,
  companyShareConflict,
  defaultNcfTypeFor,
  hasUsableEcfSequence,
  MAX_CERTIFICATE_BYTES,
  missingForClientRequest,
  parseAssociatedPage,
  parseProviderInfo,
  planSequenceWrite,
  requestStage,
  suggestEcfTypes,
  summarizeCompany,
  TaxpayerData,
  validateCertificate,
  validateEnablingXml,
  validateRequestContact,
  validateRequestDetails,
  validateBusinessAddress,
  validateSplitInput,
  validateTaxpayer,
} from "./ecf-onboarding.ts";

const TODAY = "2026-09-17";
const WEBHOOK_URL = "https://supabase.mangopos.do/functions/v1/alanube-webhook";

function errorsOf<T>(r: { ok: true; value: T } | { ok: false; errors: string[] }): string[] {
  return r.ok ? [] : r.errors;
}

/** base64 de bytes arbitrarios, arrancando como un DER real (0x30). */
function fakeP12(size = 64, firstByte = 0x30): string {
  const bytes = new Uint8Array(size);
  bytes[0] = firstByte;
  for (let i = 1; i < size; i++) bytes[i] = i % 251;
  return btoa(String.fromCharCode(...bytes));
}

// Datos reales de Tropella: la direccion FISCAL es Gurabo, no el local.
const TROPELLA: TaxpayerData = {
  rnc: "133328828",
  legal_name: "TROPELLA COFFEE SRL",
  trade_name: "Tropella Coffee",
  fiscal_address: "GREGORIO LUPERON, No. B 4, GURABO",
  province: "Santiago",
  municipality: "Santiago de los Caballeros",
  email: "tropela.cocktails01@gmail.com",
};

// ── Datos del contribuyente ────────────────────────────────────────────────

Deno.test("taxpayer: RNC con guiones se normaliza a digitos", () => {
  const r = validateTaxpayer({ rnc: "1-33-32882-8" });
  assert(r.ok);
  assertEquals(r.value.rnc, "133328828");
});

Deno.test("taxpayer: acepta cedula de 11 digitos (persona fisica)", () => {
  assert(validateTaxpayer({ rnc: "001-1234567-8" }).ok);
});

Deno.test("taxpayer: RNC de 8 digitos no pasa", () => {
  assertEquals(errorsOf(validateTaxpayer({ rnc: "13332882" })).length, 1);
});

Deno.test("taxpayer: RNC con letras y sin digitos no se acepta callado", () => {
  assertEquals(errorsOf(validateTaxpayer({ rnc: "pendiente" })).length, 1);
});

Deno.test("taxpayer: borrador incompleto se puede guardar", () => {
  const r = validateTaxpayer({ legal_name: "  Tropella   Coffee SRL " });
  assert(r.ok);
  assertEquals(r.value.legal_name, "Tropella Coffee SRL");
  assertEquals(r.value.rnc, null);
});

Deno.test("taxpayer: para dar de alta exige RNC, razon social y direccion fiscal", () => {
  const errs = errorsOf(validateTaxpayer({ email: "a@b.co" }, { forRegistration: true }));
  assertEquals(errs.length, 3);
});

Deno.test("taxpayer: direccion de mas de 100 caracteres la rechaza Alanube", () => {
  const errs = errorsOf(validateTaxpayer({ fiscal_address: "x".repeat(101) }));
  assertEquals(errs.length, 1);
});

Deno.test("taxpayer: correo invalido", () => {
  assertEquals(errorsOf(validateTaxpayer({ email: "tropela@" })).length, 1);
});

// ── Certificado ────────────────────────────────────────────────────────────

Deno.test("certificado: .p12 valido", () => {
  const r = validateCertificate({
    filename: "Firma Tropella.P12",
    content_base64: fakeP12(),
    password: "sEcR3T",
  });
  assert(r.ok);
  assertEquals(r.value.extension, "p12");
  assertEquals(r.value.name, "Firma Tropella");
});

Deno.test("certificado: acepta data URL del navegador y la limpia", () => {
  const content = fakeP12();
  const r = validateCertificate({
    filename: "firma.pfx",
    content_base64: `data:application/x-pkcs12;base64,${content}`,
    password: "x",
  });
  assert(r.ok);
  assertEquals(r.value.content, content);
});

Deno.test("certificado: un PDF renombrado no pasa", () => {
  const r = validateCertificate({
    filename: "firma.p12",
    content_base64: fakeP12(64, 0x25), // '%' de %PDF
    password: "x",
  });
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("certificado: extension equivocada", () => {
  const r = validateCertificate({ filename: "firma.pdf", content_base64: fakeP12(), password: "x" });
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("certificado: sin contrasena", () => {
  const r = validateCertificate({ filename: "firma.p12", content_base64: fakeP12(), password: "" });
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("certificado: la contrasena no se recorta", () => {
  const r = validateCertificate({ filename: "firma.p12", content_base64: fakeP12(), password: " clave " });
  assert(r.ok);
  assertEquals(r.value.password, " clave ");
});

Deno.test("certificado: demasiado grande", () => {
  const r = validateCertificate({
    filename: "firma.p12",
    content_base64: fakeP12(MAX_CERTIFICATE_BYTES + 3),
    password: "x",
  });
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("certificado: base64 roto", () => {
  const r = validateCertificate({ filename: "firma.p12", content_base64: "no-es-base64!", password: "x" });
  assertEquals(errorsOf(r).length, 1);
});

// ── Payload de alta ────────────────────────────────────────────────────────

Deno.test("alta: siempre asociada, con webhooks y direccion fiscal", () => {
  const cert = validateCertificate({ filename: "firma.p12", content_base64: fakeP12(), password: "s" });
  assert(cert.ok);
  const p = buildCompanyPayload(TROPELLA, cert.value, buildWebhooks(WEBHOOK_URL, "secreto"));

  assertEquals(p.type, "associated");
  assertEquals(p.identification, "133328828");
  assertEquals(p.address, "GREGORIO LUPERON, No. B 4, GURABO");
  assertEquals(p.tradeName, "Tropella Coffee");

  const hooks = p.webhooks as ReturnType<typeof buildWebhooks>;
  assertEquals(hooks.documents.emissionFinished.url, WEBHOOK_URL);
  assertEquals(hooks.general.governmentStatusChanged.headers["X-Webhook-Secret"], "secreto");
  // El preflight de provision-ecf busca la ruta del webhook dentro del JSON.
  assert(JSON.stringify(p.webhooks).includes("/functions/v1/alanube-webhook"));
});

Deno.test("alta: opcionales vacios no viajan", () => {
  const cert = validateCertificate({ filename: "firma.p12", content_base64: fakeP12(), password: "s" });
  assert(cert.ok);
  const p = buildCompanyPayload(
    { ...TROPELLA, trade_name: null, province: null, municipality: null, email: null },
    cert.value,
    buildWebhooks(WEBHOOK_URL, "s"),
  );
  assertEquals("tradeName" in p, false);
  assertEquals("email" in p, false);
});

// ── Empresas asociadas ─────────────────────────────────────────────────────

Deno.test("asociadas: parsea la pagina y el cursor", () => {
  const page = parseAssociatedPage({
    metadata: { from: null, to: "01NEXT", results_count: 2 },
    associatedCompanies: [
      { id: "01M11V7B6J4X6FQ5SRAFPVPATV", identification: "133328828", name: "TROPELLA COFFEE SRL" },
      { id: "01OTRA", identification: "101010101" },
      { sinId: true },
    ],
  });
  assertEquals(page.companies.length, 2);
  assertEquals(page.next, "01NEXT");
});

Deno.test("asociadas: ultima pagina no tiene cursor", () => {
  assertEquals(parseAssociatedPage({ metadata: { to: null }, associatedCompanies: [] }).next, null);
  assertEquals(parseAssociatedPage(null).companies.length, 0);
});

Deno.test("asociadas: coincide por RNC aunque venga con guiones", () => {
  const list = [
    { id: "a", identification: "133328828" },
    { id: "b", identification: "133679345" },
  ];
  assertEquals(companiesMatchingRnc(list, "1-33-32882-8").map((c) => c.id), ["a"]);
  assertEquals(companiesMatchingRnc(list, "").length, 0);
});

// ── Secuencias ─────────────────────────────────────────────────────────────

Deno.test("secuencia: E31 de Tropella tal como vino en la autorizacion", () => {
  const r = planSequenceWrite(
    {
      ncf_type: "e31",
      range_start: 1,
      range_end: 100,
      expiration_date: "2027-12-31",
      authorization_number: "6005460440",
    },
    null,
    TODAY,
  );
  assert(r.ok);
  assertEquals(r.value.kind, "insert");
  if (r.value.kind !== "insert") return;
  assertEquals(r.value.row.ncf_type, "E31");
  assertEquals(r.value.row.prefix, "E31");
  assertEquals(r.value.row.serie, "E");
  assertEquals(r.value.row.current_number, 0);
  assertEquals(r.value.row.authorized_by, "6005460440");
});

Deno.test("secuencia: E31 sin vencimiento no se carga (DGII 145)", () => {
  const r = planSequenceWrite({ ncf_type: "E31", range_start: 1, range_end: 100 }, null, TODAY);
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("secuencia: E32 va sin vencimiento (la DGII pone N/A)", () => {
  const r = planSequenceWrite({ ncf_type: "E32", range_start: 1, range_end: 1000 }, null, TODAY);
  assert(r.ok);
  if (r.value.kind !== "insert") return;
  assertEquals(r.value.row.expiration_date, null);
});

Deno.test("secuencia: E34 tampoco exige vencimiento", () => {
  assert(planSequenceWrite({ ncf_type: "E34", range_start: 1, range_end: 50 }, null, TODAY).ok);
});

Deno.test("secuencia: E41 compras y E43 gastos menores se cargan, con vencimiento", () => {
  for (const t of ["E41", "E43"]) {
    assertEquals(errorsOf(planSequenceWrite({ ncf_type: t, range_start: 1, range_end: 50 }, null, TODAY)).length, 1, t);
    assert(
      planSequenceWrite({ ncf_type: t, range_start: 1, range_end: 50, expiration_date: "2027-12-31" }, null, TODAY).ok,
      t,
    );
  }
});

Deno.test("secuencia: autorizacion vencida", () => {
  const r = planSequenceWrite(
    { ncf_type: "E31", range_start: 1, range_end: 100, expiration_date: "2026-09-16" },
    null,
    TODAY,
  );
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("secuencia: fecha imposible", () => {
  const r = planSequenceWrite(
    { ncf_type: "E31", range_start: 1, range_end: 100, expiration_date: "2027-02-30" },
    null,
    TODAY,
  );
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("secuencia: tipos de papel no se cargan por aqui", () => {
  assertEquals(errorsOf(planSequenceWrite({ ncf_type: "B02", range_start: 1, range_end: 10 }, null, TODAY)).length, 1);
});

Deno.test("secuencia: rango al reves", () => {
  assertEquals(errorsOf(planSequenceWrite({ ncf_type: "E32", range_start: 10, range_end: 5 }, null, TODAY)).length, 1);
});

Deno.test("secuencia: numeros quemados fuera del sistema arrancan despues", () => {
  const r = planSequenceWrite({ ncf_type: "E32", range_start: 1, range_end: 1000, last_used: 2 }, null, TODAY);
  assert(r.ok);
  if (r.value.kind !== "insert") return;
  assertEquals(r.value.row.current_number, 2);
});

Deno.test("secuencia: segundo lote empieza en 101", () => {
  const r = planSequenceWrite(
    { ncf_type: "E31", range_start: 101, range_end: 200, expiration_date: "2027-12-31" },
    null,
    TODAY,
  );
  assert(r.ok);
  if (r.value.kind !== "insert") return;
  assertEquals(r.value.row.current_number, 100);
});

Deno.test("secuencia existente: corrige el rango sin tocar lo emitido", () => {
  // El caso real: se cargo range_end=1000 y la DGII solo autorizo 100.
  const r = planSequenceWrite(
    { ncf_type: "E31", range_start: 1, range_end: 100, expiration_date: "2027-12-31" },
    { id: "seq1", range_start: 1, range_end: 1000, current_number: 2 },
    TODAY,
  );
  assert(r.ok);
  assertEquals(r.value.kind, "update");
  if (r.value.kind !== "update") return;
  assertEquals(r.value.patch.range_end, 100);
  assertEquals("current_number" in r.value.patch, false);
});

Deno.test("secuencia existente: no deja cerrar el rango antes de lo ya usado", () => {
  const r = planSequenceWrite(
    { ncf_type: "E32", range_start: 1, range_end: 5 },
    { id: "seq1", range_start: 1, range_end: 1000, current_number: 12 },
    TODAY,
  );
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("secuencia existente: last_used menor nunca baja la numeracion", () => {
  const r = planSequenceWrite(
    { ncf_type: "E32", range_start: 1, range_end: 1000, last_used: 3 },
    { id: "seq1", range_start: 1, range_end: 1000, current_number: 12 },
    TODAY,
  );
  assert(r.ok);
  if (r.value.kind !== "update") return;
  assertEquals("current_number" in r.value.patch, false);
});

Deno.test("secuencia existente: last_used mayor la adelanta", () => {
  const r = planSequenceWrite(
    { ncf_type: "E32", range_start: 1, range_end: 1000, last_used: 20 },
    { id: "seq1", range_start: 1, range_end: 1000, current_number: 12 },
    TODAY,
  );
  assert(r.ok);
  if (r.value.kind !== "update") return;
  assertEquals(r.value.patch.current_number, 20);
});

// ── Modalidad ──────────────────────────────────────────────────────────────

Deno.test("modalidad: igual que la POS", () => {
  assertEquals(defaultNcfTypeFor("B02", true), "E32");
  assertEquals(defaultNcfTypeFor("B01", true), "E32");
  assertEquals(defaultNcfTypeFor("E31", true), "E31");
  assertEquals(defaultNcfTypeFor("E31", false), "B02");
  assertEquals(defaultNcfTypeFor(null, true), "E32");
});

// ── Certificacion DGII ─────────────────────────────────────────────────────

function b64(text: string, bom = false): string {
  const bytes = new TextEncoder().encode(text);
  const all = bom ? new Uint8Array([0xef, 0xbb, 0xbf, ...bytes]) : bytes;
  return btoa(String.fromCharCode(...all));
}

Deno.test("xml: postulacion valida", () => {
  const r = validateEnablingXml({
    kind: "postulation",
    filename: "Postulacion_133328828.XML",
    content_base64: b64('<?xml version="1.0" encoding="utf-8"?><Postulacion/>'),
  });
  assert(r.ok);
  assertEquals(r.value.kind, "postulation");
});

Deno.test("xml: tolera BOM y espacios antes del <", () => {
  const r = validateEnablingXml({
    kind: "declaration",
    filename: "declaracion.xml",
    content_base64: b64("\n  <DeclaracionJurada/>", true),
  });
  assert(r.ok);
});

Deno.test("xml: un PDF con extension .xml no pasa", () => {
  const r = validateEnablingXml({
    kind: "postulation",
    filename: "postulacion.xml",
    content_base64: b64("%PDF-1.7 ..."),
  });
  assertEquals(errorsOf(r).length, 1);
});

Deno.test("xml: tipo desconocido y extension equivocada", () => {
  const r = validateEnablingXml({ kind: "otro", filename: "algo.pdf", content_base64: b64("<a/>") });
  assertEquals(errorsOf(r).length, 2);
});

Deno.test("proveedor: saca los valores del formulario de postulacion", () => {
  const p = parseProviderInfo({
    data: {
      softwareType: { description: "Tipo de software", value: "EXTERNO" },
      softwareName: { value: "Alanube" },
      softwareVersion: { value: 1 },
      providerData: {
        rnc: { value: 132109122 },
        name: { value: "Alanube Soluciones SRL" },
        tradeName: { value: "Alanube Soluciones" },
      },
    },
  });
  assertEquals(p.software_version, "1");
  assertEquals(p.provider_rnc, "132109122");
  assertEquals(p.provider_name, "Alanube Soluciones SRL");
  assertEquals(parseProviderInfo(null).software_name, null);
});

Deno.test("empresa: resumen incluye las URLs para la postulacion", () => {
  const c = summarizeCompany({
    id: "01M1",
    companyUrls: { reception: "https://r", approval: "https://a", authentication: "https://t" },
  });
  assertEquals(c.company_urls?.authentication, "https://t");
});

// ── Solicitud del cliente ──────────────────────────────────────────────────

Deno.test("contacto: telefono dominicano con formato", () => {
  const r = validateRequestContact({ contact_name: " Ana Pérez ", contact_phone: "(809) 555-1234" });
  assert(r.ok);
  assertEquals(r.value.contact_name, "Ana Pérez");
});

Deno.test("contacto: faltan datos o telefono corto", () => {
  assertEquals(errorsOf(validateRequestContact({})).length, 2);
  assertEquals(errorsOf(validateRequestContact({ contact_name: "Ana", contact_phone: "555-1234" })).length, 1);
});

Deno.test("secuencias usables: E31 exige vencimiento vigente, E32 no", () => {
  const today = "2026-09-17";
  const e32 = { ncf_type: "E32", range_end: 1000, current_number: 824, expiration_date: null, is_active: true };
  const e31SinFecha = { ncf_type: "E31", range_end: 100, current_number: 12, expiration_date: null, is_active: true };
  const e31Vencida = { ...e31SinFecha, expiration_date: "2026-09-16" };
  const b02 = { ncf_type: "B02", range_end: 100, current_number: 1, expiration_date: null, is_active: true };
  assertEquals(hasUsableEcfSequence([e32], today), true);
  assertEquals(hasUsableEcfSequence([e31SinFecha, e31Vencida, b02], today), false);
  assertEquals(hasUsableEcfSequence([{ ...e32, current_number: 1000 }], today), false);
});

Deno.test("etapa de la solicitud", () => {
  const base = {
    requested: false,
    hasCompany: false,
    dgiiAuthorized: false,
    usableSequences: false,
    provisioned: false,
    ecfEnabled: false,
  };
  assertEquals(requestStage(base), "none");
  assertEquals(requestStage({ ...base, requested: true }), "company");
  assertEquals(requestStage({ ...base, requested: true, hasCompany: true }), "certification");
  assertEquals(requestStage({ ...base, requested: true, hasCompany: true, dgiiAuthorized: true }), "sequences");
  assertEquals(
    requestStage({ ...base, requested: true, hasCompany: true, dgiiAuthorized: true, usableSequences: true }),
    "activation",
  );
  // Tropella: activada antes de que existieran las solicitudes.
  assertEquals(
    requestStage({ ...base, hasCompany: true, usableSequences: true, provisioned: true, ecfEnabled: true }),
    "active",
  );
});

// ── Requisitos de la solicitud (POS) ──────────────────────────────────────

const DETAILS = {
  phone: "(809) 555-1234",
  legal_rep_name: " Ana  Pérez ",
  branches: [
    { name: "Gurabo", address: "Av. Luperón 4, Santiago" },
    { name: "", address: "" },
  ],
  ecf_types: ["e32", "E31", "E32"],
  ofv_user: "133328828",
  ofv_password: " clave con espacios ",
};

Deno.test("validateRequestDetails: limpia, ordena tipos y descarta filas vacías", () => {
  const r = validateRequestDetails(DETAILS, { hasSavedOfvPassword: false });
  assert(r.ok);
  assertEquals(r.value.legal_rep_name, "Ana Pérez");
  assertEquals(r.value.branches, [{ name: "Gurabo", address: "Av. Luperón 4, Santiago" }]);
  assertEquals(r.value.ecf_types, ["E31", "E32"]);
  // La clave no se recorta.
  assertEquals(r.value.ofv_password, " clave con espacios ");
});

Deno.test("validateRequestDetails: todo vacío lista cada requisito", () => {
  const errors = errorsOf(validateRequestDetails({}, { hasSavedOfvPassword: false }));
  assertEquals(errors.length, 5);
  assert(errors.some((e) => e.includes("representante legal")));
  assert(errors.some((e) => e.includes("clave de la Oficina Virtual")));
});

Deno.test("validateRequestDetails: la clave guardada se conserva si no mandan otra", () => {
  const r = validateRequestDetails({ ...DETAILS, ofv_password: "  " }, { hasSavedOfvPassword: true });
  assert(r.ok);
  assertEquals(r.value.ofv_password, null);
});

Deno.test("validateRequestDetails: sucursal sin dirección y tipo inventado", () => {
  const errors = errorsOf(validateRequestDetails(
    { ...DETAILS, branches: [{ name: "Centro" }], ecf_types: ["E31", "B02"] },
    { hasSavedOfvPassword: false },
  ));
  assertEquals(errors, [
    "Falta la direccion de la sucursal Centro.",
    "Tipo de comprobante desconocido: B02.",
  ]);
});

Deno.test("suggestEcfTypes: equivalentes de la serie B, siempre con E34", () => {
  assertEquals(
    suggestEcfTypes([
      { ncf_type: "B02", is_active: true },
      { ncf_type: "B15", is_active: true },
      { ncf_type: "B01", is_active: false },
    ]),
    ["E32", "E34", "E45"],
  );
  assertEquals(suggestEcfTypes([]), ["E31", "E32", "E34"]);
  assertEquals(suggestEcfTypes([{ ncf_type: "E31" }]), ["E31", "E34"]);
});

Deno.test("missingForClientRequest: provincia, municipio y correo", () => {
  const base = validateTaxpayer({ rnc: "133328828", legal_name: "X", fiscal_address: "Calle 1" });
  assert(base.ok);
  assertEquals(missingForClientRequest(base.value).length, 3);
  assertEquals(
    missingForClientRequest({ ...base.value, province: "Santiago", municipality: "Santiago", email: "a@b.do" }),
    [],
  );
});

Deno.test("companyShareConflict: las sucursales de MangoPOS comparten la empresa; otra app no", () => {
  const a = { kind: "business" as const, id: "a" };
  const b = { kind: "business" as const, id: "b" };
  const ext = { kind: "external" as const, id: "x" };
  // Nadie la usa, o solo el mismo dueño.
  assertEquals(companyShareConflict([], b), null);
  assertEquals(companyShareConflict([b], b), null);
  // Otra sucursal (negocio) la usa: se comparte.
  assertEquals(companyShareConflict([a], b), null);
  assertEquals(companyShareConflict([a, b], b), null);
  // La usa la solicitud de otra app: no.
  assertEquals(companyShareConflict([ext], b), ext);
  assertEquals(companyShareConflict([a, ext], b), ext);
  // Una solicitud de otra app no comparte con nadie.
  assertEquals(companyShareConflict([a], ext), a);
  assertEquals(companyShareConflict([ext], ext), null);
});

Deno.test("direccion del local: limpia, minima y con el tope de Alanube", () => {
  const ok = validateBusinessAddress("  Av. Juan Pablo Duarte,\r\n  Agora Santiago   Center ");
  assert(ok.ok);
  if (ok.ok) assertEquals(ok.value, "Av. Juan Pablo Duarte, Agora Santiago Center");
  assertEquals(validateBusinessAddress("").ok, false);
  assertEquals(validateBusinessAddress(null).ok, false);
  assertEquals(validateBusinessAddress("C/1").ok, false);
  assertEquals(validateBusinessAddress("x".repeat(101)).ok, false);
  assert(validateBusinessAddress("x".repeat(100)).ok);
});


// ── Repartir una autorizacion (20261116_0007) ──────────────────────────────

const A = "00000000-0000-0000-0000-0000000000a1";
const B = "00000000-0000-0000-0000-0000000000B1";

Deno.test("validateSplitInput: reparto valido, normaliza tipo e ids", () => {
  const r = validateSplitInput({
    ncf_type: " e32 ",
    range_start: 10001,
    range_end: 20000,
    expiration_date: "2027-12-31",
    authorization_number: " AUT-1 ",
    allocations: [{ business_id: A, quantity: 6000 }, { business_id: B, quantity: 4000 }],
  }, TODAY);
  assert(r.ok);
  assertEquals(r.value.ncfType, "E32");
  assertEquals(r.value.authorization, "AUT-1");
  assertEquals(r.value.allocations[1].business_id, B.toLowerCase());
});

Deno.test("validateSplitInput: E32 sin vencimiento vale; E31 no (145)", () => {
  const base = { range_start: 1, range_end: 10, allocations: [{ business_id: A, quantity: 10 }] };
  assert(validateSplitInput({ ...base, ncf_type: "E32" }, TODAY).ok);
  assert(errorsOf(validateSplitInput({ ...base, ncf_type: "E31" }, TODAY))[0].includes("145"));
});

Deno.test("validateSplitInput: rechaza suma de mas, todo en 0, repetidas y cantidades rotas", () => {
  const v = (allocations: Array<{ business_id: string; quantity: number }>) =>
    errorsOf(validateSplitInput({ ncf_type: "E32", range_start: 1, range_end: 10, allocations }, TODAY)).join(" ");
  assert(v([{ business_id: A, quantity: 6 }, { business_id: B, quantity: 5 }]).includes("suma 11"));
  assert(v([{ business_id: A, quantity: 0 }]).includes("ninguna sucursal"));
  assert(v([{ business_id: A, quantity: 1 }, { business_id: A.toUpperCase(), quantity: 1 }]).includes("dos veces"));
  assert(v([{ business_id: A, quantity: 1.5 }]).includes("cantidad entera"));
  assert(v([{ business_id: "x", quantity: 1 }]).includes("cantidad entera"));
  assert(v([]).includes("Falta decir"));
});

Deno.test("validateSplitInput: rango, tipo y vencimiento", () => {
  const one = [{ business_id: A, quantity: 1 }];
  assert(errorsOf(validateSplitInput({ ncf_type: "B02", range_start: 1, range_end: 1, allocations: one }, TODAY))
    .some((e) => e.includes("no soportado")));
  assert(errorsOf(validateSplitInput({ ncf_type: "E32", range_start: 10, range_end: 5, allocations: one }, TODAY))
    .some((e) => e.includes("rango autorizado")));
  assert(errorsOf(validateSplitInput({
    ncf_type: "E32", range_start: 1, range_end: 5, expiration_date: "2026-01-01", allocations: one,
  }, TODAY)).some((e) => e.includes("vencio")));
});

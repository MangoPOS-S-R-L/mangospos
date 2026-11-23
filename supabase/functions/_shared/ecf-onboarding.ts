// Alta e-CF desde el panel de MangoPOS: logica PURA (validacion y armado de
// lo que viaja a Alanube y a la BD), sin red ni base de datos, para que sea
// verificable con tests.
//
// Lo consume `ecf-onboarding`, que solo pone el I/O (auth, Alanube, Supabase).

import { normalizeRnc } from "./ecf-preflight.ts";
import { TYPES_WITH_SEQUENCE_DUE_DATE } from "./ecf-payload.ts";

export type Validation<T> =
  | { ok: true; value: T }
  | { ok: false; errors: string[] };

// ── Datos del contribuyente ────────────────────────────────────────────────

export interface TaxpayerInput {
  rnc?: string | null;
  legal_name?: string | null;
  trade_name?: string | null;
  fiscal_address?: string | null;
  province?: string | null;
  municipality?: string | null;
  email?: string | null;
}

/** Lo que se guarda en `ecf_onboarding`. Cualquier campo puede faltar mientras
 *  el operador va capturando; `validateTaxpayer` con `forRegistration` exige
 *  los que Alanube pide para dar de alta. */
export interface TaxpayerData {
  rnc: string | null;
  legal_name: string | null;
  trade_name: string | null;
  fiscal_address: string | null;
  province: string | null;
  municipality: string | null;
  email: string | null;
}

/** Limites del esquema de `POST /company` de Alanube. */
export const MAX_ADDRESS_LENGTH = 100;
export const MAX_EMAIL_LENGTH = 80;

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function clean(v: string | null | undefined): string | null {
  const t = (v ?? "").trim().replace(/\s+/g, " ");
  return t.length > 0 ? t : null;
}

/**
 * Direccion del local (`businesses.address`). Es la que `emit-document` manda
 * como direccion del emisor en cada e-CF (sin ella no emite) y la que sale en
 * el ticket. Mismo tope que la fiscal: Alanube la recorta a 100.
 */
export function validateBusinessAddress(raw: string | null | undefined): Validation<string> {
  const address = clean((raw ?? "").replace(/[\u0000-\u001f\u007f]+/g, " "));
  if (address === null) {
    return { ok: false, errors: ["Escribe la direccion del local."] };
  }
  if (address.length < 5) {
    return { ok: false, errors: ["La direccion es demasiado corta."] };
  }
  if (address.length > MAX_ADDRESS_LENGTH) {
    return {
      ok: false,
      errors: [
        `La direccion tiene ${address.length} caracteres; Alanube acepta maximo ` +
        `${MAX_ADDRESS_LENGTH}.`,
      ],
    };
  }
  return { ok: true, value: address };
}

export function validateTaxpayer(
  input: TaxpayerInput,
  opts: { forRegistration?: boolean } = {},
): Validation<TaxpayerData> {
  const errors: string[] = [];

  const rawRnc = clean(input.rnc);
  const rnc = rawRnc === null ? null : normalizeRnc(rawRnc);
  if (rawRnc !== null && rnc !== null && rnc.length !== 9 && rnc.length !== 11) {
    errors.push("El RNC debe tener 9 digitos (o 11 si es una cedula).");
  }

  const address = clean(input.fiscal_address);
  if (address !== null && address.length > MAX_ADDRESS_LENGTH) {
    errors.push(
      `La direccion fiscal tiene ${address.length} caracteres; Alanube acepta ` +
        `maximo ${MAX_ADDRESS_LENGTH}.`,
    );
  }

  const email = clean(input.email)?.toLowerCase() ?? null;
  if (email !== null) {
    if (email.length > MAX_EMAIL_LENGTH) {
      errors.push(`El correo supera los ${MAX_EMAIL_LENGTH} caracteres.`);
    } else if (!EMAIL_RE.test(email)) {
      errors.push("El correo no tiene un formato valido.");
    }
  }

  const value: TaxpayerData = {
    rnc: rnc && rnc.length > 0 ? rnc : null,
    legal_name: clean(input.legal_name),
    trade_name: clean(input.trade_name),
    fiscal_address: address,
    province: clean(input.province),
    municipality: clean(input.municipality),
    email,
  };

  if (opts.forRegistration) {
    if (!value.rnc) errors.push("Falta el RNC.");
    if (!value.legal_name) errors.push("Falta la razon social.");
    if (!value.fiscal_address) errors.push("Falta la direccion fiscal.");
  }

  return errors.length > 0 ? { ok: false, errors } : { ok: true, value };
}

// ── Certificado digital ────────────────────────────────────────────────────

export interface CertificateInput {
  filename?: string | null;
  content_base64?: string | null;
  password?: string | null;
}

export interface ValidCertificate {
  name: string;
  extension: "p12" | "pfx";
  content: string;
  password: string;
}

/** Un .p12 de firma pesa 3–10 KB. Cien KB ya es otra cosa. */
export const MAX_CERTIFICATE_BYTES = 100 * 1024;

const BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

export function validateCertificate(input: CertificateInput): Validation<ValidCertificate> {
  const errors: string[] = [];

  const filename = (input.filename ?? "").trim();
  const dot = filename.lastIndexOf(".");
  const ext = dot >= 0 ? filename.slice(dot + 1).toLowerCase() : "";
  if (ext !== "p12" && ext !== "pfx") {
    errors.push("El certificado tiene que ser un archivo .p12 o .pfx.");
  }

  // El navegador puede mandarlo como data URL; Alanube quiere base64 pelado.
  const content = (input.content_base64 ?? "")
    .replace(/^data:[^,]*,/, "")
    .replace(/\s+/g, "");
  let bytes: Uint8Array | null = null;
  if (content.length === 0) {
    errors.push("El archivo del certificado esta vacio.");
  } else if (content.length % 4 !== 0 || !BASE64_RE.test(content)) {
    errors.push("El contenido del certificado no es base64 valido.");
  } else {
    bytes = Uint8Array.from(atob(content), (c) => c.charCodeAt(0));
    if (bytes.length > MAX_CERTIFICATE_BYTES) {
      errors.push(
        `El certificado pesa ${Math.round(bytes.length / 1024)} KB; un .p12 de ` +
          `firma no pasa de ${MAX_CERTIFICATE_BYTES / 1024} KB. Revisa el archivo.`,
      );
    } else if (bytes[0] !== 0x30) {
      // PKCS#12 es DER: siempre arranca con SEQUENCE (0x30). Atrapa el PDF o la
      // foto del certificado antes de que Alanube responda algo criptico.
      errors.push("El archivo no parece un certificado .p12 (no es PKCS#12).");
    }
  }

  // La contrasena NO se recorta: un espacio puede ser parte de ella.
  const password = input.password ?? "";
  if (password.length === 0) {
    errors.push("Falta la contrasena del certificado.");
  }

  if (errors.length > 0) return { ok: false, errors };
  return {
    ok: true,
    value: {
      name: dot > 0 ? filename.slice(0, dot) : filename,
      extension: ext as "p12" | "pfx",
      content,
      password,
    },
  };
}

// ── Alta de la empresa en Alanube ──────────────────────────────────────────

/**
 * Webhooks con que nace la empresa. `emissionFinished` es el que mueve los
 * comprobantes de `sent` a `accepted`/`rejected`; `governmentStatusChanged`
 * avisa cambios de la empresa ante la DGII. Los dos van a `alanube-webhook`,
 * que valida el header X-Webhook-Secret.
 */
export function buildWebhooks(webhookUrl: string, secret: string) {
  const hook = {
    url: webhookUrl,
    headers: { "X-Webhook-Secret": secret },
    status: "active",
  };
  return {
    general: { governmentStatusChanged: hook },
    documents: { emissionFinished: hook },
  };
}

/** Body de `POST /company`. Siempre `associated`: la principal es MANGOPOS SRL. */
export function buildCompanyPayload(
  data: TaxpayerData,
  cert: ValidCertificate,
  webhooks: ReturnType<typeof buildWebhooks>,
): Record<string, unknown> {
  const payload: Record<string, unknown> = {
    name: data.legal_name,
    identification: data.rnc,
    type: "associated",
    address: data.fiscal_address,
    certificate: {
      name: cert.name,
      extension: cert.extension,
      content: cert.content,
      password: cert.password,
    },
    webhooks,
  };
  if (data.trade_name) payload.tradeName = data.trade_name;
  if (data.province) payload.province = data.province;
  if (data.municipality) payload.municipality = data.municipality;
  if (data.email) payload.email = data.email;
  return payload;
}

// ── Empresas asociadas ya dadas de alta ────────────────────────────────────

export interface AssociatedCompany {
  id: string;
  name?: string;
  tradeName?: string;
  identification?: string;
  address?: string;
  type?: string;
  certificationStep?: number;
  certificate?: { name?: string; issuerName?: string; startDate?: string; endDate?: string };
  companyUrls?: { reception?: string; approval?: string; authentication?: string };
}

/** Una pagina de `GET /companies/associated`. `next` es el cursor `from` de la
 *  siguiente; null cuando no hay mas. */
export function parseAssociatedPage(body: unknown): {
  companies: AssociatedCompany[];
  next: string | null;
} {
  const b = (body ?? {}) as {
    associatedCompanies?: unknown;
    metadata?: { to?: unknown };
  };
  const list = Array.isArray(b.associatedCompanies) ? b.associatedCompanies : [];
  const companies = list.filter(
    (c): c is AssociatedCompany =>
      typeof c === "object" && c !== null && typeof (c as { id?: unknown }).id === "string",
  );
  const to = b.metadata?.to;
  return { companies, next: typeof to === "string" && to.length > 0 ? to : null };
}

export function companiesMatchingRnc(
  companies: AssociatedCompany[],
  rnc: string | null | undefined,
): AssociatedCompany[] {
  const target = normalizeRnc(rnc);
  if (target.length === 0) return [];
  return companies.filter((c) => normalizeRnc(c.identification) === target);
}

/** Resumen de una empresa de Alanube que se le puede mostrar al panel. */
export function summarizeCompany(c: AssociatedCompany) {
  return {
    id: c.id,
    name: c.name ?? null,
    trade_name: c.tradeName ?? null,
    identification: c.identification ?? null,
    address: c.address ?? null,
    type: c.type ?? null,
    certification_step: typeof c.certificationStep === "number" ? c.certificationStep : null,
    certificate: c.certificate
      ? {
        name: c.certificate.name ?? null,
        issuer: c.certificate.issuerName ?? null,
        end_date: c.certificate.endDate ?? null,
      }
      : null,
    company_urls: c.companyUrls
      ? {
        reception: c.companyUrls.reception ?? null,
        approval: c.companyUrls.approval ?? null,
        authentication: c.companyUrls.authentication ?? null,
      }
      : null,
  };
}

// ── Sucursales con el mismo RNC ────────────────────────────────────────────

/** Quien usa una empresa de Alanube: un negocio de MangoPOS o la solicitud de otra app. */
export type CompanyHolder = { kind: "business" | "external"; id: string };

/**
 * Quien impide que [owner] use una empresa de Alanube que ya tienen [holders],
 * o null si puede usarla.
 *
 * Un RNC es UNA empresa en Alanube, asi que las sucursales de MangoPOS con el
 * mismo RNC la comparten: cada una numera con su propio rango de e-NCF (lo
 * cuida el trigger de 20261116_0001). La solicitud de otra app no se comparte:
 * numera en su sistema y MangoPOS no ve sus rangos. Que el RNC de la empresa
 * sea el del dueño se verifica aparte, contra Alanube.
 */
export function companyShareConflict(holders: CompanyHolder[], owner: CompanyHolder): CompanyHolder | null {
  const others = holders.filter((h) => !(h.kind === owner.kind && h.id === owner.id));
  if (owner.kind !== "business") return others[0] ?? null;
  return others.find((h) => h.kind !== "business") ?? null;
}

// ── Secuencias e-NCF ───────────────────────────────────────────────────────

/** Tipos que el panel deja cargar: los que `emit-document` sabe mandar (E33
 *  nota de debito desde 20261116_0003; E41 compras y E43 gastos menores desde
 *  20261116_0006), mas la E34 que usan las anulaciones. */
export const ONBOARDING_SEQUENCE_TYPES = ["E31", "E32", "E33", "E34", "E41", "E43", "E44", "E45"];

/** e-NCF = E + 2 digitos de tipo + 10 de secuencia. */
export const MAX_ECF_SEQUENCE = 9_999_999_999;

export interface SequenceInput {
  /** Corregir un tramo concreto cuando el tipo ya tiene varios (20261116_0007). */
  id?: string | null;
  ncf_type?: string | null;
  range_start?: number | null;
  range_end?: number | null;
  expiration_date?: string | null;
  authorization_number?: string | null;
  /** Ultimo numero ya consumido de esa autorizacion (rechazos incluidos). */
  last_used?: number | null;
}

export interface ExistingSequence {
  id: string;
  range_start: number;
  range_end: number;
  current_number: number;
}

export type SequenceWrite =
  | {
    kind: "insert";
    row: {
      ncf_type: string;
      serie: string;
      prefix: string;
      range_start: number;
      range_end: number;
      current_number: number;
      expiration_date: string | null;
      is_active: true;
      authorized_by: string | null;
    };
  }
  | {
    kind: "update";
    id: string;
    patch: {
      range_start: number;
      range_end: number;
      expiration_date: string | null;
      is_active: true;
      authorized_by?: string;
      current_number?: number;
    };
  };

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function isRealDate(v: string): boolean {
  if (!DATE_RE.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/**
 * Decide que escribir en `ncf_sequences` a partir de lo que dice el PDF de la
 * DGII. `today` va como YYYY-MM-DD.
 *
 * Sobre una secuencia existente NUNCA baja `current_number`: la numeracion ya
 * emitida no se reutiliza. Solo lo sube si el operador informa numeros
 * quemados fuera del sistema.
 */
export function planSequenceWrite(
  input: SequenceInput,
  existing: ExistingSequence | null,
  today: string,
): Validation<SequenceWrite> {
  const errors: string[] = [];
  const type = (input.ncf_type ?? "").trim().toUpperCase();
  if (!ONBOARDING_SEQUENCE_TYPES.includes(type)) {
    errors.push(`Tipo de comprobante no soportado: "${input.ncf_type ?? ""}".`);
  }

  const start = input.range_start;
  const end = input.range_end;
  if (!Number.isInteger(start) || (start as number) < 1) {
    errors.push("El rango tiene que empezar en un entero mayor que 0.");
  }
  if (!Number.isInteger(end) || (end as number) > MAX_ECF_SEQUENCE) {
    errors.push("El fin del rango no es valido.");
  } else if (Number.isInteger(start) && (end as number) < (start as number)) {
    errors.push("El fin del rango es menor que el inicio.");
  }

  const exp = (input.expiration_date ?? "").trim();
  const auth = (input.authorization_number ?? "").trim();
  errors.push(...authorizationErrors(type, exp, auth, today));

  const lastUsed = input.last_used ?? null;
  if (lastUsed !== null && (!Number.isInteger(lastUsed) || lastUsed < 0)) {
    errors.push("El ultimo numero usado tiene que ser un entero, 0 o mayor.");
  } else if (lastUsed !== null && Number.isInteger(end) && lastUsed > (end as number)) {
    errors.push("El ultimo numero usado no puede pasar del fin del rango.");
  }

  if (existing && Number.isInteger(end) && (end as number) < Number(existing.current_number)) {
    errors.push(
      `Esa secuencia ya uso hasta el ${existing.current_number}; el rango no ` +
        `puede terminar antes.`,
    );
  }

  if (errors.length > 0) return { ok: false, errors };

  const s = start as number;
  const e = end as number;

  if (existing) {
    const patch: Extract<SequenceWrite, { kind: "update" }>["patch"] = {
      range_start: s,
      range_end: e,
      expiration_date: exp.length > 0 ? exp : null,
      is_active: true,
    };
    if (auth.length > 0) patch.authorized_by = auth;
    if (lastUsed !== null && lastUsed > Number(existing.current_number)) {
      patch.current_number = lastUsed;
    }
    return { ok: true, value: { kind: "update", id: existing.id, patch } };
  }

  return {
    ok: true,
    value: {
      kind: "insert",
      row: {
        ncf_type: type,
        serie: "E",
        prefix: type,
        range_start: s,
        range_end: e,
        current_number: Math.max(s - 1, lastUsed ?? 0),
        expiration_date: exp.length > 0 ? exp : null,
        is_active: true,
        authorized_by: auth.length > 0 ? auth : null,
      },
    },
  };
}

/** Vencimiento y numero de la autorizacion de la DGII (cargar o repartir). */
function authorizationErrors(type: string, exp: string, auth: string, today: string): string[] {
  const errors: string[] = [];
  if (exp.length === 0) {
    if (TYPES_WITH_SEQUENCE_DUE_DATE.includes(type)) {
      errors.push(
        `${type} exige la fecha de vencimiento de la autorizacion: sin ella la ` +
          `DGII rechaza con el codigo 145.`,
      );
    }
  } else if (!isRealDate(exp)) {
    errors.push("La fecha de vencimiento no es una fecha valida (AAAA-MM-DD).");
  } else if (exp < today) {
    errors.push(`La autorizacion vencio el ${exp}. Hay que solicitar una nueva a la DGII.`);
  }
  if (auth.length > 40) errors.push("El numero de autorizacion es demasiado largo.");
  return errors;
}

// ── Repartir una autorizacion entre sucursales del mismo RNC ───────────────
//
// La DGII numera los e-NCF por RNC. Cuando autoriza mas, el rango se reparte:
// cada sucursal recibe un tramo nuevo que entra en cola detras del que usa
// (20261116_0007: generate_ncf salta solo al siguiente). La base vuelve a
// validar todo y frena los cruces; esto da los mensajes claros antes.

export interface SplitAllocationInput {
  business_id?: string | null;
  quantity?: number | null;
}

export interface SplitInput {
  ncf_type?: string | null;
  range_start?: number | null;
  range_end?: number | null;
  expiration_date?: string | null;
  authorization_number?: string | null;
  /** En orden: la primera sucursal recibe el principio del rango. */
  allocations?: SplitAllocationInput[] | null;
}

export interface SplitRequest {
  ncfType: string;
  rangeStart: number;
  rangeEnd: number;
  expirationDate: string | null;
  authorization: string | null;
  allocations: Array<{ business_id: string; quantity: number }>;
}

/** Tope de sucursales por reparto (una familia real tiene 2 o 3). */
export const MAX_SPLIT_BRANCHES = 50;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function validateSplitInput(input: SplitInput, today: string): Validation<SplitRequest> {
  const errors: string[] = [];
  const type = (input.ncf_type ?? "").trim().toUpperCase();
  if (!ONBOARDING_SEQUENCE_TYPES.includes(type)) {
    errors.push(`Tipo de comprobante no soportado: "${input.ncf_type ?? ""}".`);
  }

  const start = input.range_start;
  const end = input.range_end;
  const rangeOk = Number.isInteger(start) && Number.isInteger(end) &&
    (start as number) >= 1 && (end as number) <= MAX_ECF_SEQUENCE && (end as number) >= (start as number);
  if (!rangeOk) errors.push("El rango autorizado no es valido (desde 1 o mas, y hasta mayor o igual que desde).");

  const exp = (input.expiration_date ?? "").trim();
  const auth = (input.authorization_number ?? "").trim();
  errors.push(...authorizationErrors(type, exp, auth, today));

  const raw = Array.isArray(input.allocations) ? input.allocations : [];
  const allocations: SplitRequest["allocations"] = [];
  if (raw.length === 0) {
    errors.push("Falta decir cuantos numeros lleva cada sucursal.");
  } else if (raw.length > MAX_SPLIT_BRANCHES) {
    errors.push(`Demasiadas sucursales en un reparto (maximo ${MAX_SPLIT_BRANCHES}).`);
  } else {
    const seen = new Set<string>();
    for (const a of raw) {
      const id = (a?.business_id ?? "").trim().toLowerCase();
      const qty = a?.quantity;
      if (!UUID_RE.test(id) || !Number.isInteger(qty) || (qty as number) < 0) {
        errors.push("Cada sucursal necesita su id y una cantidad entera, 0 o mas.");
        break;
      }
      if (seen.has(id)) {
        errors.push("Una sucursal aparece dos veces en el reparto.");
        break;
      }
      seen.add(id);
      allocations.push({ business_id: id, quantity: qty as number });
    }
    const sum = allocations.reduce((t, a) => t + a.quantity, 0);
    if (allocations.length === raw.length) {
      if (sum === 0) errors.push("El reparto no le da numeros a ninguna sucursal.");
      if (rangeOk && sum > (end as number) - (start as number) + 1) {
        errors.push(
          `El reparto suma ${sum} y el rango autorizado tiene ${(end as number) - (start as number) + 1} numeros.`,
        );
      }
    }
  }

  if (errors.length > 0) return { ok: false, errors };
  return {
    ok: true,
    value: {
      ncfType: type,
      rangeStart: start as number,
      rangeEnd: end as number,
      expirationDate: exp.length > 0 ? exp : null,
      authorization: auth.length > 0 ? auth : null,
      allocations,
    },
  };
}

// ── Modalidad e-CF ─────────────────────────────────────────────────────────

/**
 * Comprobante predefinido al cambiar de modalidad. Calcado de
 * `FiscalViewModel.toggleElectronicBilling` en la POS: se conserva si su serie
 * es compatible (E con e-CF, B sin e-CF); si no, cae al Consumo de la
 * modalidad nueva.
 */
export function defaultNcfTypeFor(currentDefault: string | null | undefined, ecfEnabled: boolean): string {
  const current = (currentDefault ?? "").trim().toUpperCase();
  const matches = ecfEnabled ? current.startsWith("E") : current.startsWith("B");
  if (matches) return current;
  return ecfEnabled ? "E32" : "B02";
}

// ── Certificacion ante la DGII (fase 2) ────────────────────────────────────
//
// Orden del proceso segun Alanube: postulacion en la OFV (con los datos del
// proveedor y las URLs de la empresa) → firmar el XML de postulacion → set de
// pruebas → firmar la declaracion jurada → asignar roles (XML opcional).
// Los XML los genera la DGII; Alanube solo los firma con el certificado de la
// empresa. Subirlos a la OFV lo hace el cliente o el operador con su clave.

export const SIGN_KINDS = ["postulation", "declaration", "roles"] as const;
export type SignKind = typeof SIGN_KINDS[number];

/** Columna de `ecf_onboarding` que registra cuando se firmo cada documento. */
export const SIGNED_AT_COLUMN: Record<SignKind, string> = {
  postulation: "postulation_signed_at",
  declaration: "declaration_signed_at",
  roles: "roles_signed_at",
};

/** Los XML de habilitacion pesan pocos KB; 2 MB ya no es uno de ellos. */
export const MAX_ENABLING_XML_BYTES = 2 * 1024 * 1024;

export interface EnablingXmlInput {
  kind?: string | null;
  filename?: string | null;
  content_base64?: string | null;
}

export interface ValidEnablingXml {
  kind: SignKind;
  filename: string;
  bytes: Uint8Array;
}

export function validateEnablingXml(input: EnablingXmlInput): Validation<ValidEnablingXml> {
  const errors: string[] = [];

  const kind = (input.kind ?? "").trim() as SignKind;
  if (!SIGN_KINDS.includes(kind)) {
    errors.push(`Tipo de documento desconocido: "${input.kind ?? ""}".`);
  }

  const filename = (input.filename ?? "").trim();
  if (!filename.toLowerCase().endsWith(".xml")) {
    errors.push("El archivo tiene que ser el .xml que genera la DGII.");
  }

  const content = (input.content_base64 ?? "")
    .replace(/^data:[^,]*,/, "")
    .replace(/\s+/g, "");
  let bytes: Uint8Array | null = null;
  if (content.length === 0) {
    errors.push("El archivo esta vacio.");
  } else if (content.length % 4 !== 0 || !BASE64_RE.test(content)) {
    errors.push("El contenido del archivo no es base64 valido.");
  } else {
    bytes = Uint8Array.from(atob(content), (c) => c.charCodeAt(0));
    if (bytes.length > MAX_ENABLING_XML_BYTES) {
      errors.push("El archivo es demasiado grande para ser un XML de la DGII.");
    } else if (!looksLikeXml(bytes)) {
      errors.push("El archivo no es XML (¿se descargo el PDF en vez del XML?).");
    }
  }

  if (errors.length > 0 || bytes === null) return { ok: false, errors };
  return { ok: true, value: { kind, filename, bytes } };
}

/** Primer caracter util `<`, tolerando BOM UTF-8 y espacios. */
function looksLikeXml(bytes: Uint8Array): boolean {
  let i = 0;
  if (bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) i = 3;
  while (i < bytes.length && (bytes[i] === 0x20 || bytes[i] === 0x09 || bytes[i] === 0x0a || bytes[i] === 0x0d)) {
    i++;
  }
  return bytes[i] === 0x3c; // '<'
}

export interface ProviderInfo {
  software_type: string | null;
  software_name: string | null;
  software_version: string | null;
  provider_rnc: string | null;
  provider_name: string | null;
  provider_trade_name: string | null;
}

/** `GET /provider-info`: lo que se copia en el formulario de postulacion. */
export function parseProviderInfo(body: unknown): ProviderInfo {
  const data = ((body ?? {}) as { data?: Record<string, unknown> }).data ?? {};
  const val = (v: unknown): string | null => {
    const raw = (v as { value?: unknown } | undefined)?.value;
    return raw === undefined || raw === null || raw === "" ? null : String(raw);
  };
  const provider = (data.providerData ?? {}) as Record<string, unknown>;
  return {
    software_type: val(data.softwareType),
    software_name: val(data.softwareName),
    software_version: val(data.softwareVersion),
    provider_rnc: val(provider.rnc),
    provider_name: val(provider.name),
    provider_trade_name: val(provider.tradeName),
  };
}

// ── Solicitud del cliente desde la POS ─────────────────────────────────────

export interface RequestContactInput {
  contact_name?: string | null;
  contact_phone?: string | null;
}

export function validateRequestContact(
  input: RequestContactInput,
): Validation<{ contact_name: string; contact_phone: string }> {
  const errors: string[] = [];
  const name = clean(input.contact_name);
  if (!name) errors.push("Falta el nombre de la persona de contacto.");
  else if (name.length > 80) errors.push("El nombre de contacto es demasiado largo.");

  const phone = clean(input.contact_phone);
  const digits = (phone ?? "").replace(/\D/g, "");
  if (!phone) errors.push("Falta el telefono de contacto.");
  else if (digits.length < 10 || digits.length > 15) {
    errors.push("El telefono de contacto no es valido (incluye el codigo de area).");
  }

  if (errors.length > 0) return { ok: false, errors };
  return { ok: true, value: { contact_name: name as string, contact_phone: phone as string } };
}

/** Comprobantes electronicos de la DGII, en el orden en que los muestra la POS. */
export const ECF_TYPE_CATALOG = ["E31", "E32", "E33", "E34", "E41", "E43", "E44", "E45", "E46", "E47"];

/** Serie B (papel) → su equivalente electronico. */
const PAPER_TO_ECF: Record<string, string> = {
  B01: "E31",
  B02: "E32",
  B03: "E33",
  B04: "E34",
  B11: "E41",
  B13: "E43",
  B14: "E44",
  B15: "E45",
  B16: "E46",
  B17: "E47",
};

/**
 * Tipos que se le sugieren al cliente si no ha elegido: los equivalentes de
 * las secuencias que ya usa. Siempre con E34: MangoPOS anula con nota de
 * credito.
 */
export function suggestEcfTypes(rows: Array<{ ncf_type: string | null; is_active?: boolean | null }>): string[] {
  const picked = new Set<string>();
  for (const r of rows) {
    if (r.is_active === false) continue;
    const t = (r.ncf_type ?? "").trim().toUpperCase();
    const e = PAPER_TO_ECF[t] ?? (ECF_TYPE_CATALOG.includes(t) ? t : null);
    if (e) picked.add(e);
  }
  if (picked.size === 0) {
    picked.add("E31");
    picked.add("E32");
  }
  picked.add("E34");
  return ECF_TYPE_CATALOG.filter((t) => picked.has(t));
}

export interface BranchInput {
  name?: string | null;
  address?: string | null;
}

export interface Branch {
  name: string | null;
  address: string;
}

export const MAX_BRANCHES = 30;
export const MAX_BRANCH_ADDRESS_LENGTH = 150;

/** Requisitos de la solicitud que no viajan a Alanube: quedan para el operador. */
export interface RequestDetailsInput {
  phone?: string | null;
  legal_rep_name?: string | null;
  branches?: BranchInput[] | null;
  ecf_types?: string[] | null;
  ofv_user?: string | null;
  ofv_password?: string | null;
}

export interface RequestDetails {
  phone: string;
  legal_rep_name: string;
  branches: Branch[];
  ecf_types: string[];
  ofv_user: string;
  /** null = no la mando; se conserva la que ya estaba guardada. */
  ofv_password: string | null;
}

export function validateRequestDetails(
  input: RequestDetailsInput,
  opts: { hasSavedOfvPassword: boolean },
): Validation<RequestDetails> {
  const errors: string[] = [];

  const phone = clean(input.phone);
  const digits = (phone ?? "").replace(/\D/g, "");
  if (!phone) errors.push("Falta el telefono de la empresa.");
  else if (digits.length < 10 || digits.length > 15) {
    errors.push("El telefono de la empresa no es valido (incluye el codigo de area).");
  }

  const rep = clean(input.legal_rep_name);
  if (!rep) errors.push("Falta el nombre del representante legal.");
  else if (rep.length > 120) errors.push("El nombre del representante legal es demasiado largo.");

  const branches: Branch[] = [];
  for (const b of Array.isArray(input.branches) ? input.branches : []) {
    const name = clean(b?.name);
    const address = clean(b?.address);
    if (!name && !address) continue;
    if (!address) {
      errors.push(`Falta la direccion de la sucursal ${name}.`);
    } else if (address.length > MAX_BRANCH_ADDRESS_LENGTH) {
      errors.push(`La direccion de una sucursal supera los ${MAX_BRANCH_ADDRESS_LENGTH} caracteres.`);
    } else {
      branches.push({ name: name?.slice(0, 80) ?? null, address });
    }
  }
  if (branches.length > MAX_BRANCHES) errors.push(`Maximo ${MAX_BRANCHES} sucursales.`);

  const asked = new Set(
    (Array.isArray(input.ecf_types) ? input.ecf_types : [])
      .map((t) => String(t ?? "").trim().toUpperCase()),
  );
  const unknown = [...asked].filter((t) => !ECF_TYPE_CATALOG.includes(t));
  if (unknown.length > 0) errors.push(`Tipo de comprobante desconocido: ${unknown.join(", ")}.`);
  const ecfTypes = ECF_TYPE_CATALOG.filter((t) => asked.has(t));
  if (ecfTypes.length === 0) errors.push("Elige al menos un tipo de comprobante.");

  const ofvUser = clean(input.ofv_user);
  if (!ofvUser) errors.push("Falta el usuario de la Oficina Virtual de la DGII.");
  else if (ofvUser.length > 60) errors.push("El usuario de la Oficina Virtual es demasiado largo.");

  // La clave no se recorta: un espacio puede ser parte de ella.
  const rawPassword = input.ofv_password ?? "";
  const ofvPassword = rawPassword.trim().length > 0 ? rawPassword : null;
  if (!ofvPassword && !opts.hasSavedOfvPassword) {
    errors.push("Falta la clave de la Oficina Virtual de la DGII.");
  } else if (ofvPassword && ofvPassword.length > 128) {
    errors.push("La clave de la Oficina Virtual es demasiado larga.");
  }

  if (errors.length > 0) return { ok: false, errors };
  return {
    ok: true,
    value: {
      phone: phone as string,
      legal_rep_name: rep as string,
      branches,
      ecf_types: ecfTypes,
      ofv_user: ofvUser as string,
      ofv_password: ofvPassword,
    },
  };
}

/** La POS pide la direccion fiscal COMPLETA y el correo; el panel no los exige. */
export function missingForClientRequest(data: TaxpayerData): string[] {
  const errors: string[] = [];
  if (!data.province) errors.push("Falta la provincia.");
  if (!data.municipality) errors.push("Falta el municipio.");
  if (!data.email) errors.push("Falta el correo.");
  return errors;
}

export interface SequenceUsabilityRow {
  ncf_type: string;
  range_end: number;
  current_number: number;
  expiration_date: string | null;
  is_active: boolean | null;
}

/** Hay al menos una secuencia electronica con la que se puede emitir hoy. */
export function hasUsableEcfSequence(rows: SequenceUsabilityRow[], today: string): boolean {
  return rows.some((s) =>
    s.ncf_type.startsWith("E") &&
    s.is_active === true &&
    Number(s.current_number) < Number(s.range_end) &&
    (s.expiration_date
      ? s.expiration_date >= today
      : !TYPES_WITH_SEQUENCE_DUE_DATE.includes(s.ncf_type))
  );
}

/**
 * En que va la facturacion electronica de un negocio, en los terminos que ve
 * el cliente. Se DERIVA de lo que ya existe; no hay un estado guardado aparte
 * que se pueda desincronizar.
 *   none          → nunca la pidio y nadie la empezo
 *   company       → pedida, falta registrar/vincular la empresa en Alanube
 *   certification → falta la autorizacion de la DGII
 *   sequences     → autorizado, faltan las secuencias e-NCF
 *   activation    → todo listo, falta activar
 *   active        → ya emite
 */
export type RequestStage = "none" | "company" | "certification" | "sequences" | "activation" | "active";

export function requestStage(input: {
  requested: boolean;
  hasCompany: boolean;
  dgiiAuthorized: boolean;
  usableSequences: boolean;
  provisioned: boolean;
  ecfEnabled: boolean;
}): RequestStage {
  if (input.provisioned && input.ecfEnabled) return "active";
  if (!input.requested && !input.hasCompany && !input.provisioned) return "none";
  if (!input.hasCompany) return "company";
  // La DGII no entrega secuencias E a quien no autorizo.
  if (!input.dgiiAuthorized && !input.usableSequences && !input.provisioned) return "certification";
  if (!input.usableSequences) return "sequences";
  return "activation";
}

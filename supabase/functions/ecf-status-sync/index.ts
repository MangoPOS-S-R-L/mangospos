// ecf-status-sync: le PREGUNTA a Alanube en qué quedó cada e-CF que lleva rato
// en 'sent' y guarda la respuesta de la DGII.
//
// Por qué existe (16-nov-2026): el estado final (aceptado / rechazado) llega
// por el aviso de Alanube (alanube-webhook). A 20 facturas (007 ×17, ECOBAR ×2,
// Los Jardines ×1) ese aviso nunca llegó — no hay ni una fila en
// alanube_webhook_inbox con su id — y se quedaron en 'sent' para siempre:
// el negocio no sabe si la DGII las aceptó.
//
// POST /functions/v1/ecf-status-sync
//   Authorization: Bearer <service_role>   (solo servidor: el cron, o a mano)
//   {}                          → hasta BATCH documentos en 'sent', con
//                                 alanube_document_id, enviados hace más de
//                                 MIN_AGE_MINUTES y emitidos en los últimos
//                                 MAX_AGE_DAYS; los que hace más que no se
//                                 consultan primero (ecf_status_checked_at).
//   { fiscal_document_id }      → solo ese, sin mirar la antigüedad.
//
// Lo que se guarda sale de _shared/ecf-alanube-status.ts, igual que el aviso.
// Solo escribe si la DGII ya respondió (aceptado / rechazado) y el documento
// sigue en 'sent': si el aviso llega a la vez, gana el primero y no se pisa.
// Cada consulta marca ecf_status_checked_at (20261116_0005), respondan o no.
//
// La llama el cron alanube_status_sync cada 15 min (20261116_0005).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.0";
import { AlanubeClient, AlanubeError, createAlanubeClient } from "../_shared/alanube-client.ts";
import { errorResponse, jsonResponse } from "../_shared/responses.ts";
import { alanubeDocumentPath } from "../_shared/ecf-documents.ts";
import { alanubeDocumentBody, documentStatusUpdate } from "../_shared/ecf-alanube-status.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

const BATCH = 20;
const MIN_AGE_MINUTES = 15;
const MAX_AGE_DAYS = 45;
/** El gateway corta a los 60 s; Alanube puede tardar varios por consulta. */
const BUDGET_MS = 40_000;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

interface DocRow {
  id: string;
  business_id: string;
  ncf_type: string;
  ncf_number: string;
  alanube_document_id: string;
  ecf_status: string;
}

type Outcome = "accepted" | "rejected" | "still_sent" | "not_configured" | "alanube_error" | "db_error";

interface Result {
  fiscal_document_id: string;
  ncf_number: string;
  outcome: Outcome;
  detail?: string;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return errorResponse(405, "method_not_allowed", "Use POST");
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    return errorResponse(500, "config_error", "Faltan SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY.");
  }
  // Server-to-server: hace consultas a Alanube y escribe el estado fiscal.
  if (req.headers.get("Authorization") !== `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`) {
    return errorResponse(401, "unauthorized", "Service role required");
  }

  let targetId: string | null = null;
  try {
    const raw = await req.text();
    if (raw.trim().length > 0) {
      const body = JSON.parse(raw) as Record<string, unknown>;
      if (body.fiscal_document_id != null) {
        if (typeof body.fiscal_document_id !== "string" || !UUID_RE.test(body.fiscal_document_id)) {
          return errorResponse(400, "invalid_request", "fiscal_document_id debe ser un UUID");
        }
        targetId = body.fiscal_document_id;
      }
    }
  } catch {
    return errorResponse(400, "invalid_request", "El body debe ser JSON");
  }

  const service = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let alanube: AlanubeClient;
  try {
    alanube = createAlanubeClient();
  } catch (e) {
    return errorResponse(500, "config_error", e instanceof Error ? e.message : String(e));
  }

  const now = Date.now();
  let query = service
    .from("fiscal_documents")
    .select("id, business_id, ncf_type, ncf_number, alanube_document_id, ecf_status")
    .eq("is_electronic", true)
    .eq("ecf_status", "sent")
    .not("alanube_document_id", "is", null);
  if (targetId) {
    query = query.eq("id", targetId);
  } else {
    query = query
      .lt("submitted_at", new Date(now - MIN_AGE_MINUTES * 60_000).toISOString())
      .gte("issued_at", new Date(now - MAX_AGE_DAYS * 86_400_000).toISOString())
      .order("ecf_status_checked_at", { ascending: true, nullsFirst: true })
      .order("submitted_at", { ascending: true })
      .limit(BATCH);
  }
  const { data: docRows, error: docsErr } = await query;
  if (docsErr) return errorResponse(500, "db_error", "No se pudieron leer los documentos", docsErr.message);
  const docs = (docRows ?? []) as DocRow[];

  const businessIds = [...new Set(docs.map((d) => d.business_id))];
  const companies = new Map<string, string>();
  if (businessIds.length > 0) {
    const { data: settings, error: setErr } = await service
      .from("business_alanube_settings")
      .select("business_id, alanube_company_id")
      .in("business_id", businessIds);
    if (setErr) return errorResponse(500, "db_error", "No se pudo leer la configuracion", setErr.message);
    for (const s of (settings ?? []) as Array<{ business_id: string; alanube_company_id: string }>) {
      companies.set(s.business_id, s.alanube_company_id);
    }
  }

  const results: Result[] = [];
  for (const doc of docs) {
    if (Date.now() - now > BUDGET_MS) break;
    results.push(await syncOne(service, alanube, doc, companies.get(doc.business_id) ?? null));
  }

  const count = (o: Outcome) => results.filter((r) => r.outcome === o).length;
  return jsonResponse({
    ok: true,
    checked: results.length,
    pending_in_batch: docs.length - results.length,
    accepted: count("accepted"),
    rejected: count("rejected"),
    still_sent: count("still_sent"),
    errors: results.length - count("accepted") - count("rejected") - count("still_sent"),
    results,
  });
});

async function syncOne(
  // deno-lint-ignore no-explicit-any
  service: any,
  alanube: AlanubeClient,
  doc: DocRow,
  companyId: string | null,
): Promise<Result> {
  const base = { fiscal_document_id: doc.id, ncf_number: doc.ncf_number };
  const checkedAt = new Date().toISOString();
  const markChecked = async () => {
    const { error } = await service
      .from("fiscal_documents")
      .update({ ecf_status_checked_at: checkedAt })
      .eq("id", doc.id);
    if (error) console.error(`ecf-status-sync: no se marco la consulta de ${doc.id}:`, error.message);
  };

  const path = companyId ? alanubeDocumentPath(doc.ncf_type, doc.alanube_document_id, companyId) : null;
  if (!path) {
    await markChecked();
    return { ...base, outcome: "not_configured", detail: companyId ? `tipo ${doc.ncf_type}` : "sin empresa en Alanube" };
  }

  let body: unknown;
  try {
    body = await alanube.request<unknown>({ method: "GET", path });
  } catch (e) {
    await markChecked();
    const status = e instanceof AlanubeError ? e.status : 0;
    return { ...base, outcome: "alanube_error", detail: `Alanube ${status || "sin respuesta"}` };
  }

  const data = alanubeDocumentBody(body);
  const change = documentStatusUpdate(data, doc.ecf_status);
  if (change === null || change.newStatus === "sent" || change.newStatus === "pending") {
    await markChecked();
    return { ...base, outcome: "still_sent", detail: change?.rawLegalStatus ?? undefined };
  }

  // Solo si sigue en 'sent': si el aviso llegó mientras tanto, ya está escrito.
  const { data: updated, error: updErr } = await service
    .from("fiscal_documents")
    .update({ ...change.updates, ecf_status_checked_at: checkedAt })
    .eq("id", doc.id)
    .eq("ecf_status", "sent")
    .select("id");
  if (updErr) {
    console.error(`ecf-status-sync: no se guardo el estado de ${doc.id}:`, updErr.message);
    return { ...base, outcome: "db_error", detail: updErr.message };
  }
  if (!updated || updated.length === 0) {
    return { ...base, outcome: "still_sent", detail: "el aviso llego primero" };
  }

  const { error: evErr } = await service.from("fiscal_document_status_events").insert({
    fiscal_document_id: doc.id,
    previous_status: doc.ecf_status,
    new_status: change.newStatus,
    source: "reconciliation",
    note: `ecf-status-sync: consulta a Alanube legalStatus=${change.rawLegalStatus}; ` +
      `securityCode=${(data.securityCode as string | undefined) ?? "n/a"}`,
  });
  if (evErr) console.error(`ecf-status-sync: sin evento para ${doc.id}:`, evErr.message);

  console.log(`ecf-status-sync: ${doc.ncf_number} ${doc.ecf_status} -> ${change.newStatus} (${change.rawLegalStatus})`);
  return {
    ...base,
    outcome: change.newStatus === "accepted" ? "accepted" : "rejected",
    detail: change.newStatus === "rejected" ? String(change.updates.last_error ?? "") : undefined,
  };
}

// alanube-webhook
// Receptor publico de webhooks de Alanube. Validacion via header X-Webhook-Secret.

import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.45.0";
import { documentStatusUpdate } from "../_shared/ecf-alanube-status.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const WEBHOOK_SECRET = Deno.env.get("ALANUBE_WEBHOOK_SECRET");

if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
  throw new Error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY required");
}
if (!WEBHOOK_SECRET) {
  throw new Error("ALANUBE_WEBHOOK_SECRET required");
}

interface WebhookPayload {
  event?: string;
  eventType?: string;
  data?: Record<string, unknown>;
  message?: string;
  documentId?: string;
  id?: string;
  status?: string;
  trackId?: string;
  publicUrl?: string;
  xmlUrl?: string;
  pdfUrl?: string;
  signedAt?: string;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const startedAt = Date.now();

  const text = await req.text();
  let body: WebhookPayload;
  try {
    body = JSON.parse(text);
  } catch {
    console.error("invalid JSON in webhook body:", text.slice(0, 500));
    return json({ error: "invalid_json" }, 400);
  }

  if (body.message === "Test message") {
    console.log("Alanube webhook handshake received");
    return json({ ok: true, ack: "test" }, 200);
  }

  const providedSecret = req.headers.get("x-webhook-secret") ?? "";
  if (providedSecret !== WEBHOOK_SECRET) {
    console.error("webhook auth failed: invalid X-Webhook-Secret");
    return json({ error: "unauthorized" }, 401);
  }

  const headersObj: Record<string, string> = {};
  req.headers.forEach((value, key) => {
    const k = key.toLowerCase();
    if (k !== "authorization" && k !== "x-webhook-secret" && k !== "cookie") {
      headersObj[k] = value;
    }
  });

  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const eventType = body.event ?? body.eventType ?? "unknown";

  const { data: inboxRow, error: inboxErr } = await supabase
    .from("alanube_webhook_inbox")
    .insert({
      event_type: eventType,
      payload: body,
      headers: headersObj,
      signature_valid: true,
    })
    .select("id")
    .single();

  if (inboxErr || !inboxRow) {
    console.error("inbox insert failed:", inboxErr);
    return json({ error: "inbox_failed", detail: inboxErr?.message }, 500);
  }

  let processError: string | null = null;
  try {
    await processWebhook(supabase, eventType, body);
  } catch (e) {
    processError = e instanceof Error ? e.message : String(e);
    console.error(`processWebhook failed for inbox ${inboxRow.id}:`, e);
  }

  await supabase
    .from("alanube_webhook_inbox")
    .update({
      processed: !processError,
      processed_at: new Date().toISOString(),
      error: processError?.slice(0, 2000) ?? null,
    })
    .eq("id", inboxRow.id);

  return json({
    ok: !processError,
    inbox_id: inboxRow.id,
    event_type: eventType,
    processed: !processError,
    error: processError,
    duration_ms: Date.now() - startedAt,
  }, 200);
});

async function processWebhook(
  supabase: SupabaseClient,
  eventType: string,
  body: WebhookPayload,
) {
  // Shape REAL de Alanube DOM (verificado 2026-05-06): payload flat sin wrapper
  // event/data. Trae directamente:
  //   id (alanube_document_id), legalStatus, securityCode, signatureDate,
  //   documentStampUrl, documentNumber, governmentResponse, status, type
  // No hay campo `event` — Alanube manda webhook unico por documento.
  // Por eso eventType viene como 'unknown' y antes saltabamos por la guarda.
  const data = (body.data ?? body) as Record<string, unknown>;

  const alanubeDocId = (
    data.id ?? data.documentId ?? data.alanubeDocumentId ?? data.alanube_document_id
  ) as string | undefined;

  // Si no hay id, no es un webhook de documento — log y skip sin error.
  if (!alanubeDocId || typeof alanubeDocId !== "string") {
    console.log(
      `webhook sin id de documento, skip: ${JSON.stringify(data).slice(0, 200)}`,
    );
    return;
  }

  let { data: docRow, error: docErr } = await supabase
    .from("fiscal_documents")
    .select("id, ecf_status")
    .eq("alanube_document_id", alanubeDocId)
    .maybeSingle();

  if (docErr) throw new Error(`db error finding doc: ${docErr.message}`);
  // T07 (20261010_0009): el envío quedó incierto (se perdió la respuesta y no
  // tenemos su id). El webhook trae el e-NCF: si coincide con UN solo
  // documento incierto, es ese — se adopta su id y sigue el camino normal.
  // Con el RNC del emisor (20261105_0001): cada empresa numera desde
  // E310000000001, y el aviso de otra empresa con el mismo número no se pega
  // a un documento de aquí.
  if (!docRow && typeof data.documentNumber === "string") {
    const companyRnc = typeof data.companyIdentification === "string" ? data.companyIdentification : null;
    const { data: adoptedId, error: adoptErr } = await supabase.rpc(
      "fn_alanube_adopt_uncertain",
      {
        p_ncf_number: data.documentNumber,
        p_alanube_document_id: alanubeDocId,
        p_company_rnc: companyRnc,
      },
    );
    if (adoptErr) {
      console.error(`adopt uncertain failed for ${data.documentNumber}:`, adoptErr);
    } else if (typeof adoptedId === "string" && adoptedId.length > 0) {
      console.log(`doc incierto ${adoptedId} conciliado por e-NCF ${data.documentNumber}`);
      docRow = { id: adoptedId, ecf_status: "sent" };
    }
  }
  if (!docRow) {
    console.log(
      `fiscal_document no encontrado para alanube_id=${alanubeDocId} — posible doc creado en otro entorno`,
    );
    return;
  }

  // Lo que cambia sale de _shared/ecf-alanube-status.ts: ecf-status-sync
  // (la consulta cuando el aviso no llega) deja el documento igual.
  const previousStatus = docRow.ecf_status as string;
  const change = documentStatusUpdate(data, previousStatus);
  if (change === null) {
    const raw = (data.legalStatus ?? data.status ?? data.documentStatus ?? "") as string;
    console.log(
      `skipping backward transition for doc ${docRow.id}: ${previousStatus} -> ${raw}`,
    );
    return;
  }
  const { newStatus, rawLegalStatus, updates } = change;

  const { error: updErr } = await supabase
    .from("fiscal_documents")
    .update(updates)
    .eq("id", docRow.id);

  if (updErr) throw new Error(`update fiscal_documents failed: ${updErr.message}`);

  await supabase.from("fiscal_document_status_events").insert({
    fiscal_document_id: docRow.id,
    previous_status: previousStatus,
    new_status: newStatus,
    source: "webhook",
    note:
      `Alanube webhook legalStatus=${rawLegalStatus}; ` +
      `securityCode=${data.securityCode ?? "n/a"}; ` +
      `eventType=${eventType}`,
  });

  console.log(
    `webhook updated doc ${docRow.id}: ${previousStatus} -> ${newStatus} (alanube_id=${alanubeDocId}, legalStatus=${rawLegalStatus})`,
  );
}

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

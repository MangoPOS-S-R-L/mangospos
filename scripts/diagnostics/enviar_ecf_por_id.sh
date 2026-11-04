#!/usr/bin/env bash
# Envia a Alanube, UNO POR UNO, comprobantes electronicos ya reencolados
# (alanube_emit_outbox.status = 'pending'). Creado 2026-11-03 para 007 BAR & SNACK.
#
# Uso:  ./scripts/diagnostics/enviar_ecf_por_id.sh <fiscal_document_id> [<id> ...]
#
# POR QUE ASI Y NO UN curl A MANO:
#   emit-document SIN `fiscal_document_id` en el cuerpo (o con un JSON que no
#   parsea, p. ej. copiado con \" desde el SQL Editor) entra en modo lote y
#   manda la cola de TODOS los negocios a la DGII. Aqui se valida cada id como
#   uuid ANTES de mandar nada, y se para en el primer fallo.
#
# Los ids salen del SQL Editor con (una celda, separados por espacio):
#   select count(*) as pendientes, string_agg(fd.id::text, ' ' order by fd.issued_at) as ids
#   from public.fiscal_documents fd
#   join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
#   where fd.business_id = '<business_id>'
#     and ob.status = 'pending'
#     and fd.alanube_document_id is null;

set -euo pipefail

URL="${URL:-https://supabase.mangopos.do/functions/v1/emit-document}"
UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

[[ $# -gt 0 ]] || { echo "Uso: $0 <fiscal_document_id> [<id> ...]" >&2; exit 1; }

# Primero se validan TODOS: un id malo no deja enviar ninguno.
for id in "$@"; do
  [[ "$id" =~ $UUID_RE ]] || { echo "ABORTO: '$id' no es un uuid. No se envio nada." >&2; exit 1; }
done

total=$#
n=0
enviados=0
saltados=0
for id in "$@"; do
  n=$((n + 1))
  body="{\"fiscal_document_id\":\"$id\"}"
  if ! resp=$(curl -sS --max-time 90 -X POST "$URL" -H 'Content-Type: application/json' -d "$body"); then
    echo "[$n/$total] $id: sin respuesta (red o tiempo agotado). PARO: revisar este antes de seguir." >&2
    exit 1
  fi
  compact=$(printf '%s' "$resp" | tr -d '\n' | tr -s ' ')
  echo "[$n/$total] $id: $compact"
  if ! grep -q '"ok": *true' <<<"$resp"; then
    echo "PARO en $id: no volvio ok. Los siguientes no se enviaron." >&2
    exit 1
  fi
  # claimed=false: no habia fila 'pending' en alanube_emit_outbox para ese id, asi
  # que emit-document NO mando nada (solo devolvio el estado actual). Pasa si no se
  # reencolo antes o si ya se habia enviado.
  if grep -q '"claimed": *false' <<<"$resp"; then
    echo "   -> NO se envio: no estaba en cola (falta reencolarlo o ya se habia enviado)." >&2
    saltados=$((saltados + 1))
  else
    enviados=$((enviados + 1))
  fi
  sleep 1
done
echo "Listo: $enviados enviados, $saltados sin enviar (no estaban en cola)."

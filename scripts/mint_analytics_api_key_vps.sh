#!/usr/bin/env bash
# Genera la API key de lectura DENTRO del VPS.
#
# El host corre mas de un stack de Supabase (produccion y un clon), asi que NO se puede
# tomar "el primer contenedor de postgrest que aparezca": el secreto del clon produce un
# token con firma invalida (JWSInvalidSignature).
#
# Solucion: la clave anon de produccion es publica y esta firmada con el JWT_SECRET de
# produccion. Se prueba el secreto de cada contenedor contra ella y se usa el que valida.
#
# Uso:  ./mint_analytics_api_key_vps.sh <user_uuid> [dias]

set -euo pipefail

USER_ID="${1:-}"
DAYS="${2:-365}"
[[ -z "$USER_ID" ]] && { echo "Uso: $0 <user_uuid> [dias]" >&2; exit 1; }

# Clave anon de produccion (publica, viaja dentro de la app). Es la piedra de toque.
ANON_H='eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9'
ANON_P='eyJpc3MiOiJzdXBhYmFzZSIsImlhdCI6MTc3MjgzOTUwMCwiZXhwIjo0OTI4NTEzMTAwLCJyb2xlIjoiYW5vbiJ9'
ANON_S='LHw1pkCZ3DySAmly08hFoykgbG0CCC7k7Igh2izbCAg'

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
firma()  { printf '%s.%s' "$1" "$2" | openssl dgst -sha256 -hmac "$3" -binary | b64url; }

SECRET=""
echo "Buscando el contenedor cuyo secreto firma la clave anon de produccion..." >&2

# Se revisan TODOS los contenedores, no solo los de PostgREST: el PGRST_JWT_SECRET de
# supabase-rest NO coincide con el secreto del stack (visto 2026-08-30 y otra vez 2026-11-05),
# mientras que auth, kong, storage, etc. si. La comparacion contra la firma de la clave anon
# es la que garantiza que el secreto elegido es el de produccion. Nunca se imprime un secreto.
VARS="JWT_SECRET GOTRUE_JWT_SECRET PGRST_JWT_SECRET API_JWT_SECRET AUTH_JWT_SECRET"

while read -r cid nombre; do
  [[ -z "$cid" ]] && continue
  for var in $VARS; do
    s=$(docker exec "$cid" printenv "$var" 2>/dev/null || true)
    [[ -z "$s" ]] && continue
    if [[ "$(firma "$ANON_H" "$ANON_P" "$s")" == "$ANON_S" ]]; then
      printf '  %-45s %-18s COINCIDE  <-- produccion\n' "$nombre" "$var" >&2
      SECRET="$s"
      break 2
    fi
    printf '  %-45s %-18s no coincide\n' "$nombre" "$var" >&2
  done
done < <(docker ps --format '{{.ID}} {{.Names}}')

if [[ -z "$SECRET" ]]; then
  echo >&2
  echo "Ningun contenedor firmo la clave anon. Manda la salida de:" >&2
  echo "  docker ps --format '{{.Names}}  {{.Image}}'" >&2
  exit 1
fi

IAT=$(date +%s); EXP=$(( IAT + DAYS * 86400 ))
H=$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | b64url)
P=$(printf '{"iss":"supabase","role":"analytics_ro","sub":"%s","aud":"authenticated","iat":%s,"exp":%s}' \
      "$USER_ID" "$IAT" "$EXP" | b64url)
S=$(firma "$H" "$P" "$SECRET")

echo >&2; echo "=== API KEY ===" >&2
echo "$H.$P.$S"
echo >&2
echo "Rol: analytics_ro   Usuario: $USER_ID" >&2
echo "Expira: $(date -d "@$EXP" '+%Y-%m-%d' 2>/dev/null || date -r "$EXP" '+%Y-%m-%d')" >&2

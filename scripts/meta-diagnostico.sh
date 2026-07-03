#!/usr/bin/env bash
# ============================================================================
# Diagnóstico de solo lectura del ecosistema Meta — Óptimus
#
# SOLO ejecuta peticiones GET (no modifica nada en la cuenta).
# El token se lee de la variable de entorno META_ACCESS_TOKEN y nunca se
# imprime ni se escribe a disco.
#
# Uso:
#   export META_ACCESS_TOKEN='EAAB...'
#   bash scripts/meta-diagnostico.sh
#
# Variables opcionales:
#   META_API_VERSION  (default: v25.0)
#   META_BUSINESS_ID  (default: 130857253443623 — BM "Optimus")
# ============================================================================
set -u

API_VERSION="${META_API_VERSION:-v25.0}"
BUSINESS_ID="${META_BUSINESS_ID:-130857253443623}"
BASE="https://graph.facebook.com/${API_VERSION}"
OUT="meta-audit-output"

if [ -z "${META_ACCESS_TOKEN:-}" ]; then
  echo "ERROR: exporta META_ACCESS_TOKEN antes de ejecutar (nunca lo pegues en un archivo)." >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: este script requiere 'jq' (sudo apt-get install -y jq)." >&2
  exit 1
fi

mkdir -p "$OUT"
RESUMEN="$OUT/RESUMEN.md"
echo "# Resumen de diagnóstico Meta — $(date -u +%Y-%m-%dT%H:%MZ)" > "$RESUMEN"
echo "" >> "$RESUMEN"

# gcall <nombre_archivo> <ruta_relativa_con_query_sin_token>
# Guarda la respuesta en $OUT/<nombre>.json. Devuelve 0 si no hubo error de API.
gcall() {
  local name="$1" path="$2"
  local url="${BASE}/${path}"
  curl -sS -G "$url" --data-urlencode "access_token=${META_ACCESS_TOKEN}" \
    -o "$OUT/${name}.json" 2>"$OUT/${name}.err" || {
      echo "  [RED] fallo de red en ${name} ($(cat "$OUT/${name}.err"))"
      return 2
    }
  rm -f "$OUT/${name}.err"
  if jq -e '.error' "$OUT/${name}.json" >/dev/null 2>&1; then
    echo "  [API-ERROR] ${name}: $(jq -r '.error.message' "$OUT/${name}.json")"
    return 1
  fi
  echo "  [OK] ${name}"
  return 0
}

echo "== 1. Identidad y token =="
gcall "01_me" "me?fields=id,name"
gcall "02_debug_token" "debug_token?input_token=${META_ACCESS_TOKEN}"
gcall "03_permissions" "me/permissions" || true   # falla con system-user token: es normal

{
  echo "## Token"
  if [ -s "$OUT/02_debug_token.json" ] && ! jq -e '.error' "$OUT/02_debug_token.json" >/dev/null; then
    jq -r '.data | "- Tipo: \(.type // "n/d")\n- App: \(.application // "n/d")\n- Expira: \(if .expires_at == 0 then "no expira" else (.expires_at | todate) end)\n- Válido: \(.is_valid)\n- Scopes: \((.scopes // []) | join(", "))"' "$OUT/02_debug_token.json"
  else
    echo "- No se pudo depurar el token (ver 02_debug_token.json)"
  fi
  echo ""
} >> "$RESUMEN"

echo "== 2. Business Manager =="
gcall "04_business" "${BUSINESS_ID}?fields=id,name,created_time,verification_status,primary_page{id,name}"
gcall "05_owned_ad_accounts" "${BUSINESS_ID}/owned_ad_accounts?fields=id,name,account_status,currency,timezone_name,amount_spent&limit=50" || true
gcall "06_client_ad_accounts" "${BUSINESS_ID}/client_ad_accounts?fields=id,name,account_status,currency&limit=50" || true
gcall "07_me_adaccounts" "me/adaccounts?fields=id,name,account_status,currency,timezone_name,amount_spent&limit=50" || true
gcall "08_system_users" "${BUSINESS_ID}/system_users?fields=id,name,role" || true

echo "== 3. Píxeles y CAPI =="
gcall "09_adspixels" "${BUSINESS_ID}/adspixels?fields=id,name,last_fired_time,is_unavailable,creation_time,data_use_setting,automatic_matching_fields,enable_automatic_matching,first_party_cookie_status&limit=25" || true

# Detalle + estadísticas de eventos por píxel encontrado
if [ -s "$OUT/09_adspixels.json" ] && ! jq -e '.error' "$OUT/09_adspixels.json" >/dev/null 2>&1; then
  for PIXEL_ID in $(jq -r '.data[]?.id' "$OUT/09_adspixels.json"); do
    gcall "10_pixel_${PIXEL_ID}_stats" "${PIXEL_ID}/stats?aggregation=event" || true
  done
fi

echo "== 4. Estructura publicitaria (campañas → ad sets → ads) =="
# Recorre todas las ad accounts visibles (propias + asignadas al usuario)
ACCOUNTS=$( { jq -r '.data[]?.id' "$OUT/05_owned_ad_accounts.json" 2>/dev/null; \
              jq -r '.data[]?.id' "$OUT/07_me_adaccounts.json" 2>/dev/null; } | sort -u )
for ACT in $ACCOUNTS; do
  SAFE=$(echo "$ACT" | tr -c 'a-zA-Z0-9_' '_')
  gcall "11_${SAFE}_campaigns" "${ACT}/campaigns?fields=id,name,status,effective_status,objective,buying_type,special_ad_categories,daily_budget,lifetime_budget,start_time,stop_time&limit=100" || true
  gcall "12_${SAFE}_adsets"    "${ACT}/adsets?fields=id,name,status,effective_status,campaign_id,optimization_goal,billing_event,bid_strategy,daily_budget,promoted_object,targeting{geo_locations,age_min,age_max}&limit=200" || true
  gcall "13_${SAFE}_ads"       "${ACT}/ads?fields=id,name,status,effective_status,adset_id,creative{id,object_story_spec}&limit=200" || true
  gcall "14_${SAFE}_insights"  "${ACT}/insights?date_preset=last_30d&level=account&fields=spend,impressions,clicks,cpc,cpm,ctr,actions,cost_per_action_type" || true
done

echo "== 5. WhatsApp Business =="
gcall "15_wabas_owned"  "${BUSINESS_ID}/owned_whatsapp_business_accounts?fields=id,name,account_review_status,message_template_namespace&limit=25" || true
gcall "16_wabas_client" "${BUSINESS_ID}/client_whatsapp_business_accounts?fields=id,name,account_review_status&limit=25" || true

WABAS=$( { jq -r '.data[]?.id' "$OUT/15_wabas_owned.json" 2>/dev/null; \
           jq -r '.data[]?.id' "$OUT/16_wabas_client.json" 2>/dev/null; } | sort -u )
for WABA in $WABAS; do
  gcall "17_waba_${WABA}_phones"    "${WABA}/phone_numbers?fields=id,display_phone_number,verified_name,quality_rating,messaging_limit_tier,platform_type,code_verification_status" || true
  gcall "18_waba_${WABA}_templates" "${WABA}/message_templates?fields=name,status,category,language,quality_score&limit=50" || true
  gcall "19_waba_${WABA}_apps"      "${WABA}/subscribed_apps" || true
done

echo "== 6. Generando resumen =="
{
  echo "## Business Manager"
  jq -r '"- \(.name) (\(.id)) — verificación: \(.verification_status // "n/d")"' "$OUT/04_business.json" 2>/dev/null || echo "- (sin acceso)"
  echo ""
  echo "## Ad accounts visibles"
  for f in "$OUT/05_owned_ad_accounts.json" "$OUT/07_me_adaccounts.json"; do
    jq -r '.data[]? | "- \(.name) (\(.id)) — estado: \(.account_status) — moneda: \(.currency) — gastado: \(.amount_spent // "n/d")"' "$f" 2>/dev/null
  done | sort -u
  echo ""
  echo "## Píxeles"
  if jq -e '.data | length > 0' "$OUT/09_adspixels.json" >/dev/null 2>&1; then
    jq -r '.data[] | "- \(.name) (\(.id)) — último disparo: \(.last_fired_time // "NUNCA") — matching automático: \(.enable_automatic_matching // "n/d")"' "$OUT/09_adspixels.json"
  else
    echo "- ⚠️ No se encontraron píxeles en el BM (o faltan permisos)."
  fi
  echo ""
  echo "## Campañas activas por cuenta"
  for f in "$OUT"/11_*_campaigns.json; do
    [ -e "$f" ] || continue
    echo "### $(basename "$f" _campaigns.json | sed 's/^11_//')"
    jq -r '.data[]? | select(.effective_status=="ACTIVE") | "- \(.name) — objetivo: \(.objective) — presupuesto diario: \(.daily_budget // "CBO/lifetime")"' "$f"
    TOTAL=$(jq '.data | length' "$f" 2>/dev/null || echo 0)
    ACTIVAS=$(jq '[.data[]? | select(.effective_status=="ACTIVE")] | length' "$f" 2>/dev/null || echo 0)
    echo "  (activas: ${ACTIVAS} de ${TOTAL} totales)"
  done
  echo ""
  echo "## WhatsApp Business"
  if jq -e '.data | length > 0' "$OUT/15_wabas_owned.json" >/dev/null 2>&1; then
    jq -r '.data[] | "- WABA propia: \(.name) (\(.id)) — revisión: \(.account_review_status // "n/d")"' "$OUT/15_wabas_owned.json"
  else
    echo "- ⚠️ El BM no es DUEÑO de ninguna WABA. Si MIA funciona por GHL, el WABA vive en el BM del proveedor (hallazgo de gobernanza)."
  fi
  jq -r '.data[]? | "- WABA de cliente/compartida: \(.name) (\(.id))"' "$OUT/16_wabas_client.json" 2>/dev/null
} >> "$RESUMEN"

echo ""
echo "Listo. Resumen: $RESUMEN"
echo "Respuestas crudas: $OUT/*.json (NO subas esta carpeta a git; ya está en .gitignore)"

# Endpoints de referencia (Graph API / Marketing API v25.0)

Todas las llamadas usan `https://graph.facebook.com/v25.0/...` y el token va **siempre**
como parámetro `access_token` urlencoded (o header `Authorization: Bearer`), nunca
incrustado en código. Las de la sección A son las que ejecuta `scripts/meta-diagnostico.sh`.

---

## A. Diagnóstico (solo lectura — Fase 1)

### A1. Depurar el token (scopes, expiración, tipo)

```bash
curl -sG "https://graph.facebook.com/v25.0/debug_token" \
  --data-urlencode "input_token=$META_ACCESS_TOKEN" \
  --data-urlencode "access_token=$META_ACCESS_TOKEN"
```

Respuesta (ejemplo):
```json
{
  "data": {
    "app_id": "776988...",
    "type": "USER",
    "application": "Optimus Integraciones",
    "expires_at": 1751673600,
    "is_valid": true,
    "scopes": ["ads_read", "business_management", "whatsapp_business_management"],
    "user_id": "10223..."
  }
}
```
> Si `type` es `USER` y `expires_at != 0`, el token caduca (~60 días los long-lived).
> Para n8n/MIA conviene un token de **System User** (`type: "SYSTEM_USER"`, `expires_at: 0`).

### A2. Estructura del Business Manager

```bash
# El BM
GET /130857253443623?fields=id,name,verification_status,primary_page{id,name}

# Ad accounts propias del BM
GET /130857253443623/owned_ad_accounts?fields=id,name,account_status,currency,amount_spent

# Píxeles del BM
GET /130857253443623/adspixels?fields=id,name,last_fired_time,is_unavailable,enable_automatic_matching,first_party_cookie_status

# System users y roles (auditoría de permisos)
GET /130857253443623/system_users?fields=id,name,role
```

Respuesta de `adspixels` (ejemplo):
```json
{
  "data": [{
    "id": "890123456789012",
    "name": "Pixel Optimus",
    "last_fired_time": "2026-07-01T18:22:10+0000",
    "is_unavailable": false,
    "enable_automatic_matching": true,
    "first_party_cookie_status": "FIRST_PARTY_COOKIE_ENABLED"
  }]
}
```
> `last_fired_time` ausente o muy viejo ⇒ el píxel no está instalado o no recibe tráfico.
> `account_status`: 1=activa, 2=deshabilitada, 3=impago.

### A3. Campañas → Ad Sets → Ads (jerarquía completa)

```bash
GET /act_<AD_ACCOUNT_ID>/campaigns?fields=id,name,status,effective_status,objective,daily_budget,special_ad_categories
GET /act_<AD_ACCOUNT_ID>/adsets?fields=id,name,campaign_id,optimization_goal,billing_event,promoted_object,targeting{geo_locations}
GET /act_<AD_ACCOUNT_ID>/ads?fields=id,name,adset_id,effective_status,creative{id}
GET /act_<AD_ACCOUNT_ID>/insights?date_preset=last_30d&level=account&fields=spend,actions,cost_per_action_type
```

Claves de lectura:
- `objective` moderno es `OUTCOME_SALES` / `OUTCOME_LEADS` / `OUTCOME_ENGAGEMENT` (ODAX).
- En campañas de WhatsApp: `adsets.promoted_object` debe traer la página +
  `destination_type: WHATSAPP`; `optimization_goal` típico `CONVERSATIONS`.
- En campañas de venta web: `promoted_object.pixel_id` + `custom_event_type: PURCHASE`
  — si falta, el ad set no optimiza por conversiones (gap típico).

### A4. WhatsApp Business (WABA, números, plantillas)

```bash
GET /130857253443623/owned_whatsapp_business_accounts?fields=id,name,account_review_status
GET /<WABA_ID>/phone_numbers?fields=display_phone_number,verified_name,quality_rating,messaging_limit_tier
GET /<WABA_ID>/message_templates?fields=name,status,category,language,quality_score
GET /<WABA_ID>/subscribed_apps
```

> `quality_rating` (GREEN/YELLOW/RED) y `messaging_limit_tier` son la salud del número que
> usa MIA. `subscribed_apps` revela qué app recibe los webhooks (¿GHL? ¿app propia?).

---

## B. Conversions API (Fase 2/3 — escritura, requiere confirmación)

### B1. Enviar evento con deduplicación Pixel↔CAPI

```bash
curl -s "https://graph.facebook.com/v25.0/<PIXEL_ID>/events" \
  -H "Content-Type: application/json" \
  -d '{
    "data": [{
      "event_name": "Purchase",
      "event_time": 1751500000,
      "event_id": "compra-8912",
      "action_source": "website",
      "event_source_url": "https://optimus.cl/eliminador-de-olores",
      "user_data": {
        "em": ["<sha256 del email en minúsculas>"],
        "ph": ["<sha256 del teléfono E.164 sin +>"],
        "fbp": "fb.1.1751490000000.1234567890",
        "fbc": "fb.1.1751490000000.IwAR2xyz",
        "client_ip_address": "190.20.1.1",
        "client_user_agent": "Mozilla/5.0..."
      },
      "custom_data": { "currency": "CLP", "value": 14990 }
    }],
    "access_token": "'$META_ACCESS_TOKEN'"
  }'
```

Respuesta:
```json
{ "events_received": 1, "messages": [], "fbtrace_id": "AbC123..." }
```

**Reglas de deduplicación** (lo que auditaremos):
- El navegador (Pixel) y el servidor (CAPI) deben enviar **el mismo `event_name` y el mismo
  `event_id`** para el mismo evento; Meta descarta el duplicado que llegue segundo.
- `fbp`/`fbc` + `em`/`ph` hasheados (SHA-256) elevan el Event Match Quality (EMQ).
- Eventos originados por WhatsApp/MIA usan `action_source: "chat"` (no `website`) y no
  requieren dedup con el Pixel porque el Pixel nunca los ve.
- Para probar sin ensuciar datos: añadir `"test_event_code": "TEST1234"` (de Events Manager
  → Probar eventos).

### B2. Evento de lead/venta cerrado por MIA (n8n → CAPI)

Mismo endpoint que B1 con:
```json
{
  "event_name": "Purchase",
  "action_source": "chat",
  "user_data": { "ph": ["<sha256 telefono>"], "ctwa_clid": "<click id de Click-to-WhatsApp>" },
  "custom_data": { "currency": "COP", "value": 250000 }
}
```
> `ctwa_clid` llega en el webhook del primer mensaje de una conversación iniciada por un
> anuncio Click-to-WhatsApp (`referral.ctwa_clid`) — es lo que cierra el loop
> anuncio → conversación → venta y permite optimizar campañas por ventas reales de MIA.

---

## C. Escritura en campañas (Fase 3 — solo con confirmación explícita)

```bash
# Pausar una campaña
POST /<CAMPAIGN_ID>  body: status=PAUSED

# Asociar píxel/evento de optimización a un ad set
POST /<ADSET_ID>     body: promoted_object={"pixel_id":"<PIXEL_ID>","custom_event_type":"PURCHASE"}
```

> Nota v25.0: las campañas Advantage+ Shopping/App ya no se crean por Marketing API con el
> flujo legado; se usan campañas `OUTCOME_SALES` con automatizaciones Advantage+ activadas.

---

## Manejo de errores frecuentes

| `code` | Significado | Acción |
|---|---|---|
| 190 | Token inválido/expirado | Rotar token |
| 10 / 200-299 | Falta un permiso (scope) | Revisar `debug_token.scopes` vs. tabla de scopes |
| 4 / 17 / 32 | Rate limit (app/usuario/cuenta) | Backoff exponencial; revisar header `x-business-use-case-usage` |
| 100 | Parámetro/campo inexistente | Verificar campo en el changelog de la versión |

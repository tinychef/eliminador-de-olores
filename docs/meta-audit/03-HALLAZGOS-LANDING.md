# Hallazgos Fase 1 (parcial): auditoría de la landing "Eliminador de Olores"

Auditoría estática de `index.html` + `server.js` de este repositorio (2026-07-03).
Los hallazgos de la cuenta de Meta en vivo saldrán de `scripts/meta-diagnostico.sh`
(ejecutar en Codespace; ver `01-PLAN-Y-PERMISOS.md`).

## Hallazgos (ordenados por severidad)

### 🔴 H1 — El Pixel de Meta NO está instalado
`index.html:1006` solo tiene el placeholder `<!-- META PIXEL: Insert Facebook Pixel code here -->`.
**Consecuencia:** cualquier campaña de tráfico/conversiones que apunte a esta landing corre a
ciegas: sin `PageView`, sin `ViewContent`, sin públicos de retargeting, sin señal para el
algoritmo. CAPI tampoco existe (el `server.js` solo sirve el HTML estático).

### 🔴 H2 — El botón de compra principal es un enlace muerto
`index.html:1256`: `<a href="#" class="btn btn-white btn-full">🛒 Comprar Ahora</a>`.
El CTA de la sección de oferta no lleva a ningún lado. Los demás CTAs solo hacen scroll a esa
misma sección. **No existe ningún paso de conversión real en la página.**

### 🔴 H3 — No hay puente hacia WhatsApp/MIA
La página no tiene ningún enlace `wa.me/...` ni widget de WhatsApp, a pesar de que el canal
de ventas es MIA por WhatsApp. El funnel Meta Ads → landing → WhatsApp está roto: quien llega
por un anuncio de tráfico no tiene cómo iniciar la conversación.

### 🟡 H4 — Sin formularios ni captura de datos
No hay ningún `<form>` ni llamada `fetch()`: no se captura email/teléfono, por lo que hoy es
imposible enviar eventos CAPI con `user_data` de calidad (EMQ) ni alimentar GHL desde la web.

### 🟡 H5 — server.js sin punto de integración
El servidor Node responde `index.html` a toda ruta. No hay endpoint para recibir el POST de un
formulario ni para reenviar eventos a CAPI (patrón landing → server → `/PIXEL_ID/events`).

## Recomendaciones priorizadas (impacto vs. esfuerzo)

| # | Acción | Impacto | Esfuerzo | Depende de |
|---|---|---|---|---|
| 1 | Instalar Pixel base + eventos estándar (`PageView`, `ViewContent`, `InitiateCheckout` en el CTA, `Contact` en clic a WhatsApp) con `event_id` generado por evento (listo para dedup) | Alto | Bajo | PIXEL_ID (sale del diagnóstico) |
| 2 | Convertir el CTA de compra en enlace real: `https://wa.me/<numero>?text=...` con parámetros de atribución, o checkout | Alto | Bajo | Número de WhatsApp de MIA |
| 3 | Usar anuncios Click-to-WhatsApp donde el destino ES la conversación, y capturar `ctwa_clid` en n8n para cerrar el loop con CAPI (`action_source: chat`) | Alto | Medio | WABA + n8n |
| 4 | Añadir endpoint en `server.js` (o webhook n8n) que reciba el evento del navegador y lo reenvíe a CAPI con el mismo `event_id` (deduplicación completa) | Medio | Medio | 1 |
| 5 | Formulario simple de captura (email/teléfono) → GHL + CAPI con datos hasheados | Medio | Medio | 4 |

> Ninguno de estos cambios se ejecuta sin tu confirmación explícita. El #1 y #2 se pueden
> implementar en este repo en cuanto confirmes el PIXEL_ID y el número de WhatsApp.

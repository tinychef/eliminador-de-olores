# Auditoría del ecosistema Meta — Óptimus

**Business Manager:** Optimus (`130857253443623`)
**Versión de API objetivo:** Graph API / Marketing API **v25.0** (vigente desde 18-feb-2026)
**Fecha del plan:** 2026-07-03

---

## ⚠️ Seguridad del token — acción inmediata

El token de acceso fue compartido en texto plano durante la sesión de trabajo. Trátalo como
**comprometido** y rótalo al terminar el diagnóstico:

1. Ve a **Business Settings → Usuarios → Usuarios del sistema** (o a la app en
   [developers.facebook.com](https://developers.facebook.com)) y genera un token nuevo.
2. Guarda el nuevo token **solo** como variable de entorno o en un gestor de secretos
   (Codespaces Secrets, n8n Credentials, GHL custom values). Nunca en el código ni en el chat.
3. Para automatizaciones (n8n/MIA) usa un **System User token** con scopes mínimos, no un
   token de usuario personal: no caduca con tu sesión y sobrevive cambios de contraseña/2FA.

El script de diagnóstico de este repo lee el token desde la variable `META_ACCESS_TOKEN`
y **nunca lo imprime ni lo escribe a disco**.

---

## Fases de trabajo

| Fase | Qué se hace | Tipo de acceso | Estado |
|---|---|---|---|
| 1. Diagnóstico | Inventario completo: token, BM, ad accounts, píxeles, CAPI, campañas, WABA | **Solo lectura (GET)** | Script listo: `scripts/meta-diagnostico.sh` |
| 2. Propuesta | Gaps priorizados impacto vs. esfuerzo, con endpoints exactos para cada fix | Ninguno (análisis) | Pendiente de datos de Fase 1 |
| 3. Ejecución | Cambios uno a uno, **cada uno con tu confirmación explícita** | Escritura (POST) | Bloqueada hasta confirmación |

---

## Permisos/scopes necesarios (mínimo privilegio)

### Fase 1 — diagnóstico (solo lectura)

| Scope | Para qué se usa | Por qué es necesario |
|---|---|---|
| `ads_read` | Leer campañas, ad sets, ads, insights y píxeles de la cuenta publicitaria | Es el scope de *solo lectura* de Marketing API; evita pedir `ads_management` |
| `business_management` | Leer estructura del BM: ad accounts propias/de clientes, píxeles del negocio, system users y sus roles | Sin esto solo se ve lo asignado al usuario, no el mapa completo del BM |
| `whatsapp_business_management` | Leer WABAs, números, calidad, límites de mensajería y plantillas | Es el scope de administración/lectura de WhatsApp Business Platform |

### Scopes que **NO** se piden en Fase 1 (y cuándo sí)

| Scope | Cuándo se necesitaría |
|---|---|
| `ads_management` | Fase 3, solo si ejecutamos cambios en campañas (crear/pausar/editar) |
| `whatsapp_business_messaging` | Solo si enviamos mensajes por Cloud API directamente (hoy lo hace GHL/n8n) |
| `pages_read_engagement`, `pages_manage_ads` | Solo si auditamos/gestionamos la página de Facebook asociada a los ads |
| `catalog_management` | Solo si se monta un catálogo de productos |

> **Nota sobre GoHighLevel:** si tu WABA fue creada vía GHL (Tech Provider), es posible que
> el WABA "viva" bajo el Business Manager de GHL y tu token solo vea parte de la información.
> El script lo detecta: si `owned_whatsapp_business_accounts` viene vacío pero MIA funciona,
> el WABA no es propiedad de tu BM — eso en sí mismo es un hallazgo de gobernanza.

---

## Cambios recientes de la API a tener en cuenta (verificados 2026-07)

- **v25.0 es la versión vigente** desde el 18-feb-2026; las versiones se soportan ~2 años.
- El parámetro `metadata=1` fue eliminado de todas las versiones (19-may-2026).
- Los certificados mTLS de Webhooks cambiaron a la CA interna de Meta (desde 31-mar-2026) —
  relevante si n8n recibe webhooks de WhatsApp directamente.
- La métrica *reach* legada se reemplaza por *Page Viewer Metric* (jun-2026) en insights de página.
- La **On-Premises API de WhatsApp está descontinuada** (sunset oct-2025): todo debe ir por
  **Cloud API** — verifica qué usa GHL por debajo.

Fuentes: [changelog v25.0](https://developers.facebook.com/docs/graph-api/changelog/version25.0/),
[anuncio oficial v25](https://developers.facebook.com/blog/post/2026/02/18/introducing-graph-api-v25-and-marketing-api-v25/),
[índice de versiones](https://developers.facebook.com/docs/graph-api/changelog/versions/).

---

## Cómo ejecutar el diagnóstico (en tu Codespace)

```bash
# 1. Exporta el token SOLO como variable de entorno (no lo pegues en archivos)
export META_ACCESS_TOKEN='<tu_token>'

# 2. Ejecuta el script (solo hace GETs; no modifica nada)
bash scripts/meta-diagnostico.sh

# 3. Revisa el resumen en pantalla y los JSON crudos en ./meta-audit-output/
```

El script genera `meta-audit-output/` (ignorado por git) con una respuesta JSON por consulta,
y un `RESUMEN.md` con los hallazgos clave. Comparte ese resumen en la siguiente sesión para
pasar a la Fase 2.

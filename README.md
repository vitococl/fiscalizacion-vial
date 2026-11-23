# Fiscalización Vial Waze — Backend Consolidado + App Android + Plugin Tampermonkey

Solución integral de fiscalización vial para un Partner de Waze compuesta por tres módulos sincronizados contra una **única API de consolidación**:

1. **Backend de Consolidación y Repositorio (`backend/`)**: Lee de forma segura el feed privado de Waze Partner Hub, filtra peligros permanentes/municipales, deduplica contra los eventos del Partner con radios diferenciados por tipo, y publica tanto el **feed consolidado** (`/api/consolidated-feed`) como el **feed exclusivo del Partner** (`/api/partner-feed`).
2. **App Móvil Android en Flutter (`mobile_app/`)**: Para patrulleros en terreno, con cartografía oficial Waze (norte siempre arriba), ubicación GPS del móvil, navegación directa en Waze, ingreso de nuevos hallazgos propios en terreno y cola offline ante pérdida de cobertura.
3. **Plugin Tampermonkey para Waze Partner Hub (`tampermonkey/`)**: Inyecta el botón **"Fiscalización"** en la barra lateral de Waze Partner Hub abriendo una vista dividida (panel izquierdo con filtros, KPIs y listado + mapa Waze a la derecha) para monitoreo, gestión de estados, ingreso manual y exportación CSV desde escritorio.

---

## Reglas de Consolidación y Estados

- **Estados y colores asociados (etiquetas por significado, nunca por color)**:
  - **Certeza baja** (`<= 6`, pin amarillo), **Certeza media** (`7–8`, pin naranja) y **Certeza alta** (`9–10`, pin rojo) para reportes en vivo de Waze.
  - **Validado** (pin morado): Peligro confirmado en terreno.
  - **Descartado** (pin azul): Reporte verificado como inexistente en terreno.
  - **Solucionado** (pin verde): Peligro reparado o despejado.
  - *Filtros iniciales*: Tanto la app móvil como el panel de escritorio inician mostrando el trabajo activo (*Certeza alta/media/baja* + *Validado*), dejando *Descartado* y *Solucionado* activables con un toque.
- **Radios diferenciados y absorción automática**:
  - **Semáforos (`90 m`)**, **Construcción / Pista cerrada (`70 m`)**, **Baches / Señalética / Obstáculos (`50 m`)**.
  - Validar un reporte absorbe los demás reportes cercanos del mismo tipo en ese cruce/punto e informa la densidad (`×N reportes cercanos`) y el sentido de tránsito (`magvar`).
  - Los estados **Descartado** y **Solucionado** ignoran reportes equivalentes de Waze durante **24 horas**, volviendo a mostrarlos si el problema reaparece pasadas las 24 h.

---

## Instalación y Uso

### 1. Backend del Partner
```powershell
cd backend
node server.js
```
Endpoints disponibles en `http://localhost:3000` (protegidos por `API_TOKEN` configurado en `backend/.env` mediante cabecera `Authorization: Bearer <API_TOKEN>`, `X-Api-Token` o parámetro `?token=<API_TOKEN>`):
- `GET /api/health` — Estado público del servicio (`authRequired: true/false`).
- `GET /api/consolidated-feed` — Feed único consolidado + polígono envolvente + KPIs.
- `GET /api/partner-feed` — Feed exclusivo con registros propios del Partner (`validated`, `discarded`, `solved`).
- `POST /api/events` · `PUT /api/events/:id` · `DELETE /api/events/:id` — Registro y gestión de eventos (desde Waze, desde móvil en terreno o desde escritorio).
- `GET /api/export.csv` — Exportación directa a CSV compatible con Excel.
- `GET /panel` — Vista web autónoma de prueba del panel de escritorio (`http://localhost:3000/panel`).
- `GET /tampermonkey/waze_partnerhub_fiscalizacion.user.js` — Instalador directo de un clic para Tampermonkey.

### 2. Plugin Tampermonkey sobre Waze Partner Hub
1. Instala la extensión **Tampermonkey** en tu navegador (Chrome / Edge / Firefox).
2. Con el backend corriendo, abre en el navegador:
   `http://localhost:3000/tampermonkey/waze_partnerhub_fiscalizacion.user.js`
   *(o importa manualmente `tampermonkey/waze_partnerhub_fiscalizacion.user.js` en el dashboard de Tampermonkey)*.
3. Ingresa a `https://www.waze.com/partnerhub`: verás el botón **🛡️ Fiscalización** integrado en la barra lateral izquierda.

### 3. App Móvil Android (`mobile_app/`)
```powershell
cd mobile_app
flutter build apk --release --dart-define=DEFAULT_BACKEND_URL=http://<IP_SERVIDOR>:3000
```

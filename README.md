# Fiscalización Vial Waze — App Móvil Android + Backend Partner

Aplicación móvil Android (desarrollada en **Flutter**) junto a un backend ligero (**Node.js + SQLite nativo**) para vehículos de fiscalización vial de un Partner de Waze.

Combina en tiempo real:
1. **Feed en vivo de Waze Partner Hub** (filtrando estrictamente peligros de carácter permanente / supervisión municipal: baches, semáforos con falla, señalética faltante, construcción/obras, pistas bloqueadas y obstáculos/derrames en vía; excluyendo accidentes, vehículos detenidos, clima y congestión).
2. **Feed propio del Partner** generado a partir del repositorio de inspecciones registradas en terreno por los vehículos fiscalizadores.

---

## Reglas de Negocio y Estados

- **Etiquetas por estado (no por nombre de color)** con diferenciación cromática en los pines:
  - **Certeza baja** (`reliability <= 6`, pin amarillo), **Certeza media** (`7–8`, pin naranja) y **Certeza alta** (`9–10`, pin rojo) con gradiente continuo para reportes en vivo de Waze.
  - **Validado** (pin morado): Peligro confirmado en terreno.
  - **Descartado** (pin azul): Reporte verificado como inexistente en terreno.
  - **Solucionado** (pin verde): Peligro reparado o despejado.
- **Deduplicación inteligente Waze vs. Partner (`<= 50 m` o `wazeUuid` del mismo tipo)**:
  - Si un reporte en vivo de Waze coincide con un evento **Validado**, se ignora el reporte de Waze y se muestra únicamente el evento del Partner.
  - Si coincide con un evento **Descartado** o **Solucionado**:
    - Durante las primeras **24 horas** desde esa marca, se ignora el reporte de Waze.
    - Si vuelve a reportarse en Waze **después de 24 horas** de haberse marcado como *Descartado* o *Solucionado*, el nuevo reporte de Waze vuelve a mostrarse para nueva fiscalización (indicando el antecedente en su ficha).
- **Mapa oficial Waze y navegación**:
  - Cartografía oficial raster de Waze (`worldtiles{1-4}.waze.com` / `il-livemap-tiles` / `livemap-tiles`), con **Norte siempre arriba** (rotación bloqueada).
  - Cálculo automático de la envolvente convexa (polígono operativo) a partir de los puntos de ambos feeds, botón **Zoom a todo el polígono** y acercamiento directo (**Zoom in**) a cualquier evento deseado.
  - Botón **Ir con Waze** que abre la app móvil de Waze (`waze://?ll=lat,lng&navigate=yes`) para guiar al vehículo fiscalizador hasta el punto exacto.
  - En cualquier inspección el fiscalizador puede asignar **Validado**, **Descartado** o **Solucionado**, además de **Severidad** (`Baja`, `Media`, `Alta`, `Crítica`), **Identificador del móvil**, **Observación** y **Fotografía opcional**, con cola de respaldo offline automática.

---

## Estructura del Proyecto

- `backend/` — Servidor REST en Node.js (sin dependencias externas, usa `node:http` y `node:sqlite` de Node 24+):
  - `GET /api/waze-feed`: Proxy con caché de seguridad (30 s) y tolerancia a fallos (`stale`) para el feed de Waze Partner Hub configurado en `backend/.env`.
  - `GET /api/partner-feed`: **Feed JSON propio del Partner** con los eventos `validated`, `discarded` y `solved`.
  - `POST /api/verifications` y `PUT /api/verifications/:id`: Registro y actualización de fiscalizaciones en terreno.
- `mobile_app/` — Proyecto Flutter (Android / Windows / Web) con arquitectura limpia en capas (`domain/`, `data/`, `ui/`).

---

## Ejecución Rápida

### 1. Iniciar el Backend del Partner
1. Verifica el archivo `backend/.env` (puedes basarte en `backend/.env.example`) con tu variable `WAZE_FEED_URL`.
2. Inicia el servidor:
   ```powershell
   cd backend
   node server.js
   ```
   El servidor quedará escuchando en `http://0.0.0.0:3000`.

### 2. Ejecutar la App Móvil Android o Compilar APK
- **Ejecutar en emulador o teléfono Android conectado**:
  ```powershell
  cd mobile_app
  flutter run
  ```
- **Generar instalador Android (`.apk`)**:
  ```powershell
  cd mobile_app
  flutter build apk --release
  ```
  El APK quedará en `mobile_app/build/app/outputs/flutter-apk/app-release.apk`.

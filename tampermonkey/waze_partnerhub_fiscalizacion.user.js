// ==UserScript==
// @name         Waze Partner Hub — Panel de Fiscalización Vial
// @namespace    https://partner.fiscalizacion.waze.local/
// @version      1.4.0
// @description  Agrega el módulo "Fiscalización" en la barra lateral de Waze Partner Hub con listado filtrable, KPIs, protección API_TOKEN, gestión de estados (Validado, Descartado, Solucionado), creación manual, exportación CSV y mapa oficial Waze sincronizado.
// @author       Partner Fiscalización
// @match        https://www.waze.com/partnerhub*
// @match        https://www.waze.com/*/partnerhub*
// @match        https://partners.waze.com/*
// @downloadURL  http://localhost:3000/tampermonkey/waze_partnerhub_fiscalizacion.user.js
// @updateURL    http://localhost:3000/tampermonkey/waze_partnerhub_fiscalizacion.user.js
// @require      https://unpkg.com/leaflet@1.9.4/dist/leaflet.js
// @grant        GM_xmlhttpRequest
// @grant        GM_getValue
// @grant        GM_setValue
// @grant        GM_addStyle
// @connect      localhost
// @connect      127.0.0.1
// @connect      *
// @run-at       document-idle
// ==/UserScript==

(function () {
  'use strict';

  if (window.__WAZE_FISCALIZACION_LOADED__) return;
  window.__WAZE_FISCALIZACION_LOADED__ = true;

  const IS_STANDALONE = Boolean(
    document.getElementById('standalone-partnerhub-host')
  );

  // --- Persistencia de configuración ---
  function getStored(key, fallback) {
    try {
      if (typeof GM_getValue === 'function') {
        const v = GM_getValue(key, undefined);
        if (v !== undefined) return v;
      }
      const raw = localStorage.getItem('wfisc_' + key);
      return raw !== null ? JSON.parse(raw) : fallback;
    } catch {
      return fallback;
    }
  }

  function setStored(key, value) {
    try {
      if (typeof GM_setValue === 'function') {
        GM_setValue(key, value);
      }
      localStorage.setItem('wfisc_' + key, JSON.stringify(value));
    } catch {
      // ignore storage quota errors
    }
  }

  let apiBaseUrl = getStored(
    'apiBaseUrl',
    IS_STANDALONE ? window.location.origin : 'http://localhost:3000'
  );
  let apiToken = getStored('apiToken', '');
  let operatorId = getStored('operatorId', 'CENTRAL-01');
  let consoleRefreshMinutes = Math.max(
    1,
    Math.round(Number(getStored('consoleRefreshMinutes', 1)) || 1)
  );
  let consolePollTimer = null;

  // --- Cliente HTTP compatible con Tampermonkey (evita CORS / Mixed-Content) y navegador ---
  function apiRequest(method, path, bodyObj) {
    const cleanBase = String(apiBaseUrl || 'http://localhost:3000').replace(
      /\/+$/,
      ''
    );
    const url = cleanBase + path;
    const trimmedToken = String(apiToken || '').trim();
    const authHeaders = trimmedToken
      ? {
          Authorization: `Bearer ${trimmedToken}`,
          'X-Api-Token': trimmedToken,
        }
      : {};

    if (typeof GM_xmlhttpRequest === 'function') {
      return new Promise((resolve, reject) => {
        GM_xmlhttpRequest({
          method,
          url,
          headers: {
            Accept: 'application/json',
            ...authHeaders,
            ...(bodyObj ? { 'Content-Type': 'application/json; charset=UTF-8' } : {}),
          },
          data: bodyObj ? JSON.stringify(bodyObj) : undefined,
          timeout: 12000,
          onload: (resp) => {
            if (resp.status >= 200 && resp.status < 300) {
              try {
                resolve(JSON.parse(resp.responseText));
              } catch {
                resolve(resp.responseText);
              }
            } else if (resp.status === 401) {
              reject(new Error('Token API faltante o inválido (configúralo en ⚙️)'));
            } else {
              reject(new Error(`HTTP ${resp.status}: ${resp.responseText || resp.statusText}`));
            }
          },
          onerror: () => reject(new Error('No se pudo conectar al backend del Partner')),
          ontimeout: () => reject(new Error('Tiempo de espera agotado hacia el backend')),
        });
      });
    }

    return fetch(url, {
      method,
      headers: {
        Accept: 'application/json',
        ...authHeaders,
        ...(bodyObj ? { 'Content-Type': 'application/json; charset=UTF-8' } : {}),
      },
      body: bodyObj ? JSON.stringify(bodyObj) : undefined,
    }).then(async (res) => {
      const txt = await res.text();
      if (res.status === 401) {
        throw new Error('Token API faltante o inválido (configúralo en ⚙️)');
      }
      if (!res.ok) throw new Error(`HTTP ${res.status}: ${txt}`);
      try {
        return JSON.parse(txt);
      } catch {
        return txt;
      }
    });
  }

  // --- Catálogos de estados y categorías (sin nombres de colores en etiquetas) ---
  const STATE_GROUPS = [
    { id: 'waze_high', label: 'Certeza alta', color: '#E53935', fg: '#FFFFFF' },
    { id: 'waze_medium', label: 'Certeza media', color: '#FB8C00', fg: '#FFFFFF' },
    { id: 'waze_low', label: 'Certeza baja', color: '#FDD835', fg: '#1F1F1F' },
    { id: 'validated', label: 'Validado', color: '#7B1FA2', fg: '#FFFFFF' },
    { id: 'discarded', label: 'Descartado', color: '#1565C0', fg: '#FFFFFF' },
    { id: 'solved', label: 'Solucionado', color: '#2E7D32', fg: '#FFFFFF' },
  ];

  const STATE_MAP = Object.fromEntries(STATE_GROUPS.map((g) => [g.id, g]));

  const CATEGORIES = {
    pothole: { label: 'Bache', full: 'Bache / Daño en calzada', svg: '◉' },
    traffic_light: { label: 'Semáforo', full: 'Falla de semáforo', svg: '🚦' },
    missing_sign: { label: 'Señal faltante', full: 'Señalética faltante', svg: '🪧' },
    construction: { label: 'Construcción', full: 'Construcción / Obras', svg: '🚧' },
    lane_closed: { label: 'Pista cerrada', full: 'Pista bloqueada', svg: '⛔' },
    object_on_road: { label: 'Obstáculo', full: 'Objeto o derrame en vía', svg: '⚠️' },
    general_hazard: { label: 'Otro peligro', full: 'Peligro vial general', svg: '❗' },
  };

  const SEVERITIES = {
    none: { label: 'Sin severidad', color: '#78909C' },
    low: { label: 'Baja', color: '#26A69A' },
    medium: { label: 'Media', color: '#F9A825' },
    high: { label: 'Alta', color: '#EF6C00' },
    critical: { label: 'Crítica', color: '#C62828' },
  };

  function wazeGradientHex(reliability) {
    const clamped = Math.max(5, Math.min(10, Number(reliability ?? 5)));
    const stops = {
      5: '#FDD835',
      6: '#FBC02D',
      7: '#FB8C00',
      8: '#F4511E',
      9: '#E53935',
      10: '#D32F2F',
    };
    return stops[Math.round(clamped)] || '#FB8C00';
  }

  function pinColorForEvent(ev) {
    if (ev.source === 'waze') {
      return wazeGradientHex(ev.reliability);
    }
    return STATE_MAP[ev.stateGroup]?.color || '#7B1FA2';
  }

  function cardinalFromDeg(deg) {
    if (deg === null || deg === undefined || !Number.isFinite(Number(deg))) return '';
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'];
    const idx = Math.round((((Number(deg) % 360) + 360) % 360) / 45) % 8;
    return `${dirs[idx]} (${Math.round(deg)}°)`;
  }

  function formatElapsed(ms) {
    if (!ms) return 'Reciente';
    const diffMin = Math.floor((Date.now() - ms) / 60000);
    if (diffMin < 1) return 'Hace instantes';
    if (diffMin < 60) return `Hace ${diffMin} min`;
    const diffH = Math.floor(diffMin / 60);
    if (diffH < 24) return `Hace ${diffH} h`;
    return `Hace ${Math.floor(diffH / 24)} d`;
  }

  function escapeHtml(str) {
    return String(str ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // --- Estilos CSS aislados (incluye núcleo de Leaflet para inmunidad a CSP) ---
  const STYLES = `
    .leaflet-pane,.leaflet-tile,.leaflet-marker-icon,.leaflet-marker-shadow,.leaflet-tile-container,.leaflet-pane>svg,.leaflet-pane>canvas,.leaflet-zoom-box,.leaflet-image-layer,.leaflet-layer{position:absolute;left:0;top:0}
    .leaflet-container{overflow:hidden;position:relative;outline:0;background:#dfe5eb;font-family:Inter,system-ui,-apple-system,sans-serif}
    .leaflet-tile,.leaflet-marker-icon,.leaflet-marker-shadow{-webkit-user-select:none;-moz-user-select:none;user-select:none;-webkit-user-drag:none}
    .leaflet-tile{filter:inherit;visibility:hidden}
    .leaflet-tile-loaded{visibility:inherit}
    .leaflet-map-pane{z-index:2}.leaflet-tile-pane{z-index:200}.leaflet-overlay-pane{z-index:400}.leaflet-shadow-pane{z-index:500}.leaflet-marker-pane{z-index:600}.leaflet-tooltip-pane{z-index:650}.leaflet-popup-pane{z-index:700}
    .leaflet-control{position:relative;z-index:800;pointer-events:auto;float:left;clear:both}
    .leaflet-top,.leaflet-bottom{position:absolute;z-index:1000;pointer-events:none}
    .leaflet-top{top:0}.leaflet-right{right:0}.leaflet-bottom{bottom:0}.leaflet-left{left:0}
    .leaflet-right .leaflet-control{float:right;margin-right:12px}.leaflet-top .leaflet-control{margin-top:12px}.leaflet-bottom .leaflet-control{margin-bottom:12px}.leaflet-left .leaflet-control{margin-left:12px}
    .leaflet-bar{box-shadow:0 2px 6px rgba(0,0,0,.22);border-radius:8px;overflow:hidden;background:#fff}
    .leaflet-bar a{background:#fff;border-bottom:1px solid #e5e7eb;width:32px;height:32px;line-height:32px;display:block;text-align:center;text-decoration:none;color:#1f2937;font-weight:700;font-size:18px;cursor:pointer}
    .leaflet-bar a:last-child{border-bottom:none}
    .leaflet-bar a:hover{background:#f3f4f6}
    .leaflet-control-attribution{background:rgba(255,255,255,.88);padding:2px 8px;font-size:11px;color:#374151;border-radius:6px 0 0 0}
    .leaflet-control-attribution a{color:#0277bd;text-decoration:none}

    #wfisc-sidebar-item{display:flex;align-items:center;gap:10px;padding:10px 16px;margin:4px 8px;border-radius:8px;cursor:pointer;font-family:Rubik,Inter,system-ui,sans-serif;font-size:14px;font-weight:600;color:#202124;transition:background .15s;user-select:none}
    #wfisc-sidebar-item:hover{background:rgba(0,153,255,.09)}
    #wfisc-sidebar-item.wfisc-active{background:#e1f5fe;color:#01579b}
    #wfisc-sidebar-badge{margin-left:auto;background:#0277bd;color:#fff;border-radius:999px;padding:2px 7px;font-size:11px;font-weight:700}

    #wfisc-floating-pill{position:fixed;left:14px;bottom:18px;z-index:2147483000;background:#0277bd;color:#fff;border:none;border-radius:999px;padding:9px 15px;font-size:13px;font-weight:700;box-shadow:0 4px 14px rgba(0,0,0,.28);cursor:pointer;display:flex;align-items:center;gap:8px;font-family:system-ui,sans-serif}
    #wfisc-floating-pill:hover{background:#01579b}

    #wfisc-workspace{position:fixed;z-index:2147482900;background:#f8fafc;display:none;flex-direction:row;font-family:Inter,Rubik,system-ui,-apple-system,sans-serif;color:#1e293b;box-sizing:border-box;border-left:1px solid #e2e8f0}
    #wfisc-workspace.wfisc-open{display:flex}
    #wfisc-workspace *{box-sizing:border-box}

    #wfisc-left-panel{width:420px;min-width:360px;max-width:45vw;height:100%;background:#ffffff;border-right:1px solid #e2e8f0;display:flex;flex-direction:column;z-index:10}
    .wfisc-header{padding:14px 16px 10px;border-bottom:1px solid #e2e8f0;background:#fff}
    .wfisc-title-row{display:flex;align-items:center;justify-content:space-between;gap:8px}
    .wfisc-title{font-size:16px;font-weight:800;color:#0f172a;display:flex;align-items:center;gap:7px}
    .wfisc-sub{font-size:11.5px;color:#64748b;margin-top:3px}
    .wfisc-sub.wfisc-stale{color:#c2410c;font-weight:700}
    .wfisc-btn-row{display:flex;gap:6px;margin-top:10px;flex-wrap:wrap}
    .wfisc-btn{border:1px solid #cbd5e1;background:#fff;color:#1e293b;border-radius:8px;padding:6px 10px;font-size:12px;font-weight:600;cursor:pointer;display:inline-flex;align-items:center;gap:5px}
    .wfisc-btn:hover{background:#f1f5f9}
    .wfisc-btn-primary{background:#0284c7;color:#fff;border-color:#0284c7}
    .wfisc-btn-primary:hover{background:#0369a1}
    .wfisc-btn-active{background:#fef3c7;border-color:#f59e0b;color:#92400e}

    .wfisc-filters{padding:10px 14px;border-bottom:1px solid #e2e8f0;background:#f8fafc;display:flex;flex-direction:column;gap:8px}
    .wfisc-chips{display:flex;flex-wrap:wrap;gap:5px}
    .wfisc-chip{border:1px solid #cbd5e1;background:#fff;border-radius:999px;padding:3px 9px;font-size:11.5px;cursor:pointer;display:inline-flex;align-items:center;gap:5px;color:#475569;user-select:none}
    .wfisc-chip.selected{border-width:2px;font-weight:700;color:#0f172a;padding:2px 8px}
    .wfisc-dot{width:9px;height:9px;border-radius:50%;display:inline-block}
    .wfisc-search{width:100%;padding:7px 10px;border:1px solid #cbd5e1;border-radius:8px;font-size:12.5px;outline:none}
    .wfisc-search:focus{border-color:#0284c7}

    #wfisc-list{flex:1;overflow-y:auto;padding:8px 10px;display:flex;flex-direction:column;gap:7px}
    .wfisc-card{background:#fff;border:1px solid #e2e8f0;border-radius:10px;padding:10px 12px;cursor:pointer;transition:border-color .12s,box-shadow .12s;display:flex;gap:10px;align-items:flex-start}
    .wfisc-card:hover{border-color:#94a3b8;box-shadow:0 2px 6px rgba(15,23,42,.06)}
    .wfisc-card.selected{border:2px solid #0284c7;background:#f0f9ff}
    .wfisc-card-icon{width:36px;height:36px;border-radius:9px;display:flex;align-items:center;justify-content:center;font-size:17px;flex-shrink:0}
    .wfisc-card-body{flex:1;min-width:0}
    .wfisc-card-title{font-size:13.5px;font-weight:700;color:#0f172a;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .wfisc-card-meta{font-size:11.5px;color:#64748b;margin-top:2px}
    .wfisc-badges{display:flex;flex-wrap:wrap;gap:4px;margin-top:5px}
    .wfisc-badge{font-size:10.5px;font-weight:700;padding:2px 6px;border-radius:5px;background:#f1f5f9;color:#334155}

    #wfisc-right-panel{flex:1;height:100%;position:relative;background:#dfe5eb}
    #wfisc-map{width:100%;height:100%}
    #wfisc-map-banner{position:absolute;top:12px;left:50%;transform:translateX(-50%);z-index:900;background:#1e293b;color:#fff;padding:8px 16px;border-radius:999px;font-size:12.5px;font-weight:600;box-shadow:0 4px 12px rgba(0,0,0,.25);display:none}
    #wfisc-map-tools{position:absolute;top:12px;right:12px;z-index:900;display:flex;flex-direction:column;gap:6px}

    #wfisc-detail-drawer{position:absolute;right:14px;bottom:18px;width:380px;max-width:calc(100% - 28px);max-height:calc(100% - 80px);overflow-y:auto;z-index:950;background:#fff;border-radius:14px;box-shadow:0 10px 28px rgba(15,23,42,.24);border:1px solid #cbd5e1;padding:16px;display:none}
    .wfisc-form-group{margin-top:10px;display:flex;flex-direction:column;gap:4px}
    .wfisc-form-group label{font-size:11.5px;font-weight:700;color:#334155}
    .wfisc-input,.wfisc-select,.wfisc-textarea{width:100%;padding:7px 9px;border:1px solid #cbd5e1;border-radius:8px;font-size:12.5px;font-family:inherit}
    .wfisc-state-grid{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;margin-top:4px}
    .wfisc-state-btn{border:1px solid #cbd5e1;background:#fff;border-radius:8px;padding:7px 4px;font-size:12px;font-weight:700;cursor:pointer;text-align:center}
    .wfisc-photo-preview{width:100%;max-height:170px;object-fit:cover;border-radius:8px;margin-top:6px;cursor:zoom-in;border:1px solid #e2e8f0}

    #wfisc-modal-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.48);z-index:2147483500;display:none;align-items:center;justify-content:center}
    .wfisc-modal{background:#fff;border-radius:14px;width:420px;max-width:92vw;padding:20px;box-shadow:0 16px 40px rgba(0,0,0,.3)}
  `;

  if (typeof GM_addStyle === 'function') {
    GM_addStyle(STYLES);
  } else {
    const styleEl = document.createElement('style');
    styleEl.textContent = STYLES;
    document.head.appendChild(styleEl);
  }

  // --- Estado en memoria del plugin ---
  let isWorkspaceOpen = IS_STANDALONE;
  let isCreateOnMapMode = false;
  let feedData = null;
  let selectedEventId = null;
  // Por defecto (A4): trabajo activo encendido, Descartado y Solucionado apagados inicialmente
  const selectedStates = new Set([
    'waze_high',
    'waze_medium',
    'waze_low',
    'validated',
  ]);
  const selectedCategories = new Set(Object.keys(CATEGORIES));
  let searchQuery = '';

  let mapInstance = null;
  let tileLayerInstance = null;
  let polygonLayerInstance = null;
  let markersLayerGroup = null;
  let hasFittedInitialBounds = false;

  // --- Construcción de DOM ---
  const workspace = document.createElement('div');
  workspace.id = 'wfisc-workspace';
  if (IS_STANDALONE) workspace.classList.add('wfisc-open');

  workspace.innerHTML = `
    <div id="wfisc-left-panel">
      <div class="wfisc-header">
        <div class="wfisc-title-row">
          <div class="wfisc-title">🛡️ Fiscalización Vial <span style="font-size:10.5px;background:#e2e8f0;color:#475569;padding:1px 6px;border-radius:99px;font-weight:700">v1.4.0</span> <span id="wfisc-visible-count" style="font-size:12px;color:#0284c7;font-weight:700"></span></div>
          ${IS_STANDALONE ? '' : '<button class="wfisc-btn" id="wfisc-close-ws" title="Volver a vista Partner Hub">✕ Cerrar</button>'}
        </div>
        <div class="wfisc-sub" id="wfisc-sync-status">Conectando con API del Partner...</div>
        <div class="wfisc-btn-row">
          <button class="wfisc-btn wfisc-btn-primary" id="wfisc-btn-new">＋ Nuevo evento</button>
          <button class="wfisc-btn" id="wfisc-btn-refresh">↻ Actualizar</button>
          <button class="wfisc-btn" id="wfisc-btn-csv">⬇ Exportar CSV</button>
          <button class="wfisc-btn" id="wfisc-btn-config" title="Configurar servidor y operador">⚙️</button>
        </div>
      </div>
      <div class="wfisc-filters">
        <div class="wfisc-chips" id="wfisc-state-chips"></div>
        <div class="wfisc-chips" id="wfisc-cat-chips"></div>
        <input type="text" class="wfisc-search" id="wfisc-search-input" placeholder="Buscar por calle, comuna, móvil o nota..." />
      </div>
      <div id="wfisc-list"></div>
    </div>
    <div id="wfisc-right-panel">
      <div id="wfisc-map"></div>
      <div id="wfisc-map-banner">Haz clic en el punto exacto del mapa para ingresar el nuevo evento (ESC para cancelar)</div>
      <div id="wfisc-map-tools">
        <button class="wfisc-btn" id="wfisc-btn-fit" style="box-shadow:0 2px 6px rgba(0,0,0,.2)">⛶ Ajustar polígono</button>
      </div>
      <div id="wfisc-detail-drawer"></div>
    </div>
  `;
  document.body.appendChild(workspace);

  const modalBackdrop = document.createElement('div');
  modalBackdrop.id = 'wfisc-modal-backdrop';
  document.body.appendChild(modalBackdrop);

  const floatingPill = document.createElement('button');
  floatingPill.id = 'wfisc-floating-pill';
  floatingPill.innerHTML =
    '🛡️ Fiscalización <span id="wfisc-pill-count" style="background:rgba(255,255,255,.22);padding:1px 7px;border-radius:99px">0</span>';
  if (IS_STANDALONE) floatingPill.style.display = 'none';
  document.body.appendChild(floatingPill);

  // --- Posicionamiento acoplado a la barra lateral de Partner Hub ---
  function updateWorkspaceGeometry() {
    if (IS_STANDALONE) {
      workspace.style.left = '0px';
      workspace.style.top = '0px';
      workspace.style.right = '0px';
      workspace.style.bottom = '0px';
      return;
    }

    const sidebarEl = findPartnerHubSidebar();
    let leftOffset = 0;
    let topOffset = 0;

    if (sidebarEl) {
      const rect = sidebarEl.getBoundingClientRect();
      if (rect.width >= 48 && rect.width <= 340 && rect.height > 250) {
        leftOffset = Math.round(rect.right);
        topOffset = Math.max(0, Math.round(rect.top));
      }
    }

    workspace.style.left = leftOffset + 'px';
    workspace.style.top = topOffset + 'px';
    workspace.style.right = '0px';
    workspace.style.bottom = '0px';
  }

  function findPartnerHubSidebar() {
    const candidates = document.querySelectorAll(
      'nav, aside, [role="navigation"], [class*="sidebar"], [class*=" side-nav"], wz-navigation'
    );
    for (const el of candidates) {
      if (el.id && el.id.startsWith('wfisc-')) continue;
      const r = el.getBoundingClientRect();
      if (r.left <= 10 && r.width >= 52 && r.width <= 320 && r.height >= 260) {
        return el;
      }
    }
    return null;
  }

  function injectSidebarButton() {
    if (IS_STANDALONE) return;
    const sidebar = findPartnerHubSidebar();
    if (!sidebar) {
      floatingPill.style.display = 'flex';
      return;
    }

    let btn = document.getElementById('wfisc-sidebar-item');
    if (!btn) {
      btn = document.createElement('div');
      btn.id = 'wfisc-sidebar-item';
      btn.innerHTML = `
        <span style="font-size:17px">🛡️</span>
        <span class="wfisc-nav-label">Fiscalización</span>
        <span id="wfisc-sidebar-badge">0</span>
      `;
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        toggleWorkspace(!isWorkspaceOpen);
      });

      // Cerrar vista de Fiscalización si el usuario hace clic en otra herramienta nativa de Partner Hub
      sidebar.addEventListener('click', (e) => {
        if (btn && !btn.contains(e.target) && isWorkspaceOpen) {
          toggleWorkspace(false);
        }
      });

      const listContainer = sidebar.querySelector('ul, [role="menu"]') || sidebar;
      listContainer.appendChild(btn);
    }

    // Si la barra lateral de Waze está colapsada a solo íconos, ocultar texto
    const rect = sidebar.getBoundingClientRect();
    const labelEl = btn.querySelector('.wfisc-nav-label');
    const badgeEl = btn.querySelector('#wfisc-sidebar-badge');
    if (rect.width < 110) {
      if (labelEl) labelEl.style.display = 'none';
      if (badgeEl) badgeEl.style.display = 'none';
      btn.title = 'Fiscalización Vial';
      btn.style.justifyContent = 'center';
    } else {
      if (labelEl) labelEl.style.display = '';
      if (badgeEl) badgeEl.style.display = '';
      btn.style.justifyContent = '';
    }

    floatingPill.style.display = 'none';
    btn.classList.toggle('wfisc-active', isWorkspaceOpen);
  }

  function toggleWorkspace(open) {
    isWorkspaceOpen = open;
    updateWorkspaceGeometry();
    workspace.classList.toggle('wfisc-open', open);
    const sideBtn = document.getElementById('wfisc-sidebar-item');
    if (sideBtn) sideBtn.classList.toggle('wfisc-active', open);

    if (open) {
      ensureMapInitialized().then(() => {
        if (mapInstance) {
          setTimeout(() => {
            mapInstance.invalidateSize();
            if (!hasFittedInitialBounds && feedData?.bbox) {
              fitPolygonBounds();
              hasFittedInitialBounds = true;
            }
          }, 80);
        }
      });
    }
  }

  floatingPill.addEventListener('click', () => toggleWorkspace(!isWorkspaceOpen));
  const closeWsBtn = workspace.querySelector('#wfisc-close-ws');
  if (closeWsBtn) {
    closeWsBtn.addEventListener('click', () => toggleWorkspace(false));
  }

  window.addEventListener('resize', () => {
    if (isWorkspaceOpen) {
      updateWorkspaceGeometry();
      if (mapInstance) mapInstance.invalidateSize();
    }
  });

  // --- Inicialización de Leaflet + Cartografía Waze ---
  function ensureLeafletLoaded() {
    if (typeof window.L !== 'undefined') return Promise.resolve(window.L);
    if (typeof L !== 'undefined') return Promise.resolve(L);
    return new Promise((resolve, reject) => {
      const s = document.createElement('script');
      s.src = 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js';
      s.onload = () => resolve(window.L);
      s.onerror = () => reject(new Error('No se pudo cargar Leaflet'));
      document.head.appendChild(s);
    });
  }

  function tileTemplateForRegion(region) {
    if (region === 'il') {
      return 'https://il-livemap-tiles{s}.waze.com/tiles/{z}/{x}/{y}.png';
    }
    if (region === 'us') {
      return 'https://livemap-tiles{s}.waze.com/tiles/{z}/{x}/{y}.png';
    }
    return 'https://worldtiles{s}.waze.com/tiles/{z}/{x}/{y}.png';
  }

  async function ensureMapInitialized() {
    if (mapInstance) return;
    const Lref = await ensureLeafletLoaded();
    const mapContainer = document.getElementById('wfisc-map');
    mapInstance = Lref.map(mapContainer, {
      zoomControl: true,
      attributionControl: true,
    }).setView([-33.465, -70.73], 12);

    tileLayerInstance = Lref.tileLayer(tileTemplateForRegion('row'), {
      subdomains: '1234',
      minZoom: 3,
      maxNativeZoom: 18,
      maxZoom: 19,
      detectRetina: false,
      attribution: '&copy; <a href="https://www.waze.com/livemap" target="_blank">Waze</a>',
    }).addTo(mapInstance);

    markersLayerGroup = Lref.layerGroup().addTo(mapInstance);

    mapInstance.on('click', (ev) => {
      if (isCreateOnMapMode) {
        setCreateMode(false);
        openNewEventModal(ev.latlng.lat, ev.latlng.lng);
      }
    });

    renderMapLayers();
  }

  function fitPolygonBounds() {
    if (!mapInstance || !feedData?.bbox) return;
    const b = feedData.bbox;
    mapInstance.fitBounds(
      [
        [b.minLat, b.minLng],
        [b.maxLat, b.maxLng],
      ],
      { padding: [36, 36], maxZoom: 16 }
    );
  }

  // --- Filtrado y renderizado ---
  function getFilteredEvents() {
    if (!feedData?.events) return [];
    const q = searchQuery.trim().toLowerCase();
    return feedData.events.filter((ev) => {
      if (!selectedStates.has(ev.stateGroup)) return false;
      if (!selectedCategories.has(ev.category)) return false;
      if (!q) return true;
      const haystack = [
        ev.street,
        ev.city,
        CATEGORIES[ev.category]?.full,
        ev.vehicleId,
        ev.notes,
        ev.reportDescription,
      ]
        .join(' ')
        .toLowerCase();
      return haystack.includes(q);
    });
  }

  function renderFilterChips() {
    const events = feedData?.events || [];
    const stateContainer = document.getElementById('wfisc-state-chips');
    stateContainer.innerHTML = '';

    for (const grp of STATE_GROUPS) {
      const count = events.filter(
        (e) => e.stateGroup === grp.id && selectedCategories.has(e.category)
      ).length;
      const chip = document.createElement('div');
      const isSel = selectedStates.has(grp.id);
      chip.className = 'wfisc-chip' + (isSel ? ' selected' : '');
      if (isSel) chip.style.borderColor = grp.color;
      chip.innerHTML = `<span class="wfisc-dot" style="background:${grp.color}"></span><span>${escapeHtml(grp.label)} (${count})</span>`;
      chip.addEventListener('click', () => {
        if (selectedStates.has(grp.id)) {
          if (selectedStates.size > 1) selectedStates.delete(grp.id);
        } else {
          selectedStates.add(grp.id);
        }
        renderAll();
      });
      stateContainer.appendChild(chip);
    }

    const catContainer = document.getElementById('wfisc-cat-chips');
    catContainer.innerHTML = '';
    for (const [catId, meta] of Object.entries(CATEGORIES)) {
      const count = events.filter(
        (e) => e.category === catId && selectedStates.has(e.stateGroup)
      ).length;
      const isSel = selectedCategories.has(catId);
      const chip = document.createElement('div');
      chip.className = 'wfisc-chip' + (isSel ? ' selected' : '');
      if (isSel) chip.style.borderColor = '#0284c7';
      chip.innerHTML = `<span>${meta.svg}</span><span>${escapeHtml(meta.label)} (${count})</span>`;
      chip.addEventListener('click', () => {
        if (selectedCategories.has(catId)) {
          if (selectedCategories.size > 1) selectedCategories.delete(catId);
        } else {
          selectedCategories.add(catId);
        }
        renderAll();
      });
      catContainer.appendChild(chip);
    }
  }

  function renderList(filtered) {
    const listEl = document.getElementById('wfisc-list');
    document.getElementById('wfisc-visible-count').textContent =
      `(${filtered.length})`;

    if (!filtered.length) {
      listEl.innerHTML = `<div style="padding:28px 16px;text-align:center;color:#64748b;font-size:13px">No hay eventos visibles con los filtros actuales.</div>`;
      return;
    }

    listEl.innerHTML = '';
    for (const ev of filtered) {
      const cat = CATEGORIES[ev.category] || CATEGORIES.general_hazard;
      const st = STATE_MAP[ev.stateGroup] || STATE_GROUPS[0];
      const bg = pinColorForEvent(ev);
      const card = document.createElement('div');
      card.className =
        'wfisc-card' + (selectedEventId === ev.id ? ' selected' : '');

      const title = ev.street || cat.full;
      const subParts = [cat.label];
      if (ev.city) subParts.push(ev.city);
      subParts.push(formatElapsed(ev.timestampMillis));

      const badges = [];
      badges.push(
        `<span class="wfisc-badge" style="background:${bg}22;color:#0f172a;border:1px solid ${bg}">${escapeHtml(
          ev.source === 'waze'
            ? `${st.label} (${ev.reliability}/10)`
            : st.label
        )}</span>`
      );
      if (ev.status === 'validated' && ev.severity && ev.severity !== 'none') {
        const sev = SEVERITIES[ev.severity] || SEVERITIES.medium;
        badges.push(
          `<span class="wfisc-badge" style="background:${sev.color}22;color:${sev.color}">Severidad ${escapeHtml(sev.label)}</span>`
        );
      }
      if ((ev.nearbyReportsCount || 1) > 1) {
        badges.push(
          `<span class="wfisc-badge" style="background:#e0f2fe;color:#0369a1">×${ev.nearbyReportsCount} reportes</span>`
        );
      }
      if (ev.magvar !== null && ev.magvar !== undefined) {
        badges.push(
          `<span class="wfisc-badge">➤ ${escapeHtml(cardinalFromDeg(ev.magvar))}</span>`
        );
      }

      card.innerHTML = `
        <div class="wfisc-card-icon" style="background:${bg};color:${st.fg}">${cat.svg}</div>
        <div class="wfisc-card-body">
          <div class="wfisc-card-title">${escapeHtml(title)}</div>
          <div class="wfisc-card-meta">${escapeHtml(subParts.join(' · '))}</div>
          <div class="wfisc-badges">${badges.join('')}</div>
        </div>
      `;

      card.addEventListener('click', () => {
        selectedEventId = ev.id;
        renderAll();
        if (mapInstance) {
          mapInstance.setView([ev.lat, ev.lng], Math.max(mapInstance.getZoom(), 17));
        }
      });
      listEl.appendChild(card);
    }
  }

  function buildPinSvgHtml(ev, isSelected) {
    const cat = CATEGORIES[ev.category] || CATEGORIES.general_hazard;
    const fill = pinColorForEvent(ev);
    const stroke = isSelected ? '#0f172a' : '#ffffff';
    const sw = isSelected ? 3 : 2;
    const scale = isSelected ? 1.2 : 1.0;
    const densityBadge =
      (ev.nearbyReportsCount || 1) > 1
        ? `<div style="position:absolute;top:-5px;right:-4px;background:#0f172a;color:#fff;border:1.5px solid #fff;border-radius:99px;font-size:10px;font-weight:800;padding:0 5px;line-height:15px">×${ev.nearbyReportsCount}</div>`
        : '';

    return `
      <div style="position:relative;width:38px;height:46px;transform:scale(${scale});transform-origin:bottom center">
        <svg width="38" height="46" viewBox="0 0 38 46" style="filter:drop-shadow(0 2px 4px rgba(0,0,0,.4))">
          <path d="M19 44 C19 44 4 28 4 17 A15 15 0 1 1 34 17 C34 28 19 44 19 44 Z" fill="${fill}" stroke="${stroke}" stroke-width="${sw}" />
        </svg>
        <div style="position:absolute;top:7px;left:0;width:38px;text-align:center;font-size:15px;line-height:1">${cat.svg}</div>
        ${densityBadge}
      </div>
    `;
  }

  function renderMapLayers() {
    if (!mapInstance || !markersLayerGroup) return;
    const Lref = window.L || L;

    if (feedData?.tileRegion && tileLayerInstance) {
      const expected = tileTemplateForRegion(feedData.tileRegion);
      if (tileLayerInstance._url !== expected) {
        tileLayerInstance.setUrl(expected);
      }
    }

    if (polygonLayerInstance) {
      mapInstance.removeLayer(polygonLayerInstance);
      polygonLayerInstance = null;
    }
    if (feedData?.polygon && feedData.polygon.length >= 3) {
      polygonLayerInstance = Lref.polygon(feedData.polygon, {
        color: '#01579B',
        weight: 2,
        dashArray: '8, 6',
        fillColor: '#0288D1',
        fillOpacity: 0.06,
      }).addTo(mapInstance);
    }

    markersLayerGroup.clearLayers();
    const filtered = getFilteredEvents();

    // Ordenar para dibujar certeza alta y seleccionado arriba
    const zOrder = {
      discarded: 1,
      solved: 2,
      validated: 3,
      waze_low: 4,
      waze_medium: 5,
      waze_high: 6,
    };
    const ordered = [...filtered].sort((a, b) => {
      if (a.id === selectedEventId) return 1;
      if (b.id === selectedEventId) return -1;
      return (zOrder[a.stateGroup] || 0) - (zOrder[b.stateGroup] || 0);
    });

    for (const ev of ordered) {
      const isSel = ev.id === selectedEventId;
      const icon = Lref.divIcon({
        className: '',
        html: buildPinSvgHtml(ev, isSel),
        iconSize: [38, 46],
        iconAnchor: [19, 44],
      });
      const marker = Lref.marker([ev.lat, ev.lng], {
        icon,
        zIndexOffset: isSel ? 1000 : (zOrder[ev.stateGroup] || 1) * 50,
      });
      marker.on('click', () => {
        selectedEventId = ev.id;
        renderAll();
      });
      markersLayerGroup.addLayer(marker);
    }
  }

  function renderDetailDrawer() {
    const drawer = document.getElementById('wfisc-detail-drawer');
    const ev = feedData?.events?.find((e) => e.id === selectedEventId);
    if (!ev) {
      drawer.style.display = 'none';
      return;
    }

    drawer.style.display = 'block';
    const cat = CATEGORIES[ev.category] || CATEGORIES.general_hazard;
    const currentStatus =
      ev.source === 'partner' ? ev.status : 'validated';
    const currentSev =
      ev.severity && ev.severity !== 'none' ? ev.severity : 'medium';
    const liveMapUrl = `https://www.waze.com/livemap/directions?to=ll.${ev.lat}%2C${ev.lng}`;

    drawer.innerHTML = `
      <div style="display:flex;justify-content:space-between;align-items:flex-start;gap:8px">
        <div>
          <div style="font-size:15px;font-weight:800;color:#0f172a">${cat.svg} ${escapeHtml(ev.street || cat.full)}</div>
          <div style="font-size:12px;color:#64748b">${escapeHtml(cat.full)}${ev.city ? ' · ' + escapeHtml(ev.city) : ''}</div>
        </div>
        <button class="wfisc-btn" id="wfisc-drawer-close" style="padding:3px 8px">✕</button>
      </div>

      <div style="margin-top:8px;font-size:11.5px;color:#475569;line-height:1.45">
        <div><strong>Coordenadas:</strong> ${ev.lat.toFixed(5)}, ${ev.lng.toFixed(5)} · <a href="${liveMapUrl}" target="_blank" style="color:#0284c7;font-weight:600">Abrir en Waze LiveMap ↗</a></div>
        ${ev.magvar !== null && ev.magvar !== undefined ? `<div><strong>Sentido tránsito:</strong> ${escapeHtml(cardinalFromDeg(ev.magvar))}</div>` : ''}
        <div><strong>Reportes cercanos asociados:</strong> ${ev.nearbyReportsCount || 1}</div>
        ${ev.source === 'waze' ? `<div><strong>Métricas Waze:</strong> Confiabilidad ${ev.reliability}/10 · Confianza ${ev.confidence}/10 · 👍 ${ev.thumbsUp || 0}</div>` : `<div><strong>Registrado por:</strong> ${escapeHtml(ev.vehicleId || 'N/D')} (${escapeHtml(ev.sourceOrigin || 'partner')})</div>`}
        ${ev.reportDescription ? `<div><strong>Detalle Waze:</strong> "${escapeHtml(ev.reportDescription)}"</div>` : ''}
        ${ev.reappearedAfterStatus ? `<div style="margin-top:4px;padding:5px 8px;background:#f1f5f9;border-radius:6px;font-weight:600">↻ Reportado nuevamente >24 h tras marcarse como ${escapeHtml(STATE_MAP[ev.reappearedAfterStatus]?.label || ev.reappearedAfterStatus)}</div>` : ''}
      </div>

      ${ev.photoBase64 ? `<img class="wfisc-photo-preview" id="wfisc-drawer-photo" src="data:image/jpeg;base64,${ev.photoBase64}" title="Clic para ampliar" />` : ''}

      <div class="wfisc-form-group">
        <label>Asignar estado en el Partner</label>
        <div class="wfisc-state-grid" id="wfisc-drawer-states">
          <button type="button" class="wfisc-state-btn" data-st="validated">Validado</button>
          <button type="button" class="wfisc-state-btn" data-st="discarded">Descartado</button>
          <button type="button" class="wfisc-state-btn" data-st="solved">Solucionado</button>
        </div>
      </div>

      <div class="wfisc-form-group" id="wfisc-sev-group">
        <label>Severidad</label>
        <select class="wfisc-select" id="wfisc-drawer-sev">
          <option value="low" ${currentSev === 'low' ? 'selected' : ''}>Baja</option>
          <option value="medium" ${currentSev === 'medium' ? 'selected' : ''}>Media</option>
          <option value="high" ${currentSev === 'high' ? 'selected' : ''}>Alta</option>
          <option value="critical" ${currentSev === 'critical' ? 'selected' : ''}>Crítica</option>
        </select>
      </div>

      <div class="wfisc-form-group">
        <label>Observaciones / Gestión</label>
        <textarea class="wfisc-textarea" id="wfisc-drawer-notes" rows="2" placeholder="Detalle técnico o cuadrilla asignada...">${escapeHtml(ev.notes || '')}</textarea>
      </div>

      <div class="wfisc-form-group">
        <label>Adjuntar / reemplazar fotografía (opcional)</label>
        <input type="file" accept="image/*" id="wfisc-drawer-file" style="font-size:11.5px" />
      </div>

      <div style="display:flex;gap:8px;margin-top:12px">
        <button class="wfisc-btn wfisc-btn-primary" id="wfisc-drawer-save" style="flex:1;justify-content:center;padding:9px">💾 Guardar estado</button>
        ${ev.source === 'partner' ? '<button class="wfisc-btn" id="wfisc-drawer-delete" style="color:#b91c1c;border-color:#fca5a5" title="Eliminar registro del Partner">🗑️</button>' : ''}
      </div>
    `;

    let chosenStatus = currentStatus;
    let uploadedPhotoBase64 = undefined;

    function refreshStateButtons() {
      drawer.querySelectorAll('.wfisc-state-btn').forEach((b) => {
        const st = b.getAttribute('data-st');
        const col = STATE_MAP[st]?.color || '#0284c7';
        const active = st === chosenStatus;
        b.style.borderColor = active ? col : '#cbd5e1';
        b.style.background = active ? col : '#fff';
        b.style.color = active ? '#fff' : '#1e293b';
      });
      document.getElementById('wfisc-sev-group').style.display =
        chosenStatus === 'validated' ? 'flex' : 'none';
    }
    refreshStateButtons();

    drawer.querySelectorAll('.wfisc-state-btn').forEach((b) => {
      b.addEventListener('click', () => {
        chosenStatus = b.getAttribute('data-st');
        refreshStateButtons();
      });
    });

    drawer.querySelector('#wfisc-drawer-close').addEventListener('click', () => {
      selectedEventId = null;
      renderAll();
    });

    const photoImg = drawer.querySelector('#wfisc-drawer-photo');
    if (photoImg) {
      photoImg.addEventListener('click', () => {
        const w = window.open('');
        if (w) {
          w.document.write(`<img src="${photoImg.src}" style="max-width:100%" />`);
        }
      });
    }

    drawer.querySelector('#wfisc-drawer-file').addEventListener('change', (e) => {
      const f = e.target.files?.[0];
      if (!f) return;
      compressImageFileToBase64(f).then((b64) => {
        uploadedPhotoBase64 = b64;
      });
    });

    drawer.querySelector('#wfisc-drawer-save').addEventListener('click', async (e) => {
      const btn = e.currentTarget;
      btn.disabled = true;
      btn.textContent = 'Guardando...';
      try {
        const payload = {
          id: ev.source === 'partner' ? ev.id : undefined,
          wazeUuid: ev.wazeUuid || null,
          sourceOrigin: ev.source === 'partner' ? ev.sourceOrigin : 'waze',
          category: ev.category,
          subtype: ev.subtype || '',
          status: chosenStatus,
          severity:
            chosenStatus === 'validated'
              ? drawer.querySelector('#wfisc-drawer-sev').value
              : 'none',
          lat: ev.lat,
          lng: ev.lng,
          magvar: ev.magvar,
          street: ev.street || '',
          city: ev.city || '',
          notes: drawer.querySelector('#wfisc-drawer-notes').value.trim(),
          vehicleId: operatorId,
          ...(uploadedPhotoBase64 ? { photoBase64: uploadedPhotoBase64 } : {}),
        };
        const res = await apiRequest('POST', '/api/events', payload);
        if (res?.event?.id) {
          selectedEventId = res.event.id;
          selectedStates.add(chosenStatus);
        }
        await refreshConsolidatedFeed();
      } catch (err) {
        alert('Error al guardar: ' + err.message);
        btn.disabled = false;
        btn.textContent = '💾 Guardar estado';
      }
    });

    const delBtn = drawer.querySelector('#wfisc-drawer-delete');
    if (delBtn) {
      delBtn.addEventListener('click', async () => {
        if (!confirm('¿Eliminar este registro de la base del Partner?')) return;
        try {
          await apiRequest('DELETE', `/api/events/${encodeURIComponent(ev.id)}`);
          selectedEventId = null;
          await refreshConsolidatedFeed();
        } catch (err) {
          alert('Error al eliminar: ' + err.message);
        }
      });
    }
  }

  function compressImageFileToBase64(file) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => {
        const img = new Image();
        img.onload = () => {
          const maxDim = 800;
          let { width, height } = img;
          if (width > maxDim || height > maxDim) {
            const ratio = Math.min(maxDim / width, maxDim / height);
            width = Math.round(width * ratio);
            height = Math.round(height * ratio);
          }
          const canvas = document.createElement('canvas');
          canvas.width = width;
          canvas.height = height;
          const ctx = canvas.getContext('2d');
          ctx.drawImage(img, 0, 0, width, height);
          const dataUrl = canvas.toDataURL('image/jpeg', 0.68);
          resolve(dataUrl.split(',')[1]);
        };
        img.onerror = reject;
        img.src = reader.result;
      };
      reader.onerror = reject;
      reader.readAsDataURL(file);
    });
  }

  function renderAll() {
    const filtered = getFilteredEvents();
    renderFilterChips();
    renderList(filtered);
    renderMapLayers();
    renderDetailDrawer();

    // Actualizar contadores de carga activa en botón lateral y píldora flotante
    const activeCount = (feedData?.events || []).filter(
      (e) =>
        e.stateGroup === 'waze_high' ||
        e.stateGroup === 'waze_medium' ||
        e.stateGroup === 'waze_low' ||
        e.stateGroup === 'validated'
    ).length;

    const sideBadge = document.getElementById('wfisc-sidebar-badge');
    if (sideBadge) sideBadge.textContent = String(activeCount);
    const pillBadge = document.getElementById('wfisc-pill-count');
    if (pillBadge) pillBadge.textContent = String(activeCount);
  }

  // --- Creación manual de eventos y modales ---
  function setCreateMode(active) {
    isCreateOnMapMode = active;
    const btn = document.getElementById('wfisc-btn-new');
    const banner = document.getElementById('wfisc-map-banner');
    const mapEl = document.getElementById('wfisc-map');
    btn.classList.toggle('wfisc-btn-active', active);
    banner.style.display = active ? 'block' : 'none';
    if (mapEl) mapEl.style.cursor = active ? 'crosshair' : '';
  }

  function openNewEventModal(lat, lng) {
    modalBackdrop.style.display = 'flex';
    modalBackdrop.innerHTML = `
      <div class="wfisc-modal">
        <div style="font-size:16px;font-weight:800;margin-bottom:4px">Registrar Evento Manual</div>
        <div style="font-size:12px;color:#64748b;margin-bottom:10px">Coordenadas: ${lat.toFixed(5)}, ${lng.toFixed(5)}</div>

        <div class="wfisc-form-group">
          <label>Tipo de peligro</label>
          <select class="wfisc-select" id="wfisc-new-cat">
            ${Object.entries(CATEGORIES)
              .map(([k, v]) => `<option value="${k}">${v.svg} ${escapeHtml(v.full)}</option>`)
              .join('')}
          </select>
        </div>

        <div class="wfisc-form-group">
          <label>Estado inicial</label>
          <select class="wfisc-select" id="wfisc-new-status">
            <option value="validated">Validado</option>
            <option value="solved">Solucionado</option>
          </select>
        </div>

        <div class="wfisc-form-group" id="wfisc-new-sev-wrap">
          <label>Severidad</label>
          <select class="wfisc-select" id="wfisc-new-sev">
            <option value="low">Baja</option>
            <option value="medium" selected>Media</option>
            <option value="high">Alta</option>
            <option value="critical">Crítica</option>
          </select>
        </div>

        <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px">
          <div class="wfisc-form-group">
            <label>Calle / Referencia</label>
            <input class="wfisc-input" id="wfisc-new-street" placeholder="Ej. Av. Pajaritos 1200" />
          </div>
          <div class="wfisc-form-group">
            <label>Comuna / Ciudad</label>
            <input class="wfisc-input" id="wfisc-new-city" placeholder="Ej. Maipú" />
          </div>
        </div>

        <div class="wfisc-form-group">
          <label>Observaciones</label>
          <textarea class="wfisc-textarea" id="wfisc-new-notes" rows="2"></textarea>
        </div>

        <div style="display:flex;justify-content:flex-end;gap:8px;margin-top:16px">
          <button class="wfisc-btn" id="wfisc-modal-cancel">Cancelar</button>
          <button class="wfisc-btn wfisc-btn-primary" id="wfisc-modal-save">Guardar evento</button>
        </div>
      </div>
    `;

    const statusSel = modalBackdrop.querySelector('#wfisc-new-status');
    statusSel.addEventListener('change', () => {
      modalBackdrop.querySelector('#wfisc-new-sev-wrap').style.display =
        statusSel.value === 'validated' ? 'flex' : 'none';
    });

    modalBackdrop
      .querySelector('#wfisc-modal-cancel')
      .addEventListener('click', () => {
        modalBackdrop.style.display = 'none';
      });

    modalBackdrop
      .querySelector('#wfisc-modal-save')
      .addEventListener('click', async (e) => {
        const b = e.currentTarget;
        b.disabled = true;
        try {
          const st = statusSel.value;
          const res = await apiRequest('POST', '/api/events', {
            sourceOrigin: 'desk',
            category: modalBackdrop.querySelector('#wfisc-new-cat').value,
            status: st,
            severity:
              st === 'validated'
                ? modalBackdrop.querySelector('#wfisc-new-sev').value
                : 'none',
            lat,
            lng,
            street: modalBackdrop.querySelector('#wfisc-new-street').value.trim(),
            city: modalBackdrop.querySelector('#wfisc-new-city').value.trim(),
            notes: modalBackdrop.querySelector('#wfisc-new-notes').value.trim(),
            vehicleId: operatorId,
          });
          modalBackdrop.style.display = 'none';
          selectedStates.add(st);
          if (res?.event?.id) selectedEventId = res.event.id;
          await refreshConsolidatedFeed();
        } catch (err) {
          alert('No se pudo crear el evento: ' + err.message);
          b.disabled = false;
        }
      });
  }

  function openConfigModal() {
    const currentBackendMins = feedData?.backendRefreshMinutes || 1;
    modalBackdrop.style.display = 'flex';
    modalBackdrop.innerHTML = `
      <div class="wfisc-modal">
        <div style="font-size:16px;font-weight:800;margin-bottom:10px">⚙️ Configuración de Conexión y Auto-refresco</div>
        <div class="wfisc-form-group">
          <label>URL Base API del Partner</label>
          <input class="wfisc-input" id="wfisc-cfg-url" value="${escapeHtml(apiBaseUrl)}" placeholder="https://tu-tunel.trycloudflare.com" />
        </div>
        <div class="wfisc-form-group">
          <label>Token de Seguridad (API_TOKEN)</label>
          <div style="display:flex;gap:6px">
            <input type="password" class="wfisc-input" id="wfisc-cfg-token" value="${escapeHtml(apiToken)}" placeholder="Ingresa el API_TOKEN del servidor" />
            <button type="button" class="wfisc-btn" id="wfisc-cfg-toggle-tok" title="Mostrar u ocultar token">👁️</button>
          </div>
        </div>
        <div class="wfisc-form-group">
          <label>Identificador del Operador / Mesa Central</label>
          <input class="wfisc-input" id="wfisc-cfg-op" value="${escapeHtml(operatorId)}" placeholder="CENTRAL-01" />
        </div>
        <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px">
          <div class="wfisc-form-group">
            <label>Auto-refresco Consola (min)</label>
            <input type="number" min="1" max="120" step="1" class="wfisc-input" id="wfisc-cfg-console-min" value="${consoleRefreshMinutes}" />
          </div>
          <div class="wfisc-form-group">
            <label>Auto-refresco Backend (min)</label>
            <input type="number" min="1" max="120" step="1" class="wfisc-input" id="wfisc-cfg-backend-min" value="${currentBackendMins}" />
          </div>
        </div>
        <div style="display:flex;justify-content:flex-end;gap:8px;margin-top:16px">
          <button class="wfisc-btn" id="wfisc-cfg-cancel">Cancelar</button>
          <button class="wfisc-btn wfisc-btn-primary" id="wfisc-cfg-save">Guardar y conectar</button>
        </div>
      </div>
    `;

    const tokInput = modalBackdrop.querySelector('#wfisc-cfg-token');
    modalBackdrop
      .querySelector('#wfisc-cfg-toggle-tok')
      .addEventListener('click', () => {
        tokInput.type = tokInput.type === 'password' ? 'text' : 'password';
      });

    modalBackdrop
      .querySelector('#wfisc-cfg-cancel')
      .addEventListener('click', () => {
        modalBackdrop.style.display = 'none';
      });
    modalBackdrop
      .querySelector('#wfisc-cfg-save')
      .addEventListener('click', async () => {
        apiBaseUrl = modalBackdrop
          .querySelector('#wfisc-cfg-url')
          .value.trim()
          .replace(/\/+$/, '');
        apiToken = modalBackdrop.querySelector('#wfisc-cfg-token').value.trim();
        operatorId =
          modalBackdrop.querySelector('#wfisc-cfg-op').value.trim() ||
          'CENTRAL-01';
        const newConsoleMin = Math.max(
          1,
          Math.min(
            120,
            Math.round(
              Number(modalBackdrop.querySelector('#wfisc-cfg-console-min').value) || 1
            )
          )
        );
        const newBackendMin = Math.max(
          1,
          Math.min(
            120,
            Math.round(
              Number(modalBackdrop.querySelector('#wfisc-cfg-backend-min').value) || 1
            )
          )
        );

        consoleRefreshMinutes = newConsoleMin;
        setStored('apiBaseUrl', apiBaseUrl);
        setStored('apiToken', apiToken);
        setStored('operatorId', operatorId);
        setStored('consoleRefreshMinutes', consoleRefreshMinutes);
        scheduleConsolePolling();

        if (newBackendMin !== currentBackendMins) {
          try {
            await apiRequest('PUT', '/api/settings', {
              wazeRefreshMinutes: newBackendMin,
            });
          } catch {
            // Continuar aunque falle cambio remoto
          }
        }

        modalBackdrop.style.display = 'none';
        hasFittedInitialBounds = false;
        await refreshConsolidatedFeed();
      });
  }

  function exportFilteredCsv() {
    const rows = getFilteredEvents();
    const headers = [
      'id',
      'origen',
      'estado',
      'categoria',
      'severidad',
      'calle',
      'comuna',
      'lat',
      'lng',
      'rumbo_grados',
      'reportes_cercanos',
      'confiabilidad_waze',
      'movil_o_operador',
      'observaciones',
      'fecha_iso',
    ];
    const esc = (v) => {
      const s = v === null || v === undefined ? '' : String(v);
      return s.includes(',') || s.includes('"') || s.includes('\n')
        ? `"${s.replace(/"/g, '""')}"`
        : s;
    };
    const lines = [headers.join(',')];
    for (const ev of rows) {
      lines.push(
        [
          ev.id,
          ev.sourceOrigin || ev.source,
          STATE_MAP[ev.stateGroup]?.label || ev.stateGroup,
          CATEGORIES[ev.category]?.label || ev.category,
          SEVERITIES[ev.severity]?.label || '',
          ev.street || '',
          ev.city || '',
          ev.lat,
          ev.lng,
          ev.magvar ?? '',
          ev.nearbyReportsCount ?? 1,
          ev.reliability ?? '',
          ev.vehicleId || '',
          ev.notes || ev.reportDescription || '',
          ev.timestampMillis ? new Date(ev.timestampMillis).toISOString() : '',
        ]
          .map(esc)
          .join(',')
      );
    }
    const blob = new Blob(['\uFEFF' + lines.join('\r\n')], {
      type: 'text/csv;charset=utf-8;',
    });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `fiscalizacion_${new Date().toISOString().slice(0, 16).replace(':', '')}.csv`;
    a.click();
  }

  // --- Eventos UI principales ---
  document.getElementById('wfisc-btn-new').addEventListener('click', () => {
    setCreateMode(!isCreateOnMapMode);
  });
  document
    .getElementById('wfisc-btn-refresh')
    .addEventListener('click', () => refreshConsolidatedFeed());
  document
    .getElementById('wfisc-btn-csv')
    .addEventListener('click', exportFilteredCsv);
  document
    .getElementById('wfisc-btn-config')
    .addEventListener('click', openConfigModal);
  document
    .getElementById('wfisc-btn-fit')
    .addEventListener('click', fitPolygonBounds);
  document
    .getElementById('wfisc-search-input')
    .addEventListener('input', (e) => {
      searchQuery = e.target.value;
      renderAll();
    });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && isCreateOnMapMode) {
      setCreateMode(false);
    }
  });

  // --- Polling cada 60s contra el feed consolidado ---
  async function refreshConsolidatedFeed() {
    const statusEl = document.getElementById('wfisc-sync-status');
    try {
      const data = await apiRequest('GET', '/api/consolidated-feed');
      feedData = data;
      const nowStr = new Date().toLocaleTimeString([], {
        hour: '2-digit',
        minute: '2-digit',
      });
      if (data.wazeStale) {
        statusEl.className = 'wfisc-sub wfisc-stale';
        statusEl.textContent = `Datos de Waze en caché (${data.wazeError || 'sin respuesta'}) · ${nowStr}`;
      } else {
        statusEl.className = 'wfisc-sub';
        statusEl.textContent = `Consolidado en vivo · act. ${nowStr} (cada ${consoleRefreshMinutes} min) · Operador: ${operatorId}`;
      }
      renderAll();
      if (isWorkspaceOpen && mapInstance && !hasFittedInitialBounds && data.bbox) {
        fitPolygonBounds();
        hasFittedInitialBounds = true;
      }
    } catch (err) {
      statusEl.className = 'wfisc-sub wfisc-stale';
      statusEl.textContent = `Sin conexión a ${apiBaseUrl} (${err.message})`;
      if (
        isWorkspaceOpen &&
        String(err.message || '').includes('Token API') &&
        !apiToken
      ) {
        openConfigModal();
      }
    }
  }

  // Observador para inyectar el botón "Fiscalización" en la barra lateral SPA de Waze Partner Hub
  const observer = new MutationObserver(() => {
    injectSidebarButton();
  });
  observer.observe(document.body, { childList: true, subtree: true });
  injectSidebarButton();

  if (IS_STANDALONE) {
    toggleWorkspace(true);
  }

  function scheduleConsolePolling() {
    if (consolePollTimer) clearInterval(consolePollTimer);
    consolePollTimer = setInterval(
      refreshConsolidatedFeed,
      consoleRefreshMinutes * 60 * 1000
    );
  }

  refreshConsolidatedFeed();
  scheduleConsolePolling();
})();

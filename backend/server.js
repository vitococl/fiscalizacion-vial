'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { URL } = require('node:url');
const { DatabaseSync } = require('node:sqlite');

// Load .env if present
const envPath = path.join(__dirname, '.env');
if (fs.existsSync(envPath) && typeof process.loadEnvFile === 'function') {
  try {
    process.loadEnvFile(envPath);
  } catch {
    // Ignore parse errors if empty
  }
}

const MAX_BODY_BYTES = 10 * 1024 * 1024; // 10 MB (supports optional compressed photos)
const WAZE_CACHE_TTL_MS = 30_000; // Minimum 30s between upstream calls per Waze Polling Contract
const WAZE_FETCH_TIMEOUT_MS = 10_000;
const PROXIMITY_MATCH_METERS = 50.0;

/**
 * Normalizes legacy status names ('existing' -> 'validated', 'resolved' -> 'solved').
 */
function normalizePartnerStatus(rawStatus) {
  const s = String(rawStatus || '').trim().toLowerCase();
  if (s === 'existing' || s === 'validated') return 'validated';
  if (s === 'discarded') return 'discarded';
  if (s === 'resolved' || s === 'solved') return 'solved';
  return '';
}

/**
 * Haversine distance in meters between two WGS84 coordinates.
 */
function haversineMeters(lat1, lng1, lat2, lng2) {
  const R = 6_371_000;
  const toRad = (deg) => (deg * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

/**
 * Validates that an upstream URL points strictly to an official Waze Partner Hub endpoint.
 */
function isValidWazePartnerUrl(rawUrl) {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== 'https:') return false;
    const hostOk =
      parsed.hostname === 'www.waze.com' || parsed.hostname.endsWith('.waze.com');
    const pathOk = parsed.pathname.includes('-partnerhub-api/');
    return hostOk && pathOk;
  } catch {
    return false;
  }
}

function initializeDatabaseSchema(db) {
  // Check if an older table exists with the legacy CHECK constraint
  const existingTable = db
    .prepare(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'verifications'"
    )
    .get();

  if (existingTable && existingTable.sql && existingTable.sql.includes("'existing'")) {
    db.exec(`
      BEGIN TRANSACTION;
      ALTER TABLE verifications RENAME TO verifications_legacy;
      CREATE TABLE verifications (
        id TEXT PRIMARY KEY,
        waze_uuid TEXT,
        category TEXT NOT NULL,
        subtype TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL CHECK (status IN ('validated', 'discarded', 'solved')),
        severity TEXT NOT NULL DEFAULT 'medium',
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        street TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        vehicle_id TEXT NOT NULL DEFAULT '',
        photo_base64 TEXT,
        reported_at_millis INTEGER,
        verified_at_millis INTEGER NOT NULL,
        updated_at_millis INTEGER NOT NULL
      );
      INSERT INTO verifications (
        id, waze_uuid, category, subtype, status, severity,
        lat, lng, street, city, notes, vehicle_id, photo_base64,
        reported_at_millis, verified_at_millis, updated_at_millis
      )
      SELECT
        id, waze_uuid, category, subtype,
        CASE status
          WHEN 'existing' THEN 'validated'
          WHEN 'resolved' THEN 'solved'
          ELSE status
        END,
        severity, lat, lng, street, city, notes, vehicle_id, photo_base64,
        reported_at_millis, verified_at_millis, updated_at_millis
      FROM verifications_legacy;
      DROP TABLE verifications_legacy;
      COMMIT;
    `);
  } else {
    db.exec(`
      CREATE TABLE IF NOT EXISTS verifications (
        id TEXT PRIMARY KEY,
        waze_uuid TEXT,
        category TEXT NOT NULL,
        subtype TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL CHECK (status IN ('validated', 'discarded', 'solved')),
        severity TEXT NOT NULL DEFAULT 'medium',
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        street TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        vehicle_id TEXT NOT NULL DEFAULT '',
        photo_base64 TEXT,
        reported_at_millis INTEGER,
        verified_at_millis INTEGER NOT NULL,
        updated_at_millis INTEGER NOT NULL
      );
    `);
  }

  db.exec(`
    CREATE INDEX IF NOT EXISTS idx_verifications_waze_uuid ON verifications(waze_uuid);
    CREATE INDEX IF NOT EXISTS idx_verifications_status ON verifications(status);
  `);
}

function createPartnerBackend(options = {}) {
  const dbPath =
    options.dbPath || path.join(__dirname, 'data', 'partner_hazards.db');
  const defaultWazeFeedUrl =
    options.defaultWazeFeedUrl ?? process.env.WAZE_FEED_URL ?? '';
  const partnerName =
    options.partnerName ??
    process.env.PARTNER_NAME ??
    'Fiscalización Vial Partner';
  const fetchImpl = options.fetchImpl ?? global.fetch;

  if (dbPath !== ':memory:') {
    fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  }

  const db = new DatabaseSync(dbPath);
  initializeDatabaseSchema(db);

  // Per-URL cache for Waze Partner Hub feeds
  const wazeCache = new Map();

  function rowToEvent(row) {
    return {
      id: row.id,
      wazeUuid: row.waze_uuid || null,
      category: row.category,
      subtype: row.subtype || '',
      status: normalizePartnerStatus(row.status) || 'validated',
      severity: row.severity,
      location: { x: row.lng, y: row.lat },
      lat: row.lat,
      lng: row.lng,
      street: row.street || '',
      city: row.city || '',
      notes: row.notes || '',
      vehicleId: row.vehicle_id || '',
      photoBase64: row.photo_base64 || null,
      reportedAtMillis: row.reported_at_millis || null,
      verifiedAtMillis: row.verified_at_millis,
      updatedAtMillis: row.updated_at_millis,
    };
  }

  function computeBbox(events) {
    if (!events.length) return null;
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const ev of events) {
      if (ev.lng < minX) minX = ev.lng;
      if (ev.lng > maxX) maxX = ev.lng;
      if (ev.lat < minY) minY = ev.lat;
      if (ev.lat > maxY) maxY = ev.lat;
    }
    return { minX, minY, maxX, maxY };
  }

  function setCorsHeaders(res) {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader(
      'Access-Control-Allow-Methods',
      'GET, POST, PUT, DELETE, OPTIONS'
    );
    res.setHeader(
      'Access-Control-Allow-Headers',
      'Content-Type, Accept, X-Waze-Feed-Url'
    );
    res.setHeader(
      'Access-Control-Expose-Headers',
      'X-Data-Stale, X-Last-Good-Millis'
    );
  }

  function sendJson(res, statusCode, payload, extraHeaders = {}) {
    setCorsHeaders(res);
    for (const [k, v] of Object.entries(extraHeaders)) {
      res.setHeader(k, v);
    }
    res.writeHead(statusCode, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    res.end(JSON.stringify(payload));
  }

  function readJsonBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let total = 0;
      req.on('data', (chunk) => {
        total += chunk.length;
        if (total > MAX_BODY_BYTES) {
          reject(
            Object.assign(new Error('Payload demasiado grande'), {
              statusCode: 413,
            })
          );
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });
      req.on('end', () => {
        try {
          const raw = Buffer.concat(chunks).toString('utf8');
          resolve(raw ? JSON.parse(raw) : {});
        } catch {
          reject(Object.assign(new Error('JSON inválido'), { statusCode: 400 }));
        }
      });
      req.on('error', reject);
    });
  }

  async function handleWazeFeed(req, res, parsedUrl) {
    const overrideUrl =
      parsedUrl.searchParams.get('url') ||
      req.headers['x-waze-feed-url'] ||
      '';
    const targetUrl = (overrideUrl || defaultWazeFeedUrl).trim();

    if (!targetUrl) {
      return sendJson(res, 400, {
        error:
          'No hay URL de Waze Partner Hub configurada en el servidor ni enviada en la consulta.',
      });
    }

    if (!isValidWazePartnerUrl(targetUrl)) {
      return sendJson(res, 400, {
        error:
          'La URL de Waze debe ser HTTPS y pertenecer a *-partnerhub-api de waze.com.',
      });
    }

    const now = Date.now();
    const cached = wazeCache.get(targetUrl);
    if (cached && now - cached.fetchedAtMillis < WAZE_CACHE_TTL_MS) {
      return sendJson(res, 200, cached.payload, {
        'X-Data-Stale': 'false',
        'X-Last-Good-Millis': String(cached.fetchedAtMillis),
      });
    }

    try {
      const response = await fetchImpl(targetUrl, {
        method: 'GET',
        headers: { Accept: 'application/json' },
        signal: AbortSignal.timeout(WAZE_FETCH_TIMEOUT_MS),
      });

      if (!response.ok) {
        throw new Error(`Waze HTTP ${response.status}`);
      }

      const data = await response.json();
      const normalized = {
        ...data,
        alerts: Array.isArray(data.alerts) ? data.alerts : [],
        jams: Array.isArray(data.jams) ? data.jams : [],
        irregularities: Array.isArray(data.irregularities)
          ? data.irregularities
          : [],
        _meta: {
          stale: false,
          fetchedAtMillis: now,
        },
      };

      wazeCache.set(targetUrl, {
        payload: normalized,
        fetchedAtMillis: now,
      });

      return sendJson(res, 200, normalized, {
        'X-Data-Stale': 'false',
        'X-Last-Good-Millis': String(now),
      });
    } catch (err) {
      if (cached) {
        const stalePayload = {
          ...cached.payload,
          _meta: {
            stale: true,
            fetchedAtMillis: cached.fetchedAtMillis,
            error: err.message,
          },
        };
        return sendJson(res, 200, stalePayload, {
          'X-Data-Stale': 'true',
          'X-Last-Good-Millis': String(cached.fetchedAtMillis),
        });
      }
      return sendJson(res, 502, {
        error: `No fue posible obtener el feed de Waze: ${err.message}`,
      });
    }
  }

  function handlePartnerFeed(req, res, parsedUrl) {
    const statusFilter = parsedUrl.searchParams.get('status');
    const normalizedFilter = statusFilter
      ? normalizePartnerStatus(statusFilter)
      : '';

    const rows = normalizedFilter
      ? db
          .prepare(
            'SELECT * FROM verifications WHERE status = ? ORDER BY verified_at_millis DESC'
          )
          .all(normalizedFilter)
      : db
          .prepare('SELECT * FROM verifications ORDER BY verified_at_millis DESC')
          .all();

    const events = rows.map(rowToEvent);
    const now = Date.now();

    return sendJson(res, 200, {
      partnerName,
      generatedAtMillis: now,
      count: events.length,
      bbox: computeBbox(events),
      events,
    });
  }

  async function handleCreateOrUpsertVerification(req, res) {
    const body = await readJsonBody(req);
    const status = normalizePartnerStatus(body.status);
    if (!status) {
      return sendJson(res, 400, {
        error:
          "Campo 'status' inválido. Debe ser 'validated', 'discarded' o 'solved'.",
      });
    }

    const category = String(body.category || '').trim();
    if (!category) {
      return sendJson(res, 400, { error: "Campo 'category' es obligatorio." });
    }

    const lat = Number(body.lat ?? body.location?.y);
    const lng = Number(body.lng ?? body.location?.x);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
      return sendJson(res, 400, {
        error: 'Coordenadas lat/lng válidas son obligatorias.',
      });
    }

    const severity = String(
      body.severity || (status === 'validated' ? 'medium' : 'none')
    ).trim();
    const subtype = String(body.subtype || '').trim();
    const wazeUuid = body.wazeUuid ? String(body.wazeUuid).trim() : null;
    const street = String(body.street || '').trim();
    const city = String(body.city || '').trim();
    const notes = String(body.notes || '').trim();
    const vehicleId = String(body.vehicleId || '').trim();
    const photoBase64 =
      typeof body.photoBase64 === 'string' && body.photoBase64.length > 0
        ? body.photoBase64
        : null;
    const now = Date.now();
    const verifiedAtMillis = Number.isFinite(Number(body.verifiedAtMillis))
      ? Number(body.verifiedAtMillis)
      : now;
    const reportedAtMillis = Number.isFinite(Number(body.reportedAtMillis))
      ? Number(body.reportedAtMillis)
      : null;

    // Match existing record by explicit id, wazeUuid, or proximity <= 50m of same category
    let existingRow = null;
    if (body.id) {
      existingRow = db
        .prepare('SELECT * FROM verifications WHERE id = ?')
        .get(String(body.id));
    }
    if (!existingRow && wazeUuid) {
      existingRow = db
        .prepare(
          'SELECT * FROM verifications WHERE waze_uuid = ? ORDER BY verified_at_millis DESC LIMIT 1'
        )
        .get(wazeUuid);
    }
    if (!existingRow) {
      const sameCategoryRows = db
        .prepare('SELECT * FROM verifications WHERE category = ?')
        .all(category);
      for (const candidate of sameCategoryRows) {
        const dist = haversineMeters(lat, lng, candidate.lat, candidate.lng);
        if (dist <= PROXIMITY_MATCH_METERS) {
          existingRow = candidate;
          break;
        }
      }
    }

    if (existingRow) {
      const updatedPhoto =
        photoBase64 !== null ? photoBase64 : existingRow.photo_base64;
      const updatedWazeUuid = wazeUuid || existingRow.waze_uuid;
      db.prepare(
        `UPDATE verifications
         SET waze_uuid = ?,
             category = ?,
             subtype = ?,
             status = ?,
             severity = ?,
             lat = ?,
             lng = ?,
             street = ?,
             city = ?,
             notes = ?,
             vehicle_id = ?,
             photo_base64 = ?,
             verified_at_millis = ?,
             updated_at_millis = ?
         WHERE id = ?`
      ).run(
        updatedWazeUuid,
        category,
        subtype || existingRow.subtype,
        status,
        severity,
        lat,
        lng,
        street || existingRow.street,
        city || existingRow.city,
        notes,
        vehicleId || existingRow.vehicle_id,
        updatedPhoto,
        verifiedAtMillis,
        now,
        existingRow.id
      );

      const saved = db
        .prepare('SELECT * FROM verifications WHERE id = ?')
        .get(existingRow.id);
      return sendJson(res, 200, { updated: true, event: rowToEvent(saved) });
    }

    const id = `ver_${crypto.randomUUID()}`;
    db.prepare(
      `INSERT INTO verifications (
        id, waze_uuid, category, subtype, status, severity,
        lat, lng, street, city, notes, vehicle_id, photo_base64,
        reported_at_millis, verified_at_millis, updated_at_millis
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    ).run(
      id,
      wazeUuid,
      category,
      subtype,
      status,
      severity,
      lat,
      lng,
      street,
      city,
      notes,
      vehicleId,
      photoBase64,
      reportedAtMillis,
      verifiedAtMillis,
      now
    );

    const saved = db.prepare('SELECT * FROM verifications WHERE id = ?').get(id);
    return sendJson(res, 201, { updated: false, event: rowToEvent(saved) });
  }

  async function handleUpdateVerification(req, res, id) {
    const existingRow = db
      .prepare('SELECT * FROM verifications WHERE id = ?')
      .get(id);
    if (!existingRow) {
      return sendJson(res, 404, { error: 'Verificación no encontrada.' });
    }

    const body = await readJsonBody(req);
    const status = body.status
      ? normalizePartnerStatus(body.status)
      : existingRow.status;
    if (!status) {
      return sendJson(res, 400, { error: "Campo 'status' inválido." });
    }

    const severity = body.severity
      ? String(body.severity).trim()
      : existingRow.severity;
    const notes =
      body.notes !== undefined ? String(body.notes).trim() : existingRow.notes;
    const vehicleId =
      body.vehicleId !== undefined
        ? String(body.vehicleId).trim()
        : existingRow.vehicle_id;
    const photoBase64 =
      body.photoBase64 !== undefined ? body.photoBase64 : existingRow.photo_base64;
    const now = Date.now();
    const verifiedAtMillis =
      status !== existingRow.status ? now : existingRow.verified_at_millis;

    db.prepare(
      `UPDATE verifications
       SET status = ?, severity = ?, notes = ?, vehicle_id = ?, photo_base64 = ?,
           verified_at_millis = ?, updated_at_millis = ?
       WHERE id = ?`
    ).run(
      status,
      severity,
      notes,
      vehicleId,
      photoBase64,
      verifiedAtMillis,
      now,
      id
    );

    const saved = db.prepare('SELECT * FROM verifications WHERE id = ?').get(id);
    return sendJson(res, 200, { event: rowToEvent(saved) });
  }

  function handleDeleteVerification(req, res, id) {
    const info = db.prepare('DELETE FROM verifications WHERE id = ?').run(id);
    if (info.changes === 0) {
      return sendJson(res, 404, { error: 'Verificación no encontrada.' });
    }
    return sendJson(res, 200, { deleted: true, id });
  }

  const server = http.createServer(async (req, res) => {
    try {
      if (req.method === 'OPTIONS') {
        setCorsHeaders(res);
        res.writeHead(204);
        res.end();
        return;
      }

      const parsedUrl = new URL(
        req.url || '/',
        `http://${req.headers.host || 'localhost'}`
      );
      const pathname = parsedUrl.pathname;

      if (req.method === 'GET' && pathname === '/api/health') {
        return sendJson(res, 200, {
          ok: true,
          partnerName,
          hasDefaultWazeFeed: Boolean(defaultWazeFeedUrl),
          timestamp: Date.now(),
        });
      }

      if (req.method === 'GET' && pathname === '/api/waze-feed') {
        return await handleWazeFeed(req, res, parsedUrl);
      }

      if (req.method === 'GET' && pathname === '/api/partner-feed') {
        return handlePartnerFeed(req, res, parsedUrl);
      }

      if (req.method === 'POST' && pathname === '/api/verifications') {
        return await handleCreateOrUpsertVerification(req, res);
      }

      const verMatch = pathname.match(/^\/api\/verifications\/([^/]+)$/);
      if (verMatch) {
        const id = decodeURIComponent(verMatch[1]);
        if (req.method === 'PUT') {
          return await handleUpdateVerification(req, res, id);
        }
        if (req.method === 'DELETE') {
          return handleDeleteVerification(req, res, id);
        }
      }

      return sendJson(res, 404, { error: `Ruta no encontrada: ${pathname}` });
    } catch (err) {
      const code = err.statusCode || 500;
      return sendJson(res, code, { error: err.message || 'Error interno' });
    }
  });

  return { server, db };
}

if (require.main === module) {
  const port = Number(process.env.PORT || 3000);
  const host = process.env.HOST || '0.0.0.0';
  const { server } = createPartnerBackend();
  server.listen(port, host, () => {
    console.log(
      `[Partner Backend] Escuchando en http://${host}:${port} (Feed Partner: /api/partner-feed | Proxy Waze: /api/waze-feed)`
    );
  });
}

module.exports = {
  createPartnerBackend,
  haversineMeters,
  isValidWazePartnerUrl,
  normalizePartnerStatus,
};

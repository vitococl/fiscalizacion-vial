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
const MIN_WAZE_CACHE_TTL_MS = 30_000; // Minimum 30s between upstream calls per Waze Polling Contract
const WAZE_FETCH_TIMEOUT_MS = 10_000;
const COOLDOWN_MS_24H = 24 * 60 * 60 * 1000;

/**
 * Category-specific proximity thresholds (in meters):
 * - Traffic lights span wide multi-lane intersections (90 m)
 * - Construction & lane closures span road segments (70 m)
 * - Potholes, missing signs, obstacles, and general hazards (50 m)
 */
const CATEGORY_RADIUS_METERS = {
  traffic_light: 90.0,
  construction: 70.0,
  lane_closed: 70.0,
  pothole: 50.0,
  missing_sign: 50.0,
  object_on_road: 50.0,
  general_hazard: 50.0,
};

function radiusForCategory(category) {
  return CATEGORY_RADIUS_METERS[category] || 50.0;
}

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
 * Classifies a raw Waze Partner Hub alert into a permanent/municipal hazard category,
 * or returns null if irrelevant (accidents, stopped cars, weather, police, traffic jams).
 */
function classifyWazeAlert(rawType, rawSubtype) {
  const normType = String(rawType || '').trim().toUpperCase();
  const normSub = String(rawSubtype || '').trim().toUpperCase();

  if (
    normType === 'ACCIDENT' ||
    normType === 'POLICE' ||
    normType === 'JAM' ||
    normType === 'CHIT_CHAT' ||
    normType === 'WEATHERHAZARD'
  ) {
    return null;
  }

  if (normSub.startsWith('HAZARD_WEATHER')) {
    return null;
  }

  if (
    normSub === 'HAZARD_ON_ROAD_CAR_STOPPED' ||
    normSub === 'HAZARD_ON_SHOULDER_CAR_STOPPED' ||
    normSub === 'HAZARD_ON_SHOULDER_ANIMALS' ||
    normSub === 'HAZARD_ON_ROAD_ROAD_KILL' ||
    normSub === 'HAZARD_ON_ROAD_ICE'
  ) {
    return null;
  }

  if (
    normType === 'CONSTRUCTION' ||
    normSub === 'HAZARD_ON_ROAD_CONSTRUCTION' ||
    normSub === 'ROAD_CLOSED_CONSTRUCTION'
  ) {
    return 'construction';
  }

  if (normType === 'ROAD_CLOSED') {
    if (normSub === 'ROAD_CLOSED_HAZARD') return 'lane_closed';
    return null;
  }

  if (normType !== 'HAZARD') {
    return null;
  }

  switch (normSub) {
    case 'HAZARD_ON_ROAD_POT_HOLE':
      return 'pothole';
    case 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT':
      return 'traffic_light';
    case 'HAZARD_ON_SHOULDER_MISSING_SIGN':
      return 'missing_sign';
    case 'HAZARD_ON_ROAD_LANE_CLOSED':
      return 'lane_closed';
    case 'HAZARD_ON_ROAD_OBJECT':
    case 'HAZARD_ON_ROAD_OIL':
      return 'object_on_road';
    default:
      return 'general_hazard';
  }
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
 * Monotone Chain O(N log N) 2D Convex Hull returning [[lat, lng], ...].
 */
function computeConvexHull(points) {
  const uniqueMap = new Map();
  for (const p of points) {
    if (Number.isFinite(p.lat) && Number.isFinite(p.lng)) {
      uniqueMap.set(`${p.lat.toFixed(6)},${p.lng.toFixed(6)}`, p);
    }
  }
  const pts = Array.from(uniqueMap.values());
  if (pts.length < 3) return [];

  pts.sort((a, b) => (a.lng !== b.lng ? a.lng - b.lng : a.lat - b.lat));
  const cross = (o, a, b) =>
    (a.lng - o.lng) * (b.lat - o.lat) - (a.lat - o.lat) * (b.lng - o.lng);

  const lower = [];
  for (const p of pts) {
    while (
      lower.length >= 2 &&
      cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0
    ) {
      lower.pop();
    }
    lower.push(p);
  }

  const upper = [];
  for (let i = pts.length - 1; i >= 0; i--) {
    const p = pts[i];
    while (
      upper.length >= 2 &&
      cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0
    ) {
      upper.pop();
    }
    upper.push(p);
  }

  lower.pop();
  upper.pop();
  const hull = lower.concat(upper);
  return hull.length >= 3 ? hull.map((p) => [p.lat, p.lng]) : [];
}

function computeBbox(points) {
  let minLat = Infinity;
  let maxLat = -Infinity;
  let minLng = Infinity;
  let maxLng = -Infinity;
  let hasAny = false;

  for (const p of points) {
    if (!Number.isFinite(p.lat) || !Number.isFinite(p.lng)) continue;
    hasAny = true;
    if (p.lat < minLat) minLat = p.lat;
    if (p.lat > maxLat) maxLat = p.lat;
    if (p.lng < minLng) minLng = p.lng;
    if (p.lng > maxLng) maxLng = p.lng;
  }

  if (!hasAny) return null;

  return {
    minLat,
    minLng,
    maxLat,
    maxLng,
    minX: minLng,
    minY: minLat,
    maxX: maxLng,
    maxY: maxLat,
  };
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
        source_origin TEXT NOT NULL DEFAULT 'waze',
        category TEXT NOT NULL,
        subtype TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL CHECK (status IN ('validated', 'discarded', 'solved')),
        severity TEXT NOT NULL DEFAULT 'medium',
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        magvar INTEGER,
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
        id, waze_uuid, source_origin, category, subtype, status, severity,
        lat, lng, magvar, street, city, notes, vehicle_id, photo_base64,
        reported_at_millis, verified_at_millis, updated_at_millis
      )
      SELECT
        id, waze_uuid, 'waze', category, subtype,
        CASE status
          WHEN 'existing' THEN 'validated'
          WHEN 'resolved' THEN 'solved'
          ELSE status
        END,
        severity, lat, lng, NULL, street, city, notes, vehicle_id, photo_base64,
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
        source_origin TEXT NOT NULL DEFAULT 'waze',
        category TEXT NOT NULL,
        subtype TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL CHECK (status IN ('validated', 'discarded', 'solved')),
        severity TEXT NOT NULL DEFAULT 'medium',
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        magvar INTEGER,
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
    // Ensure new columns exist if upgrading from v1.1.0 schema
    const cols = db
      .prepare('PRAGMA table_info(verifications)')
      .all()
      .map((c) => c.name);
    if (!cols.includes('source_origin')) {
      db.exec(
        "ALTER TABLE verifications ADD COLUMN source_origin TEXT NOT NULL DEFAULT 'waze'"
      );
    }
    if (!cols.includes('magvar')) {
      db.exec('ALTER TABLE verifications ADD COLUMN magvar INTEGER');
    }
  }

  db.exec(`
    CREATE INDEX IF NOT EXISTS idx_verifications_waze_uuid ON verifications(waze_uuid);
    CREATE INDEX IF NOT EXISTS idx_verifications_status ON verifications(status);
  `);
}

function wazeStateGroupFromReliability(rel) {
  if (rel >= 9) return 'waze_high';
  if (rel >= 7) return 'waze_medium';
  return 'waze_low';
}

function escapeCsvCell(val) {
  const s = val === null || val === undefined ? '' : String(val);
  if (s.includes('"') || s.includes(',') || s.includes('\n') || s.includes('\r')) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}

/**
 * Constant-time token comparison using SHA-256 digests so token length is never leaked.
 */
function safeTokenEquals(provided, expected) {
  if (!expected) return true;
  if (!provided) return false;
  const hA = crypto.createHash('sha256').update(String(provided)).digest();
  const hB = crypto.createHash('sha256').update(String(expected)).digest();
  return crypto.timingSafeEqual(hA, hB);
}

function extractRequestToken(req, parsedUrl) {
  const authHeader = String(req.headers.authorization || '').trim();
  if (authHeader.toLowerCase().startsWith('bearer ')) {
    return authHeader.slice(7).trim();
  }
  const headerToken = req.headers['x-api-token'];
  if (headerToken) {
    return String(headerToken).trim();
  }
  const queryToken = parsedUrl.searchParams.get('token');
  if (queryToken) {
    return queryToken.trim();
  }
  return '';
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
  const apiToken = String(
    options.apiToken ?? process.env.API_TOKEN ?? ''
  ).trim();
  let wazeRefreshMinutes = Math.max(
    1,
    Math.round(
      Number(options.wazeRefreshMinutes ?? process.env.WAZE_REFRESH_MINUTES ?? 1) || 1
    )
  );
  const enableBackgroundPoll = Boolean(options.enableBackgroundPoll);
  const fetchImpl = options.fetchImpl ?? global.fetch;

  if (dbPath !== ':memory:') {
    fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  }

  const db = new DatabaseSync(dbPath);
  initializeDatabaseSchema(db);

  // Per-URL cache for Waze Partner Hub feeds
  const wazeCache = new Map();

  function rowToPartnerEvent(row, nearbyReportsCount = 1) {
    const status = normalizePartnerStatus(row.status) || 'validated';
    return {
      id: row.id,
      source: 'partner',
      sourceOrigin: row.source_origin || (row.waze_uuid ? 'waze' : 'inspector'),
      stateGroup: status,
      wazeUuid: row.waze_uuid || null,
      category: row.category,
      subtype: row.subtype || '',
      status,
      severity: row.severity,
      location: { x: row.lng, y: row.lat },
      lat: row.lat,
      lng: row.lng,
      magvar:
        row.magvar !== null && row.magvar !== undefined
          ? Number(row.magvar)
          : null,
      street: row.street || '',
      city: row.city || '',
      notes: row.notes || '',
      vehicleId: row.vehicle_id || '',
      photoBase64: row.photo_base64 || null,
      nearbyReportsCount: Math.max(1, nearbyReportsCount),
      reportedAtMillis: row.reported_at_millis || null,
      verifiedAtMillis: row.verified_at_millis,
      updatedAtMillis: row.updated_at_millis,
      timestampMillis: row.verified_at_millis,
    };
  }

  async function fetchUpstreamWaze(overrideUrl = '') {
    const targetUrl = (overrideUrl || defaultWazeFeedUrl).trim();
    if (!targetUrl) {
      return {
        payload: { alerts: [], jams: [], irregularities: [] },
        stale: false,
        fetchedAtMillis: null,
        error: 'Sin WAZE_FEED_URL configurada',
      };
    }

    if (!isValidWazePartnerUrl(targetUrl)) {
      throw Object.assign(
        new Error(
          'La URL de Waze debe ser HTTPS y pertenecer a *-partnerhub-api de waze.com.'
        ),
        { statusCode: 400 }
      );
    }

    const now = Date.now();
    const effectiveTtlMs = Math.max(
      MIN_WAZE_CACHE_TTL_MS,
      wazeRefreshMinutes * 60 * 1000
    );
    const cached = wazeCache.get(targetUrl);
    if (cached && now - cached.fetchedAtMillis < effectiveTtlMs) {
      return {
        payload: cached.payload,
        stale: false,
        fetchedAtMillis: cached.fetchedAtMillis,
        error: null,
      };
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
      };

      wazeCache.set(targetUrl, {
        payload: normalized,
        fetchedAtMillis: now,
      });

      return {
        payload: normalized,
        stale: false,
        fetchedAtMillis: now,
        error: null,
      };
    } catch (err) {
      if (cached) {
        return {
          payload: cached.payload,
          stale: true,
          fetchedAtMillis: cached.fetchedAtMillis,
          error: err.message,
        };
      }
      return {
        payload: { alerts: [], jams: [], irregularities: [] },
        stale: true,
        fetchedAtMillis: null,
        error: err.message,
      };
    }
  }

  function matchesAlertAndPartnerRow(wazeAlert, partnerRow) {
    if (partnerRow.waze_uuid && partnerRow.waze_uuid === wazeAlert.uuid) {
      return true;
    }
    if (partnerRow.category !== wazeAlert.category) {
      return false;
    }
    const radius = radiusForCategory(wazeAlert.category);
    const dist = haversineMeters(
      wazeAlert.lat,
      wazeAlert.lng,
      partnerRow.lat,
      partnerRow.lng
    );
    return dist <= radius;
  }

  /**
   * Central consolidation engine: merges live Waze feed + Partner SQLite records.
   */
  async function buildConsolidatedFeed(nowMillis = Date.now()) {
    const wazeResult = await fetchUpstreamWaze();
    const rawAlerts = wazeResult.payload.alerts || [];
    const rawJams = wazeResult.payload.jams || [];

    const footprintPoints = [];
    const relevantWazeAlerts = [];
    const seenUuids = new Set();

    for (const raw of rawAlerts) {
      if (!raw || typeof raw !== 'object') continue;
      const loc = raw.location;
      const lng = loc ? Number(loc.x) : NaN;
      const lat = loc ? Number(loc.y) : NaN;
      if (Number.isFinite(lat) && Number.isFinite(lng)) {
        footprintPoints.push({ lat, lng });
      } else {
        continue;
      }

      const category = classifyWazeAlert(raw.type, raw.subtype);
      if (!category) continue;

      const uuid = String(raw.uuid || '').trim();
      if (!uuid || seenUuids.has(uuid)) continue;
      seenUuids.add(uuid);

      const reliability = Math.max(
        0,
        Math.min(10, Math.round(Number(raw.reliability ?? 5)))
      );
      const confidence = Math.max(
        0,
        Math.min(10, Math.round(Number(raw.confidence ?? 0)))
      );
      const reportRating = Math.max(
        0,
        Math.min(5, Math.round(Number(raw.reportRating ?? 0)))
      );
      const magvar = Number.isFinite(Number(raw.magvar))
        ? ((Math.round(Number(raw.magvar)) % 360) + 360) % 360
        : null;

      relevantWazeAlerts.push({
        uuid,
        category,
        rawType: String(raw.type || ''),
        subtype: String(raw.subtype || ''),
        lat,
        lng,
        magvar,
        pubMillis: Number(raw.pubMillis || 0),
        reliability,
        confidence,
        reportRating,
        thumbsUp: Number(raw.nThumbsUp || 0),
        street: String(raw.street || '').trim(),
        city: String(raw.city || '').trim(),
        country: String(raw.country || '').trim(),
        reportDescription: String(raw.reportDescription || '').trim(),
      });
    }

    for (const jam of rawJams) {
      if (jam && Array.isArray(jam.line)) {
        for (const pt of jam.line) {
          const lng = Number(pt?.x);
          const lat = Number(pt?.y);
          if (Number.isFinite(lat) && Number.isFinite(lng)) {
            footprintPoints.push({ lat, lng });
          }
        }
      }
    }

    // Compute nearby density among live Waze alerts of same category
    for (const a of relevantWazeAlerts) {
      const radius = radiusForCategory(a.category);
      let count = 0;
      for (const b of relevantWazeAlerts) {
        if (b.category !== a.category) continue;
        if (
          a.uuid === b.uuid ||
          haversineMeters(a.lat, a.lng, b.lat, b.lng) <= radius
        ) {
          count++;
        }
      }
      a.nearbyReportsCount = Math.max(1, count);
    }

    const partnerRows = db
      .prepare('SELECT * FROM verifications ORDER BY verified_at_millis DESC')
      .all();

    for (const row of partnerRows) {
      footprintPoints.push({ lat: row.lat, lng: row.lng });
    }

    // Count how many live Waze reports each Partner record currently absorbs
    const absorbedCountByPartnerId = new Map();
    const supersededPartnerIds = new Set();
    const visibleWazeEvents = [];

    for (const alert of relevantWazeAlerts) {
      const matches = partnerRows.filter((row) =>
        matchesAlertAndPartnerRow(alert, row)
      );

      for (const m of matches) {
        absorbedCountByPartnerId.set(
          m.id,
          (absorbedCountByPartnerId.get(m.id) || 0) + 1
        );
      }

      const validatedMatch = matches.find(
        (m) => normalizePartnerStatus(m.status) === 'validated'
      );
      if (validatedMatch) {
        // Ignored because already Validated
        continue;
      }

      const cooldownMatches = matches.filter((m) => {
        const st = normalizePartnerStatus(m.status);
        return st === 'discarded' || st === 'solved';
      });

      if (cooldownMatches.length > 0) {
        cooldownMatches.sort(
          (a, b) => b.verified_at_millis - a.verified_at_millis
        );
        const latest = cooldownMatches[0];
        const elapsed = nowMillis - latest.verified_at_millis;
        if (elapsed < COOLDOWN_MS_24H) {
          // Within 24h cooldown -> ignore Waze report
          continue;
        }

        // >= 24h elapsed since Discarded or Solved -> re-show Waze report
        for (const old of cooldownMatches) {
          supersededPartnerIds.add(old.id);
        }
        const stateGroup = wazeStateGroupFromReliability(alert.reliability);
        visibleWazeEvents.push({
          id: `waze_${alert.uuid}`,
          source: 'waze',
          sourceOrigin: 'waze',
          stateGroup,
          wazeUuid: alert.uuid,
          category: alert.category,
          subtype: alert.subtype,
          status: null,
          severity: 'none',
          reliability: alert.reliability,
          confidence: alert.confidence,
          reportRating: alert.reportRating,
          thumbsUp: alert.thumbsUp,
          reportDescription: alert.reportDescription,
          location: { x: alert.lng, y: alert.lat },
          lat: alert.lat,
          lng: alert.lng,
          magvar: alert.magvar,
          street: alert.street,
          city: alert.city,
          notes: '',
          vehicleId: '',
          photoBase64: null,
          nearbyReportsCount: alert.nearbyReportsCount,
          reappearedAfterStatus: normalizePartnerStatus(latest.status),
          previousStatusMillis: latest.verified_at_millis,
          reportedAtMillis: alert.pubMillis,
          verifiedAtMillis: null,
          timestampMillis: alert.pubMillis,
        });
        continue;
      }

      const stateGroup = wazeStateGroupFromReliability(alert.reliability);
      visibleWazeEvents.push({
        id: `waze_${alert.uuid}`,
        source: 'waze',
        sourceOrigin: 'waze',
        stateGroup,
        wazeUuid: alert.uuid,
        category: alert.category,
        subtype: alert.subtype,
        status: null,
        severity: 'none',
        reliability: alert.reliability,
        confidence: alert.confidence,
        reportRating: alert.reportRating,
        thumbsUp: alert.thumbsUp,
        reportDescription: alert.reportDescription,
        location: { x: alert.lng, y: alert.lat },
        lat: alert.lat,
        lng: alert.lng,
        magvar: alert.magvar,
        street: alert.street,
        city: alert.city,
        notes: '',
        vehicleId: '',
        photoBase64: null,
        nearbyReportsCount: alert.nearbyReportsCount,
        reappearedAfterStatus: null,
        previousStatusMillis: null,
        reportedAtMillis: alert.pubMillis,
        verifiedAtMillis: null,
        timestampMillis: alert.pubMillis,
      });
    }

    const visiblePartnerEvents = partnerRows
      .filter((row) => !supersededPartnerIds.has(row.id))
      .map((row) =>
        rowToPartnerEvent(row, absorbedCountByPartnerId.get(row.id) || 1)
      );

    const events = [...visiblePartnerEvents, ...visibleWazeEvents];

    // Sort: highest reliability Waze first, then validated, solved, discarded
    const sortRank = (ev) => {
      if (ev.source === 'waze') return 10 - (ev.reliability ?? 5);
      if (ev.status === 'validated') return 20;
      if (ev.status === 'solved') return 25;
      return 30;
    };
    events.sort((a, b) => {
      const rA = sortRank(a);
      const rB = sortRank(b);
      if (rA !== rB) return rA - rB;
      return (b.timestampMillis || 0) - (a.timestampMillis || 0);
    });

    const stats = {
      total: events.length,
      wazeHigh: 0,
      wazeMedium: 0,
      wazeLow: 0,
      validated: 0,
      discarded: 0,
      solved: 0,
    };
    for (const ev of events) {
      if (ev.stateGroup === 'waze_high') stats.wazeHigh++;
      else if (ev.stateGroup === 'waze_medium') stats.wazeMedium++;
      else if (ev.stateGroup === 'waze_low') stats.wazeLow++;
      else if (ev.stateGroup === 'validated') stats.validated++;
      else if (ev.stateGroup === 'discarded') stats.discarded++;
      else if (ev.stateGroup === 'solved') stats.solved++;
    }

    const tileRegion = defaultWazeFeedUrl.toLowerCase().includes('il-partnerhub')
      ? 'il'
      : defaultWazeFeedUrl.toLowerCase().includes('na-partnerhub')
        ? 'us'
        : 'row';

    return {
      partnerName,
      generatedAtMillis: nowMillis,
      backendRefreshMinutes: wazeRefreshMinutes,
      tileRegion,
      wazeStale: wazeResult.stale,
      lastWazeSyncMillis: wazeResult.fetchedAtMillis,
      wazeError: wazeResult.error,
      categoryRadiiMeters: CATEGORY_RADIUS_METERS,
      polygon: computeConvexHull(footprintPoints),
      bbox: computeBbox(footprintPoints),
      stats,
      count: events.length,
      events,
    };
  }

  function setCorsHeaders(res) {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader(
      'Access-Control-Allow-Methods',
      'GET, POST, PUT, DELETE, OPTIONS'
    );
    res.setHeader(
      'Access-Control-Allow-Headers',
      'Content-Type, Accept, Authorization, X-Api-Token, X-Waze-Feed-Url'
    );
    res.setHeader('Access-Control-Allow-Private-Network', 'true');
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

  async function handleWazeFeedProxy(req, res, parsedUrl) {
    const overrideUrl =
      parsedUrl.searchParams.get('url') ||
      req.headers['x-waze-feed-url'] ||
      '';
    const result = await fetchUpstreamWaze(overrideUrl);
    if (!result.fetchedAtMillis && result.error) {
      return sendJson(res, 502, {
        error: `No fue posible obtener el feed de Waze: ${result.error}`,
      });
    }
    return sendJson(
      res,
      200,
      {
        ...result.payload,
        _meta: {
          stale: result.stale,
          fetchedAtMillis: result.fetchedAtMillis,
          error: result.error,
        },
      },
      {
        'X-Data-Stale': String(result.stale),
        'X-Last-Good-Millis': String(result.fetchedAtMillis || 0),
      }
    );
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

    const events = rows.map((r) => rowToPartnerEvent(r, 1));
    const now = Date.now();

    return sendJson(res, 200, {
      partnerName,
      generatedAtMillis: now,
      count: events.length,
      bbox: computeBbox(events),
      events,
    });
  }

  async function handleExportCsv(req, res) {
    const consolidated = await buildConsolidatedFeed();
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
      'rumbo_magvar',
      'reportes_cercanos',
      'confiabilidad_waze',
      'movil_o_operador',
      'observaciones',
      'fecha_iso',
    ];
    const lines = [headers.join(',')];
    for (const ev of consolidated.events) {
      const iso = ev.timestampMillis
        ? new Date(ev.timestampMillis).toISOString()
        : '';
      lines.push(
        [
          ev.id,
          ev.sourceOrigin || ev.source,
          ev.stateGroup,
          ev.category,
          ev.severity || '',
          ev.street || '',
          ev.city || '',
          ev.lat,
          ev.lng,
          ev.magvar ?? '',
          ev.nearbyReportsCount ?? 1,
          ev.reliability ?? '',
          ev.vehicleId || '',
          ev.notes || ev.reportDescription || '',
          iso,
        ]
          .map(escapeCsvCell)
          .join(',')
      );
    }

    setCorsHeaders(res);
    res.writeHead(200, {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': 'attachment; filename="fiscalizacion_eventos.csv"',
      'Cache-Control': 'no-store',
    });
    // UTF-8 BOM so Excel opens Spanish accents cleanly
    res.end('\uFEFF' + lines.join('\r\n'));
  }

  async function handleCreateOrUpsertEvent(req, res) {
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
    const sourceOrigin = String(
      body.sourceOrigin || (wazeUuid ? 'waze' : 'inspector')
    ).trim();
    const magvar =
      body.magvar !== null &&
      body.magvar !== undefined &&
      body.magvar !== '' &&
      Number.isFinite(Number(body.magvar))
        ? ((Math.round(Number(body.magvar)) % 360) + 360) % 360
        : null;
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
      : now;

    // Match existing record by explicit id, wazeUuid, or category-specific proximity radius
    let existingRow = null;
    if (body.id) {
      const cleanId = String(body.id).replace(/^partner_/, '');
      existingRow = db
        .prepare('SELECT * FROM verifications WHERE id = ?')
        .get(cleanId);
    }
    if (!existingRow && wazeUuid) {
      existingRow = db
        .prepare(
          'SELECT * FROM verifications WHERE waze_uuid = ? ORDER BY verified_at_millis DESC LIMIT 1'
        )
        .get(wazeUuid);
    }
    if (!existingRow) {
      const radius = radiusForCategory(category);
      const sameCategoryRows = db
        .prepare('SELECT * FROM verifications WHERE category = ?')
        .all(category);
      for (const candidate of sameCategoryRows) {
        const dist = haversineMeters(lat, lng, candidate.lat, candidate.lng);
        if (dist <= radius) {
          existingRow = candidate;
          break;
        }
      }
    }

    if (existingRow) {
      const updatedPhoto =
        photoBase64 !== null ? photoBase64 : existingRow.photo_base64;
      const updatedWazeUuid = wazeUuid || existingRow.waze_uuid;
      const updatedMagvar = magvar !== null ? magvar : existingRow.magvar;
      db.prepare(
        `UPDATE verifications
         SET waze_uuid = ?,
             category = ?,
             subtype = ?,
             status = ?,
             severity = ?,
             lat = ?,
             lng = ?,
             magvar = ?,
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
        updatedMagvar,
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
      return sendJson(res, 200, {
        updated: true,
        event: rowToPartnerEvent(saved),
      });
    }

    const id = `ver_${crypto.randomUUID()}`;
    db.prepare(
      `INSERT INTO verifications (
        id, waze_uuid, source_origin, category, subtype, status, severity,
        lat, lng, magvar, street, city, notes, vehicle_id, photo_base64,
        reported_at_millis, verified_at_millis, updated_at_millis
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    ).run(
      id,
      wazeUuid,
      sourceOrigin,
      category,
      subtype,
      status,
      severity,
      lat,
      lng,
      magvar,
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
    return sendJson(res, 201, {
      updated: false,
      event: rowToPartnerEvent(saved),
    });
  }

  async function handleUpdateEvent(req, res, rawId) {
    const id = rawId.replace(/^partner_/, '');
    const existingRow = db
      .prepare('SELECT * FROM verifications WHERE id = ?')
      .get(id);
    if (!existingRow) {
      return sendJson(res, 404, { error: 'Evento no encontrado.' });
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
    const street =
      body.street !== undefined
        ? String(body.street).trim()
        : existingRow.street;
    const city =
      body.city !== undefined ? String(body.city).trim() : existingRow.city;
    const notes =
      body.notes !== undefined ? String(body.notes).trim() : existingRow.notes;
    const vehicleId =
      body.vehicleId !== undefined
        ? String(body.vehicleId).trim()
        : existingRow.vehicle_id;
    const photoBase64 =
      body.photoBase64 !== undefined
        ? body.photoBase64
        : existingRow.photo_base64;
    const now = Date.now();
    const verifiedAtMillis =
      status !== existingRow.status ? now : existingRow.verified_at_millis;

    db.prepare(
      `UPDATE verifications
       SET status = ?, severity = ?, street = ?, city = ?, notes = ?,
           vehicle_id = ?, photo_base64 = ?, verified_at_millis = ?, updated_at_millis = ?
       WHERE id = ?`
    ).run(
      status,
      severity,
      street,
      city,
      notes,
      vehicleId,
      photoBase64,
      verifiedAtMillis,
      now,
      id
    );

    const saved = db.prepare('SELECT * FROM verifications WHERE id = ?').get(id);
    return sendJson(res, 200, { event: rowToPartnerEvent(saved) });
  }

  function handleDeleteEvent(req, res, rawId) {
    const id = rawId.replace(/^partner_/, '');
    const info = db.prepare('DELETE FROM verifications WHERE id = ?').run(id);
    if (info.changes === 0) {
      return sendJson(res, 404, { error: 'Evento no encontrado.' });
    }
    return sendJson(res, 200, { deleted: true, id });
  }

  function serveUserscript(res) {
    const scriptPath = path.join(
      __dirname,
      '..',
      'tampermonkey',
      'waze_partnerhub_fiscalizacion.user.js'
    );
    if (!fs.existsSync(scriptPath)) {
      return sendJson(res, 404, { error: 'Userscript no encontrado.' });
    }
    setCorsHeaders(res);
    res.writeHead(200, {
      'Content-Type': 'text/javascript; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    res.end(fs.readFileSync(scriptPath, 'utf8'));
  }

  function serveStandalonePanelHtml(res) {
    const html = `<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Panel de Fiscalización Vial — Partner Hub</title>
  <style>html,body{margin:0;padding:0;height:100%;font-family:system-ui,-apple-system,sans-serif;background:#f4f6f9;}</style>
</head>
<body>
  <div id="standalone-partnerhub-host" data-standalone="true"></div>
  <script src="/tampermonkey/waze_partnerhub_fiscalizacion.user.js"></script>
</body>
</html>`;
    setCorsHeaders(res);
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    res.end(html);
  }

  let bgPollTimer = null;

  function rescheduleBackgroundPoll() {
    if (bgPollTimer) {
      clearInterval(bgPollTimer);
      bgPollTimer = null;
    }
    if (!enableBackgroundPoll || !defaultWazeFeedUrl) return;
    const intervalMs = wazeRefreshMinutes * 60 * 1000;
    bgPollTimer = setInterval(() => {
      wazeCache.delete(defaultWazeFeedUrl.trim());
      fetchUpstreamWaze().catch(() => {});
    }, intervalMs);
    if (typeof bgPollTimer.unref === 'function') {
      bgPollTimer.unref();
    }
  }

  if (enableBackgroundPoll && defaultWazeFeedUrl) {
    fetchUpstreamWaze().catch(() => {});
    rescheduleBackgroundPoll();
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
          authRequired: Boolean(apiToken),
          backendRefreshMinutes: wazeRefreshMinutes,
          hasDefaultWazeFeed: Boolean(defaultWazeFeedUrl),
          categoryRadiiMeters: CATEGORY_RADIUS_METERS,
          timestamp: Date.now(),
        });
      }

      if (
        req.method === 'GET' &&
        pathname === '/tampermonkey/waze_partnerhub_fiscalizacion.user.js'
      ) {
        return serveUserscript(res);
      }

      if (req.method === 'GET' && pathname === '/panel') {
        return serveStandalonePanelHtml(res);
      }

      // Enforce API_TOKEN on all protected data & mutation endpoints when configured
      if (apiToken) {
        const providedToken = extractRequestToken(req, parsedUrl);
        if (!safeTokenEquals(providedToken, apiToken)) {
          return sendJson(
            res,
            401,
            {
              error:
                'No autorizado: token API faltante o inválido. Configúralo en la app o panel.',
            },
            { 'WWW-Authenticate': 'Bearer realm="PartnerAPI"' }
          );
        }
      }

      if (req.method === 'GET' && pathname === '/api/settings') {
        return sendJson(res, 200, {
          backendRefreshMinutes: wazeRefreshMinutes,
        });
      }

      if (req.method === 'PUT' && pathname === '/api/settings') {
        const body = await readJsonBody(req);
        const mins = Math.round(Number(body.wazeRefreshMinutes ?? body.backendRefreshMinutes));
        if (!Number.isFinite(mins) || mins < 1 || mins > 120) {
          return sendJson(res, 400, {
            error:
              'La frecuencia de auto-refresco del backend debe estar entre 1 y 120 minutos.',
          });
        }
        wazeRefreshMinutes = mins;
        rescheduleBackgroundPoll();
        return sendJson(res, 200, {
          ok: true,
          backendRefreshMinutes: wazeRefreshMinutes,
        });
      }

      if (
        req.method === 'GET' &&
        (pathname === '/api/consolidated-feed' || pathname === '/api/events')
      ) {
        const consolidated = await buildConsolidatedFeed();
        return sendJson(res, 200, consolidated, {
          'X-Data-Stale': String(consolidated.wazeStale),
          'X-Last-Good-Millis': String(consolidated.lastWazeSyncMillis || 0),
        });
      }

      if (req.method === 'GET' && pathname === '/api/partner-feed') {
        return handlePartnerFeed(req, res, parsedUrl);
      }

      if (req.method === 'GET' && pathname === '/api/waze-feed') {
        return await handleWazeFeedProxy(req, res, parsedUrl);
      }

      if (req.method === 'GET' && pathname === '/api/export.csv') {
        return await handleExportCsv(req, res);
      }

      if (
        req.method === 'POST' &&
        (pathname === '/api/events' || pathname === '/api/verifications')
      ) {
        return await handleCreateOrUpsertEvent(req, res);
      }

      const itemMatch = pathname.match(
        /^\/api\/(?:events|verifications)\/([^/]+)$/
      );
      if (itemMatch) {
        const id = decodeURIComponent(itemMatch[1]);
        if (req.method === 'PUT') {
          return await handleUpdateEvent(req, res, id);
        }
        if (req.method === 'DELETE') {
          return handleDeleteEvent(req, res, id);
        }
      }

      return sendJson(res, 404, { error: `Ruta no encontrada: ${pathname}` });
    } catch (err) {
      const code = err.statusCode || 500;
      return sendJson(res, code, { error: err.message || 'Error interno' });
    }
  });

  return { server, db, buildConsolidatedFeed };
}

if (require.main === module) {
  const port = Number(process.env.PORT || 3000);
  const host = process.env.HOST || '0.0.0.0';
  const { server } = createPartnerBackend({ enableBackgroundPoll: true });
  server.listen(port, host, () => {
    console.log(
      `[Partner Backend] Escuchando en http://${host}:${port} (Auto-refresco Waze: ${process.env.WAZE_REFRESH_MINUTES || 1} min | Consolidado: /api/consolidated-feed | Partner: /api/partner-feed | Panel: /panel)`
    );
  });
}

module.exports = {
  createPartnerBackend,
  classifyWazeAlert,
  radiusForCategory,
  haversineMeters,
  computeConvexHull,
  isValidWazePartnerUrl,
  normalizePartnerStatus,
};

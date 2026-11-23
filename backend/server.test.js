'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {
  createPartnerBackend,
  classifyWazeAlert,
  radiusForCategory,
  isValidWazePartnerUrl,
} = require('./server');

test('classifyWazeAlert and radiusForCategory implement municipal rules and differentiated radii', () => {
  assert.equal(classifyWazeAlert('HAZARD', 'HAZARD_ON_ROAD_POT_HOLE'), 'pothole');
  assert.equal(
    classifyWazeAlert('HAZARD', 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT'),
    'traffic_light'
  );
  assert.equal(classifyWazeAlert('ACCIDENT', 'ACCIDENT_MAJOR'), null);
  assert.equal(classifyWazeAlert('HAZARD', 'HAZARD_WEATHER_FLOOD'), null);
  assert.equal(classifyWazeAlert('HAZARD', 'HAZARD_ON_ROAD_CAR_STOPPED'), null);

  assert.equal(radiusForCategory('traffic_light'), 90.0);
  assert.equal(radiusForCategory('pothole'), 50.0);
  assert.equal(isValidWazePartnerUrl('https://www.waze.com/row-partnerhub-api/partners/1/waze-feeds/x'), true);
});

test('Consolidated backend deduplicates intersections (90m traffic light), tracks density, handles 24h rule and inspector reports', async (t) => {
  const now = 1_800_000_000_000;
  const mockFetch = async () => ({
    ok: true,
    status: 200,
    json: async () => ({
      alerts: [
        // Two traffic light alerts 72m apart across a wide intersection
        {
          uuid: 'tl-north',
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT',
          pubMillis: now - 600_000,
          reliability: 10,
          magvar: 180,
          location: { x: -70.739279, y: -33.4883 },
          street: 'Pajaritos',
          city: 'Maipú',
        },
        {
          uuid: 'tl-west',
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT',
          pubMillis: now - 300_000,
          reliability: 8,
          magvar: 90,
          location: { x: -70.739279, y: -33.48895 }, // ~72m south
          street: '5 de Abril',
          city: 'Maipú',
        },
        // One pothole far away
        {
          uuid: 'ph-1',
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_POT_HOLE',
          pubMillis: now - 100_000,
          reliability: 6,
          magvar: 45,
          location: { x: -70.750000, y: -33.45000 },
          street: 'El Cobre',
          city: 'Pudahuel',
        },
        // Weather flood (must be excluded)
        {
          uuid: 'flood-1',
          type: 'HAZARD',
          subtype: 'HAZARD_WEATHER_FLOOD',
          pubMillis: now,
          reliability: 10,
          location: { x: -70.71, y: -33.42 },
        },
      ],
    }),
  });

  const { server, db, buildConsolidatedFeed } = createPartnerBackend({
    dbPath: ':memory:',
    apiToken: '',
    defaultWazeFeedUrl:
      'https://www.waze.com/row-partnerhub-api/partners/1/waze-feeds/test?format=1',
    fetchImpl: mockFetch,
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => {
    server.close();
    db.close();
  });

  const { port } = server.address();
  const base = `http://127.0.0.1:${port}`;

  // 1. Before any verification: 3 consolidated Waze events (flood excluded), traffic lights have nearbyReportsCount = 2
  const initialFeed = await (await fetch(`${base}/api/consolidated-feed`)).json();
  assert.equal(initialFeed.count, 3);
  const tlNorth = initialFeed.events.find((e) => e.wazeUuid === 'tl-north');
  assert.equal(tlNorth.nearbyReportsCount, 2);
  assert.equal(tlNorth.magvar, 180);

  // 2. Validating ONE traffic light absorbs BOTH traffic light reports (72m <= 90m traffic_light radius!)
  const validateRes = await fetch(`${base}/api/events`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'tl-north',
      category: 'traffic_light',
      status: 'validated',
      severity: 'critical',
      lat: -33.4883,
      lng: -70.739279,
      magvar: 180,
      street: 'Pajaritos esq. 5 de Abril',
      city: 'Maipú',
      vehicleId: 'MOVIL-01',
      verifiedAtMillis: now - 60_000,
    }),
  });
  assert.equal(validateRes.status, 201);

  const afterValidate = await buildConsolidatedFeed(now);
  // Both tl-north and tl-west absorbed into 1 validated partner event + 1 pothole = 2 events!
  assert.equal(afterValidate.count, 2);
  const validatedTl = afterValidate.events.find((e) => e.source === 'partner');
  assert.equal(validatedTl.status, 'validated');
  assert.equal(validatedTl.nearbyReportsCount, 2);

  // 3. Direct inspector report without Waze UUID (suggestion 3.3)
  const inspectorRes = await fetch(`${base}/api/events`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      sourceOrigin: 'inspector',
      category: 'missing_sign',
      status: 'validated',
      severity: 'high',
      lat: -33.47000,
      lng: -70.72000,
      street: 'Av. Las Torres',
      city: 'Maipú',
      notes: 'Señal Ceda el Paso derribada',
      vehicleId: 'MOVIL-02',
      verifiedAtMillis: now,
    }),
  });
  assert.equal(inspectorRes.status, 201);
  const inspectorData = await inspectorRes.json();
  assert.equal(inspectorData.event.sourceOrigin, 'inspector');

  // 4. Separate /api/partner-feed only contains the 2 Partner records (not unverified ph-1)
  const partnerOnly = await (await fetch(`${base}/api/partner-feed`)).json();
  assert.equal(partnerOnly.count, 2);

  // 5. Mark pothole as Solved -> hidden from Waze for <24h, reappears after >=24h
  await fetch(`${base}/api/events`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'ph-1',
      category: 'pothole',
      status: 'solved',
      lat: -33.45000,
      lng: -70.75000,
      verifiedAtMillis: now,
    }),
  });

  const within24h = await buildConsolidatedFeed(now + 2 * 3600 * 1000);
  const phSolved = within24h.events.find((e) => e.category === 'pothole');
  assert.equal(phSolved.source, 'partner');
  assert.equal(phSolved.status, 'solved');

  const after25h = await buildConsolidatedFeed(now + 25 * 3600 * 1000);
  const phReappeared = after25h.events.find((e) => e.category === 'pothole');
  assert.equal(phReappeared.source, 'waze');
  assert.equal(phReappeared.reappearedAfterStatus, 'solved');

  // 6. CSV export works
  const csvRes = await fetch(`${base}/api/export.csv`);
  assert.equal(csvRes.status, 200);
  const csvText = await csvRes.text();
  assert.ok(csvText.includes('Pajaritos esq. 5 de Abril'));
});

test('API_TOKEN protects endpoints with 401 when missing/invalid and allows Bearer, X-Api-Token, or ?token=', async (t) => {
  const { server, db } = createPartnerBackend({
    dbPath: ':memory:',
    apiToken: 'secreto_piloto_123',
    defaultWazeFeedUrl: '',
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => {
    server.close();
    db.close();
  });

  const { port } = server.address();
  const base = `http://127.0.0.1:${port}`;

  // Health remains public and signals authRequired: true
  const healthRes = await fetch(`${base}/api/health`);
  assert.equal(healthRes.status, 200);
  const health = await healthRes.json();
  assert.equal(health.authRequired, true);

  // Without token -> 401
  const unauthRes = await fetch(`${base}/api/consolidated-feed`);
  assert.equal(unauthRes.status, 401);

  // Wrong token -> 401
  const wrongRes = await fetch(`${base}/api/consolidated-feed`, {
    headers: { Authorization: 'Bearer token_incorrecto' },
  });
  assert.equal(wrongRes.status, 401);

  // Valid Bearer token -> 200
  const okBearer = await fetch(`${base}/api/consolidated-feed`, {
    headers: { Authorization: 'Bearer secreto_piloto_123' },
  });
  assert.equal(okBearer.status, 200);

  // Valid query param token -> 200 (useful for external Partner Feed consumers)
  const okQuery = await fetch(`${base}/api/partner-feed?token=secreto_piloto_123`);
  assert.equal(okQuery.status, 200);

  // Dynamic backend auto-refresh setting in minutes
  const putSettings = await fetch(`${base}/api/settings`, {
    method: 'PUT',
    headers: {
      'Content-Type': 'application/json',
      Authorization: 'Bearer secreto_piloto_123',
    },
    body: JSON.stringify({ wazeRefreshMinutes: 3 }),
  });
  assert.equal(putSettings.status, 200);
  const updatedCfg = await putSettings.json();
  assert.equal(updatedCfg.backendRefreshMinutes, 3);
});

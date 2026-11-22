'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createPartnerBackend, isValidWazePartnerUrl } = require('./server');

test('isValidWazePartnerUrl validates only HTTPS Waze partnerhub URLs', () => {
  assert.equal(
    isValidWazePartnerUrl(
      'https://www.waze.com/row-partnerhub-api/partners/123/waze-feeds/abc?format=1'
    ),
    true
  );
  assert.equal(
    isValidWazePartnerUrl('http://www.waze.com/row-partnerhub-api/partners/123'),
    false
  );
  assert.equal(isValidWazePartnerUrl('https://evil.example.com/feed'), false);
});

test('Partner backend stores validated, discarded, and solved events and exposes all in partner feed', async (t) => {
  const mockFetch = async () => ({
    ok: true,
    status: 200,
    json: async () => ({
      alerts: [
        {
          uuid: 'waze-alert-1',
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_POT_HOLE',
          pubMillis: 1795000000000,
          reliability: 9,
          location: { x: -70.739279, y: -33.48895 },
          street: 'Real Audiencia',
          city: 'Maipú',
        },
      ],
    }),
  });

  const { server, db } = createPartnerBackend({
    dbPath: ':memory:',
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

  // 1. Create validated event
  const postRes1 = await fetch(`${base}/api/verifications`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'waze-alert-1',
      category: 'pothole',
      subtype: 'HAZARD_ON_ROAD_POT_HOLE',
      status: 'validated',
      severity: 'high',
      lat: -33.48895,
      lng: -70.739279,
      street: 'Real Audiencia',
      city: 'Maipú',
      notes: 'Bache profundo en pista derecha',
      vehicleId: 'MOVIL-04',
    }),
  });
  assert.equal(postRes1.status, 201);
  const created = await postRes1.json();
  assert.equal(created.event.status, 'validated');
  assert.equal(created.event.severity, 'high');

  // 2. Upsert within 50m of same category transitions it to solved
  const postRes2 = await fetch(`${base}/api/verifications`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'waze-alert-2-nearby',
      category: 'pothole',
      status: 'solved',
      severity: 'none',
      lat: -33.48905,
      lng: -70.739279,
      notes: 'Reparado por cuadrilla',
      vehicleId: 'MOVIL-04',
    }),
  });
  assert.equal(postRes2.status, 200);
  const updated = await postRes2.json();
  assert.equal(updated.updated, true);
  assert.equal(updated.event.id, created.event.id);
  assert.equal(updated.event.status, 'solved');

  // 3. Partner feed includes solved event so mobile app displays its green pin
  const partnerFeedRes = await fetch(`${base}/api/partner-feed`);
  assert.equal(partnerFeedRes.status, 200);
  const partnerFeed = await partnerFeedRes.json();
  assert.equal(partnerFeed.count, 1);
  assert.equal(partnerFeed.events[0].status, 'solved');
});

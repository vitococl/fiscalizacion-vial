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

test('Partner backend stores verifications, deduplicates by proximity, and serves partner feed', async (t) => {
  let upstreamShouldFail = false;
  const mockFetch = async () => {
    if (upstreamShouldFail) {
      throw new Error('Upstream timeout');
    }
    return {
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
    };
  };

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

  // 1. Health check
  const healthRes = await fetch(`${base}/api/health`);
  assert.equal(healthRes.status, 200);
  const health = await healthRes.json();
  assert.equal(health.ok, true);
  assert.equal(health.hasDefaultWazeFeed, true);

  // 2. Waze proxy normalizes missing jams/irregularities to []
  const wazeRes = await fetch(`${base}/api/waze-feed`);
  assert.equal(wazeRes.status, 200);
  const wazeData = await wazeRes.json();
  assert.equal(wazeData.alerts.length, 1);
  assert.deepEqual(wazeData.jams, []);

  // 3. Create verification -> appears in /api/partner-feed
  const postRes1 = await fetch(`${base}/api/verifications`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'waze-alert-1',
      category: 'pothole',
      subtype: 'HAZARD_ON_ROAD_POT_HOLE',
      status: 'existing',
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
  assert.equal(created.updated, false);
  assert.equal(created.event.status, 'existing');
  assert.equal(created.event.severity, 'high');

  // 4. Upsert within 50m of same category updates same record instead of duplicating
  const postRes2 = await fetch(`${base}/api/verifications`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      wazeUuid: 'waze-alert-2-nearby',
      category: 'pothole',
      status: 'existing',
      severity: 'critical',
      lat: -33.48905, // ~11m south
      lng: -70.739279,
      notes: 'Se agrandó el bache',
      vehicleId: 'MOVIL-04',
    }),
  });
  assert.equal(postRes2.status, 200);
  const updated = await postRes2.json();
  assert.equal(updated.updated, true);
  assert.equal(updated.event.id, created.event.id);
  assert.equal(updated.event.severity, 'critical');

  // 5. Partner feed lists 1 active verified event with bbox
  const partnerFeedRes = await fetch(`${base}/api/partner-feed`);
  assert.equal(partnerFeedRes.status, 200);
  const partnerFeed = await partnerFeedRes.json();
  assert.equal(partnerFeed.count, 1);
  assert.equal(partnerFeed.events[0].severity, 'critical');
  assert.ok(partnerFeed.bbox);

  // 6. Resolving hides it from active partner feed
  const putRes = await fetch(`${base}/api/verifications/${created.event.id}`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ status: 'resolved' }),
  });
  assert.equal(putRes.status, 200);

  const partnerFeedAfter = await fetch(`${base}/api/partner-feed`);
  const partnerDataAfter = await partnerFeedAfter.json();
  assert.equal(partnerDataAfter.count, 0);
});

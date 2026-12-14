import { createServer, type IncomingMessage, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { eq } from 'drizzle-orm';
import { fbConfig } from '../../src/database/schema/index.js';
import { FbGraph } from '../../src/modules/facebook/fb-graph.service.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

interface Seen {
  method: string;
  url: string;
  type: string | undefined;
  body: string;
}

/** The real Graph transport (legacy fb_private.graph) against a local stand-in for Facebook. */
describe('facebook Graph transport (GraphClient, fb_private.graph, note_usage, usage_pct)', () => {
  let t: TestApp;
  let server: Server;
  let base: string;
  const seen: Seen[] = [];
  let reply: (req: IncomingMessage) => {
    status?: number;
    body: string;
    headers?: Record<string, string>;
    delayMs?: number;
  } = () => ({ body: '{}' });

  beforeAll(async () => {
    server = createServer((req, res) => {
      let body = '';
      req.on('data', (c: Buffer) => (body += c.toString()));
      req.on('end', () => {
        seen.push({
          method: req.method ?? '',
          url: req.url ?? '',
          type: req.headers['content-type'],
          body,
        });
        const r = reply(req);
        setTimeout(() => {
          res.writeHead(r.status ?? 200, {
            'content-type': 'application/json',
            ...r.headers,
          });
          res.end(r.body);
        }, r.delayMs ?? 0);
      });
    });
    await new Promise<void>((ok) => server.listen(0, '127.0.0.1', ok));
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v99`;
    t = await createTestApp({ env: { FB_GRAPH_TIMEOUT_MS: '300' } });
    await t.db.update(fbConfig).set({ graph: base }).where(eq(fbConfig.id, 1));
  });
  afterAll(async () => {
    await t.close();
    server.closeAllConnections();
    await new Promise((ok) => server.close(ok));
  });
  beforeEach(async () => {
    seen.length = 0;
    await t.db
      .update(fbConfig)
      .set({ usage: null, usageAt: null, busyUntil: null })
      .where(eq(fbConfig.id, 1));
  });

  it("posts the params as a form (strings as they are, anything else as JSON) to the configured Graph address, and keeps Facebook's usage headers", async () => {
    reply = () => ({
      body: '{"id":"v1","secure_stream_url":"rtmps://x"}',
      headers: {
        'x-app-usage': '{"call_count":12,"total_time":3}',
        'x-business-use-case-usage':
          '{"p1":[{"call_count":40,"type":"pages"}]}',
      },
    });
    const graph = t.get(FbGraph);
    const r = await graph.graph('POST', 'p1/live_videos', {
      status: 'LIVE_NOW',
      privacy: '{"value":"SELF"}',
      n: 5,
      flag: true,
      obj: { a: 1 },
      gone: null,
      access_token: 'tok',
    });
    expect(r).toEqual({
      status: 200,
      body: { id: 'v1', secure_stream_url: 'rtmps://x' },
    });
    expect(seen).toHaveLength(1);
    expect(seen[0]!.method).toBe('POST');
    expect(seen[0]!.url).toBe('/v99/p1/live_videos');
    expect(seen[0]!.type).toContain('application/x-www-form-urlencoded');
    expect(Object.fromEntries(new URLSearchParams(seen[0]!.body))).toEqual({
      status: 'LIVE_NOW',
      privacy: '{"value":"SELF"}',
      n: '5',
      flag: 'true',
      obj: '{"a":1}',
      access_token: 'tok',
    });
    const [cfg] = await t.db.select().from(fbConfig);
    expect(cfg!.usage).toEqual({
      app: { call_count: 12, total_time: 3 },
      buc: { p1: [{ call_count: 40, type: 'pages' }] },
    });
    expect(cfg!.usageAt).toBeInstanceOf(Date);
    // The highest share of any allowance, from the last 15 minutes.
    expect(await graph.usagePct()).toBe(40);
    await t.db
      .update(fbConfig)
      .set({ usageAt: new Date(Date.now() - 16 * 60_000) })
      .where(eq(fbConfig.id, 1));
    expect(await graph.usagePct()).toBe(0);
  });

  it('sends GET params in the query string and keeps a body that is not JSON as raw text', async () => {
    reply = () => ({ status: 502, body: '<html>Bad gateway</html>' });
    const r = await t.get(FbGraph).graph('GET', 'v1', {
      fields: 'status,secure_stream_url',
      access_token: 'tok',
    });
    expect(r).toEqual({
      status: 502,
      body: { raw: '<html>Bad gateway</html>' },
    });
    expect(seen[0]!.method).toBe('GET');
    expect(seen[0]!.url).toBe(
      '/v99/v1?fields=status%2Csecure_stream_url&access_token=tok',
    );
    expect((await t.db.select().from(fbConfig))[0]!.usage).toBeNull();
  });

  it('marks Facebook busy for 5 minutes after a request limit (usage 100%)', async () => {
    reply = () => ({
      status: 400,
      body: '{"error":{"code":17,"message":"User request limit reached"}}',
    });
    const graph = t.get(FbGraph);
    const r = await graph.graph('GET', 'me', { access_token: 'tok' });
    expect(r.status).toBe(400);
    const [cfg] = await t.db.select().from(fbConfig);
    const left = cfg!.busyUntil!.getTime() - Date.now();
    expect(left).toBeGreaterThan(4 * 60_000);
    expect(left).toBeLessThanOrEqual(5 * 60_000 + 1000);
    expect(await graph.usagePct()).toBe(100);
  });

  it("answers status 0 when Facebook doesn't answer in time (FB_GRAPH_TIMEOUT_MS) or can't be reached", async () => {
    reply = () => ({ body: '{}', delayMs: 1500 });
    const slow = await t.get(FbGraph).graph('GET', 'slow', {});
    expect(slow).toEqual({
      status: 0,
      body: { error: { message: "Facebook didn't answer: timed out" } },
    });

    await t.db
      .update(fbConfig)
      .set({ graph: 'http://127.0.0.1:1/v1' })
      .where(eq(fbConfig.id, 1));
    try {
      const down = await t.get(FbGraph).graph('GET', 'x', {});
      expect(down.status).toBe(0);
      expect(down.body.error.message).toMatch(/^Facebook didn't answer: /);
    } finally {
      await t.db
        .update(fbConfig)
        .set({ graph: base })
        .where(eq(fbConfig.id, 1));
    }
  });
});

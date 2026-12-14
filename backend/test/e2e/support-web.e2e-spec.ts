import { createHash } from 'node:crypto';
import { and, eq, sql } from 'drizzle-orm';
import pg from 'pg';
import { PG_POOL } from '../../src/database/database.module.js';
import {
  notifications,
  supportTickets,
} from '../../src/database/schema/index.js';
import { createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/**
 * close() drops the test database while the pools' last connections may still
 * be closing; the server's goodbye then reaches a pool with no error listener
 * and fails the run. Ignore it.
 */
async function closeQuietly(t: TestApp): Promise<void> {
  const ignore = () => undefined;
  t.get<pg.Pool>(PG_POOL).on('error', ignore);
  (t.db as unknown as { $client: pg.Pool }).$client.on('error', ignore);
  await t.close();
}

// Ports the website part of supabase/tests/support_tickets_test.sql: the
// Contact us form, the ticket page behind its private link token, floods and
// robots. Each case calls from its own address (X-Forwarded-For), so the
// per-address limits of one case don't reach the next.

const UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/140 Safari/537.36';
const sha256 = (s: string) => createHash('sha256').update(s).digest('hex');

describe('support tickets: the website', () => {
  let t: TestApp;
  let support: TestUser;
  let owner: TestUser;
  let web: {
    token: string;
    number: number;
    fileKey: string;
    messageId: string;
  };

  const form = (ip: string, body: object, ua = UA) =>
    t.http
      .post('/v1/public/support/tickets')
      .set('User-Agent', ua)
      .set('X-Forwarded-For', ip)
      .send(body);
  const ticketByNumber = async (n: number) =>
    (
      await t.db
        .select()
        .from(supportTickets)
        .where(eq(supportTickets.number, n))
    )[0]!;

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, { platformRole: 'owner' });
    support = await createUser(t, { platformRole: 'support' });
  });
  afterAll(() => closeQuietly(t));

  it('the form gives a private link token; only its hash is kept', async () => {
    const res = await form('39.32.1.1', {
      name: 'Sara Ahmed',
      email: 'Sara@Example.com',
      subject: 'How much is Pro?',
      body: 'For a club of 40.',
      category: 'billing',
      phone: '0300 1234567',
    }).expect(201);
    expect(res.body).toEqual({
      token: expect.stringMatching(/^[0-9a-f]{64}$/),
      number: expect.any(Number),
      fileKey: expect.stringMatching(/^[0-9a-f-]{36}$/),
      messageId: expect.any(String),
    });
    web = res.body;
    const row = await ticketByNumber(web.number);
    expect(row).toMatchObject({
      source: 'website',
      userId: null,
      clubId: null,
      name: 'Sara Ahmed',
      email: 'sara@example.com',
      phone: '0300 1234567',
      category: 'billing',
      status: 'open',
      webTokenHash: sha256(web.token),
      originHash: sha256('ip:39.32.1.1'),
      adminUnread: 1,
    });
    expect(row.webTokenHash).not.toBe(web.token);

    await t.settle();
    const [alert] = await t.db
      .select()
      .from(notifications)
      .where(
        and(
          eq(notifications.userId, support.id),
          eq(notifications.kind, 'support_ticket'),
        ),
      );
    expect(alert).toMatchObject({
      title: `New ticket #${web.number} (website): How much is Pro?`,
      body: 'Sara Ahmed: For a club of 40.',
      link: `url:http://localhost:3000/admin/support/?id=${row.id}`,
    });
  });

  it('the link opens it, without showing the email or phone back; a wrong token opens nothing', async () => {
    const res = await t.http
      .post('/v1/public/support/tickets/view')
      .send({ token: web.token })
      .expect(200);
    expect(res.body).toMatchObject({
      subject: 'How much is Pro?',
      number: web.number,
      name: 'Sara Ahmed',
      source: 'website',
      userId: null,
      messages: [{ body: 'For a club of 40.', author: 'Sara Ahmed' }],
    });
    expect(res.body).not.toHaveProperty('email');
    expect(res.body).not.toHaveProperty('phone');
    for (const token of ['a'.repeat(64), 'x', web.token.toUpperCase()]) {
      const miss = await t.http
        .post('/v1/public/support/tickets/view')
        .send({ token })
        .expect(404);
      expect(miss.body).toMatchObject({ code: 'TICKET_NOT_FOUND' });
    }
    await t.http.post('/v1/public/support/tickets/view').send({}).expect(400);
  });

  it("visitors can't use the app's calls or the panel's", async () => {
    await t.http.get('/v1/support/tickets').expect(401);
    await t.http.get('/v1/admin/support/tickets').expect(401);
  });

  it('the panel sees the email and phone and answers; the visitor sees it, replies (reopening it) and closes it', async () => {
    const row = await ticketByNumber(web.number);
    const thread = await t.http
      .get(`/v1/admin/support/tickets/${row.id}`)
      .set(support.auth)
      .expect(200);
    expect(thread.body).toMatchObject({
      email: 'sara@example.com',
      phone: '0300 1234567',
      userId: null,
    });
    const answered = await t.http
      .post(`/v1/admin/support/tickets/${row.id}/replies`)
      .set(support.auth)
      .send({ body: 'Rs 999 a month.' })
      .expect(201);
    expect(answered.body.status).toBe('waiting_on_user');
    expect((await ticketByNumber(web.number)).userUnread).toBe(1);

    const seen = await t.http
      .post('/v1/public/support/tickets/view')
      .send({ token: web.token })
      .expect(200);
    expect(seen.body.messages[1]).toMatchObject({
      body: 'Rs 999 a month.',
      fromAdmin: true,
      author: 'Club Manager support',
    });
    expect((await ticketByNumber(web.number)).userUnread).toBe(0);

    const replied = await t.http
      .post('/v1/public/support/tickets/replies')
      .send({ token: web.token, body: "Thanks, we'll pay today." })
      .expect(201);
    expect(replied.body.status).toBe('open');
    expect(replied.body).not.toHaveProperty('email');
    await t.settle();
    const alerts = await t.db
      .select()
      .from(notifications)
      .where(
        and(
          eq(notifications.userId, owner.id),
          eq(notifications.kind, 'support_ticket'),
        ),
      );
    expect(alerts.map((a) => a.title)).toContain(
      `Ticket #${web.number}: How much is Pro?`,
    );

    const empty = await t.http
      .post('/v1/public/support/tickets/replies')
      .send({ token: web.token, body: ' ' })
      .expect(400);
    expect(empty.body.code).toBe('MESSAGE_REQUIRED');
    await t.http
      .post('/v1/public/support/tickets/replies')
      .send({ token: 'a'.repeat(64), body: 'hi' })
      .expect(404);

    const closed = await t.http
      .post('/v1/public/support/tickets/close')
      .send({ token: web.token })
      .expect(200);
    expect(closed.body.status).toBe('closed');
    const late = await t.http
      .post('/v1/public/support/tickets/replies')
      .send({ token: web.token, body: 'one more thing' })
      .expect(422);
    expect(late.body).toMatchObject({
      code: 'TICKET_CLOSED',
      message: 'This ticket is closed. Open a new one if you still need help.',
    });
    await t.http
      .post('/v1/public/support/tickets/close')
      .send({ token: 'a'.repeat(64) })
      .expect(404);
  });

  it('one email opens at most 3 tickets an hour, one address at most 5', async () => {
    const ip = '39.32.2.2';
    const bot = (email: string) => ({
      name: 'Bot',
      email,
      subject: 's',
      body: 'm',
    });
    await form(ip, bot('first@example.com')).expect(201);
    for (let i = 0; i < 3; i++)
      await form(ip, bot('b@example.com')).expect(201);
    const byEmail = await form(ip, bot('B@example.com')).expect(429);
    expect(byEmail.body).toMatchObject({
      code: 'TOO_MANY_MESSAGES',
      message: 'Too many messages. Try again in a while.',
    });
    await form(ip, bot('c@example.com')).expect(201);
    const byAddress = await form(ip, bot('e@example.com')).expect(429);
    expect(byAddress.body.code).toBe('TOO_MANY_MESSAGES');
    // another address may still write
    await form('39.32.3.3', bot('e@example.com')).expect(201);
  });

  it('the hidden field and bots are refused; so are a bad email and a missing name', async () => {
    const ip = '39.32.9.9';
    const spam = await form(ip, {
      name: 'Bot',
      email: 'd@example.com',
      subject: 's',
      body: 'm',
      category: 'general',
      phone: '',
      website: 'http://spam',
    }).expect(403);
    expect(spam.body).toMatchObject({
      code: 'NOT_ALLOWED',
      message: 'Not allowed',
    });
    await form(
      ip,
      { name: 'G', email: 'g@example.com', subject: 's', body: 'm' },
      'Mozilla/5.0 (compatible; Googlebot/2.1)',
    ).expect(403);
    await form(
      ip,
      { name: 'G', email: 'g@example.com', subject: 's', body: 'm' },
      '',
    ).expect(403);
    const email = await form(ip, {
      name: 'Sara',
      email: 'not-an-email',
      subject: 's',
      body: 'm',
    }).expect(400);
    expect(email.body).toMatchObject({
      code: 'INVALID_EMAIL',
      message: 'Check your email address',
    });
    const name = await form(ip, {
      name: '',
      email: 'e@example.com',
      subject: 's',
      body: 'm',
    }).expect(400);
    expect(name.body).toMatchObject({
      code: 'NAME_SUBJECT_MESSAGE_REQUIRED',
      message: 'Write your name, a subject and a message',
    });
    await form(ip, {
      name: 'x',
      email: 'x@example.com',
      subject: 's',
      body: 'm',
      extra: 1,
    }).expect(400);
  });

  it('the form takes at most 10 tries a minute from one address', async () => {
    const ip = '39.32.10.10';
    for (let i = 0; i < 10; i++)
      await form(ip, {
        name: '',
        email: 'x@example.com',
        subject: 's',
        body: 'm',
      }).expect(400);
    await form(ip, {
      name: 'x',
      email: 'x@example.com',
      subject: 's',
      body: 'm',
    }).expect(429);
  });

  it('at most 30 website tickets a minute from everyone together', async () => {
    const before = await t.db.$count(supportTickets);
    await t.db.insert(supportTickets).values(
      Array.from({ length: 30 }, (_, i) => ({
        source: 'website',
        name: 'Flood',
        email: `flood${i}@example.com`,
        subject: 's',
      })),
    );
    const res = await form('39.32.11.11', {
      name: 'Real person',
      email: 'real@example.com',
      subject: 'Hello',
      body: 'Is anyone there?',
    }).expect(429);
    expect(res.body.code).toBe('TOO_MANY_MESSAGES');
    expect(await t.db.$count(supportTickets)).toBe(before + 30);
    // a minute later the form works again
    await t.db
      .update(supportTickets)
      .set({ createdAt: sql`now() - interval '2 minutes'` })
      .where(eq(supportTickets.name, 'Flood'));
    await form('39.32.11.11', {
      name: 'Real person',
      email: 'real@example.com',
      subject: 'Hello',
      body: 'Is anyone there?',
    }).expect(201);
  });
});

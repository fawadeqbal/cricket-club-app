import { and, asc, eq, sql } from 'drizzle-orm';
import pg from 'pg';
import { PG_POOL } from '../../src/database/database.module.js';
import {
  adminActions,
  notifications,
  profiles,
  supportMessages,
  supportTickets,
} from '../../src/database/schema/index.js';
import { SupportJobs } from '../../src/modules/support/support.jobs.js';
import {
  addMember,
  createClub,
  createUser,
  makeLive,
  type TestUser,
} from '../support/factories.js';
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

// Ports supabase/tests/support_tickets_test.sql (the app, the panel, the life
// of a ticket, tidying up). Files: support-files.e2e-spec.ts; the website's
// Contact us form: support-web.e2e-spec.ts.

describe('support tickets: the app and the admin panel', () => {
  let t: TestApp;
  let owner: TestUser; // platform owner
  let support: TestUser; // platform support admin
  let billing: TestUser; // platform billing admin
  let person: TestUser; // opens the ticket from the app
  let stranger: TestUser;
  let clubId: string;
  let tk: string; // the ticket the flow follows
  let tkNumber: number;

  const ticketRow = async (id: string) =>
    (
      await t.db.select().from(supportTickets).where(eq(supportTickets.id, id))
    )[0]!;
  const notesOf = (userId: string, kind: string) =>
    t.db
      .select()
      .from(notifications)
      .where(
        and(eq(notifications.userId, userId), eq(notifications.kind, kind)),
      )
      .orderBy(asc(notifications.createdAt));
  const open = (u: TestUser, body: object) =>
    t.http.post('/v1/support/tickets').set(u.auth).send(body);

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t, {
      platformRole: 'owner',
      name: 'Olivia Owner',
    });
    support = await createUser(t, {
      platformRole: 'support',
      name: 'Sam Support',
    });
    billing = await createUser(t, { platformRole: 'billing' });
    person = await createUser(t, {
      email: 'club@test.local',
      name: 'Club Person',
    });
    stranger = await createUser(t);
    clubId = (await createClub(t, person, { name: 'Lions' })).id;
  });
  afterAll(() => closeQuietly(t));

  // ============================================================== the app

  it('a ticket from the app starts open, with who sent it and their club', async () => {
    const res = await open(person, {
      subject: "Can't start the live",
      body: 'The Go live button stays grey.',
      category: 'live',
      clubId,
    }).expect(201);
    expect(res.body).toEqual({
      id: expect.any(String),
      number: expect.any(Number),
      fileKey: expect.stringMatching(/^[0-9a-f-]{36}$/),
      messageId: expect.any(String),
    });
    tk = res.body.id;
    tkNumber = res.body.number;
    expect(await ticketRow(tk)).toMatchObject({
      status: 'open',
      source: 'app',
      clubId,
      email: 'club@test.local',
      name: 'Club Person',
      category: 'live',
      priority: 'normal',
      adminUnread: 1,
      userUnread: 0,
      lastFrom: 'user',
      userId: person.id,
    });
  });

  it('the owner and support admins hear about it, the billing admin does not', async () => {
    await t.settle();
    const [toOwner] = await notesOf(owner.id, 'support_ticket');
    const [toSupport] = await notesOf(support.id, 'support_ticket');
    expect(await notesOf(billing.id, 'support_ticket')).toHaveLength(0);
    expect(await notesOf(person.id, 'support_ticket')).toHaveLength(0);
    expect(toSupport).toBeDefined();
    expect(toOwner).toMatchObject({
      title: `New ticket #${tkNumber}: Can't start the live`,
      body: 'Club Person: The Go live button stays grey.',
      // the alert opens the ticket in the panel
      link: `url:http://localhost:3000/admin/support/?id=${tk}`,
      data: { ticket: tk },
    });
  });

  it('the person sees their ticket and its first message', async () => {
    const list = await t.http
      .get('/v1/support/tickets')
      .set(person.auth)
      .expect(200);
    expect(list.body).toEqual([
      expect.objectContaining({
        id: tk,
        number: tkNumber,
        subject: "Can't start the live",
        status: 'open',
        unread: 0,
        lastFrom: 'user',
        preview: 'The Go live button stays grey.',
      }),
    ]);
    const one = await t.http
      .get(`/v1/support/tickets/${tk}`)
      .set(person.auth)
      .expect(200);
    expect(one.body).toMatchObject({
      id: tk,
      clubId,
      clubName: 'Lions',
      userId: null, // only the panel sees who opened it
      messages: [
        {
          body: 'The Go live button stays grey.',
          kind: 'message',
          fromAdmin: false,
          author: 'Club Person',
          files: [],
        },
      ],
    });
  });

  it('someone else sees none of it, and signed-out callers are refused', async () => {
    await t.http.get('/v1/support/tickets').set(stranger.auth).expect(200, []);
    const notFound = { code: 'TICKET_NOT_FOUND', message: 'Ticket not found' };
    const view = await t.http
      .get(`/v1/support/tickets/${tk}`)
      .set(stranger.auth)
      .expect(404);
    expect(view.body).toMatchObject(notFound);
    const reply = await t.http
      .post(`/v1/support/tickets/${tk}/replies`)
      .set(stranger.auth)
      .send({ body: 'me too' })
      .expect(404);
    expect(reply.body).toMatchObject(notFound);
    await t.http
      .post(`/v1/support/tickets/${tk}/close`)
      .set(stranger.auth)
      .expect(404);
    await t.http.get('/v1/support/tickets').expect(401);
    await t.http
      .post('/v1/support/tickets')
      .send({ subject: 's', body: 'b' })
      .expect(401);
    expect((await ticketRow(tk)).status).toBe('open');
  });

  it('only support (owner and support admins) uses the panel', async () => {
    for (const u of [person, billing]) {
      await t.http.get('/v1/admin/support/tickets').set(u.auth).expect(403);
      await t.http
        .get(`/v1/admin/support/tickets/${tk}`)
        .set(u.auth)
        .expect(403);
      await t.http
        .post(`/v1/admin/support/tickets/${tk}/replies`)
        .set(u.auth)
        .send({ body: 'hi' })
        .expect(403);
      await t.http
        .patch(`/v1/admin/support/tickets/${tk}`)
        .set(u.auth)
        .send({ status: 'closed' })
        .expect(403);
      await t.http.get('/v1/admin/support/summary').set(u.auth).expect(403);
    }
    await t.http.get('/v1/admin/support/tickets').expect(401);
    await t.http.get('/v1/admin/support/tickets').set(owner.auth).expect(200);
    const row = await ticketRow(tk);
    expect(row.status).toBe('open');
    expect(row.adminUnread).toBe(1);
  });

  it('texts are cleaned and cut, unknown categories become general, and a club the person is not in is dropped', async () => {
    const other = await createUser(t);
    const res = await open(other, {
      subject: `  Hello\u0007 ${'x'.repeat(200)}`,
      body: '  Line one\nline two\u0000  ',
      category: 'nonsense',
      clubId, // not their club
    }).expect(201);
    const row = await ticketRow(res.body.id);
    expect(row.subject).toBe(`Hello ${'x'.repeat(134)}`);
    expect(row.subject).toHaveLength(140);
    expect(row.category).toBe('general');
    expect(row.clubId).toBeNull();
    const [m] = await t.db
      .select()
      .from(supportMessages)
      .where(eq(supportMessages.ticketId, res.body.id));
    expect(m!.body).toBe('Line one\nline two');

    // A member of the club (any role) keeps it.
    const member = await createUser(t);
    await addMember(t, clubId, 'member', member);
    const kept = await open(member, {
      subject: 'Fees',
      body: 'Where do I pay?',
      clubId,
    }).expect(201);
    expect((await ticketRow(kept.body.id)).clubId).toBe(clubId);
  });

  it('a ticket needs a subject and a message', async () => {
    for (const body of [
      { subject: 'Only a subject' },
      { body: 'Only a message' },
      { subject: '   ', body: '  ' },
    ]) {
      const res = await open(stranger, body).expect(400);
      expect(res.body).toMatchObject({
        code: 'SUBJECT_AND_MESSAGE_REQUIRED',
        message: 'Write a subject and a message',
      });
    }
    await open(stranger, { subject: 's', body: 'b', clubId: 'nope' }).expect(
      400,
    );
  });

  it('one person opens at most 5 tickets an hour', async () => {
    const busy = await createUser(t);
    for (let i = 0; i < 5; i++)
      await open(busy, { subject: `Q${i}`, body: 'Help' }).expect(201);
    const res = await open(busy, { subject: 'Q6', body: 'Help' }).expect(429);
    expect(res.body).toMatchObject({
      code: 'TOO_MANY_TICKETS',
      message: 'Too many tickets. Try again in a while.',
    });
    // An hour later they may write again.
    await t.db
      .update(supportTickets)
      .set({ createdAt: sql`now() - interval '61 minutes'` })
      .where(eq(supportTickets.userId, busy.id));
    await open(busy, { subject: 'Q7', body: 'Help' }).expect(201);
  });

  // ============================================================ the panel

  it('the panel lists it as unread, sees who it is, and opening it marks it read', async () => {
    const list = await t.http
      .get('/v1/admin/support/tickets')
      .set(support.auth)
      .expect(200);
    const item = list.body.items.find((x: { id: string }) => x.id === tk);
    expect(item).toMatchObject({
      number: tkNumber,
      adminUnread: 1,
      source: 'app',
      status: 'open',
      userId: person.id,
      clubId,
      clubName: 'Lions',
      email: 'club@test.local',
      messages: 1,
      files: 0,
      preview: 'The Go live button stays grey.',
    });
    expect(item.cursorAt).toBeUndefined();
    expect(list.body.nextCursor).toBeNull();

    const thread = await t.http
      .get(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .expect(200);
    expect(thread.body).toMatchObject({
      userId: person.id,
      email: 'club@test.local',
      messages: [{ author: 'Club Person' }],
    });
    const again = await t.http
      .get('/v1/admin/support/tickets')
      .set(support.auth)
      .expect(200);
    expect(
      again.body.items.find((x: { id: string }) => x.id === tk).adminUnread,
    ).toBe(0);
  });

  it('support takes it: in progress, higher priority, both in the audit log', async () => {
    const res = await t.http
      .patch(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .send({ status: 'in_progress', priority: 'high' })
      .expect(200);
    expect(res.body).toMatchObject({ status: 'in_progress', priority: 'high' });
    const log = await t.db
      .select()
      .from(adminActions)
      .where(eq(adminActions.targetId, tk))
      .orderBy(asc(adminActions.id));
    expect(
      log.map((l) => [l.action, l.summary, l.actor, l.targetType]),
    ).toEqual([
      ['support_priority', 'high', support.id, 'ticket'],
      ['support_status', 'in_progress', support.id, 'ticket'],
    ]);
    expect(log[0]!.targetName).toBe(`#${tkNumber} Can't start the live`);

    const bad = await t.http
      .patch(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .send({ priority: 'extreme' })
      .expect(400);
    expect(bad.body).toMatchObject({
      code: 'UNKNOWN_PRIORITY',
      message: 'Unknown priority',
    });
    const odd = await t.http
      .patch(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .send({ status: 'archived' })
      .expect(422);
    expect(odd.body).toMatchObject({
      code: 'INVALID_STATUS_CHANGE',
      message: "A in progress ticket can't be moved to archived",
    });
  });

  it('an answer waits on the person, who hears about it', async () => {
    const res = await t.http
      .post(`/v1/admin/support/tickets/${tk}/replies`)
      .set(support.auth)
      .send({ body: 'Turn on Pro first, then try again.' })
      .expect(201);
    expect(res.body.status).toBe('waiting_on_user');
    const answer = res.body.messages.find(
      (m: { fromAdmin: boolean; kind: string }) =>
        m.fromAdmin && m.kind === 'message',
    );
    // the panel sees which admin answered
    expect(answer).toMatchObject({
      author: 'Sam Support',
      body: 'Turn on Pro first, then try again.',
    });
    const row = await ticketRow(tk);
    expect(row).toMatchObject({
      status: 'waiting_on_user',
      userUnread: 1,
      lastFrom: 'admin',
    });

    await t.settle();
    const notes = await notesOf(person.id, 'support_reply');
    expect(notes).toHaveLength(1);
    expect(notes[0]).toMatchObject({
      title: `Reply on ticket #${tkNumber}`,
      body: 'Turn on Pro first, then try again.',
      link: `support:${tk}`,
      clubId,
      data: { ticket: tk },
    });
    const [logged] = await t.db
      .select()
      .from(adminActions)
      .where(
        and(
          eq(adminActions.targetId, tk),
          eq(adminActions.action, 'support_reply'),
        ),
      );
    expect(logged).toMatchObject({
      actor: support.id,
      summary: 'Turn on Pro first, then try again.',
    });
  });

  it("the person sees support's answer; reading it clears the count; their reply reopens it", async () => {
    const one = await t.http
      .get(`/v1/support/tickets/${tk}`)
      .set(person.auth)
      .expect(200);
    const answers = one.body.messages.filter(
      (m: { fromAdmin: boolean; kind: string }) =>
        m.fromAdmin && m.kind === 'message',
    );
    expect(answers).toEqual([
      expect.objectContaining({ author: 'Club Manager support' }),
    ]);
    expect((await ticketRow(tk)).userUnread).toBe(0);

    const res = await t.http
      .post(`/v1/support/tickets/${tk}/replies`)
      .set(person.auth)
      .send({ body: 'Done, it works now. Thanks!' })
      .expect(201);
    expect(res.body.status).toBe('open');
    expect(await ticketRow(tk)).toMatchObject({
      adminUnread: 1,
      lastFrom: 'user',
    });
    await t.settle();
    const toSupport = await notesOf(support.id, 'support_ticket');
    expect(toSupport.at(-1)).toMatchObject({
      title: `Ticket #${tkNumber}: Can't start the live`,
      body: 'Club Person: Done, it works now. Thanks!',
    });

    const empty = await t.http
      .post(`/v1/support/tickets/${tk}/replies`)
      .set(person.auth)
      .send({ body: '  ' })
      .expect(400);
    expect(empty.body).toMatchObject({
      code: 'MESSAGE_REQUIRED',
      message: 'Write a message or add a file',
    });
  });

  it('resolved by support, then closed by the person, then reopened by an admin', async () => {
    const resolved = await t.http
      .post(`/v1/admin/support/tickets/${tk}/replies`)
      .set(owner.auth)
      .send({ body: 'Glad it works.', files: [], status: 'resolved' })
      .expect(201);
    expect(resolved.body.status).toBe('resolved');
    expect((await ticketRow(tk)).resolvedAt).not.toBeNull();
    await t.settle();
    expect(await notesOf(person.id, 'support_resolved')).toEqual([
      expect.objectContaining({
        title: `Ticket #${tkNumber} is resolved`,
        body: 'Reply if you still need help.',
        link: `support:${tk}`,
      }),
    ]);

    const jump = await t.http
      .patch(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .send({ status: 'waiting_on_user' })
      .expect(422);
    expect(jump.body).toMatchObject({
      code: 'INVALID_STATUS_CHANGE',
      message: "A resolved ticket can't be moved to waiting on user",
    });

    const closed = await t.http
      .post(`/v1/support/tickets/${tk}/close`)
      .set(person.auth)
      .expect(200);
    expect(closed.body.status).toBe('closed');
    expect((await ticketRow(tk)).closedAt).not.toBeNull();
    // closing twice changes nothing
    await t.http
      .post(`/v1/support/tickets/${tk}/close`)
      .set(person.auth)
      .expect(200);

    const late = await t.http
      .post(`/v1/support/tickets/${tk}/replies`)
      .set(person.auth)
      .send({ body: 'one more thing' })
      .expect(422);
    expect(late.body).toMatchObject({
      code: 'TICKET_CLOSED',
      message: 'This ticket is closed. Open a new one if you still need help.',
    });
    const hello = await t.http
      .post(`/v1/admin/support/tickets/${tk}/replies`)
      .set(support.auth)
      .send({ body: 'hello?' })
      .expect(422);
    expect(hello.body).toMatchObject({
      code: 'TICKET_CLOSED',
      message: 'Reopen the ticket to reply',
    });

    const reopened = await t.http
      .patch(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .send({ status: 'open' })
      .expect(200);
    expect(reopened.body.status).toBe('open');
    expect(await ticketRow(tk)).toMatchObject({
      resolvedAt: null,
      closedAt: null,
    });

    const thread = await t.http
      .get(`/v1/admin/support/tickets/${tk}`)
      .set(support.auth)
      .expect(200);
    const events = thread.body.messages
      .filter((m: { kind: string }) => m.kind === 'event')
      .map((m: { body: string }) => m.body);
    // every change of state is in the conversation
    expect(events.join(',')).toBe(
      'in_progress,waiting_on_user,open,resolved,closed,open',
    );
    await t.http.get(`/v1/support/tickets/${tk}`).set(person.auth).expect(200);
  });

  it('support can resolve a ticket directly; the person is told, and their reply reopens it', async () => {
    const res = await open(person, {
      subject: 'Scores',
      body: 'Wrong total',
    }).expect(201);
    const id = res.body.id as string;
    await t.http
      .patch(`/v1/admin/support/tickets/${id}`)
      .set(support.auth)
      .send({ status: 'resolved' })
      .expect(200);
    await t.settle();
    const resolvedNotes = (await notesOf(person.id, 'support_resolved')).filter(
      (n) => (n.data as { ticket: string }).ticket === id,
    );
    expect(resolvedNotes).toHaveLength(1);
    const back = await t.http
      .post(`/v1/support/tickets/${id}/replies`)
      .set(person.auth)
      .send({ body: 'Still wrong' })
      .expect(201);
    expect(back.body.status).toBe('open');
  });

  it('the person reads alerts in Urdu when the app is in Urdu', async () => {
    const urdu = await createUser(t, { name: 'Ali' });
    await t.db
      .update(profiles)
      .set({ language: 'ur' })
      .where(eq(profiles.id, urdu.id));
    const res = await open(urdu, { subject: 'Help', body: 'Please' }).expect(
      201,
    );
    const id = res.body.id as string;
    await t.http
      .post(`/v1/admin/support/tickets/${id}/replies`)
      .set(support.auth)
      .send({ body: 'Sure' })
      .expect(201);
    await t.settle();
    const [note] = await notesOf(urdu.id, 'support_reply');
    expect(note).toMatchObject({
      title: `ٹکٹ #${res.body.number} پر جواب`,
      body: 'Sure',
    });
  });

  it('one ticket takes at most 30 messages an hour from the person', async () => {
    const res = await open(stranger, { subject: 'Chatty', body: 'One' }).expect(
      201,
    );
    const id = res.body.id as string;
    await t.db.insert(supportMessages).values(
      Array.from({ length: 29 }, (_, i) => ({
        ticketId: id,
        authorId: stranger.id,
        body: `more ${i}`,
      })),
    );
    const flood = await t.http
      .post(`/v1/support/tickets/${id}/replies`)
      .set(stranger.auth)
      .send({ body: 'again' })
      .expect(429);
    expect(flood.body).toMatchObject({
      code: 'TOO_MANY_MESSAGES',
      message: 'Too many messages. Try again in a while.',
    });
  });

  it('the panel pages through every ticket, latest activity first, and counts what needs an answer', async () => {
    const first = await t.http
      .get('/v1/admin/support/tickets?limit=2')
      .set(support.auth)
      .expect(200);
    expect(first.body.items).toHaveLength(2);
    expect(first.body.nextCursor).toEqual(expect.any(String));
    const seen = [...first.body.items];
    let cursor: string | null = first.body.nextCursor;
    while (cursor) {
      const next = await t.http
        .get(`/v1/admin/support/tickets?limit=2&cursor=${cursor}`)
        .set(support.auth)
        .expect(200);
      seen.push(...next.body.items);
      cursor = next.body.nextCursor;
    }
    const all = await t.db.select().from(supportTickets);
    expect(new Set(seen.map((x) => x.id))).toEqual(
      new Set(all.map((x) => x.id)),
    );
    expect(seen).toHaveLength(all.length);
    const times = seen.map((x) => new Date(x.lastMessageAt).getTime());
    expect(times).toEqual([...times].sort((a, b) => b - a));

    await t.http
      .get('/v1/admin/support/tickets?cursor=bm9wZQ')
      .set(support.auth)
      .expect(400);

    const counted = await t.db.execute<{ n: number }>(
      sql`select count(*)::int as n from support_tickets
          where status = 'open' or (admin_unread > 0 and status <> 'closed')`,
    );
    expect(counted.rows[0]!.n).toBeGreaterThan(0);
    await t.http
      .get('/v1/admin/support/summary')
      .set(support.auth)
      .expect(200, { toAnswer: counted.rows[0]!.n });
  });

  it('an unknown ticket is not found in the panel', async () => {
    const id = '00000000-0000-4000-8000-000000000000';
    await t.http
      .get(`/v1/admin/support/tickets/${id}`)
      .set(support.auth)
      .expect(404);
    await t.http
      .post(`/v1/admin/support/tickets/${id}/replies`)
      .set(support.auth)
      .send({ body: 'x' })
      .expect(404);
    await t.http
      .patch(`/v1/admin/support/tickets/${id}`)
      .set(support.auth)
      .send({ status: 'open' })
      .expect(404);
  });

  // ============================================================ tidying up

  it('the hourly sweep closes what was resolved a week ago or waited on the person for two', async () => {
    const mk = async (subject: string) =>
      (await open(owner, { subject, body: 'x' }).expect(201)).body.id as string;
    const oldResolved = await mk('old resolved');
    const newResolved = await mk('new resolved');
    const oldWaiting = await mk('old waiting');
    const stillOpen = await mk('still open');
    await t.db
      .update(supportTickets)
      .set({ status: 'resolved', resolvedAt: sql`now() - interval '8 days'` })
      .where(eq(supportTickets.id, oldResolved));
    await t.db
      .update(supportTickets)
      .set({ status: 'resolved', resolvedAt: sql`now() - interval '6 days'` })
      .where(eq(supportTickets.id, newResolved));
    await t.db
      .update(supportTickets)
      .set({
        status: 'waiting_on_user',
        lastMessageAt: sql`now() - interval '15 days'`,
      })
      .where(eq(supportTickets.id, oldWaiting));
    await t.db
      .update(supportTickets)
      .set({ lastMessageAt: sql`now() - interval '30 days'` })
      .where(eq(supportTickets.id, stillOpen));

    await makeLive(t);
    expect(await t.get(SupportJobs).sweep()).toBe(true);

    expect((await ticketRow(oldResolved)).status).toBe('closed');
    expect((await ticketRow(oldWaiting)).status).toBe('closed');
    expect((await ticketRow(newResolved)).status).toBe('resolved');
    expect((await ticketRow(stillOpen)).status).toBe('open');
    expect((await ticketRow(tk)).status).toBe('open');
    const [event] = await t.db
      .select()
      .from(supportMessages)
      .where(
        and(
          eq(supportMessages.ticketId, oldResolved),
          eq(supportMessages.kind, 'event'),
          eq(supportMessages.body, 'closed'),
        ),
      );
    expect(event).toMatchObject({ fromAdmin: true, authorId: null });
  });
});

import { eq, sql } from 'drizzle-orm';
import pg from 'pg';
import { PG_POOL } from '../../src/database/database.module.js';
import {
  supportMessages,
  supportTickets,
} from '../../src/database/schema/index.js';
import { StorageService } from '../../src/infra/storage/storage.service.js';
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

// Ports the files part of supabase/tests/support_tickets_test.sql: the private
// support-files bucket, one folder per ticket (t/<file key>/<name>), read and
// written only by the ticket's owner, the website link's holder, and support.

const PNG = Buffer.from(
  '89504e470d0a1a0a0000000d4948445200000001000000010806000000',
  'hex',
);
const UA = 'Mozilla/5.0 (Linux; Android 14) Chrome/140 Mobile Safari/537.36';

describe('support tickets: files', () => {
  let t: TestApp;
  let person: TestUser;
  let stranger: TestUser;
  let support: TestUser;
  let billing: TestUser;
  let tk: { id: string; fileKey: string; messageId: string };
  let shot: { path: string; name: string; size: number; type: string };

  const upload = (
    url: string,
    as: TestUser | null,
    file: { body: Buffer; name: string; type: string } | null,
    fields: Record<string, string> = {},
  ) => {
    let req = t.http.post(url);
    if (as) req = req.set(as.auth);
    for (const [k, v] of Object.entries(fields)) req = req.field(k, v);
    if (file)
      req = req.attach('file', file.body, {
        filename: file.name,
        contentType: file.type,
      });
    else req = req.field('nothing', 'here');
    return req;
  };
  const download = (path: string, as: TestUser | null) => {
    const req = t.http.get(`/v1/support/files/${path}`);
    return as ? req.set(as.auth) : req;
  };

  beforeAll(async () => {
    t = await createTestApp();
    person = await createUser(t, { name: 'Club Person' });
    stranger = await createUser(t);
    support = await createUser(t, { platformRole: 'support' });
    billing = await createUser(t, { platformRole: 'billing' });
    const res = await t.http
      .post('/v1/support/tickets')
      .set(person.auth)
      .send({ subject: 'Wrong total', body: 'See the photo.', category: 'bug' })
      .expect(201);
    tk = res.body;
  });
  afterAll(() => closeQuietly(t));

  it("the person uploads into their ticket's folder", async () => {
    const res = await upload(`/v1/support/tickets/${tk.id}/files`, person, {
      body: PNG,
      name: 'my shot (1).png',
      type: 'image/png',
    }).expect(201);
    expect(res.body).toEqual({
      path: expect.stringMatching(
        new RegExp(`^t/${tk.fileKey}/[a-z0-9]{12}-my_shot_1_\\.png$`),
      ),
      name: 'my shot (1).png',
      size: PNG.length,
      type: 'image/png',
    });
    shot = res.body;
    const stored = await t.get(StorageService).get('support-files', shot.path);
    expect(stored?.body.equals(PNG)).toBe(true);
  });

  it('and adds it to their first message, as stored', async () => {
    const res = await t.http
      .post(`/v1/support/tickets/${tk.id}/messages/${tk.messageId}/files`)
      .set(person.auth)
      .send({ files: [shot.path] })
      .expect(200);
    expect(res.body.messages[0].files).toEqual([
      {
        path: shot.path,
        name: shot.path.slice(shot.path.lastIndexOf('/') + 1),
        size: PNG.length,
        type: 'image/png',
      },
    ]);
    // { path, name } keeps the name the person chose
    const again = await t.http
      .post(`/v1/support/tickets/${tk.id}/messages/${tk.messageId}/files`)
      .set(person.auth)
      .send({ files: [{ path: shot.path, name: 'Total.png' }] })
      .expect(200);
    expect(again.body.messages[0].files).toHaveLength(2);
    expect(again.body.messages[0].files[1].name).toBe('Total.png');
    const list = await t.http
      .get('/v1/admin/support/tickets')
      .set(support.auth)
      .expect(200);
    expect(list.body.items[0]).toMatchObject({ id: tk.id, files: 2 });
  });

  it("a file that isn't there, or is in another folder, is refused", async () => {
    for (const files of [
      [`t/${tk.fileKey}/nope.png`],
      [`t/${tk.id}/${shot.path.split('/')[2]}`],
      ['../../etc/passwd'],
      [{ name: 'no path' }],
    ]) {
      const res = await t.http
        .post(`/v1/support/tickets/${tk.id}/replies`)
        .set(person.auth)
        .send({ body: 'x', files })
        .expect(400);
      expect(res.body).toMatchObject({
        code: 'FILE_NOT_FOUND',
        message: 'File not found',
      });
    }
    const many = await t.http
      .post(`/v1/support/tickets/${tk.id}/replies`)
      .set(person.auth)
      .send({ body: 'x', files: Array(6).fill(shot.path) })
      .expect(400);
    expect(many.body).toMatchObject({
      code: 'TOO_MANY_FILES',
      message: 'Up to 5 files in one message',
    });
    // a message may carry at most five files, attached ones included
    const full = await t.http
      .post(`/v1/support/tickets/${tk.id}/messages/${tk.messageId}/files`)
      .set(person.auth)
      .send({ files: Array(4).fill(shot.path) })
      .expect(400);
    expect(full.body.code).toBe('TOO_MANY_FILES');
  });

  it('a reply can carry files, or be only a file', async () => {
    const res = await t.http
      .post(`/v1/support/tickets/${tk.id}/replies`)
      .set(person.auth)
      .send({ files: [shot.path] })
      .expect(201);
    expect(res.body.messages.at(-1)).toMatchObject({
      body: '',
      files: [{ path: shot.path, type: 'image/png' }],
    });
  });

  it('files go only on the person’s own recent words', async () => {
    const other = await t.http
      .post('/v1/support/tickets')
      .set(person.auth)
      .send({ subject: 'Old', body: 'Old message' })
      .expect(201);
    const up = await upload(
      `/v1/support/tickets/${other.body.id}/files`,
      person,
      {
        body: PNG,
        name: 'a.png',
        type: 'image/png',
      },
    ).expect(201);
    // more than 30 minutes after sending it
    await t.db
      .update(supportMessages)
      .set({ createdAt: sql`now() - interval '31 minutes'` })
      .where(eq(supportMessages.id, other.body.messageId));
    const late = await t.http
      .post(
        `/v1/support/tickets/${other.body.id}/messages/${other.body.messageId}/files`,
      )
      .set(person.auth)
      .send({ files: [up.body.path] })
      .expect(404);
    expect(late.body).toMatchObject({
      code: 'MESSAGE_NOT_FOUND',
      message: 'Message not found',
    });
    // a message of another ticket
    await t.http
      .post(
        `/v1/support/tickets/${tk.id}/messages/${other.body.messageId}/files`,
      )
      .set(person.auth)
      .send({ files: [] })
      .expect(404);
    // someone else's ticket
    await t.http
      .post(`/v1/support/tickets/${tk.id}/messages/${tk.messageId}/files`)
      .set(stranger.auth)
      .send({ files: [shot.path] })
      .expect(404);
  });

  it('the owner reads the file; someone else, or a signed-out caller, cannot', async () => {
    const res = await download(shot.path, person).expect(200);
    expect(res.headers['content-type']).toBe('image/png');
    expect(res.headers['cache-control']).toBe('private, max-age=300');
    expect(Buffer.from(res.body as Buffer).equals(PNG)).toBe(true);

    const refused = await download(shot.path, stranger).expect(404);
    expect(refused.body).toMatchObject({ code: 'FILE_NOT_FOUND' });
    await download(shot.path, null).expect(401);
    await download(`t/${tk.fileKey}/nope.png`, person).expect(404);
    await download('t/x/../../secret', person).expect(404);
  });

  it('nobody else adds to the folder', async () => {
    const res = await upload(`/v1/support/tickets/${tk.id}/files`, stranger, {
      body: PNG,
      name: 'y.png',
      type: 'image/png',
    }).expect(404);
    expect(res.body.code).toBe('TICKET_NOT_FOUND');
    await upload(`/v1/support/tickets/${tk.id}/files`, null, {
      body: PNG,
      name: 'y.png',
      type: 'image/png',
    }).expect(401);
  });

  it('uploads keep to the bucket: a file, of an allowed type, at most 10 MB', async () => {
    const none = await upload(
      `/v1/support/tickets/${tk.id}/files`,
      person,
      null,
    ).expect(400);
    expect(none.body).toMatchObject({
      code: 'FILE_REQUIRED',
      message: 'Choose a file to upload',
    });
    const zip = await upload(`/v1/support/tickets/${tk.id}/files`, person, {
      body: Buffer.from('PK'),
      name: 'x.zip',
      type: 'application/zip',
    }).expect(400);
    expect(zip.body.code).toBe('FILE_TYPE_NOT_ALLOWED');
    const big = await upload(`/v1/support/tickets/${tk.id}/files`, person, {
      body: Buffer.alloc(10 * 1024 * 1024 + 1),
      name: 'big.mp4',
      type: 'video/mp4',
    }).expect(400);
    expect(big.body).toMatchObject({
      code: 'FILE_TOO_BIG',
      message: 'The file is too big (at most 10 MB)',
    });
    await upload(`/v1/support/tickets/${tk.id}/files`, person, {
      body: Buffer.from('%PDF-1.4'),
      name: 'notes.pdf',
      type: 'application/pdf',
    }).expect(201);
  });

  it("support sees every ticket's files and can share one back; billing admins cannot", async () => {
    await t.http
      .get(`/v1/admin/support/files/${shot.path}`)
      .set(support.auth)
      .expect(200);
    await t.http
      .get(`/v1/admin/support/files/${shot.path}`)
      .set(billing.auth)
      .expect(403);
    await t.http
      .get(`/v1/admin/support/files/${shot.path}`)
      .set(person.auth)
      .expect(403);
    await upload(`/v1/admin/support/tickets/${tk.id}/files`, billing, {
      body: Buffer.from('%PDF-1.4'),
      name: 'fix.pdf',
      type: 'application/pdf',
    }).expect(403);

    const fix = await upload(
      `/v1/admin/support/tickets/${tk.id}/files`,
      support,
      {
        body: Buffer.from('%PDF-1.4'),
        name: 'fix.pdf',
        type: 'application/pdf',
      },
    ).expect(201);
    expect(fix.body.path.startsWith(`t/${tk.fileKey}/`)).toBe(true);
    const res = await t.http
      .post(`/v1/admin/support/tickets/${tk.id}/replies`)
      .set(support.auth)
      .send({ body: '', files: [fix.body.path] })
      .expect(201);
    const answer = res.body.messages.filter(
      (m: { fromAdmin: boolean; kind: string }) =>
        m.fromAdmin && m.kind === 'message',
    );
    expect(answer).toHaveLength(1);
    expect(answer[0].files).toHaveLength(1);
    // the person reads support's file too
    await download(fix.body.path, person).expect(200);
    const empty = await t.http
      .post(`/v1/admin/support/tickets/${tk.id}/replies`)
      .set(support.auth)
      .send({ body: ' ', files: [] })
      .expect(400);
    expect(empty.body.code).toBe('MESSAGE_REQUIRED');
  });

  it('a closed ticket takes no new files', async () => {
    await t.http
      .post(`/v1/support/tickets/${tk.id}/close`)
      .set(person.auth)
      .expect(200);
    const res = await upload(`/v1/support/tickets/${tk.id}/files`, person, {
      body: PNG,
      name: 'late.png',
      type: 'image/png',
    }).expect(422);
    expect(res.body).toMatchObject({ code: 'TICKET_CLOSED' });
    const admin = await upload(
      `/v1/admin/support/tickets/${tk.id}/files`,
      support,
      {
        body: PNG,
        name: 'late.png',
        type: 'image/png',
      },
    ).expect(422);
    expect(admin.body).toMatchObject({
      code: 'TICKET_CLOSED',
      message: 'Reopen the ticket to reply',
    });
    // what is there can still be read
    await download(shot.path, person).expect(200);
  });

  describe('website tickets', () => {
    let web: {
      token: string;
      number: number;
      fileKey: string;
      messageId: string;
    };
    let photo: string;

    beforeAll(async () => {
      const res = await t.http
        .post('/v1/public/support/tickets')
        .set('User-Agent', UA)
        .set('X-Forwarded-For', '39.32.1.1')
        .send({
          name: 'Sara Ahmed',
          email: 'sara@example.com',
          subject: 'How much is Pro?',
          body: 'For a club of 40.',
        })
        .expect(201);
      web = res.body;
    });

    it('the visitor uploads a photo to their ticket and attaches it to their message', async () => {
      const up = await upload(
        '/v1/public/support/files',
        null,
        { body: PNG, name: 'club.jpg', type: 'image/jpeg' },
        { token: web.token },
      ).expect(201);
      photo = up.body.path;
      expect(photo.startsWith(`t/${web.fileKey}/`)).toBe(true);
      const res = await t.http
        .post('/v1/public/support/tickets/attach')
        .send({ token: web.token, messageId: web.messageId, files: [photo] })
        .expect(200);
      expect(res.body.messages[0].files).toHaveLength(1);
      expect(res.body.email).toBeUndefined();
    });

    it("they read their own ticket's files, but not an app ticket's, even knowing its folder", async () => {
      const own = await t.http
        .post('/v1/public/support/files/download')
        .send({ token: web.token, path: photo })
        .expect(200);
      expect(own.headers['content-type']).toBe('image/jpeg');
      expect(own.headers['cache-control']).toBe('private, no-store');
      const appFile = await t.http
        .post('/v1/public/support/files/download')
        .send({ token: web.token, path: shot.path })
        .expect(404);
      expect(appFile.body.code).toBe('FILE_NOT_FOUND');
      await t.http
        .post('/v1/public/support/files/download')
        .send({ token: 'a'.repeat(64), path: photo })
        .expect(404);
      // support reads it in the panel; app users can't reach it
      await t.http
        .get(`/v1/admin/support/files/${photo}`)
        .set(support.auth)
        .expect(200);
      await download(photo, person).expect(404);
    });

    it('a wrong token uploads nothing, and a closed ticket takes no new files', async () => {
      await upload(
        '/v1/public/support/files',
        null,
        { body: PNG, name: 'x.png', type: 'image/png' },
        { token: 'b'.repeat(64) },
      ).expect(404);
      await upload(
        '/v1/public/support/files',
        null,
        { body: PNG, name: 'x.png', type: 'image/png' },
        {},
      ).expect(400);
      await t.http
        .post('/v1/public/support/tickets/close')
        .send({ token: web.token })
        .expect(200);
      const late = await upload(
        '/v1/public/support/files',
        null,
        { body: PNG, name: 'late.jpg', type: 'image/jpeg' },
        { token: web.token },
      ).expect(422);
      expect(late.body.code).toBe('TICKET_CLOSED');
      const [row] = await t.db
        .select()
        .from(supportTickets)
        .where(eq(supportTickets.fileKey, web.fileKey));
      expect(row!.status).toBe('closed');
    });
  });
});

import { Injectable } from '@nestjs/common';
import { and, eq, sql, type SQL } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { fbLiveComments } from '../../database/schema/index.js';

export type CommentRow = typeof fbLiveComments.$inferSelect;

/** fb_private.fans_latest: the newest 30 comments, newest first, as live_cameras.fans.latest. */
function latestSql(cameraId: string): SQL {
  return sql`(
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'id', z.id, 'name', z.name, 'text', z.message, 'at', z.at,
             'liked', nullif(z.liked, false), 'hidden', nullif(z.hidden, false),
             'mine', nullif(z.mine, false), 'parent', z.parent,
             'likes', nullif(z.like_count, 0),
             'page', case when z.page_id is not null then
                       (select coalesce(nullif(d.name, ''), z.page_id) from public.live_destinations d
                         where d.club_id = (select club_id from public.live_cameras where id = ${cameraId})
                           and d.fb_page_id = z.page_id limit 1) end)) order by z.at desc), '[]'::jsonb)
      from (select * from fb_private.live_comments
             where camera_id = ${cameraId} order by at desc nulls last limit 30) z)`;
}

/** Who commented most, up to 3 (fans_compute's top). */
function topSql(cameraId: string): SQL {
  return sql`(
    select coalesce(jsonb_agg(jsonb_build_object('name', t.nm, 'n', t.n) order by t.n desc, t.last desc), '[]'::jsonb)
      from (select max(name) as nm, count(*)::int as n, max(at) as last
              from fb_private.live_comments
             where camera_id = ${cameraId} and name <> '' and not mine
             group by coalesce(from_id, name)
             order by count(*) desc, max(at) desc limit 3) t)`;
}

/** The numbers fans_compute worked out (null = not known, left out). */
export interface FansNumbers {
  viewers: number | null;
  allViewers: number | null;
  peak: number | null;
  reactions: number | null;
  comments: number | null;
  poll: { counts: number[]; votes: number } | null;
}

/** Comments on the live videos (fb_private.live_comments) and the fans summary on live_cameras.fans. */
@Injectable()
export class FbFansRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** after_fans_read / read_video: one read's comments into live_comments. */
  async saveRead(
    cameraId: string,
    body: unknown,
    pageId: string | null,
  ): Promise<void> {
    await this.db.execute(sql`
      insert into fb_private.live_comments as lc (camera_id, id, name, from_id, message, at, like_count, parent, page_id)
      select ${cameraId}, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
             left(coalesce(x->>'message', ''), 500), (x->>'created_time')::timestamptz,
             case when x->>'like_count' ~ '^[0-9]+$' then (x->>'like_count')::int else 0 end,
             nullif(x->'parent'->>'id', ''), ${pageId}::text
        from (select distinct on (x->>'id') x
                from jsonb_array_elements(case when jsonb_typeof(${JSON.stringify(body ?? null)}::jsonb->'comments'->'data') = 'array'
                                               then ${JSON.stringify(body ?? null)}::jsonb->'comments'->'data'
                                               else '[]'::jsonb end) with ordinality as e(x, n)
               where x->>'id' is not null
               order by x->>'id', n desc) d
      on conflict (camera_id, id) do update
        set message = excluded.message,
            name = excluded.name,
            like_count = greatest(lc.like_count, excluded.like_count),
            parent = coalesce(lc.parent, excluded.parent)`);
  }

  /** studio_comments: comments as Facebook streams them to the relay's studio. */
  async saveStreamed(cameraId: string, items: unknown[]): Promise<void> {
    await this.db.execute(sql`
      insert into fb_private.live_comments (camera_id, id, name, from_id, message, at)
      select ${cameraId}, x->>'id', left(coalesce(x->'from'->>'name', ''), 80), x->'from'->>'id',
             left(coalesce(x->>'message', ''), 500), coalesce((x->>'created_time')::timestamptz, now())
        from (select distinct on (x->>'id') x
                from jsonb_array_elements(${JSON.stringify(items)}::jsonb) with ordinality as e(x, n)
               where coalesce(x->>'id', '') <> ''
               order by x->>'id', n desc) d
      on conflict (camera_id, id) do update set message = excluded.message, name = excluded.name`);
  }

  /** fb_private.fans_latest */
  async latest(cameraId: string): Promise<unknown[]> {
    const res = await this.db.execute<{ latest: unknown[] }>(
      sql`select ${latestSql(cameraId)} as latest`,
    );
    return res.rows[0]?.latest ?? [];
  }

  /** fb_private.fans_touch: the latest comments into live_cameras.fans, keeping the numbers. */
  async touch(cameraId: string): Promise<unknown> {
    const res = await this.db.execute<{ fans: unknown }>(sql`
      update public.live_cameras
         set fans = coalesce(fans, '{}'::jsonb) || jsonb_build_object(
               'latest', ${latestSql(cameraId)},
               'comments', greatest(case when fans->>'comments' ~ '^[0-9]+$' then (fans->>'comments')::int else 0 end,
                                    (select count(*)::int from fb_private.live_comments where camera_id = ${cameraId}))),
             updated_at = now()
       where id = ${cameraId}
      returning fans`);
    return res.rows[0]?.fans ?? null;
  }

  /** after_fans_read: Facebook refused even the old read; the camera shows why. */
  async fansError(cameraId: string, error: string): Promise<void> {
    await this.db.execute(sql`
      update public.live_cameras
         set fans = coalesce(fans, '{}'::jsonb) || jsonb_build_object('error', ${error}::text, 'at', now()),
             updated_at = now()
       where id = ${cameraId}`);
  }

  /** Comments of the main place's video (when Facebook didn't give a total). */
  async mainCommentCount(cameraId: string): Promise<number> {
    const res = await this.db.execute<{ n: number }>(sql`
      select count(*)::int as n from fb_private.live_comments
       where camera_id = ${cameraId} and page_id is null`);
    return res.rows[0]?.n ?? 0;
  }

  /**
   * Votes for the poll on the strip, from every place: comments that start
   * with a number from 1 to the number of answers, written while the poll was
   * open, one vote a person (their first); replies and the club's own
   * comments don't vote.
   */
  async pollVotes(
    cameraId: string,
    sinceMs: string,
    untilMs: string | null,
    options: number,
  ): Promise<{ counts: number[]; votes: number }> {
    const res = await this.db.execute<{ counts: number[]; votes: number }>(sql`
      with v as (
        select distinct on (coalesce(lc.from_id, nullif(lc.name, ''), lc.id))
               substring(lc.message from '^\\s*([1-9])')::int as pick
          from fb_private.live_comments lc
         where lc.camera_id = ${cameraId}
           and lc.at >= to_timestamp(${sinceMs}::numeric / 1000)
           and (${untilMs}::numeric is null or lc.at <= to_timestamp(${untilMs}::numeric / 1000))
           and lc.parent is null and not lc.mine
           and lc.message ~ '^\\s*[1-9](\\D|$)'
         order by coalesce(lc.from_id, nullif(lc.name, ''), lc.id), lc.at
      )
      select coalesce(jsonb_agg(coalesce(t.cnt, 0) order by i), '[]'::jsonb) as counts,
             coalesce(sum(t.cnt), 0)::int as votes
        from generate_series(1, ${options}::int) as i
        left join (select pick, count(*)::int as cnt from v where pick <= ${options}::int group by pick) t
               on t.pick = i`);
    return res.rows[0] ?? { counts: [], votes: 0 };
  }

  /** fans_compute's result into live_cameras.fans (keys with no value are left out). */
  async writeFans(cameraId: string, n: FansNumbers): Promise<unknown> {
    const res = await this.db.execute<{ fans: unknown }>(sql`
      update public.live_cameras
         set fans = jsonb_strip_nulls(jsonb_build_object(
               'viewers', ${n.viewers}::int,
               'all_viewers', ${n.allViewers}::int,
               'peak', ${n.peak}::int,
               'reactions', ${n.reactions}::int,
               'comments', ${n.comments}::int,
               'latest', ${latestSql(cameraId)},
               'top', ${topSql(cameraId)},
               'poll', ${n.poll ? JSON.stringify(n.poll) : null}::jsonb,
               'at', now())),
             updated_at = now()
       where id = ${cameraId}
      returning fans`);
    return res.rows[0]?.fans ?? null;
  }

  /**
   * fb_private.fan_reads: one read at a time per camera, at most every
   * `seconds`. True when this caller may read now.
   */
  async claimRead(cameraId: string, seconds: number): Promise<boolean> {
    const res = await this.db.execute<{ camera_id: string }>(sql`
      insert into fb_private.fan_reads as fr (camera_id, at) values (${cameraId}, now())
      on conflict (camera_id) do update set at = now()
       where fr.at < now() - make_interval(secs => ${seconds}::int)
      returning camera_id`);
    return res.rows.length > 0;
  }

  async comment(cameraId: string, id: string): Promise<CommentRow | null> {
    const [row] = await this.db
      .select()
      .from(fbLiveComments)
      .where(
        and(eq(fbLiveComments.cameraId, cameraId), eq(fbLiveComments.id, id)),
      )
      .limit(1);
    return row ?? null;
  }

  async setComment(
    cameraId: string,
    id: string,
    set: Partial<Pick<CommentRow, 'liked' | 'hidden' | 'message'>>,
  ): Promise<void> {
    await this.db
      .update(fbLiveComments)
      .set(set)
      .where(
        and(eq(fbLiveComments.cameraId, cameraId), eq(fbLiveComments.id, id)),
      );
  }

  async deleteComment(cameraId: string, id: string): Promise<void> {
    await this.db
      .delete(fbLiveComments)
      .where(
        and(eq(fbLiveComments.cameraId, cameraId), eq(fbLiveComments.id, id)),
      );
  }

  /** after_first_comment: the scorer's first comment, posted as the club. */
  async addFirstComment(
    cameraId: string,
    c: { id: string; name: string; message: string; pageId: string | null },
  ): Promise<void> {
    await this.db
      .insert(fbLiveComments)
      .values({
        cameraId,
        id: c.id,
        name: c.name,
        message: c.message,
        at: sql`now()`,
        mine: true,
        pageId: c.pageId,
      })
      .onConflictDoNothing();
  }

  /** fan_act reply/post: the club's own comment, shown as the club's. */
  async addOwnComment(
    cameraId: string,
    c: {
      id: string;
      name: string;
      message: string;
      parent: string | null;
      pageId: string | null;
    },
  ): Promise<void> {
    await this.db
      .insert(fbLiveComments)
      .values({
        cameraId,
        id: c.id,
        name: c.name,
        message: c.message,
        at: sql`now()`,
        mine: true,
        parent: c.parent,
        pageId: c.pageId,
      })
      .onConflictDoUpdate({
        target: [fbLiveComments.cameraId, fbLiveComments.id],
        set: { mine: true, parent: sql`excluded.parent` },
      });
  }
}

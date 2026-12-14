import { Injectable, Logger } from '@nestjs/common';
import { FbRepository, type NewJob } from './fb.repository.js';
import {
  type GraphResult,
  isBusy,
  isObject,
  left,
  messageOf,
  txt,
} from './fb-text.js';
import { GraphClient } from './graph.client.js';

/** A step that finishes a Graph call with Facebook's answer (legacy fb_private.after_<name>). */
export type AfterHandler = (
  ctx: Record<string, any>,
  r: GraphResult,
) => Promise<void>;

const NOT_CONNECTED = {
  status: 400,
  body: {
    error: {
      code: 190,
      message: "The Facebook page isn't connected any more.",
    },
  },
};

/**
 * How the facebook area calls Facebook (legacy fb_private.graph, call,
 * run_after, finish, note_usage, usage_pct, accounts_on).
 *
 * `call()` keeps the legacy transport: while the relay's accounts service is
 * running (heard from in the last 30 s) the call goes into fb_private.jobs for
 * it to make; otherwise it is made now. Either way the named after-step then
 * finishes it with Facebook's answer, so each step's logic is written once.
 * The lives and fans services register their after-steps in onModuleInit.
 */
@Injectable()
export class FbGraph {
  private readonly logger = new Logger(FbGraph.name);
  private readonly afters = new Map<string, AfterHandler>();

  constructor(
    private readonly repo: FbRepository,
    private readonly client: GraphClient,
  ) {}

  /** Registers fb_private.after_<name>. */
  onAfter(name: string, handler: AfterHandler): void {
    this.afters.set(name, handler);
  }

  /** fb_private.graph: one call now, with the token in params; notes usage and busy answers. */
  async graph(
    method: 'GET' | 'POST',
    path: string,
    params: Record<string, unknown>,
  ): Promise<GraphResult> {
    const base = await this.repo.graphBase();
    const r = await this.client.request(base, method, path, params);
    await this.noteUsage(r.usage?.app, r.usage?.buc, r.body);
    return { status: r.status, body: r.body };
  }

  /** fb_private.note_usage: Facebook's usage headers and busy answers, wherever the call was made. */
  async noteUsage(app: unknown, buc: unknown, body: unknown): Promise<void> {
    try {
      await this.repo.noteUsage(app, buc, isBusy({ body }));
    } catch (err) {
      this.logger.warn({ err }, 'Facebook usage not saved');
    }
  }

  /**
   * fb_private.usage_pct: the highest share (percent) of any of the app's
   * Facebook allowances used, from the last 15 minutes; 100 while Facebook
   * said busy lately; 0 when Facebook hasn't said.
   */
  async usagePct(): Promise<number> {
    try {
      const row = await this.repo.usage();
      if (!row) return 0;
      if (row.busyUntil && row.busyUntil.getTime() > Date.now()) return 100;
      if (!row.usageAt || row.usageAt.getTime() <= Date.now() - 15 * 60_000)
        return 0;
      const u = row.usage as Record<string, unknown> | null;
      if (!isObject(u)) return 0;
      const keys = ['call_count', 'total_time', 'total_cputime'];
      const num = (v: unknown) => {
        const s = txt(v);
        return s !== null && /^[0-9.]+$/.test(s) ? Number(s) : NaN;
      };
      let pct = 0;
      if (isObject(u.app)) {
        for (const k of keys) {
          const n = num(u.app[k]);
          if (!Number.isNaN(n)) pct = Math.max(pct, n);
        }
      }
      if (isObject(u.buc)) {
        for (const arr of Object.values(u.buc)) {
          if (!Array.isArray(arr)) continue;
          for (const x of arr) {
            if (!isObject(x)) continue;
            for (const k of keys) {
              const n = num(x[k]);
              if (!Number.isNaN(n)) pct = Math.max(pct, n);
            }
          }
        }
      }
      return Math.round(pct);
    } catch {
      return 0;
    }
  }

  /** fb_private.accounts_on */
  accountsOn(): Promise<boolean> {
    return this.repo.accountsOn();
  }

  /**
   * fb_private.call: one call to Facebook for a club's page. Queued for the
   * accounts service when it's running; otherwise made now. Either way
   * `after`, if given, finishes the step with Facebook's answer.
   */
  async call(
    clubId: string,
    pageId: string,
    method: 'GET' | 'POST',
    path: string,
    params: Record<string, unknown>,
    after: string | null = null,
    ctx: Record<string, unknown> = {},
    key: string | null = null,
  ): Promise<void> {
    if (await this.accountsOn()) {
      const job: NewJob = {
        key,
        clubId,
        pageId,
        method,
        path,
        params: params ?? {},
        after,
        ctx: ctx ?? {},
      };
      await this.repo.queueJob(job);
      return;
    }
    let r: GraphResult;
    const token = await this.repo.pageToken(clubId, pageId);
    if (!token) {
      r = NOT_CONNECTED;
    } else {
      try {
        r = await this.graph(method, path, {
          ...params,
          access_token: token,
        });
      } catch (err) {
        r = {
          status: 0,
          body: {
            error: {
              message: `Facebook didn't answer: ${left(messageOf(err), 120)}`,
            },
          },
        };
      }
    }
    await this.runAfter(after, ctx, r);
  }

  /** fb_private.run_after */
  async runAfter(
    after: string | null | undefined,
    ctx: unknown,
    r: GraphResult,
  ): Promise<void> {
    if (!after) return;
    const handler = /^[a-z_]+$/.test(after)
      ? this.afters.get(after)
      : undefined;
    if (!handler) throw new Error(`bad handler ${after}`);
    await handler(isObject(ctx) ? ctx : {}, r);
  }

  /**
   * fb_private.finish: a job's answer is stored, then its after-step runs. A
   * step that fails is noted on the job and never undoes the answer.
   */
  async finish(id: bigint, status: number, body: unknown): Promise<void> {
    const job = await this.repo.finishJob(id, status, body);
    if (!job) return;
    try {
      await this.runAfter(job.after, job.ctx, { status, body });
    } catch (err) {
      await this.repo.noteJob(job.id, left(messageOf(err), 300));
    }
  }
}

export { NOT_CONNECTED };

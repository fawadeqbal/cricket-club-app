import { Injectable } from '@nestjs/common';
import { FbGraph, NOT_CONNECTED } from './fb-graph.service.js';
import { FbRepository } from './fb.repository.js';

export interface ClaimedJob {
  id: number;
  method: string;
  path: string;
  /** Graph params, with the page's token added (never stored in the queue). */
  params: Record<string, unknown>;
}

/**
 * The relay's accounts service (relay/accounts/accounts.js): it takes queued
 * Graph calls, makes them and hands each answer back. Legacy accounts_claim
 * and accounts_done.
 */
@Injectable()
export class FbAccounts {
  constructor(
    private readonly repo: FbRepository,
    private readonly graph: FbGraph,
  ) {}

  /** accounts_claim: up to `max` (1 to 50, default 10) jobs, each with the page's token. */
  async claim(
    max: number | null | undefined,
  ): Promise<{ graph: string; jobs: ClaimedJob[] }> {
    await this.repo.touchAccounts();
    const base = await this.repo.graphBase();
    // Given up on: tried three times with no answer.
    for (const id of await this.repo.stuckJobs(20)) {
      await this.graph.finish(id, 0, {
        error: { message: "Facebook didn't answer" },
      });
    }
    await this.repo.deleteOldJobs(200);
    const limit = Math.min(Math.max(max ?? 10, 1), 50);
    const out: ClaimedJob[] = [];
    for (const j of await this.repo.claimJobs(limit)) {
      const token = await this.repo.pageToken(j.clubId, j.pageId);
      if (!token) {
        await this.graph.finish(
          BigInt(j.id),
          NOT_CONNECTED.status,
          NOT_CONNECTED.body,
        );
        continue;
      }
      out.push({
        id: Number(j.id),
        method: j.method,
        path: j.path,
        params: { ...j.params, access_token: token },
      });
    }
    return { graph: base, jobs: out };
  }

  /** accounts_done: Facebook's answer to one job, and the usage headers it came with. */
  async done(
    id: number,
    status: number,
    body: unknown,
    usage: { app?: unknown; buc?: unknown } | null | undefined,
  ): Promise<void> {
    await this.repo.touchAccounts();
    await this.graph.noteUsage(usage?.app, usage?.buc, body);
    await this.graph.finish(BigInt(id), status, body);
  }
}

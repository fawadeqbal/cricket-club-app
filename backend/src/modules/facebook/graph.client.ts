import { Injectable } from '@nestjs/common';
import { FacebookConfig } from './facebook.config.js';

/** One Graph API answer, with Facebook's usage headers when it sent them. */
export interface GraphAnswer {
  status: number;
  /** The JSON body, or `{raw}` when it wasn't JSON. */
  body: any;
  usage: { app?: unknown; buc?: unknown } | null;
}

/** Graph params as the legacy sent them: strings as they are, anything else as JSON. */
export function graphForm(params: Record<string, unknown>): URLSearchParams {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params ?? {})) {
    if (v === undefined || v === null) continue;
    q.append(k, typeof v === 'string' ? v : JSON.stringify(v));
  }
  return q;
}

function headerJson(res: Response, name: string): unknown {
  const v = res.headers.get(name);
  if (!v) return null;
  try {
    return JSON.parse(v) as unknown;
  } catch {
    return null;
  }
}

/**
 * The only place that talks to Facebook's Graph API (legacy fb_private.graph
 * over the http extension, and the relay's accounts service). Never throws:
 * a Facebook that doesn't answer is status 0, as the accounts service said it.
 * Tests replace it with `overrideProvider(GraphClient)`.
 */
@Injectable()
export class GraphClient {
  constructor(private readonly config: FacebookConfig) {}

  async request(
    base: string,
    method: 'GET' | 'POST',
    path: string,
    params: Record<string, unknown>,
  ): Promise<GraphAnswer> {
    const url = `${base.replace(/\/+$/, '')}/${path}`;
    const form = graphForm(params);
    const signal = AbortSignal.timeout(this.config.graphTimeoutMs);
    try {
      const res =
        method === 'GET'
          ? await fetch(`${url}?${form.toString()}`, { signal })
          : await fetch(url, { method: 'POST', body: form, signal });
      const text = await res.text();
      let body: any;
      try {
        body = JSON.parse(text);
      } catch {
        body = { raw: text.slice(0, 300) };
      }
      const app = headerJson(res, 'x-app-usage');
      const buc = headerJson(res, 'x-business-use-case-usage');
      const usage =
        app || buc
          ? { ...(app ? { app } : {}), ...(buc ? { buc } : {}) }
          : null;
      return { status: res.status, body, usage };
    } catch (err) {
      const why =
        err instanceof Error && err.name === 'TimeoutError'
          ? 'timed out'
          : err instanceof Error
            ? err.message
            : String(err);
      return {
        status: 0,
        body: {
          error: { message: `Facebook didn't answer: ${why.slice(0, 120)}` },
        },
        usage: null,
      };
    }
  }
}

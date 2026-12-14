import { Injectable, Logger } from '@nestjs/common';
import type { PushOutcome } from './fcm.client.js';
import { WEB_PUSH_ENDPOINT } from './format.js';
import { NotificationsConfig } from './notifications.config.js';
import { VapidKeys } from './vapid-keys.service.js';
import { encryptPushPayload, vapidAuthorization } from './web-push-crypto.js';

export interface WebPushOptions {
  /** Seconds the push service keeps it for an offline browser. */
  ttl: number;
  urgency?: 'very-low' | 'low' | 'normal' | 'high';
  /** A newer push with the same topic replaces one still waiting. */
  topic?: string;
  /** Encrypted with the subscription's keys (RFC 8291); omit for an empty push. */
  payload?: Buffer | string;
  keys?: { p256dh: string; auth: string };
}

/**
 * Web Push to browsers (ported from push-send): VAPID-signed, to the browsers'
 * push services only. 404/410 mean the subscription is gone. The followed
 * match pages get empty pushes; their service worker fetches the score.
 */
@Injectable()
export class WebPushClient {
  private readonly logger = new Logger(WebPushClient.name);

  constructor(
    private readonly vapid: VapidKeys,
    private readonly config: NotificationsConfig,
  ) {}

  async send(endpoint: string, opts: WebPushOptions): Promise<PushOutcome> {
    if (!WEB_PUSH_ENDPOINT.test(endpoint)) return 'gone';
    const { publicKey, key } = await this.vapid.get();
    const headers: Record<string, string> = {
      Authorization: vapidAuthorization(
        endpoint,
        key,
        publicKey,
        this.config.webPushSubject,
      ),
      TTL: String(opts.ttl),
    };
    if (opts.urgency) headers.Urgency = opts.urgency;
    if (opts.topic) headers.Topic = opts.topic;
    let body: Uint8Array<ArrayBuffer> | undefined;
    if (opts.payload !== undefined) {
      if (!opts.keys) throw new Error('A web push payload needs the keys');
      body = new Uint8Array(
        encryptPushPayload(opts.payload, opts.keys.p256dh, opts.keys.auth),
      );
      headers['Content-Encoding'] = 'aes128gcm';
      headers['Content-Type'] = 'application/octet-stream';
    }
    headers['Content-Length'] = String(body?.length ?? 0);
    let r: Response;
    try {
      r = await fetch(endpoint, {
        method: 'POST',
        headers,
        body,
        signal: AbortSignal.timeout(this.config.timeoutMs),
      });
    } catch (err) {
      this.logger.warn(
        { err, host: new URL(endpoint).host },
        'Web push failed',
      );
      return 'error';
    }
    await r.body?.cancel();
    if (r.ok) return 'ok';
    if (r.status === 404 || r.status === 410) return 'gone';
    this.logger.warn(
      { status: r.status, host: new URL(endpoint).host },
      'Web push',
    );
    return 'error';
  }
}

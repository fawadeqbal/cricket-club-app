import type { KeyObject } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { NotificationsRepository } from './notifications.repository.js';
import {
  generateVapidPair,
  publicKeyOf,
  vapidPrivateKey,
} from './web-push-crypto.js';

/**
 * The web push key pair (VAPID), kept in notify_private.config as push-send
 * kept it: made the first time it is needed, and the first pair ever saved
 * wins (legacy push_vapid, push_vapid_set, web_push_key).
 */
@Injectable()
export class VapidKeys {
  private cached: Promise<{ publicKey: string; key: KeyObject }> | null =
    null;

  constructor(private readonly repo: NotificationsRepository) {}

  /** The signing key and its public half, made and saved if there are none yet. */
  get(): Promise<{ publicKey: string; key: KeyObject }> {
    this.cached ??= this.load().catch((err: unknown) => {
      this.cached = null;
      throw err;
    });
    return this.cached;
  }

  /** The public half for the web page (applicationServerKey). */
  async publicKey(): Promise<string> {
    return (await this.get()).publicKey;
  }

  private async load(): Promise<{ publicKey: string; key: KeyObject }> {
    let saved = await this.repo.vapidPair();
    if (!saved.publicKey || !saved.privateKey) {
      const pair = generateVapidPair();
      saved = await this.repo.saveVapidPairIfNone(
        pair.publicKey,
        pair.privateJwk,
      );
    }
    if (!saved.publicKey || !saved.privateKey)
      throw new Error('No web push key pair could be saved');
    const key = vapidPrivateKey(saved.privateKey);
    // The saved public half is what browsers subscribed with; keep it.
    return { publicKey: saved.publicKey || publicKeyOf(key), key };
  }
}

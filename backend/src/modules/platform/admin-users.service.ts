import { Injectable } from '@nestjs/common';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  AdminUsersRepository,
  type UserClubView,
} from './admin-users.repository.js';
import { readKeyset, toPage, UUID_ID } from './paging.js';

/** An account that signed up to the app, with its clubs (legacy admin_users() row). */
export interface AppUserView {
  id: string;
  email: string;
  phone: string;
  name: string;
  /** How they sign in: email, google, phone... */
  providers: string[];
  createdAt: Date;
  lastSignInAt: Date | null;
  /** Devices signed in right now. */
  devices: number;
  isAdmin: boolean;
  clubs: UserClubView[];
}

/**
 * Sign-in methods from the account's app metadata, as Supabase Auth kept them
 * (`providers` array, or a single `provider`). Accounts made by this API have
 * no metadata: they sign in with their e-mail, which Supabase called "email".
 */
export function providersOf(
  meta: Record<string, unknown>,
  email: string,
): string[] {
  let list: unknown[] = [];
  if (Array.isArray(meta.providers)) list = meta.providers;
  else if (Object.hasOwn(meta, 'provider')) list = [meta.provider];
  const out = list
    .filter((p) => p !== null && p !== undefined)
    .map((p) => (typeof p === 'string' ? p : JSON.stringify(p)));
  return out.length || !email ? out : ['email'];
}

/** The panel's Users page. Ports admin_users() (supabase/migrations/20270115100000_admin_users.sql). */
@Injectable()
export class AdminUsersService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly usersRepo: AdminUsersRepository,
  ) {}

  async list(q: PageQuery): Promise<Page<AppUserView>> {
    const after = readKeyset(q.cursor, UUID_ID);
    const rows = await this.usersRepo.list(this.db, q.limit + 1, after);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: r.id }),
      (r): AppUserView => ({
        id: r.id,
        email: r.email,
        phone: r.phone,
        name: r.name,
        providers: providersOf(r.rawAppMetaData, r.email),
        createdAt: r.createdAt,
        lastSignInAt: r.lastSignInAt,
        devices: r.devices,
        isAdmin: r.isAdmin,
        clubs: r.clubs,
      }),
    );
  }
}

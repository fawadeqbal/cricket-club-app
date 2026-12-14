import type { ClubRole, PlatformRole } from './permissions.js';

/** The signed-in caller, loaded from the database on every request. */
export interface AuthUser {
  id: string;
  email: string | null;
  /** The device session behind the access token. */
  sessionId: string;
  /** Set when the person is a platform admin. */
  platformRole: PlatformRole | null;
}

/** The caller's standing in the club a route works on (set by AccessGuard). */
export interface ClubAccess {
  clubId: string;
  /** null when the caller got in as a platform admin without being a member. */
  role: ClubRole | null;
  memberId: string | null;
  clubStatus: string;
  viaPlatform: boolean;
}

declare module 'express-serve-static-core' {
  interface Request {
    user?: AuthUser;
    clubAccess?: ClubAccess;
  }
}

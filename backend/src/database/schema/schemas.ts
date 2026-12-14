import { pgSchema } from 'drizzle-orm/pg-core';

export const fbPrivate = pgSchema('fb_private');
export const notifyPrivate = pgSchema('notify_private');
export const relayPrivate = pgSchema('relay_private');
export const auth = pgSchema('auth');

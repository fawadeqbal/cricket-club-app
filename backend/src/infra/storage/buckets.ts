/** File buckets, as in Supabase Storage (supabase/migrations: storage.buckets). */
export const BUCKETS = {
  /** Club logos: anyone may read (public pages show them). */
  logos: {
    public: true,
    maxBytes: 1_048_576,
    types: ['image/jpeg', 'image/png', 'image/webp'],
  },
  /** Screenshots of Pro payments: the club's managers and platform admins. */
  'payment-receipts': {
    public: false,
    maxBytes: 5_242_880,
    types: ['image/jpeg', 'image/png', 'image/webp', 'image/heic'],
  },
  /** Files on support tickets: the ticket's owner and platform admins. */
  'support-files': {
    public: false,
    maxBytes: 10_485_760,
    types: [
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/heic',
      'image/gif',
      'application/pdf',
      'text/plain',
      'video/mp4',
    ],
  },
} as const;

export type Bucket = keyof typeof BUCKETS;

export const isBucket = (value: string): value is Bucket =>
  Object.hasOwn(BUCKETS, value);

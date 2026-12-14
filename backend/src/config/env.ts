import { z } from 'zod';

const bool = (fallback: boolean) =>
  z
    .enum(['true', 'false', '1', '0', 'yes', 'no'])
    .optional()
    .transform((v) =>
      v === undefined ? fallback : ['true', '1', 'yes'].includes(v),
    );

const list = z
  .string()
  .optional()
  .transform((v) =>
    (v ?? '')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
  );

/**
 * Every setting the API reads, checked once at startup. A missing or invalid
 * value stops the app with a readable message instead of failing later.
 */
export const envSchema = z.object({
  NODE_ENV: z
    .enum(['development', 'test', 'production'])
    .default('development'),
  PORT: z.coerce.number().int().positive().default(3000),
  LOG_LEVEL: z
    .enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'silent'])
    .default('info'),
  /** Express "trust proxy": how many proxies (Caddy) sit in front, for the client IP. */
  TRUST_PROXY: z.string().default('loopback'),

  DATABASE_URL: z.string().min(1),
  DATABASE_POOL_MAX: z.coerce.number().int().positive().default(10),

  /** Where the API is reachable from outside, e.g. https://api.example.com */
  APP_PUBLIC_URL: z.string().url().default('http://localhost:3000'),
  /** Browser origins allowed to call the API (the admin panel, the website). */
  CORS_ORIGINS: list,

  /** HS256 key for access tokens: at least 32 random bytes (openssl rand -base64 48). */
  JWT_ACCESS_SECRET: z
    .string()
    .min(32, 'JWT_ACCESS_SECRET must be at least 32 characters'),
  /**
   * Seals the keys the owner sets in the admin panel's Integrations page
   * (email, push, Facebook). Default: derived from JWT_ACCESS_SECRET, so
   * changing either means entering those keys again.
   */
  SETTINGS_KEY: z
    .string()
    .optional()
    .transform((v) => v?.trim() || undefined)
    .pipe(
      z
        .string()
        .min(32, 'SETTINGS_KEY must be at least 32 characters')
        .optional(),
    ),
  JWT_ACCESS_TTL_SECONDS: z.coerce.number().int().positive().default(900),
  JWT_ISSUER: z.string().default('cricket-api'),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().positive().default(60),
  /** A refresh token used twice within this many seconds is a client race, not theft. */
  REFRESH_REUSE_GRACE_SECONDS: z.coerce.number().int().min(0).default(10),

  OTP_TTL_SECONDS: z.coerce.number().int().positive().default(900),
  OTP_MAX_ATTEMPTS: z.coerce.number().int().positive().default(5),
  OTP_RESEND_SECONDS: z.coerce.number().int().min(0).default(60),

  MAIL_DRIVER: z.enum(['smtp', 'log', 'memory']).default('log'),
  SMTP_HOST: z.string().optional(),
  SMTP_PORT: z.coerce.number().int().positive().default(587),
  SMTP_SECURE: bool(false),
  SMTP_USER: z.string().optional(),
  SMTP_PASS: z.string().optional(),
  MAIL_FROM: z.string().default('Cricket Club Manager <no-reply@localhost>'),

  STORAGE_DRIVER: z.enum(['local', 's3']).default('local'),
  STORAGE_DIR: z.string().default('./var/storage'),
  S3_ENDPOINT: z.string().optional(),
  S3_REGION: z.string().default('auto'),
  S3_BUCKET: z.string().optional(),
  S3_ACCESS_KEY: z.string().optional(),
  S3_SECRET_KEY: z.string().optional(),
  S3_FORCE_PATH_STYLE: bool(true),

  /** Shared with the camera relay (worker, studio, accounts service). */
  RELAY_SECRET: z.string().min(16).optional(),

  /**
   * Moving off Supabase: with SUPABASE_URL set, POST /v1/auth/exchange-supabase
   * swaps a phone's Supabase sign-in for one here (same account), checked with
   * the project's signing keys (JWKS) or, for the legacy shared secret,
   * SUPABASE_JWT_SECRET. Leave both unset once every phone has moved.
   */
  SUPABASE_URL: z
    .string()
    .optional()
    .transform((v) => v?.trim().replace(/\/+$/, '') || undefined)
    .pipe(z.string().url().optional()),
  SUPABASE_JWT_SECRET: z
    .string()
    .optional()
    .transform((v) => v?.trim() || undefined),

  /** Town lookups for sign-in history: ipinfo.io with this token, else ipwho.is. */
  IPINFO_TOKEN: z.string().optional(),
  IP_LOOKUP_ENABLED: bool(true),

  THROTTLE_TTL_SECONDS: z.coerce.number().int().positive().default(60),
  THROTTLE_LIMIT: z.coerce.number().int().positive().default(300),

  SWAGGER_ENABLED: bool(true),
  /** Scheduled jobs (sweeps, reminders). Off in tests; on in exactly the instances that should run them. */
  JOBS_ENABLED: bool(true),
});

export type Env = z.infer<typeof envSchema>;

export function validateEnv(raw: Record<string, unknown>): Env {
  const parsed = envSchema.safeParse(raw);
  if (!parsed.success) {
    const lines = parsed.error.issues.map(
      (i) => `  ${i.path.join('.')}: ${i.message}`,
    );
    throw new Error(`Invalid configuration:\n${lines.join('\n')}`);
  }
  if (parsed.data.MAIL_DRIVER === 'smtp' && !parsed.data.SMTP_HOST) {
    throw new Error(
      'Invalid configuration:\n  SMTP_HOST: required when MAIL_DRIVER=smtp',
    );
  }
  if (parsed.data.STORAGE_DRIVER === 's3' && !parsed.data.S3_BUCKET) {
    throw new Error(
      'Invalid configuration:\n  S3_BUCKET: required when STORAGE_DRIVER=s3',
    );
  }
  return parsed.data;
}

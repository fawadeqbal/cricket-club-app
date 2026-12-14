import { validateEnv } from './env.js';

const BASE = {
  DATABASE_URL: 'postgres://localhost/cricket',
  JWT_ACCESS_SECRET: 'a-secret-that-is-long-enough-for-hs256-0123456789',
};

describe('validateEnv: SETTINGS_KEY', () => {
  it('is optional, and an empty line counts as not set', () => {
    expect(validateEnv(BASE).SETTINGS_KEY).toBeUndefined();
    expect(validateEnv({ ...BASE, SETTINGS_KEY: '  ' }).SETTINGS_KEY).toBe(
      undefined,
    );
  });

  it('needs 32 characters when set', () => {
    expect(() => validateEnv({ ...BASE, SETTINGS_KEY: 'short' })).toThrow(
      'SETTINGS_KEY must be at least 32 characters',
    );
    const key = 'k'.repeat(32);
    expect(validateEnv({ ...BASE, SETTINGS_KEY: key }).SETTINGS_KEY).toBe(key);
  });
});

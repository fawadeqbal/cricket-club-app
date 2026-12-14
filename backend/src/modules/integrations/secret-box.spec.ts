import { describe, expect, it } from 'vitest';
import { SecretBox } from './secret-box.js';

const SECRET = 'a-server-secret-that-is-long-enough-123';

describe('SecretBox', () => {
  it('opens what it sealed, and never seals the same text the same way', () => {
    const box = new SecretBox(SECRET);
    const a = box.seal('smtp password');
    const b = box.seal('smtp password');
    expect(a).not.toBe(b);
    expect(a).not.toContain('smtp password');
    expect(a.startsWith('v1.')).toBe(true);
    expect(box.open(a)).toBe('smtp password');
    expect(box.open(b)).toBe('smtp password');
    expect(box.open(box.seal(''))).toBe('');
  });

  it('refuses a changed value', () => {
    const box = new SecretBox(SECRET);
    const [v, iv, tag, data] = box.seal('secret text').split('.');
    const flipped = Buffer.from(data!, 'base64url');
    flipped[0] = flipped[0]! ^ 1;
    expect(() =>
      box.open([v, iv, tag, flipped.toString('base64url')].join('.')),
    ).toThrow();
    expect(() => box.open('plain text')).toThrow('Not a sealed value');
  });

  it('refuses a value sealed with another key', () => {
    const sealed = new SecretBox(SECRET).seal('secret text');
    expect(() => new SecretBox(`${SECRET}-other`).open(sealed)).toThrow();
  });
});

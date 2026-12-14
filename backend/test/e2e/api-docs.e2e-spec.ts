import { Logger } from '@nestjs/common';
import {
  afterAll,
  beforeAll,
  describe,
  expect,
  it,
  vi,
  type MockInstance,
} from 'vitest';
import { createTestApp, type TestApp } from '../support/test-app.js';

describe('API docs', () => {
  // @nestjs/swagger warns (and will throw in its next major) when two DTO classes share a name.
  const warnings: string[] = [];
  let warn: MockInstance;
  let t: TestApp;

  beforeAll(async () => {
    warn = vi.spyOn(Logger, 'warn').mockImplementation((message: unknown) => {
      warnings.push(String(message));
    });
    t = await createTestApp({ env: { SWAGGER_ENABLED: 'true' } });
  });
  afterAll(async () => {
    await t?.close();
    warn.mockRestore();
  });

  it('serves the OpenAPI document with one schema per DTO name', async () => {
    const res = await t.http.get('/docs/openapi.json').expect(200);
    const body = res.body as { paths: Record<string, object> };

    expect(Object.keys(body.paths).length).toBeGreaterThan(200);
    expect(warnings.filter((m) => m.startsWith('Duplicate DTO'))).toEqual([]);
  });
});

import { describe, expect, it } from 'vitest';
import { assertEmulatorOnly, parseRoles } from './provision-platform-claims';

describe('provisioning script safety', () => {
  const good = { FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9099', GCLOUD_PROJECT: 'demo-krishi-karobar' };
  it('requires emulator host, demo project, and no credentials', () => {
    expect(() => assertEmulatorOnly({})).toThrow(/emulator/i);
    expect(() => assertEmulatorOnly({ ...good, GCLOUD_PROJECT: 'krishi-prod' })).toThrow(/GCLOUD_PROJECT/);
    expect(() => assertEmulatorOnly({ ...good, GOOGLE_APPLICATION_CREDENTIALS: '/k.json' })).toThrow(/credentials/i);
    expect(() => assertEmulatorOnly(good)).not.toThrow();
  });
  it('validates roles', () => {
    expect(parseRoles('none')).toEqual([]);
    expect(parseRoles('auditor, developer')).toEqual(['auditor', 'developer']);
    expect(() => parseRoles('admin')).toThrow(/Unknown/);
  });
});

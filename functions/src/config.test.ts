import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const root = join(__dirname, '..');
const read = (p: string) => readFileSync(join(root, p), 'utf8');

function walk(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    if (['node_modules', 'lib'].includes(name)) continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, out);
    else out.push(p);
  }
  return out;
}

describe('emulator-only configuration', () => {
  it('.firebaserc points only at the demo project', () => {
    expect(JSON.parse(read('.firebaserc'))).toEqual({ projects: { default: 'demo-krishi-karobar' } });
  });
  it('firebase.json has emulators, no hosting, uses the existing RTDB rules', () => {
    const cfg = JSON.parse(read('firebase.json'));
    expect(cfg.hosting).toBeUndefined();
    expect(Object.keys(cfg.emulators)).toEqual(expect.arrayContaining(['auth', 'functions', 'database']));
    expect(cfg.database.rules).toBe('../firebase_rtdb.rules.json');
  });
  it('no endpoint assigns roles; index exports only read-only whoAmI', () => {
    const index = read('src/index.ts');
    expect(index).not.toMatch(/setCustomUserClaims/);
    expect(index.match(/export const \w+/g)).toEqual(['export const platformWhoAmI']);
  });
  it('no secrets or private keys in tracked sources', () => {
    const bad = /-----BEGIN [A-Z ]*PRIVATE KEY-----|"private_key"|AIza[0-9A-Za-z_-]{35}/;
    for (const file of walk(root).filter((f) => !/\.(test)\.ts$/.test(f) && !/package-lock\.json$/.test(f))) {
      expect(readFileSync(file, 'utf8'), file).not.toMatch(bad);
    }
  });
  it('.gitignore blocks env files and service accounts', () => {
    const g = read('.gitignore');
    for (const p of ['.env', 'serviceAccount*.json', '*-adminsdk-*.json']) expect(g).toContain(p);
  });
});

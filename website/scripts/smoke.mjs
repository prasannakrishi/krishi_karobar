#!/usr/bin/env node
// Smoke test against a running production server:
//   npm run build && npm start &   (default http://localhost:3000)
//   BASE_URL=http://localhost:3000 npm run smoke
import assert from 'node:assert/strict';

const BASE = (process.env.BASE_URL ?? 'http://localhost:3000').replace(/\/$/, '');

const PATHS = ['', '/about', '/services', '/features', '/how-it-works', '/contact', '/faq', '/download', '/privacy-policy', '/terms', '/data-policy', '/support-policy'];

let failures = 0;
const check = async (name, fn) => {
  try {
    await fn();
    console.log(`ok   ${name}`);
  } catch (e) {
    failures++;
    // Assertion messages can embed a whole page; keep output readable.
    console.error(`FAIL ${name}\n     ${String(e.message).slice(0, 160)}`);
  }
};

const get = (path, init) => fetch(`${BASE}${path}`, { redirect: 'manual', ...init });

for (const locale of ['en', 'ne']) {
  for (const p of PATHS) {
    const url = `${locale === 'en' ? '' : '/ne'}${p}` || '/';
    await check(`GET ${url}`, async () => {
      const res = await get(url);
      assert.equal(res.status, 200);
      const html = await res.text();
      assert.match(html, new RegExp(`<html[^>]*lang="${locale}"`));
      assert.match(html, /<title>[^<]+<\/title>/);
      assert.match(html, /<h1[ >]/, 'has an h1');
      assert.match(html, /<main[ >]/);
      assert.match(html, /rel="alternate"[^>]*hreflang="(en|ne)"/i);
      assert.match(html, /rel="canonical"/);
      assert.match(html, /href="#main"/, 'skip link');
      if (locale === 'ne') assert.match(html, /[ऀ-ॿ]/, 'Devanagari content');
    });
  }
}

await check('English has no /en prefix: /en redirects to /', async () => {
  const res = await get('/en');
  assert.ok([307, 308].includes(res.status), `status ${res.status}`);
  assert.match(res.headers.get('location') ?? '', /\/$/);
});

await check('unknown English URL -> 404 localized page', async () => {
  const res = await get('/no-such-page');
  assert.equal(res.status, 404);
  assert.match(await res.text(), /Page not found/);
});

await check('unknown Nepali URL -> 404 in Nepali', async () => {
  const res = await get('/ne/no-such-page');
  assert.equal(res.status, 404);
  assert.match(await res.text(), /पृष्ठ फेला परेन/);
});

await check('home has Login and Get Started actions', async () => {
  const html = await (await get('/')).text();
  assert.match(html, />Login</);
  assert.match(html, />Get Started</);
});

await check('Login points at the User Portal, Get Started at /contact', async () => {
  const html = await (await get('/')).text();
  assert.match(html, /<a[^>]*href="https?:\/\/[^"]+"[^>]*>Login<\/a>/);
  assert.match(html, /<a[^>]*href="\/contact"[^>]*>Get Started<\/a>/);
});

await check('Nepali links stay under /ne', async () => {
  const html = await (await get('/ne')).text();
  assert.match(html, /href="\/ne\/about"/);
  assert.doesNotMatch(html, /href="\/about"/);
});

await check('language switcher links to the other locale of the same page', async () => {
  const html = await (await get('/about')).text();
  assert.match(html, /href="\/ne\/about"[^>]*>नेपाली</);
});

await check('status badges use text, not colour alone', async () => {
  const html = await (await get('/features')).text();
  assert.match(html, /Available/);
  assert.match(html, /Planned/);
});

await check('legal pages are marked as placeholders, not legal text', async () => {
  const html = await (await get('/privacy-policy')).text();
  assert.match(html, /not a legal document/);
  assert.match(html, /\[To be provided\]/);
});

await check('sitemap lists every page in both locales (24 URLs)', async () => {
  const xml = await (await get('/sitemap.xml')).text();
  assert.equal((xml.match(/<loc>/g) ?? []).length, 24);
  assert.match(xml, /hreflang="ne"/i);
});

await check('robots.txt references the sitemap', async () => {
  const txt = await (await get('/robots.txt')).text();
  assert.match(txt, /Sitemap: .+\/sitemap\.xml/);
});

console.log(failures ? `\n${failures} check(s) failed` : '\nall smoke checks passed');
process.exit(failures ? 1 : 0);

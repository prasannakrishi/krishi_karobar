// Checks the Flutter ARB files without needing the Flutter SDK:
//   node --test tool/l10n.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const load = (name) =>
  JSON.parse(
    readFileSync(new URL(`../lib/l10n/app_${name}.arb`, import.meta.url), 'utf8'),
  );

const en = load('en');
const ne = load('ne');

const messageKeys = (arb) =>
  Object.keys(arb).filter((k) => !k.startsWith('@'));

// Strings that are legitimately identical in both languages.
const SAME_IN_BOTH = new Set(['languageEnglish', 'languageNepali']);

const placeholders = (s) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

test('English and Nepali define exactly the same message keys', () => {
  assert.deepEqual(messageKeys(ne).sort(), messageKeys(en).sort());
});

test('locale headers are correct', () => {
  assert.equal(en['@@locale'], 'en');
  assert.equal(ne['@@locale'], 'ne');
});

test('no message is empty', () => {
  for (const arb of [en, ne]) {
    for (const key of messageKeys(arb)) {
      assert.ok(String(arb[key]).trim().length > 0, `${key} is empty`);
    }
  }
});

test('placeholders match between languages and are declared in the template', () => {
  for (const key of messageKeys(en)) {
    assert.deepEqual(placeholders(ne[key]), placeholders(en[key]), key);

    for (const name of placeholders(en[key])) {
      assert.ok(en[`@${key}`]?.placeholders?.[name], `${key}: {${name}} not declared`);
    }
  }
});

test('Nepali messages are translated (contain Devanagari) unless exempt', () => {
  for (const key of messageKeys(ne)) {
    if (SAME_IN_BOTH.has(key)) continue;
    assert.match(ne[key], /[ऀ-ॿ]/, `${key} is not Devanagari`);
  }
});

test('the approved User and Admin portal navigation is present', () => {
  const required = [
    'navDashboard', 'navActivities', 'navActivityQueue', 'navCustomers',
    'navVehicles', 'navServices', 'navPayments', 'navBills', 'navExpenses',
    'navReports', 'navSyncCenter', 'navProfile', 'navSettings',
    'navDatabaseExplorer', 'navOrganizations', 'navUsersRoles', 'navFinance',
    'navSyncMonitoring', 'navAuditLogs', 'navSystemLogs', 'navSecurity',
    'navConfiguration',
  ];
  for (const key of required) assert.ok(key in en, `missing ${key}`);
});

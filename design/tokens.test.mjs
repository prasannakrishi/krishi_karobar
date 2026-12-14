import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import test from 'node:test';

import { OUTPUTS, buildCss, buildDart, loadTokens } from './generate.mjs';

const tokens = loadTokens();

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a, b) {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

test('generated files are in sync with tokens.json', () => {
  for (const [path, expected] of [
    [OUTPUTS.dart, buildDart(tokens)],
    [OUTPUTS.css, buildCss(tokens)],
  ]) {
    assert.ok(existsSync(path), `${path} missing - run node design/generate.mjs`);
    assert.equal(readFileSync(path, 'utf8'), expected, `${path} is stale`);
  }
});

test('every declared text pair meets WCAG AA (4.5:1)', () => {
  for (const [fg, bg] of tokens.contrastPairs.pairs) {
    const ratio = contrast(tokens.color[fg], tokens.color[bg]);
    assert.ok(ratio >= 4.5, `${fg} on ${bg} is ${ratio.toFixed(2)}:1`);
  }
});

test('warning colour is not declared as a text colour (it fails AA on white)', () => {
  const textPairs = tokens.contrastPairs.pairs.flat();
  assert.ok(!textPairs.includes('warning'));
  assert.ok(contrast(tokens.color.warning, tokens.color.surfaceLight) < 4.5);
});

test('forest scale anchors on the primary colour', () => {
  assert.equal(tokens.forest['800'], tokens.color.primary);
  assert.equal(tokens.forest['900'], tokens.color.primaryDark);
  assert.equal(tokens.forest['50'], tokens.color.primaryLight);
});

test('breakpoints match the existing Flutter UResponsive cut-offs', () => {
  const src = readFileSync(
    new URL('../lib/common/widgets/u_responsive.dart', import.meta.url),
    'utf8',
  );
  assert.ok(src.includes(`>= ${tokens.breakpoint.tablet}`));
  assert.ok(src.includes(`>= ${tokens.breakpoint.desktop}`));
});

test('colours mirror the existing UColors so Android is visually unchanged', () => {
  const src = readFileSync(
    new URL('../lib/utils/constants/colors.dart', import.meta.url),
    'utf8',
  );
  const existing = {
    primary: 'primary',
    primaryDark: 'primaryDark',
    primaryLight: 'primaryLight',
    secondary: 'secondary',
    secondaryLight: 'secondaryLight',
    accent: 'accent',
    warning: 'warning',
    error: 'error',
    info: 'info',
    textPrimary: 'textPrimary',
    textSecondary: 'textSecondary',
    borderLight: 'borderLight',
    borderDark: 'borderDark',
  };
  for (const [tokenName, uName] of Object.entries(existing)) {
    const m = src.match(new RegExp(`static const ${uName} = Color\\(0xFF([0-9A-Fa-f]{6})\\)`));
    assert.ok(m, `UColors.${uName} not found`);
    assert.equal(`#${m[1].toUpperCase()}`, tokens.color[tokenName].toUpperCase(), tokenName);
  }
});

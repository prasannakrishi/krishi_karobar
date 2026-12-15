#!/usr/bin/env node
// Generates platform token files from design/tokens.json.
//
//   node design/generate.mjs          write the generated files
//   node design/generate.mjs --check  fail if a generated file is out of date
//
// No dependencies: runs with the Node version already used for the website.

import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..');

export const OUTPUTS = {
  dart: join(root, 'lib/design/design_tokens.g.dart'),
  css: join(root, 'website/src/styles/tokens.css'),
};

const HEADER = 'GENERATED FILE - DO NOT EDIT. Source: design/tokens.json';

const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);
const kebab = (s) => s.replace(/([a-z0-9])([A-Z])/g, '$1-$2').toLowerCase();
const hexToDart = (hex) => `Color(0xFF${hex.replace('#', '').toUpperCase()})`;

export function loadTokens() {
  return JSON.parse(readFileSync(join(here, 'tokens.json'), 'utf8'));
}

const entries = (obj) =>
  Object.entries(obj).filter(([key]) => !key.startsWith('$'));

export function buildDart(t) {
  const lines = [
    `// ${HEADER}`,
    '// ignore_for_file: public_member_api_docs',
    '',
    "import 'package:flutter/painting.dart';",
    '',
    '/// Design tokens shared with the website. Edit design/tokens.json and run',
    '/// `node design/generate.mjs`; never edit this file by hand.',
    'class DesignTokens {',
    '  DesignTokens._();',
    '',
  ];

  for (const [name, hex] of entries(t.color)) {
    lines.push(`  static const Color color${cap(name)} = ${hexToDart(hex)};`);
  }
  lines.push('');
  for (const [step, hex] of entries(t.forest)) {
    lines.push(`  static const Color forest${step} = ${hexToDart(hex)};`);
  }
  lines.push('');
  lines.push(`  static const String fontFamily = '${t.typography.fontFamily}';`);
  // Flutter families are declared in pubspec.yaml under their compact names
  // (e.g. "NotoSansDevanagari"); generic CSS names such as system-ui are web-only.
  const flutterFallback = t.typography.fontFamilyFallback
    .filter((f) => !['system-ui', 'sans-serif'].includes(f))
    .map((f) => f.replace(/\s+/g, ''));
  lines.push(
    `  static const List<String> fontFamilyFallback = [${flutterFallback.map((f) => `'${f}'`).join(', ')}];`,
  );
  for (const [name, s] of entries(t.typography.scale)) {
    lines.push(`  static const double type${cap(name)}Size = ${s.size};`);
    lines.push(`  static const double type${cap(name)}LineHeight = ${s.lineHeight};`);
    lines.push(`  static const FontWeight type${cap(name)}Weight = FontWeight.w${s.weight};`);
  }
  lines.push('');
  for (const [name, v] of entries(t.spacing)) {
    lines.push(`  static const double space${cap(name)} = ${v};`);
  }
  for (const [name, v] of entries(t.radius)) {
    lines.push(`  static const double radius${cap(name)} = ${v};`);
  }
  for (const [name, v] of entries(t.breakpoint)) {
    lines.push(`  static const double breakpoint${cap(name)} = ${v};`);
  }
  for (const [name, v] of entries(t.layout)) {
    lines.push(`  static const double layout${cap(name)} = ${v};`);
  }
  lines.push('}', '');
  return lines.join('\n');
}

export function buildCss(t) {
  const out = [`/* ${HEADER} */`, '', '@theme {'];

  for (const [name, hex] of entries(t.color)) {
    out.push(`  --color-${kebab(name)}: ${hex};`);
  }
  for (const [step, hex] of entries(t.forest)) {
    out.push(`  --color-forest-${step}: ${hex};`);
  }
  out.push('');

  const stack = [t.typography.fontFamily, ...t.typography.fontFamilyFallback]
    .map((f) => (/\s/.test(f) ? `"${f}"` : f))
    .join(', ');
  out.push(`  --font-sans: ${stack};`, '');

  for (const [name, s] of entries(t.typography.scale)) {
    const n = kebab(name);
    out.push(`  --text-${n}: ${s.size / 16}rem;`);
    out.push(`  --text-${n}--line-height: ${s.lineHeight};`);
    out.push(`  --text-${n}--font-weight: ${s.weight};`);
  }
  out.push('');

  for (const [name, v] of entries(t.radius)) {
    out.push(`  --radius-${kebab(name)}: ${v}px;`);
  }
  out.push('');

  // Same cut-offs as Flutter's UResponsive; replaces Tailwind's defaults so
  // there is exactly one definition of "tablet" and "desktop".
  out.push('  --breakpoint-*: initial;');
  for (const [name, v] of entries(t.breakpoint)) {
    out.push(`  --breakpoint-${kebab(name)}: ${v}px;`);
  }
  out.push('}', '', ':root {');
  for (const [name, v] of entries(t.spacing)) {
    out.push(`  --space-${kebab(name)}: ${v}px;`);
  }
  for (const [name, v] of entries(t.layout)) {
    out.push(`  --layout-${kebab(name)}: ${v}px;`);
  }
  out.push('}', '');
  return out.join('\n');
}

function main() {
  const check = process.argv.includes('--check');
  const tokens = loadTokens();
  const files = [
    [OUTPUTS.dart, buildDart(tokens)],
    [OUTPUTS.css, buildCss(tokens)],
  ];

  let stale = false;
  for (const [path, content] of files) {
    if (check) {
      const current = existsSync(path) ? readFileSync(path, 'utf8') : null;
      if (current !== content) {
        console.error(`out of date: ${path}`);
        stale = true;
      }
    } else {
      writeFileSync(path, content);
      console.log(`wrote ${path}`);
    }
  }

  if (check) {
    if (stale) {
      console.error('Run: node design/generate.mjs');
      process.exit(1);
    }
    console.log('design tokens are up to date');
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main();

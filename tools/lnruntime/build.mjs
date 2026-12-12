// Bundles src/runtime.js into a single script for QuickJS and copies it into the Flutter assets.
import { build } from 'esbuild';
import { copyFileSync, mkdirSync } from 'node:fs';

const out = 'dist/ln_runtime.js';
await build({
  entryPoints: ['src/runtime.js'],
  bundle: true,
  format: 'iife',
  platform: 'neutral',
  mainFields: ['module', 'main'],
  target: 'es2020',
  minify: true,
  legalComments: 'none',
  outfile: out,
  logLevel: 'warning',
});
mkdirSync('../../assets/js', { recursive: true });
copyFileSync(out, '../../assets/js/ln_runtime.js');
console.log('built', out);

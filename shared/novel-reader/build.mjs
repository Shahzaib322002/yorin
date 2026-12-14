// Builds dist/novel-reader.{js,css} and dist/reader.html. Run: node build.mjs
import { build } from 'esbuild';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const dist = join(here, 'dist');
mkdirSync(dist, { recursive: true });

await build({
  entryPoints: { 'novel-reader': join(here, 'src/entry.ts') },
  outdir: dist,
  bundle: true,
  minify: true,
  format: 'iife',
  target: ['es2020', 'safari14', 'chrome90'],
  legalComments: 'none',
  logLevel: 'info',
});

const html = `<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta http-equiv="Content-Security-Policy" content="base-uri 'none'; form-action 'none'; connect-src 'self'">
<title>Reader</title>
<link rel="stylesheet" href="novel-reader.css">
</head>
<body>
<script src="novel-reader.js"></script>
</body>
</html>
`;
writeFileSync(join(dist, 'reader.html'), html);

// Regenerates src/lib/ds/tokens/tokens.{css,json}: `pnpm tokens`.
import { writeFileSync } from 'node:fs';
import { tokensCss, tokensJson } from '../src/lib/ds/tokens/css.ts';

const dir = new URL('../src/lib/ds/tokens/', import.meta.url);
writeFileSync(new URL('tokens.css', dir), tokensCss());
writeFileSync(new URL('tokens.json', dir), JSON.stringify(tokensJson(), null, 2) + '\n');
console.log('tokens.css and tokens.json written');

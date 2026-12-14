import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const fixtures = join(here, '../../../contracts/fixtures/novels');
export const readFixture = (rel: string) => readFileSync(join(fixtures, rel), 'utf8');

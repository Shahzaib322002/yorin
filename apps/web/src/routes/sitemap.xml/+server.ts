import { site } from '$lib/site.ts';

export const prerender = true;

/**
 * Every page, found from the route files so a new page is never left out. `/404` (served as `404.html`) and
 * routes with parameters are skipped; route groups `(name)` don't appear in URLs.
 */
const pages = Object.keys(import.meta.glob('/src/routes/**/+page.svelte'))
  .map((file) =>
    file
      .replace(/^\/src\/routes/, '')
      .replace(/\/\+page\.svelte$/, '')
      .replace(/\/\([^)]+\)/g, ''),
  )
  .map((path) => path || '/')
  .filter((path) => path !== '/404' && !path.includes('['))
  .sort((a, b) => (a === '/' ? -1 : b === '/' ? 1 : a.localeCompare(b)));

export function GET() {
  const urls = pages.map((p) => `  <url><loc>${site.origin}${p}</loc></url>`).join('\n');
  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls}
</urlset>
`;
  return new Response(xml, { headers: { 'Content-Type': 'application/xml' } });
}

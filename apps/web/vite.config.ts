import adapter from '@sveltejs/adapter-static';
import { sveltekit } from '@sveltejs/kit/vite';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  plugins: [
    sveltekit({
      // Every page is prerendered to plain HTML (docs/WEBSITE_PLAN.md W1). The /404 route becomes `404.html`,
      // which Cloudflare Pages serves for unknown paths.
      adapter: adapter(),
      paths: { origin: 'https://yorin.app' },
      prerender: { handleHttpError: 'fail', handleMissingId: 'fail' },
      // Written as a <meta> tag with hashes of SvelteKit's inline scripts. Nothing loads from another origin.
      csp: {
        mode: 'hash',
        directives: {
          'default-src': ['self'],
          'script-src': ['self'],
          'style-src': ['self', 'unsafe-inline'],
          'img-src': ['self', 'data:'],
          'font-src': ['self'],
          'connect-src': ['self'],
          'manifest-src': ['self'],
          'object-src': ['none'],
          'base-uri': ['self'],
          'form-action': ['self'],
        },
      },
    }),
  ],
  // `$lib` as before SvelteKit 3 (mirrored in tsconfig `paths`).
  resolve: { alias: { $lib: fileURLToPath(new URL('./src/lib', import.meta.url)) } },
  server: { port: 5180, strictPort: true },
  preview: { port: 5181, strictPort: true },
  test: {
    include: ['src/**/*.test.ts'],
    environment: 'node',
  },
});

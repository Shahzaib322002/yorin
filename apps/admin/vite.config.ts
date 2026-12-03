import adapter from '@sveltejs/adapter-cloudflare';
import { sveltekit } from '@sveltejs/kit/vite';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [
    sveltekit({
      // Server-rendered on Cloudflare Workers; the service-role key only ever exists in the worker's secrets.
      adapter: adapter(),
      csrf: { trustedOrigins: [] },
    }),
  ],
  resolve: { alias: { $lib: fileURLToPath(new URL('./src/lib', import.meta.url)) } },
  server: { port: 5190, strictPort: true },
});

import { redirect } from '@sveltejs/kit';
import type { Handle } from '@sveltejs/kit/hooks';
import { dev } from '$app/env';
import * as env from '$app/env/private';
import { adminEmail } from '$lib/server/session';

const OPEN = ['/login', '/auth/callback', '/logout'];

/**
 * Every page needs a signed-in admin: Google via the yorin Supabase project, and the account's email must be in
 * ADMIN_EMAILS (checked on the server for every request). In `vite dev`, ADMIN_DEV_EMAIL skips the sign-in.
 */
export const handle: Handle = async ({ event, resolve }) => {
  const path = event.url.pathname;
  if (!OPEN.some((p) => path === p || path.startsWith(`${p}/`))) {
    const email = dev && env.ADMIN_DEV_EMAIL ? env.ADMIN_DEV_EMAIL : await adminEmail(event.cookies);
    if (!email) redirect(303, '/login');
    event.locals.admin = email;
  }
  const response = await resolve(event);
  response.headers.set('X-Frame-Options', 'DENY');
  // Not no-referrer: with it, browsers send `Origin: null` on form posts and SvelteKit's CSRF check refuses them.
  response.headers.set('Referrer-Policy', 'same-origin');
  response.headers.set('Cache-Control', 'no-store');
  return response;
};

import { redirect } from '@sveltejs/kit';
import * as env from '$app/env/private';
import { PKCE, pkcePair } from '$lib/server/session';

export const GET = async ({ url, cookies }) => {
  const { verifier, challenge } = await pkcePair();
  cookies.set(PKCE, verifier, { path: '/auth', httpOnly: true, secure: true, sameSite: 'lax', maxAge: 600 });
  const authorize = new URL(`${env.SUPABASE_URL}/auth/v1/authorize`);
  authorize.searchParams.set('provider', 'google');
  authorize.searchParams.set('redirect_to', `${url.origin}/auth/callback`);
  authorize.searchParams.set('code_challenge', challenge);
  authorize.searchParams.set('code_challenge_method', 's256');
  // SvelteKit 3 blocks other origins unless allowed; this one is our own Supabase project.
  redirect(303, authorize.toString(), { external: true });
};

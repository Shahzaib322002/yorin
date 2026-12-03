import { redirect } from '@sveltejs/kit';
import { allowed, exchangeCode, PKCE, store } from '$lib/server/session';

export const GET = async ({ url, cookies }) => {
  const code = url.searchParams.get('code');
  const verifier = cookies.get(PKCE);
  cookies.delete(PKCE, { path: '/auth' });
  if (!code || !verifier) redirect(303, '/login?error=expired');
  const tokens = await exchangeCode(code, verifier);
  if (!tokens) redirect(303, '/login?error=failed');
  if (!allowed(tokens.user?.email)) redirect(303, '/login?error=denied');
  store(cookies, tokens);
  redirect(303, '/');
};

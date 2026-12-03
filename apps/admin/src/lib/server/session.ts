import type { Cookies } from '@sveltejs/kit';
import * as env from '$app/env/private';
import { db } from './supabase';

/**
 * Sign-in for the admin: Google through the yorin Supabase project (PKCE), then the server checks the account's
 * email against ADMIN_EMAILS. Tokens live in httpOnly cookies; the access token is verified with Supabase on every
 * request and refreshed from the refresh token when it expires.
 */
const AT = 'yorin_admin_at';
const RT = 'yorin_admin_rt';
export const PKCE = 'yorin_admin_pkce';

export function allowed(email: string | null | undefined): boolean {
  if (!email) return false;
  const list = (env.ADMIN_EMAILS ?? '')
    .split(',')
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  return list.includes(email.toLowerCase());
}

function b64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
}

export async function pkcePair() {
  const verifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  return { verifier, challenge: b64url(digest) };
}

type Tokens = { access_token: string; refresh_token: string; expires_in: number; user?: { email?: string } };

async function token(grant: 'pkce' | 'refresh_token', body: object): Promise<Tokens | null> {
  const res = await fetch(`${env.SUPABASE_URL}/auth/v1/token?grant_type=${grant}`, {
    method: 'POST',
    headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  return res.ok ? ((await res.json()) as Tokens) : null;
}

export const exchangeCode = (code: string, verifier: string) =>
  token('pkce', { auth_code: code, code_verifier: verifier });

export function store(cookies: Cookies, t: Tokens) {
  const base = { path: '/', httpOnly: true, secure: true, sameSite: 'lax' as const };
  cookies.set(AT, t.access_token, { ...base, maxAge: t.expires_in });
  cookies.set(RT, t.refresh_token, { ...base, maxAge: 60 * 60 * 24 * 14 });
}

export function clear(cookies: Cookies) {
  cookies.delete(AT, { path: '/' });
  cookies.delete(RT, { path: '/' });
}

/** The signed-in admin's email, or null (refreshing the session when the access token has expired). */
export async function adminEmail(cookies: Cookies): Promise<string | null> {
  const at = cookies.get(AT);
  if (at) {
    const { data } = await db().auth.getUser(at);
    if (data.user && allowed(data.user.email)) return data.user.email!;
  }
  const rt = cookies.get(RT);
  if (!rt) return null;
  const t = await token('refresh_token', { refresh_token: rt });
  if (!t || !allowed(t.user?.email)) {
    clear(cookies);
    return null;
  }
  store(cookies, t);
  return t.user!.email!;
}

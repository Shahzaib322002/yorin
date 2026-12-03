import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import * as env from '$app/env/private';

let client: SupabaseClient | null = null;

/** The service-role client. Server only: this module lives under $lib/server, so SvelteKit refuses to bundle it
 * into the browser. */
export function db(): SupabaseClient {
  if (client) return client;
  const url = env.SUPABASE_URL;
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error('SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be set');
  client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  return client;
}

/** Records an admin action. */
export async function audit(actor: string, action: string, target: string | null, detail: object = {}) {
  await db().from('audit_log').insert({ actor, action, target, detail });
}

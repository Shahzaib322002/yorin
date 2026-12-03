import { fail } from '@sveltejs/kit';
import { audit, db } from '$lib/server/supabase';
import { setBetaStatus } from '$lib/server/beta';

export const load = async ({ url }) => {
  const show = url.searchParams.get('show') === 'blocked' ? 'blocked' : 'waitlist';
  const [{ data: users, error }, { data: settings }] = await Promise.all([
    db()
      .from('admin_users')
      .select(
        'id, email, display_name, provider, created_at, last_seen, devices, beta_status, beta_decided_at',
      )
      .eq('beta_status', show)
      .order('created_at', { ascending: true })
      .limit(500),
    db().from('beta_settings').select('gate_on, auto_approve_cap').maybeSingle(),
  ]);
  if (error) throw error;
  return { show, users: users ?? [], settings: settings ?? { gate_on: true, auto_approve_cap: null } };
};

const decide =
  (status: 'approved' | 'blocked' | 'waitlist') =>
  async ({ request, locals }: { request: Request; locals: App.Locals }) => {
    const id = String((await request.formData()).get('id') ?? '');
    const e = await setBetaStatus(locals.admin ?? 'unknown', id, status);
    if (e) return fail(400, { message: e });
    return {
      message:
        status === 'approved' ? 'Approved.' : status === 'blocked' ? 'Denied.' : 'Back on the waitlist.',
    };
  };

export const actions = {
  approve: decide('approved'),
  deny: decide('blocked'),
  waitlist: decide('waitlist'),
  settings: async ({ request, locals }) => {
    const f = await request.formData();
    const raw = String(f.get('cap') ?? '').trim();
    const cap = raw === '' ? null : Number(raw);
    if (cap !== null && (!Number.isInteger(cap) || cap < 0 || cap > 1_000_000)) {
      return fail(400, { message: 'The cap is a whole number (empty = off).' });
    }
    const gate_on = f.get('gate_on') === 'on';
    const { error } = await db()
      .from('beta_settings')
      .update({ auto_approve_cap: cap, gate_on, updated_at: new Date().toISOString() })
      .eq('id', true);
    if (error) return fail(500, { message: error.message });
    await audit(locals.admin ?? 'unknown', 'beta_settings', null, { auto_approve_cap: cap, gate_on });
    return { message: 'Saved.' };
  },
};

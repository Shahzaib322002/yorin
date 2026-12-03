import { error, fail, redirect } from '@sveltejs/kit';
import { audit, db } from '$lib/server/supabase';
import { setBetaStatus } from '$lib/server/beta';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const load = async ({ params }) => {
  if (!UUID.test(params.id)) error(404, 'No such user');
  const [{ data: user }, { data: devices }, { data: friends }, { data: audit }] = await Promise.all([
    db().from('admin_users').select('*').eq('id', params.id).maybeSingle(),
    db().from('devices').select('*').eq('user_id', params.id).order('last_seen', { ascending: false }),
    db()
      .from('friendships')
      .select('requester, addressee, status, created_at')
      .or(`requester.eq.${params.id},addressee.eq.${params.id}`),
    db()
      .from('audit_log')
      .select('*')
      .eq('target', params.id)
      .order('created_at', { ascending: false })
      .limit(20),
  ]);
  if (!user) error(404, 'No such user');
  return { user, devices: devices ?? [], friends: friends ?? [], audit: audit ?? [] };
};

export const actions = {
  approve: async ({ params, locals }) => {
    const e = await setBetaStatus(locals.admin ?? 'unknown', params.id, 'approved');
    return e ? fail(400, { message: e }) : { message: 'Approved for the beta.' };
  },
  deny: async ({ params, locals }) => {
    const e = await setBetaStatus(locals.admin ?? 'unknown', params.id, 'blocked');
    return e ? fail(400, { message: e }) : { message: 'Sync denied.' };
  },
  ban: async ({ params, locals, request }) => {
    const reason = String((await request.formData()).get('reason') ?? '').slice(0, 200);
    // Long ban; Supabase rejects sign-ins and refreshes until it ends, so sessions die at their next refresh.
    const { error: e } = await db().auth.admin.updateUserById(params.id, { ban_duration: '876000h' });
    if (e) return fail(500, { message: e.message });
    await audit(locals.admin ?? 'unknown', 'ban', params.id, { reason });
    return { message: 'Banned.' };
  },
  unban: async ({ params, locals }) => {
    const { error: e } = await db().auth.admin.updateUserById(params.id, { ban_duration: 'none' });
    if (e) return fail(500, { message: e.message });
    await audit(locals.admin ?? 'unknown', 'unban', params.id);
    return { message: 'Unbanned.' };
  },
  delete: async ({ params, locals, request }) => {
    const confirm = String((await request.formData()).get('confirm') ?? '');
    if (confirm !== 'DELETE') return fail(400, { message: 'Type DELETE to confirm.' });
    const { error: e } = await db().auth.admin.deleteUser(params.id);
    if (e) return fail(500, { message: e.message });
    await audit(locals.admin ?? 'unknown', 'delete_account', params.id);
    redirect(303, '/users');
  },
};

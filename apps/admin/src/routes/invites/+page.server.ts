import { fail } from '@sveltejs/kit';
import { audit, db } from '$lib/server/supabase';

export const load = async () => {
  const { data, error } = await db()
    .from('invite_codes')
    .select('code, note, max_uses, uses, expires_at, revoked_at, created_by, created_at, last_used_at')
    .order('created_at', { ascending: false })
    .limit(500);
  if (error) throw error;
  return { codes: data ?? [] };
};

export const actions = {
  create: async ({ request, locals }) => {
    const f = await request.formData();
    const maxUses = Number(f.get('max_uses') ?? 1);
    const days = String(f.get('days') ?? '').trim();
    const note = String(f.get('note') ?? '').slice(0, 200);
    if (!Number.isInteger(maxUses) || maxUses < 1 || maxUses > 10000) {
      return fail(400, { message: 'Uses: 1 to 10000.' });
    }
    let expires_at: string | null = null;
    if (days !== '') {
      const d = Number(days);
      if (!Number.isFinite(d) || d <= 0 || d > 3650)
        return fail(400, { message: 'Expiry: 1 to 3650 days, or empty.' });
      expires_at = new Date(Date.now() + d * 86_400_000).toISOString();
    }
    // The code itself comes from the database default (8 letters and digits, no look-alikes).
    const { data, error } = await db()
      .from('invite_codes')
      .insert({ max_uses: maxUses, expires_at, note, created_by: locals.admin ?? 'unknown' })
      .select('code')
      .single();
    if (error) return fail(500, { message: error.message });
    await audit(locals.admin ?? 'unknown', 'invite_create', null, {
      code: data.code,
      max_uses: maxUses,
      expires_at,
    });
    return { message: `Created ${data.code}.`, code: data.code as string };
  },
  revoke: async ({ request, locals }) => {
    const code = String((await request.formData()).get('code') ?? '');
    const { error } = await db()
      .from('invite_codes')
      .update({ revoked_at: new Date().toISOString() })
      .eq('code', code)
      .is('revoked_at', null);
    if (error) return fail(500, { message: error.message });
    await audit(locals.admin ?? 'unknown', 'invite_revoke', null, { code });
    return { message: `Revoked ${code}.` };
  },
};

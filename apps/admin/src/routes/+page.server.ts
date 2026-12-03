import { db } from '$lib/server/supabase';

export const load = async () => {
  const [{ data: totals }, { data: recent }] = await Promise.all([
    db().from('admin_totals').select('*').single(),
    db()
      .from('admin_users')
      .select('id, email, display_name, created_at, provider')
      .order('created_at', { ascending: false })
      .limit(8),
  ]);
  return { totals: totals ?? {}, recent: recent ?? [] };
};

import { db } from '$lib/server/supabase';

export const load = async () => {
  const { data } = await db()
    .from('audit_log')
    .select('*')
    .order('created_at', { ascending: false })
    .limit(200);
  return { rows: data ?? [] };
};

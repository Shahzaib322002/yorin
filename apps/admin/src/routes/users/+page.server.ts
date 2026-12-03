import { db } from '$lib/server/supabase';

const PAGE = 50;

export const load = async ({ url }) => {
  const q = (url.searchParams.get('q') ?? '').trim();
  const p = Math.max(0, Number(url.searchParams.get('p') ?? 0) || 0);
  let query = db()
    .from('admin_users')
    .select(
      'id, email, display_name, friend_code, provider, created_at, last_seen, devices, library_items, banned_until',
      {
        count: 'exact',
      },
    )
    .order('created_at', { ascending: false })
    .range(p * PAGE, p * PAGE + PAGE - 1);
  if (q) {
    // PostgREST `or` filter; strip characters that would break its syntax.
    const s = q.replace(/[,()*%]/g, ' ').trim();
    query = query.or(`email.ilike.*${s}*,display_name.ilike.*${s}*,friend_code.ilike.*${s}*`);
  }
  const { data, count, error } = await query;
  if (error) throw error;
  return { users: data ?? [], count: count ?? 0, q, p, pages: Math.ceil((count ?? 0) / PAGE) };
};

import { audit, db } from './supabase';

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type BetaStatus = 'waitlist' | 'approved' | 'blocked';

/** Sets an account's beta status (approve or deny from the waitlist, or block later) and records it. */
export async function setBetaStatus(admin: string, userId: string, status: BetaStatus) {
  if (!UUID.test(userId)) return 'No such user.';
  const { error } = await db()
    .from('beta_access')
    .upsert({ user_id: userId, status, via: 'admin', decided_at: new Date().toISOString() });
  if (error) return error.message;
  await audit(admin, `beta_${status}`, userId);
  return null;
}

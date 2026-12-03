-- The admin views read auth.users, which service_role can't select. Let them run as their owner (no
-- security_invoker); they stay closed to anon and authenticated, open to service_role only.
alter view public.admin_users set (security_invoker = false);
alter view public.admin_totals set (security_invoker = false);
revoke all on public.admin_users from public, anon, authenticated;
revoke all on public.admin_totals from public, anon, authenticated;
grant select on public.admin_users to service_role;
grant select on public.admin_totals to service_role;

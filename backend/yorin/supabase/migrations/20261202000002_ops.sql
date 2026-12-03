-- Housekeeping and admin views for the Yorin accounts backend.

-- ── Daily cleanup ───────────────────────────────────────────────────────────────────────────
create extension if not exists pg_cron with schema pg_catalog;

create or replace function public.cleanup() returns void
language sql security definer set search_path = public as $$
  -- QR logins live 5 minutes; keep an hour for support.
  delete from device_logins where expires_at < now() - interval '1 hour';
  -- Tombstones are kept 90 days so an offline device can't bring deleted items back.
  delete from library_items where deleted and updated_at < now() - interval '90 days';
  delete from progress where deleted and updated_at < now() - interval '90 days';
  delete from categories where deleted and updated_at < now() - interval '90 days';
  -- Seen recommendations after a year, the feed after 180 days.
  delete from recommendations where seen and created_at < now() - interval '365 days';
  delete from activity where created_at < now() - interval '180 days';
$$;
revoke all on function public.cleanup() from public, anon, authenticated;

select cron.schedule('yorin-cleanup', '17 3 * * *', 'select public.cleanup()');

-- ── Admin (service role only: the admin app's server) ───────────────────────────────────────
create or replace view public.admin_users with (security_invoker = true) as
select u.id,
       u.email,
       u.created_at,
       u.last_sign_in_at,
       u.banned_until,
       coalesce(u.raw_app_meta_data ->> 'provider', '') as provider,
       p.display_name,
       p.friend_code,
       (select count(*) from devices d where d.user_id = u.id) as devices,
       (select max(d.last_seen) from devices d where d.user_id = u.id) as last_seen,
       (select count(*) from library_items l where l.user_id = u.id and not l.deleted) as library_items,
       (select count(*) from progress g where g.user_id = u.id and not g.deleted) as progress_rows,
       (select count(*) from friendships f where (f.requester = u.id or f.addressee = u.id) and f.status = 'accepted') as friends
from auth.users u
left join profiles p on p.user_id = u.id;

create or replace view public.admin_totals with (security_invoker = true) as
select (select count(*) from auth.users) as users,
       (select count(*) from auth.users where created_at > now() - interval '7 days') as new_7d,
       (select count(distinct user_id) from devices where last_seen > now() - interval '1 day') as active_1d,
       (select count(distinct user_id) from devices where last_seen > now() - interval '30 days') as active_30d,
       (select count(*) from devices) as devices,
       (select count(*) from library_items where not deleted) as library_items,
       (select count(*) from progress where not deleted) as progress_rows,
       (select count(*) from friendships where status = 'accepted') as friendships,
       (select count(*) from recommendations) as recommendations;

revoke all on public.admin_users from public, anon, authenticated;
revoke all on public.admin_totals from public, anon, authenticated;
grant select on public.admin_users to service_role;
grant select on public.admin_totals to service_role;

-- Devices: touch last_seen on every sync (called by clients after a successful sync).
create or replace function public.touch_device(p_id uuid, p_app_version text default null) returns void
language sql security definer set search_path = public as $$
  update devices set last_seen = now(), app_version = coalesce(p_app_version, app_version)
  where id = p_id and user_id = auth.uid();
$$;
revoke all on function public.touch_device(uuid, text) from public, anon;
grant execute on function public.touch_device(uuid, text) to authenticated;

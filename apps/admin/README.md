# Yorin admin

Private admin for the Yorin accounts backend (`backend/yorin`): totals, user search, a user's devices and library
size, ban / unban / delete (every action goes to `audit_log`), and the audit log. SvelteKit on Cloudflare Workers.

**Never deployed by an agent.** The repo holds no secrets for it: the Supabase service-role key and the admin
allowlist are Worker secrets set by the owner. It sits behind two locks: Cloudflare Access (Zero Trust › Access ›
Applications: `admin.yorin.app`, policy "Emails: the maintainer") and the `ADMIN_EMAILS` allowlist checked in `src/hooks.server.ts` against the email Access forwards.

## Run locally

```
cd apps/admin
npx -y pnpm@12.23.0 install
printf 'SUPABASE_URL=https://slbxukvxtlcyyhywrtjn.supabase.co\nADMIN_EMAILS=you@example.com\nADMIN_DEV_EMAIL=you@example.com\n' > .env
# add SUPABASE_SERVICE_ROLE_KEY=… to .env yourself (Supabase › Project Settings › API keys). .env is gitignored.
npx -y pnpm@12.23.0 dev     # http://localhost:5190
```

## Deploy (owner)

1. Set the two secrets (they never go in the repo; `wrangler deploy` keeps secrets, unlike dashboard vars):
   ```
   npx wrangler secret put SUPABASE_SERVICE_ROLE_KEY   # paste the service-role key
   npx wrangler secret put ADMIN_EMAILS                # comma-separated Google emails allowed in
   ```
2. `npx -y pnpm@12.23.0 build && npx wrangler deploy`
3. Cloudflare › Workers › yorin-admin › Domains: add `admin.yorin.app`.
4. Zero Trust › Access › Applications › Add (self-hosted) for `admin.yorin.app`, allow only your email.

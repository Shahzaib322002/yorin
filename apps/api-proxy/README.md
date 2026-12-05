# api.yorin.app

The Yorin account API on Yorin's own domain. A Cloudflare Worker forwards the Supabase API paths
(`/auth/v1`, `/rest/v1`, `/realtime/v1` WebSockets included, `/storage/v1`, `/functions/v1`, `/graphql/v1`) to the
`yorin` Supabase project. Everything else gets 404. Nothing is stored or logged by the Worker.

**Why:** some networks can't reach `*.supabase.co`. The usual causes are ISP or ad-blocking DNS that can't resolve
it, and country or ISP blocks on the domain. `yorin.app` is served by Cloudflare and reachable almost everywhere.

## Deploy (owner)

```sh
cd apps/api-proxy
npx wrangler deploy          # creates the yorin-api Worker on api.yorin.app (custom domain)
curl https://api.yorin.app/health
```

Then set the repository variable `YORIN_ACCOUNT_URL` to `https://api.yorin.app` in the public `yorinapp/yorin`
repo (Settings › Secrets and variables › Actions › Variables) and in your local account config. The release
workflows build that into all three apps. The key (`YORIN_ACCOUNT_KEY`) stays the same.

## Notes

- **Per-IP limits:** the client's IP is forwarded as `X-Forwarded-For`, so Supabase's per-IP limits still apply per
  user. Watch the auth logs after switching. If sign-ins start hitting rate limits, raise them in Supabase
  (Auth › Rate limits).
- **Google sign-in:** OAuth still uses Supabase's own callback URL, the one registered with Google. API calls,
  token refresh, sync and Realtime all go through `api.yorin.app`.
- **Older app versions** keep talking to `supabase.co` directly, and both addresses work.

## Test

```sh
npm test
```

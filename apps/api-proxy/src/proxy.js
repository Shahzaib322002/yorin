// api.yorin.app: forwards the Yorin account API to the Supabase project, so the apps talk to yorin.app instead of
// *.supabase.co (blocked or unresolvable on some networks). Only Supabase's API paths pass; nothing is stored.

/** The Supabase API paths the apps use. Anything else is answered here with 404. */
export const PREFIXES = ["/auth/v1/", "/rest/v1/", "/realtime/v1/", "/storage/v1/", "/functions/v1/", "/graphql/v1/"];

/** Request headers never forwarded: the edge's own and the original host. */
const DROP = ["host", "cf-connecting-ip", "cf-ipcountry", "cf-ray", "cf-visitor", "x-real-ip", "x-forwarded-proto"];

/** Whether `path` is one of the Supabase API paths. */
export function allowed(path) {
  return PREFIXES.some((p) => path === p.slice(0, -1) || path.startsWith(p));
}

/**
 * The upstream request for `request`, or null when its path isn't forwarded. The client's IP goes along as
 * X-Forwarded-For so Supabase's per-IP limits (sign-in emails, auth) count each user, not this proxy.
 */
export function upstream(request, supabaseUrl) {
  const url = new URL(request.url);
  if (!allowed(url.pathname)) return null;
  const base = new URL(supabaseUrl);
  const target = new URL(url.pathname + url.search, base);
  const headers = new Headers();
  for (const [k, v] of request.headers) {
    if (!DROP.includes(k.toLowerCase())) headers.set(k, v);
  }
  const client = request.headers.get("cf-connecting-ip");
  if (client) headers.set("x-forwarded-for", client);
  return new Request(target, {
    method: request.method,
    headers,
    body: request.method === "GET" || request.method === "HEAD" ? undefined : request.body,
    // A streamed body needs half duplex (required by the fetch spec in Node; harmless on Workers).
    duplex: "half",
    redirect: "manual",
  });
}

/** Rewrites a Location pointing at the Supabase host to this host, so follow-up requests stay on yorin.app. */
export function rewriteLocation(location, supabaseUrl, publicOrigin) {
  if (!location) return location;
  const base = new URL(supabaseUrl);
  try {
    const u = new URL(location, base);
    if (u.host !== base.host) return location;
    return publicOrigin + u.pathname + u.search + u.hash;
  } catch {
    return location;
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/" || url.pathname === "/health") {
      return new Response("Yorin account API\n", { headers: { "content-type": "text/plain; charset=utf-8" } });
    }
    const req = upstream(request, env.SUPABASE_URL);
    if (!req) return new Response("Not found\n", { status: 404 });
    // WebSocket upgrades (Realtime) pass straight through: the Workers runtime proxies them via fetch.
    if (request.headers.get("upgrade")?.toLowerCase() === "websocket") {
      return fetch(new Request(req, { headers: req.headers }));
    }
    const res = await fetch(req);
    const location = res.headers.get("location");
    if (!location) return res;
    const headers = new Headers(res.headers);
    headers.set("location", rewriteLocation(location, env.SUPABASE_URL, url.origin));
    return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
  },
};

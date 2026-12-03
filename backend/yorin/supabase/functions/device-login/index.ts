// QR device login ("Sign in with your phone"), docs/ACCOUNTS_PLAN.md.
//
// POST { action: "start", device_name, platform }      (no auth)  -> { code, pair_code, expires_at }
// POST { action: "approve", code }                      (phone's user JWT) -> { ok, device_name, platform }
// POST { action: "poll", code }                         (no auth)  -> { status: "pending" | "expired" }
//                                                         or { status: "approved", token_hash, email }
//   The new device then calls POST /auth/v1/verify { type: "magiclink", token_hash } and gets its own session.
//   `token_hash` is single-use and expires with Supabase's OTP expiry; it is handed out once, then the row is gone.
//
// The code travels only in the QR; the server stores its SHA-256. The pair code (4 digits) is shown on both
// screens so the user can check they approve the right device.
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const url = Deno.env.get("SUPABASE_URL")!;
const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function randomCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(24));
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const PLATFORMS = new Set(["ios", "android", "tv", "desktop"]);

// The caller's address as the Supabase edge sees it (first hop of x-forwarded-for).
function clientIp(req: Request): string {
  const forwarded = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  return forwarded || req.headers.get("cf-connecting-ip") || req.headers.get("x-real-ip") || "unknown";
}

// public.rate_limit_hit (migration 20261202000004): null while under the limit, else a 429 response.
async function limited(subject: string, bucket: string, window: string, max: number): Promise<Response | null> {
  const { error } = await service.rpc("rate_limit_hit", {
    p_subject: subject,
    p_bucket: bucket,
    p_window: window,
    p_max: max,
    p_what: "too many sign-in requests",
  });
  if (!error) return null;
  if (error.code === "PT429") return json({ error: "rate_limited", message: error.message }, 429);
  // The limiter itself failing must not lock everyone out.
  console.error("rate_limit_hit", error.message);
  return null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "method" }, 405);
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "bad_json" }, 400);
  }
  const action = String(body.action ?? "");

  if (action === "start") {
    const platform = String(body.platform ?? "");
    if (!PLATFORMS.has(platform)) return json({ error: "platform" }, 400);
    // A QR code lives 5 minutes; a household behind one address rarely needs more than a few.
    const ip = `ip:${clientIp(req)}`;
    const refused = await limited(ip, "device_login_start:10min", "10 minutes", 20) ??
      await limited(ip, "device_login_start:day", "1 day", 200);
    if (refused) return refused;
    const code = randomCode();
    const pair = String(crypto.getRandomValues(new Uint32Array(1))[0] % 10000).padStart(4, "0");
    // Old requests go away whenever a new one starts.
    await service.from("device_logins").delete().lt("expires_at", new Date().toISOString());
    const { data, error } = await service.from("device_logins").insert({
      code_hash: await sha256(code),
      pair_code: pair,
      device_name: String(body.device_name ?? "").slice(0, 60),
      platform,
    }).select("expires_at").single();
    if (error) return json({ error: "store" }, 500);
    return json({ code, pair_code: pair, expires_at: data.expires_at });
  }

  const code = String(body.code ?? "");
  if (code.length < 20 || code.length > 64) return json({ error: "code" }, 400);
  const codeHash = await sha256(code);
  const { data: row } = await service.from("device_logins").select("*").eq("code_hash", codeHash).maybeSingle();
  const expired = !row || new Date(row.expires_at).getTime() < Date.now();

  if (action === "approve") {
    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: userData, error } = await service.auth.getUser(jwt);
    if (error || !userData.user) return json({ error: "auth" }, 401);
    const refused = await limited(userData.user.id, "device_login_approve:hour", "1 hour", 30);
    if (refused) return refused;
    if (expired) return json({ error: "expired" }, 410);
    if (row.status !== "pending") return json({ error: "used" }, 409);
    const email = userData.user.email;
    if (!email) return json({ error: "no_email" }, 400);
    const { data: link, error: linkError } = await service.auth.admin.generateLink({ type: "magiclink", email });
    if (linkError || !link.properties?.hashed_token) return json({ error: "link" }, 500);
    await service.from("device_logins").update({
      status: "approved",
      user_id: userData.user.id,
      token_hash: link.properties.hashed_token,
    }).eq("code_hash", codeHash).eq("status", "pending");
    return json({ ok: true, device_name: row.device_name, platform: row.platform, pair_code: row.pair_code });
  }

  if (action === "poll") {
    if (expired) return json({ status: "expired" });
    if (row.status !== "approved" || !row.token_hash) return json({ status: "pending" });
    // Hand the token out once.
    const { data: consumed } = await service.from("device_logins").delete().eq("code_hash", codeHash)
      .eq("status", "approved").select("token_hash, user_id");
    if (!consumed?.length) return json({ status: "pending" });
    const { data: user } = await service.auth.admin.getUserById(consumed[0].user_id);
    return json({ status: "approved", token_hash: consumed[0].token_hash, email: user.user?.email ?? null });
  }

  return json({ error: "action" }, 400);
});

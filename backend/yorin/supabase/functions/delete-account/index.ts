// Delete my account: removes the auth user, which cascades to every row of theirs (profiles, sync tables,
// friendships, recommendations, activity, devices). Logged in audit_log without personal data.
// POST (user JWT) { confirm: "DELETE" } -> { ok: true }
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const service = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "method" }, 405);
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data, error } = await service.auth.getUser(jwt);
  if (error || !data.user) return json({ error: "auth" }, 401);
  const body = await req.json().catch(() => ({}));
  if (body.confirm !== "DELETE") return json({ error: "confirm" }, 400);
  const { error: deleteError } = await service.auth.admin.deleteUser(data.user.id);
  if (deleteError) return json({ error: "delete" }, 500);
  await service.from("audit_log").insert({ actor: "self", action: "delete_account", target: data.user.id });
  return json({ ok: true });
});

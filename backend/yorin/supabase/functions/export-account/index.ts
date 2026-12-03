// Export my data (GDPR): everything stored for the signed-in user as one JSON document.
// GET or POST (user JWT) -> application/json attachment.
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const service = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

async function all(table: string, column: string, id: string) {
  const rows: unknown[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await service.from(table).select("*").eq(column, id).range(from, from + 999);
    if (error) throw error;
    rows.push(...(data ?? []));
    if (!data || data.length < 1000) return rows;
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data, error } = await service.auth.getUser(jwt);
  if (error || !data.user) {
    return new Response(JSON.stringify({ error: "auth" }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });
  }
  const id = data.user.id;
  const sentTo = await all("recommendations", "recipient", id);
  const doc = {
    exported_at: new Date().toISOString(),
    account: { id, email: data.user.email, created_at: data.user.created_at, providers: data.user.app_metadata?.providers ?? [] },
    profile: (await all("profiles", "user_id", id))[0] ?? null,
    devices: await all("devices", "user_id", id),
    library: await all("library_items", "user_id", id),
    progress: await all("progress", "user_id", id),
    categories: await all("categories", "user_id", id),
    friendships: [...(await all("friendships", "requester", id)), ...(await all("friendships", "addressee", id))],
    recommendations_sent: await all("recommendations", "sender", id),
    recommendations_received: sentTo,
    activity: await all("activity", "user_id", id),
  };
  return new Response(JSON.stringify(doc, null, 2), {
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Content-Disposition": `attachment; filename="yorin-account-${new Date().toISOString().slice(0, 10)}.json"`,
    },
  });
});

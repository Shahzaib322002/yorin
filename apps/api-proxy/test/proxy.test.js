import assert from "node:assert/strict";
import { test } from "node:test";
import proxy, { allowed, rewriteLocation, upstream } from "../src/proxy.js";

const SUPA = "https://example-ref.supabase.co";

test("only Supabase API paths are forwarded", () => {
  assert.ok(allowed("/auth/v1/token"));
  assert.ok(allowed("/rest/v1/profiles"));
  assert.ok(allowed("/realtime/v1/websocket"));
  assert.ok(allowed("/storage/v1/object/public/a.png"));
  assert.ok(allowed("/functions/v1/hello"));
  assert.ok(!allowed("/"));
  assert.ok(!allowed("/auth/v2/x"));
  assert.ok(!allowed("/admin"));
  assert.ok(!allowed("/rest/v10/x"));
});

test("the upstream request keeps method, path, query, body headers and the client IP", () => {
  const req = new Request("https://api.yorin.app/rest/v1/progress?select=*", {
    method: "POST",
    headers: { apikey: "pk", authorization: "Bearer t", host: "api.yorin.app", "cf-connecting-ip": "203.0.113.9" },
    body: "{}",
  });
  const up = upstream(req, SUPA);
  assert.equal(up.url, "https://example-ref.supabase.co/rest/v1/progress?select=*");
  assert.equal(up.method, "POST");
  assert.equal(up.headers.get("apikey"), "pk");
  assert.equal(up.headers.get("authorization"), "Bearer t");
  assert.equal(up.headers.get("cf-connecting-ip"), null);
  assert.equal(up.headers.get("x-forwarded-for"), "203.0.113.9");
  assert.equal(up.redirect, "manual");
});

test("redirects to the Supabase host come back on the public host; others are left alone", () => {
  const pub = "https://api.yorin.app";
  assert.equal(rewriteLocation(`${SUPA}/auth/v1/callback?x=1`, SUPA, pub), `${pub}/auth/v1/callback?x=1`);
  assert.equal(rewriteLocation("https://accounts.google.com/o/oauth2?a=b", SUPA, pub), "https://accounts.google.com/o/oauth2?a=b");
  assert.equal(rewriteLocation("yorin://auth#token", SUPA, pub), "yorin://auth#token");
  assert.equal(rewriteLocation(null, SUPA, pub), null);
});

test("unknown paths get 404 without reaching Supabase", async () => {
  const calls = [];
  globalThis.fetch = async (r) => (calls.push(r), new Response("up"));
  const res = await proxy.fetch(new Request("https://api.yorin.app/admin"), { SUPABASE_URL: SUPA });
  assert.equal(res.status, 404);
  assert.equal(calls.length, 0);
});

test("API calls are forwarded and a Supabase-host redirect is rewritten", async () => {
  globalThis.fetch = async (r) =>
    new Response(null, { status: 302, headers: { location: `${SUPA}/auth/v1/verify?t=1` } });
  const res = await proxy.fetch(new Request("https://api.yorin.app/auth/v1/authorize?provider=google"), {
    SUPABASE_URL: SUPA,
  });
  assert.equal(res.status, 302);
  assert.equal(res.headers.get("location"), "https://api.yorin.app/auth/v1/verify?t=1");
});

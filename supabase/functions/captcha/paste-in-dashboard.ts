// ONE-FILE version of the "captcha" function, for pasting into Supabase → Edge Functions → Deploy a new function → Via Editor.
// Name the function exactly: captcha   After deploying: open the function → Details/Settings → turn "Verify JWT" OFF → Save.
// Generated from core.js + index.ts by source/tools/paste-functions.mjs. Do not edit by hand.


// Gamer's House · Turnstile check (runs inside a Supabase Edge Function, and in Node for tests).
// The browser sends { token, action }. We ask Cloudflare if the token is real (server side, with the secret key),
// then ask the database for a one-time pass. The pass is what create_order_checked / post_order_message_checked need.
// The secret key is read from the database (Admin → Spam protection) or the TURNSTILE_SECRET env var.

const VERIFY = "https://challenges.cloudflare.com/turnstile/v0/siteverify";
const ACTIONS = new Set(["order", "chat"]);
const cors = { "access-control-allow-origin": "*", "access-control-allow-methods": "POST, OPTIONS", "access-control-allow-headers": "content-type, apikey, authorization, x-client-info" };
const reply = (obj, status = 200) => new Response(JSON.stringify(obj), { status, headers: { ...cors, "content-type": "application/json" } });

function makeHandler(env, fetchFn = fetch) {
  const db = async (fn, args) => {
    const r = await fetchFn(`${env.SUPABASE_URL}/rest/v1/rpc/${fn}`, { method: "POST",
      headers: { "content-type": "application/json", apikey: env.SUPABASE_SERVICE_ROLE_KEY, authorization: `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` }, body: JSON.stringify(args || {}) });
    const t = await r.text(); if (!r.ok) throw new Error(`${fn} ${r.status}`);
    return t ? JSON.parse(t) : null;
  };
  return async (req) => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
    if (req.method !== "POST") return reply({ error: "POST only" }, 405);
    let body; try { body = await req.json(); } catch { return reply({ error: "Bad request" }, 400); }
    const token = typeof body?.token === "string" ? body.token : "", action = String(body?.action || "");
    if (!token || token.length > 4096 || !ACTIONS.has(action)) return reply({ error: "Bad request" }, 400);
    try {
      const secret = env.TURNSTILE_SECRET || (await db("captcha_secret"));
      if (!secret) return reply({ error: "Spam protection is not set up yet" }, 503);
      const form = new URLSearchParams({ secret, response: token });
      const ip = req.headers.get("cf-connecting-ip") || (req.headers.get("x-forwarded-for") || "").split(",")[0].trim();
      if (ip) form.set("remoteip", ip);
      const v = await (await fetchFn(VERIFY, { method: "POST", body: form })).json();
      // The widget is drawn with data-action = order | chat, so a token made for one form can't be used for another.
      if (!v?.success || (v.action && v.action !== action)) return reply({ error: "The anti-spam check failed. Please try again" }, 403);
      return reply({ pass: await db("captcha_issue", { p_action: action }) });
    } catch (e) {
      console.error("captcha", e?.message || e);
      return reply({ error: "Could not check right now. Please try again" }, 502);
    }
  };
}

// Supabase Edge Function "captcha". Deploy with JWT verification OFF (guests call it before they have an account):
//   supabase functions deploy captcha --no-verify-jwt
// Optional: supabase secrets set TURNSTILE_SECRET=...  (otherwise the key saved in Admin → Spam protection is used)

Deno.serve(makeHandler({
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  TURNSTILE_SECRET: Deno.env.get("TURNSTILE_SECRET") || "",
}));

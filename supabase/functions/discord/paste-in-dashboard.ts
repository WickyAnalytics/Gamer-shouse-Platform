// ONE-FILE version of the "discord" function, for pasting into Supabase → Edge Functions → Deploy a new function → Via Editor.
// Name the function exactly: discord   After deploying: open the function → Details/Settings → turn "Verify JWT" OFF → Save.
// Generated from core.js + index.ts by source/tools/paste-functions.mjs. Do not edit by hand.


// Gamer's House · Discord bot logic (runs inside a Supabase Edge Function, and in Node for tests)
// One message per order. It is edited in place. Buttons change the status.
// Everything the bot may do is decided in the database (discord_order_action), never here.

const API = "https://discord.com/api/v10";
const J = { "content-type": "application/json" };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const hex = h => Uint8Array.from((h.match(/../g) || []).map(b => parseInt(b, 16)));
const reply = (obj, status = 200) => new Response(JSON.stringify(obj), { status, headers: J });

// ── buttons for each state ─────────────────────────────────────────
const btn = (action, id, label, style, emoji) => ({ type: 2, style, label, emoji: emoji ? { name: emoji } : undefined, custom_id: `gh:${action}:${id}` });
const PRIMARY = 1, SECONDARY = 2, SUCCESS = 3, DANGER = 4;
function buttonsFor(p) {
  const id = p.order_id, row = [];
  if (p.archived) return [];
  if (p.status === "cancelled") row.push(btn("reopen", id, "Reopen", SECONDARY, "↩️"), btn("archive", id, "Archive", SECONDARY, "🗄️"));
  else if (p.status === "completed") row.push(p.payment === "paid" ? btn("unpaid", id, "Mark unpaid", SECONDARY, "↩️") : btn("paid", id, "Mark paid", SUCCESS, "💰"), btn("reopen", id, "Reopen", SECONDARY, "↩️"), btn("archive", id, "Archive", SECONDARY, "🗄️"));
  else if (p.status === "in_progress") row.push(btn("done", id, "Complete", SUCCESS, "✅"), p.payment === "paid" ? btn("unpaid", id, "Mark unpaid", SECONDARY, "↩️") : btn("paid", id, "Mark paid", PRIMARY, "💰"), btn("reopen", id, "Back to pending", SECONDARY, "⏪"), btn("cancel", id, "Cancel", DANGER, "🚫"));
  else if (!p.has_team) row.push(btn("take", id, "Take order", PRIMARY, "🙋"), btn("cancel", id, "Cancel", DANGER, "🚫"));
  else row.push(btn("start", id, "Start", PRIMARY, "🛠️"), p.payment === "paid" ? btn("unpaid", id, "Mark unpaid", SECONDARY, "↩️") : btn("paid", id, "Mark paid", SECONDARY, "💰"), btn("cancel", id, "Cancel", DANGER, "🚫"));
  return [{ type: 1, components: row }];
}
const bodyFor = p => ({ embeds: p.message.embeds, allowed_mentions: { parse: [] }, components: buttonsFor(p) });

// ── Discord signature check (Ed25519) ──────────────────────────────
async function verifySignature(publicKeyHex, signatureHex, timestamp, rawBody) {
  try {
    const key = await crypto.subtle.importKey("raw", hex(publicKeyHex), { name: "Ed25519" }, false, ["verify"]);
    return await crypto.subtle.verify({ name: "Ed25519" }, key, hex(signatureHex), new TextEncoder().encode(timestamp + rawBody));
  } catch { return false; }
}

function makeHandler(env, fetchFn = fetch) {
  const db = async (fn, args) => {
    const r = await fetchFn(`${env.SUPABASE_URL}/rest/v1/rpc/${fn}`, { method: "POST", headers: { ...J, apikey: env.SUPABASE_SERVICE_ROLE_KEY, authorization: `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` }, body: JSON.stringify(args) });
    const t = await r.text();
    if (!r.ok) throw new Error(`${fn} ${r.status} ${t.slice(0, 200)}`);
    return t ? JSON.parse(t) : null;
  };
  const bot = async (method, path, body, tries = 0) => {
    const r = await fetchFn(API + path, { method, headers: { ...J, authorization: `Bot ${env.DISCORD_BOT_TOKEN}` }, body: body ? JSON.stringify(body) : undefined });
    if (r.status === 429 && tries < 2) { const j = await r.json().catch(() => ({})); await sleep(Math.min(5000, (j.retry_after || 1) * 1000)); return bot(method, path, body, tries + 1); }
    const t = await r.text(); let data = null; try { data = t ? JSON.parse(t) : null; } catch {}
    return { ok: r.ok, status: r.status, data };
  };

  // draw / redraw the one message of an order
  async function upsert(orderId) {
    let p = await db("discord_order_payload", { p_order: orderId });
    if (!p) return { skipped: "no order" };
    if (!p.channel_id) return { skipped: "this team has no Discord channel yet" };
    const body = bodyFor(p);
    // another run is posting right now? wait for its message id, then edit it
    for (let i = 0; i < 5 && String(p.message_id || "").startsWith("pending:"); i++) { await sleep(700); p = await db("discord_order_payload", { p_order: orderId }); }
    const sameChannel = p.sent_channel_id === p.channel_id;
    if (p.message_id && !String(p.message_id).startsWith("pending:") && sameChannel) {
      const r = await bot("PATCH", `/channels/${p.channel_id}/messages/${p.message_id}`, body);
      if (r.ok) return { edited: p.message_id };
      if (r.status !== 404) throw new Error(`edit failed ${r.status} ${JSON.stringify(r.data)}`);
      await db("discord_store_message", { p_order: orderId, p_channel: "", p_message: "" });   // someone deleted it in Discord: start over
    }
    if (p.message_id && !sameChannel && !String(p.message_id).startsWith("pending:")) await db("discord_store_message", { p_order: orderId, p_channel: "", p_message: "" });
    const claimed = await db("discord_claim_message", { p_order: orderId });
    if (!claimed) return { skipped: "another update is posting" };
    const r = await bot("POST", `/channels/${p.channel_id}/messages`, body);
    if (!r.ok) { await db("discord_store_message", { p_order: orderId, p_channel: "", p_message: "" }); throw new Error(`post failed ${r.status} ${JSON.stringify(r.data)}`); }
    await db("discord_store_message", { p_order: orderId, p_channel: p.channel_id, p_message: r.data.id });
    return { posted: r.data.id };
  }

  // a client's chat line appears under the order message
  async function chat(orderId, who, text) {
    const p = await db("discord_order_payload", { p_order: orderId });
    if (!p || !p.channel_id) return { skipped: true };
    const msg = { content: `💬 **${String(who || "Client").slice(0, 60)}** (client): ${String(text || "").slice(0, 1500)}`, allowed_mentions: { parse: [] } };
    if (p.message_id && !String(p.message_id).startsWith("pending:") && p.sent_channel_id === p.channel_id) msg.message_reference = { message_id: p.message_id, fail_if_not_exists: false };
    const r = await bot("POST", `/channels/${p.channel_id}/messages`, msg);
    if (!r.ok) throw new Error(`chat failed ${r.status}`);
    return { posted: r.data.id };
  }

  async function interaction(i) {
    if (i.type === 1) return reply({ type: 1 });
    if (i.type !== 3) return reply({ type: 4, data: { content: "Unsupported action.", flags: 64 } });
    const m = /^gh:([a-z]+):([0-9a-f-]{36})$/.exec(i.data?.custom_id || "");
    const who = i.member?.user?.id || i.user?.id;
    if (!m || !who) return reply({ type: 4, data: { content: "That button is out of date.", flags: 64 } });
    const [, action, orderId] = m;
    let res;
    try { res = await db("discord_order_action", { p_order: orderId, p_action: action, p_discord_id: who }); }
    catch (e) { console.error(e); return reply({ type: 4, data: { content: "Something went wrong. Try again in a moment.", flags: 64 } }); }
    if (!res?.ok) return reply({ type: 4, data: { content: `⛔ ${res?.error || "Not allowed."}`, flags: 64 } });
    // answer by editing the very message that was clicked
    const p = await db("discord_order_payload", { p_order: orderId });
    return reply({ type: 7, data: bodyFor(p) });
  }

  return async function handle(req) {
    if (req.method !== "POST") return reply({ ok: true, service: "gamers-house-discord" });
    const raw = await req.text();
    const sig = req.headers.get("x-signature-ed25519"), ts = req.headers.get("x-signature-timestamp");
    if (sig && ts) {
      if (!(await verifySignature(env.DISCORD_PUBLIC_KEY || "", sig, ts, raw))) return new Response("invalid request signature", { status: 401 });
      return interaction(JSON.parse(raw));
    }
    if (!env.SYNC_SECRET || req.headers.get("x-sync-secret") !== env.SYNC_SECRET) return new Response("unauthorized", { status: 401 });
    let b; try { b = JSON.parse(raw); } catch { return new Response("bad json", { status: 400 }); }
    if (!/^[0-9a-f-]{36}$/.test(b.order_id || "")) return new Response("bad order", { status: 400 });
    try {
      if (b.op === "upsert") return reply(await upsert(b.order_id));
      if (b.op === "chat") return reply(await chat(b.order_id, b.who, b.text));
      return new Response("unknown op", { status: 400 });
    } catch (e) { console.error(e); return reply({ error: String(e.message || e) }, 500); }
  };
}

// Supabase Edge Function "discord". Deploy with JWT verification OFF (Discord and the database call it):
//   supabase functions deploy discord --no-verify-jwt

const env = {
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  DISCORD_BOT_TOKEN: Deno.env.get("DISCORD_BOT_TOKEN")!,
  DISCORD_PUBLIC_KEY: Deno.env.get("DISCORD_PUBLIC_KEY")!,
  SYNC_SECRET: Deno.env.get("SYNC_SECRET")!,
};
Deno.serve(makeHandler(env));

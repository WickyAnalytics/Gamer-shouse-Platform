// ONE-FILE version of the "payments" function, for pasting into Supabase → Edge Functions → Deploy a new function → Via Editor.
// Name the function exactly: payments   After deploying: open the function → Details/Settings → turn "Verify JWT" OFF → Save.
// Generated from core.js + index.ts by source/tools/paste-functions.mjs. Do not edit by hand.


// Gamer's House · online payments (runs inside a Supabase Edge Function, and in Node for tests).
// One function, four doors:
//   POST {action:"checkout", payment, ticket}   the website: create a PayPal order / NOWPayments invoice, answer {url}
//   GET  ?return=paypal&p=<payment>             PayPal sends the client back here: we capture, then send them to the order page
//   POST ?hook=paypal                           PayPal webhook: checked with PayPal's verify-webhook-signature API
//   POST ?hook=crypto                           NOWPayments IPN: checked with HMAC-SHA512 (x-nowpayments-sig) and the IPN secret
//   POST {action:"refund", refund}               an admin (their own sign-in in Authorization): refund a PayPal payment in full (33_refunds.sql)
// The amount always comes from the database (payment_claim). Only after PayPal or NOWPayments confirms it does
// payment_record mark the order paid, and the database checks the amount and currency again.
// Secrets (Supabase → Edge Functions → Secrets): PAYPAL_CLIENT_ID, PAYPAL_SECRET, PAYPAL_WEBHOOK_ID,
// NOWPAYMENTS_API_KEY, NOWPAYMENTS_IPN_SECRET. Test or live mode is chosen in the admin (Payments settings).

const PAYPAL = { sandbox: "https://api-m.sandbox.paypal.com", live: "https://api-m.paypal.com" };
const NOWPAY = { sandbox: "https://api-sandbox.nowpayments.io/v1", live: "https://api.nowpayments.io/v1" };
const cors = { "access-control-allow-origin": "*", "access-control-allow-methods": "POST, GET, OPTIONS", "access-control-allow-headers": "content-type, apikey, authorization, x-client-info" };
const reply = (obj, status = 200) => new Response(JSON.stringify(obj), { status, headers: { ...cors, "content-type": "application/json" } });
const redirect = (url) => new Response(null, { status: 302, headers: { location: url } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// NOWPayments signs the IPN body with its keys sorted alphabetically (at every level)
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === "object") return Object.keys(v).sort().reduce((o, k) => { o[k] = sortKeys(v[k]); return o; }, {});
  return v;
}
async function hmacSha512Hex(secret, text) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-512" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(text));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
const sameText = (a, b) => { a = String(a || ""); b = String(b || ""); if (a.length !== b.length || !a.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0; };

// NOWPayments status → ours
const CRYPTO_STATUS = { finished: "paid", partially_paid: "partial", waiting: "pending", confirming: "pending", confirmed: "pending", sending: "pending",
  failed: "failed", expired: "expired", refunded: "refunded" };

function makeHandler(env, fetchFn = fetch) {
  const FN_URL = `${env.SUPABASE_URL}/functions/v1/payments`;
  const db = async (fn, args) => {
    const r = await fetchFn(`${env.SUPABASE_URL}/rest/v1/rpc/${fn}`, { method: "POST",
      headers: { "content-type": "application/json", apikey: env.SUPABASE_SERVICE_ROLE_KEY, authorization: `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` }, body: JSON.stringify(args || {}) });
    const t = await r.text();
    if (!r.ok) { let m = `${fn} ${r.status}`; try { m = JSON.parse(t).message || m; } catch {} throw new Error(m); }
    return t ? JSON.parse(t) : null;
  };
  // asks the database as the SIGNED-IN person (their token), so a permission is checked as them. The apikey only opens the gateway
  const dbAs = async (token, fn, args) => {
    const r = await fetchFn(`${env.SUPABASE_URL}/rest/v1/rpc/${fn}`, { method: "POST",
      headers: { "content-type": "application/json", apikey: env.SUPABASE_ANON_KEY || env.SUPABASE_SERVICE_ROLE_KEY, authorization: `Bearer ${token}` }, body: JSON.stringify(args || {}) });
    const t = await r.text();
    if (!r.ok) { let m = `${fn} ${r.status}`; try { m = JSON.parse(t).message || m; } catch {} throw new Error(m); }
    return t ? JSON.parse(t) : null;
  };
  const record = (provider, payment, ref, status, txn, amount, currency, detail) =>
    db("payment_record", { p_provider: provider, p_payment: payment || null, p_ref: ref || null, p_status: status, p_txn: txn || null,
      p_amount: amount == null || amount === "" ? null : Number(amount), p_currency: currency || null, p_detail: detail || {} });

  // ── PayPal ──
  const paypalToken = async (mode) => {
    if (!env.PAYPAL_CLIENT_ID || !env.PAYPAL_SECRET) throw new Error("PayPal keys are missing (PAYPAL_CLIENT_ID, PAYPAL_SECRET)");
    const r = await fetchFn(`${PAYPAL[mode]}/v1/oauth2/token`, { method: "POST",
      headers: { authorization: "Basic " + btoa(`${env.PAYPAL_CLIENT_ID}:${env.PAYPAL_SECRET}`), "content-type": "application/x-www-form-urlencoded" }, body: "grant_type=client_credentials" });
    const j = await r.json().catch(() => ({})); if (!r.ok || !j.access_token) throw new Error(`PayPal sign-in failed (${r.status}). Check the PayPal keys and the test/live switch`);
    return j.access_token;
  };
  const paypal = async (mode, path, body, extra = {}) => {
    const tok = await paypalToken(mode);
    const r = await fetchFn(`${PAYPAL[mode]}${path}`, { method: body === undefined ? "GET" : "POST",
      headers: { authorization: `Bearer ${tok}`, "content-type": "application/json", ...extra }, body: body === undefined ? undefined : JSON.stringify(body) });
    const j = await r.json().catch(() => ({})); return { ok: r.ok, status: r.status, j };
  };
  // read a captured / approved PayPal order and tell the database
  const capture = async (pay, mode, ref) => {
    let { ok, j } = await paypal(mode, `/v2/checkout/orders/${encodeURIComponent(ref)}/capture`, {}, { "PayPal-Request-Id": `cap-${pay}` });
    if (!ok && (j?.details || []).some((d) => d.issue === "ORDER_ALREADY_CAPTURED")) ({ ok, j } = await paypal(mode, `/v2/checkout/orders/${encodeURIComponent(ref)}`));
    if (!ok) { await record("paypal", pay, ref, "failed", null, null, null, { paypal: j?.name || "error", issue: j?.details?.[0]?.issue || null }); return "failed"; }
    const unit = (j.purchase_units || [])[0] || {}, cap = (unit.payments?.captures || [])[0];
    if (unit.custom_id && unit.custom_id !== pay) throw new Error("PayPal order belongs to another payment");
    if (!cap) return "pending";
    const st = cap.status === "COMPLETED" ? "paid" : cap.status === "PENDING" ? "pending" : ["DECLINED", "FAILED"].includes(cap.status) ? "failed" : cap.status === "REFUNDED" ? "refunded" : "pending";
    const r = await record("paypal", pay, ref, st, cap.id, cap.amount?.value, cap.amount?.currency_code, { capture_status: cap.status, reason: cap.status_details?.reason || null });
    return r?.status || st;
  };

  async function checkout(body) {
    const pay = String(body?.payment || ""), ticket = String(body?.ticket || "");
    if (!UUID.test(pay) || !ticket || ticket.length > 200) return reply({ error: "Bad request" }, 400);
    let c; try { c = await db("payment_claim", { p_payment: pay, p_ticket: ticket }); } catch { return reply({ error: "This payment link has expired. Press Pay again" }, 409); }
    const site = c.site_url.replace(/\/$/, ""), back = (s) => `${site}/#/track/${encodeURIComponent(c.code)}/${s}`;
    if (c.provider === "paypal") {
      const { ok, j } = await paypal(c.mode, "/v2/checkout/orders", {
        intent: "CAPTURE",
        purchase_units: [{ reference_id: c.code, custom_id: c.payment, description: `Order ${c.code} · ${c.game}`.slice(0, 127), amount: { currency_code: c.currency, value: c.amount } }],
        payment_source: { paypal: { experience_context: { return_url: `${FN_URL}?return=paypal&p=${c.payment}`, cancel_url: `${FN_URL}?return=cancel&p=${c.payment}`,
          user_action: "PAY_NOW", shipping_preference: "NO_SHIPPING" } } },
      }, { "PayPal-Request-Id": `ord-${c.payment}` });
      const url = (j?.links || []).find((l) => l.rel === "payer-action" || l.rel === "approve")?.href;
      if (!ok || !j.id || !url) { console.error("paypal create", j?.name, j?.details?.[0]?.issue); await record("paypal", c.payment, null, "failed", null, null, null, { paypal: j?.name || "error" }); return reply({ error: "PayPal could not start the payment. Try again or pay another way" }, 502); }
      await db("payment_opened", { p_payment: c.payment, p_ref: j.id, p_url: url });
      return reply({ url });
    }
    if (!env.NOWPAYMENTS_API_KEY) return reply({ error: "Crypto payments are not set up yet" }, 503);
    const r = await fetchFn(`${NOWPAY[c.mode]}/invoice`, { method: "POST", headers: { "x-api-key": env.NOWPAYMENTS_API_KEY, "content-type": "application/json" },
      body: JSON.stringify({ price_amount: Number(c.amount), price_currency: "usd", order_id: c.payment, order_description: `Order ${c.code}`,
        ipn_callback_url: `${FN_URL}?hook=crypto`, success_url: back("pending"), cancel_url: back("cancelled") }) });
    const j = await r.json().catch(() => ({}));
    if (!r.ok || !j.id || !j.invoice_url) { console.error("nowpayments invoice", r.status, j?.message); await record("crypto", c.payment, null, "failed", null, null, null, { nowpayments: j?.message || r.status }); return reply({ error: "The crypto checkout could not start. Try again or pay another way" }, 502); }
    await db("payment_opened", { p_payment: c.payment, p_ref: String(j.id), p_url: j.invoice_url });
    return reply({ url: j.invoice_url });
  }

  // an admin asks for a PayPal refund (the request row already exists: refund_request). Full refunds only.
  async function refund(req, body) {
    const id = String(body?.refund || ""), token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
    if (!UUID.test(id) || !token) return reply({ error: "Bad request" }, 400);
    let p; try { p = await dbAs(token, "refund_prepare", { p_refund: id }); } catch (e) { return reply({ error: String(e?.message || "Not allowed") }, 403); }
    if (p.provider !== "paypal") return reply({ error: "Only PayPal refunds are sent from here" }, 400);
    const { ok, j } = await paypal(p.mode, `/v2/payments/captures/${encodeURIComponent(p.txn)}/refund`, {}, { "PayPal-Request-Id": `refund-${id}` });
    const issue = j?.details?.[0]?.issue || null;
    if ((ok && j.status === "COMPLETED") || (!ok && issue === "CAPTURE_FULLY_REFUNDED")) {
      await db("refund_finish", { p_refund: id, p_ref: j?.id || null, p_detail: { status: j?.status || issue } });
      return reply({ ok: true, status: "done" });
    }
    if (ok && j.status === "PENDING") return reply({ ok: true, status: "pending", message: "PayPal is still processing the refund. It finishes by itself when PayPal confirms" });
    const why = `PayPal: ${issue || j?.name || j?.status || "error"}`;
    console.error("paypal refund", why);
    await db("refund_failed", { p_refund: id, p_error: why });
    return reply({ error: `PayPal did not refund this payment (${why})` }, 502);
  }

  async function paypalReturn(url) {
    const pay = url.searchParams.get("p") || "", cancel = url.searchParams.get("return") === "cancel";
    if (!UUID.test(pay)) return reply({ error: "Bad request" }, 400);
    const b = await db("payment_back", { p_payment: pay });
    if (!b?.site_url) return reply({ error: "Unknown payment" }, 404);
    const go = (s) => redirect(`${b.site_url.replace(/\/$/, "")}/#/track/${encodeURIComponent(b.code)}/${s}`);
    if (b.provider !== "paypal" || !b.ref) return go("failed");
    if (cancel) { if (b.status === "pending") await record("paypal", pay, b.ref, "cancelled", null, null, null, { by: "client" }); return go("cancelled"); }
    if (b.status === "paid") return go("paid");
    try { return go(await capture(pay, b.mode, b.ref)); } catch (e) { console.error("paypal capture", e?.message); return go("pending"); }
  }

  async function paypalHook(req) {
    const raw = await req.text(); let ev; try { ev = JSON.parse(raw); } catch { return reply({ error: "Bad request" }, 400); }
    const res = ev?.resource || {}, type = String(ev?.event_type || "");
    // which payment is it? (custom_id is our payment id; refunds point "up" to the capture)
    const pay = res.custom_id || res.purchase_units?.[0]?.custom_id || null;
    let mode = null;
    if (pay && UUID.test(pay)) mode = (await db("payment_back", { p_payment: pay }))?.mode || null;
    // Unknown payments are checked against both modes: the signature check decides.
    const modes = mode ? [mode] : ["live", "sandbox"];
    let verified = false;
    for (const m of modes) {
      try {
        const v = await paypal(m, "/v1/notifications/verify-webhook-signature", {
          auth_algo: req.headers.get("paypal-auth-algo"), cert_url: req.headers.get("paypal-cert-url"), transmission_id: req.headers.get("paypal-transmission-id"),
          transmission_sig: req.headers.get("paypal-transmission-sig"), transmission_time: req.headers.get("paypal-transmission-time"),
          webhook_id: env.PAYPAL_WEBHOOK_ID, webhook_event: ev });
        if (v.ok && v.j?.verification_status === "SUCCESS") { verified = true; mode = m; break; }
      } catch (e) { console.error("paypal verify", e?.message); }
    }
    if (!env.PAYPAL_WEBHOOK_ID || !verified) return reply({ error: "Signature check failed" }, 401);
    const detail = { event: type, event_id: ev.id || null };
    if (type === "CHECKOUT.ORDER.APPROVED") { if (pay) await capture(pay, mode, res.id); return reply({ ok: true }); }
    if (type.startsWith("PAYMENT.CAPTURE.")) {
      const map = { COMPLETED: "paid", PENDING: "pending", DENIED: "failed", DECLINED: "failed", REFUNDED: "refunded", REVERSED: "refunded" };
      const st = map[type.slice("PAYMENT.CAPTURE.".length)]; if (!st) return reply({ ok: true, ignored: true });
      const ref = res.supplementary_data?.related_ids?.order_id || null;
      if (type === "PAYMENT.CAPTURE.REFUNDED") {
        // the resource is the refund: it can be part of the money (40: the database tells partial from full)
        const cap = ((res.links || []).find((l) => l.rel === "up")?.href || "").split("/").pop();
        const num = (v) => (v == null || v === "" ? null : Number(v));
        await db("payment_refund", { p_payment: pay && UUID.test(pay) ? pay : null, p_ref: ref, p_capture: cap || null, p_refund_id: res.id || null,
          p_amount: num(res.amount?.value), p_total: num(res.seller_payable_breakdown?.total_refunded_amount?.value),
          p_currency: res.amount?.currency_code || null, p_detail: detail });
        return reply({ ok: true });
      }
      await record("paypal", pay && UUID.test(pay) ? pay : null, ref, st, res.id, res.amount?.value, res.amount?.currency_code, detail);
      return reply({ ok: true });
    }
    return reply({ ok: true, ignored: true });
  }

  async function cryptoHook(req) {
    const raw = await req.text(); let ev; try { ev = JSON.parse(raw); } catch { return reply({ error: "Bad request" }, 400); }
    if (!env.NOWPAYMENTS_IPN_SECRET) return reply({ error: "Not set up" }, 503);
    const sig = await hmacSha512Hex(env.NOWPAYMENTS_IPN_SECRET, JSON.stringify(sortKeys(ev)));
    if (!sameText(sig, (req.headers.get("x-nowpayments-sig") || "").toLowerCase())) return reply({ error: "Signature check failed" }, 401);
    const st = CRYPTO_STATUS[ev.payment_status] || "pending", pay = String(ev.order_id || "");
    await record("crypto", UUID.test(pay) ? pay : null, ev.invoice_id != null ? String(ev.invoice_id) : null, st,
      ev.payment_id != null ? String(ev.payment_id) : null, ev.price_amount, ev.price_currency,
      { nowpayments_status: ev.payment_status, pay_currency: ev.pay_currency || null, actually_paid: ev.actually_paid ?? null });
    return reply({ ok: true });
  }

  return async (req) => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
    const url = new URL(req.url);
    try {
      if (req.method === "GET" && url.searchParams.get("return")) return await paypalReturn(url);
      if (req.method !== "POST") return reply({ error: "POST only" }, 405);
      const hook = url.searchParams.get("hook");
      if (hook === "paypal") return await paypalHook(req);
      if (hook === "crypto") return await cryptoHook(req);
      let body; try { body = await req.json(); } catch { return reply({ error: "Bad request" }, 400); }
      if (body?.action === "checkout") return await checkout(body);
      if (body?.action === "refund") return await refund(req, body);
      return reply({ error: "Bad request" }, 400);
    } catch (e) {
      console.error("payments", e?.message || e);
      return reply({ error: "Something went wrong. Please try again" }, 500);
    }
  };
}

// Supabase Edge Function "payments". Deploy with JWT verification OFF (PayPal, NOWPayments and guests call it).
// Secrets: PAYPAL_CLIENT_ID, PAYPAL_SECRET, PAYPAL_WEBHOOK_ID, NOWPAYMENTS_API_KEY, NOWPAYMENTS_IPN_SECRET

Deno.serve(makeHandler({
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  SUPABASE_ANON_KEY: Deno.env.get("SUPABASE_ANON_KEY") || "",
  PAYPAL_CLIENT_ID: Deno.env.get("PAYPAL_CLIENT_ID") || "",
  PAYPAL_SECRET: Deno.env.get("PAYPAL_SECRET") || "",
  PAYPAL_WEBHOOK_ID: Deno.env.get("PAYPAL_WEBHOOK_ID") || "",
  NOWPAYMENTS_API_KEY: Deno.env.get("NOWPAYMENTS_API_KEY") || "",
  NOWPAYMENTS_IPN_SECRET: Deno.env.get("NOWPAYMENTS_IPN_SECRET") || "",
}));

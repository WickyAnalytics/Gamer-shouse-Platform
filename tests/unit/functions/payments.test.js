import { describe, it, expect, vi } from "vitest";
import { makeHandler, sortKeys, hmacSha512Hex } from "../../../supabase/functions/payments/core.js";

const env = {
  SUPABASE_URL: "https://db.test",
  SUPABASE_SERVICE_ROLE_KEY: "service",
  PAYPAL_CLIENT_ID: "cid",
  PAYPAL_SECRET: "sec",
  PAYPAL_WEBHOOK_ID: "WH1",
  NOWPAYMENTS_API_KEY: "npkey",
  NOWPAYMENTS_IPN_SECRET: "ipnsecret",
};
const PAY = "11111111-2222-4333-8444-555555555555";
const claim = (provider = "paypal") => ({
  payment: PAY,
  provider,
  mode: "sandbox",
  amount: "49.50",
  currency: "USD",
  code: "GH-PAYME001",
  game: "WoW",
  site_url: "https://shop.test/store",
});
const json = (o, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json" } });

// a fake internet: the database RPCs, PayPal and NOWPayments
function net({
  claimErr = false,
  verify = "SUCCESS",
  capture = { status: "COMPLETED", amount: { value: "49.50", currency_code: "USD" } },
  back = {},
} = {}) {
  const calls = [];
  const f = vi.fn(async (url, init = {}) => {
    const body =
      init.body && typeof init.body === "string" && init.body.startsWith("{") ? JSON.parse(init.body) : init.body;
    calls.push({ url, body, headers: init.headers || {} });
    if (url.endsWith("/rpc/payment_claim"))
      return claimErr
        ? json({ message: "payment link expired" }, 400)
        : json(claim(body.p_payment === PAY && body.p_ticket === "crypto" ? "crypto" : "paypal"));
    if (url.endsWith("/rpc/payment_opened")) return json(null);
    if (url.endsWith("/rpc/payment_record")) return json({ ok: true, status: body.p_status });
    if (url.endsWith("/rpc/payment_back"))
      return json({
        code: "GH-PAYME001",
        site_url: "https://shop.test/store",
        provider: "paypal",
        mode: "sandbox",
        status: "pending",
        ref: "PP-1",
        ...back,
      });
    if (url.includes("/v1/oauth2/token")) {
      expect(init.headers.authorization).toBe("Basic " + btoa("cid:sec"));
      return json({ access_token: "AT" });
    }
    if (url.endsWith("/v2/checkout/orders"))
      return json({
        id: "PP-1",
        status: "PAYER_ACTION_REQUIRED",
        links: [
          { rel: "self", href: "x" },
          { rel: "payer-action", href: "https://www.sandbox.paypal.com/checkoutnow?token=PP-1" },
        ],
      });
    if (url.includes("/capture"))
      return json({
        id: "PP-1",
        status: "COMPLETED",
        purchase_units: [{ custom_id: PAY, payments: { captures: [{ id: "CAP-9", ...capture }] } }],
      });
    if (url.includes("verify-webhook-signature")) return json({ verification_status: verify });
    if (url.endsWith("/invoice"))
      return json({ id: 5077125051, invoice_url: "https://nowpayments.io/payment/?iid=5077125051" });
    throw new Error("unexpected " + url);
  });
  return { f, calls, rpc: (n) => calls.filter((c) => c.url.endsWith("/rpc/" + n)).map((c) => c.body) };
}
const post = (path, body, headers = {}) =>
  new Request("https://db.test/functions/v1/payments" + path, {
    method: "POST",
    body: typeof body === "string" ? body : JSON.stringify(body),
    headers,
  });

describe("payments Edge Function", () => {
  it("PayPal checkout: amount from the database, return and cancel urls point back to the function", async () => {
    const n = net();
    const r = await makeHandler(env, n.f)(post("", { action: "checkout", payment: PAY, ticket: "tk" }));
    expect(r.status).toBe(200);
    expect((await r.json()).url).toContain("sandbox.paypal.com/checkoutnow");
    const create = n.calls.find((c) => c.url.endsWith("/v2/checkout/orders"));
    expect(create.url.startsWith("https://api-m.sandbox.paypal.com")).toBe(true);
    expect(create.body.purchase_units[0]).toMatchObject({
      custom_id: PAY,
      reference_id: "GH-PAYME001",
      amount: { currency_code: "USD", value: "49.50" },
    });
    expect(create.body.payment_source.paypal.experience_context.return_url).toBe(
      `https://db.test/functions/v1/payments?return=paypal&p=${PAY}`,
    );
    expect(create.headers["PayPal-Request-Id"]).toBe(`ord-${PAY}`);
    expect(n.rpc("payment_opened")[0]).toEqual({
      p_payment: PAY,
      p_ref: "PP-1",
      p_url: "https://www.sandbox.paypal.com/checkoutnow?token=PP-1",
    });
  });
  it("refuses an expired or reused payment key, and bad input", async () => {
    const h = makeHandler(env, net({ claimErr: true }).f);
    expect((await h(post("", { action: "checkout", payment: PAY, ticket: "tk" }))).status).toBe(409);
    expect((await h(post("", { action: "checkout", payment: "nope", ticket: "tk" }))).status).toBe(400);
    expect((await h(post("", { action: "steal" }))).status).toBe(400);
  });
  it("crypto checkout creates a NOWPayments invoice in USD with the IPN url", async () => {
    const n = net();
    const r = await makeHandler(env, n.f)(post("", { action: "checkout", payment: PAY, ticket: "crypto" }));
    expect((await r.json()).url).toContain("nowpayments.io/payment");
    const inv = n.calls.find((c) => c.url.endsWith("/invoice"));
    expect(inv.url).toBe("https://api-sandbox.nowpayments.io/v1/invoice");
    expect(inv.headers["x-api-key"]).toBe("npkey");
    expect(inv.body).toMatchObject({
      price_amount: 49.5,
      price_currency: "usd",
      order_id: PAY,
      ipn_callback_url: "https://db.test/functions/v1/payments?hook=crypto",
      success_url: "https://shop.test/store/#/track/GH-PAYME001/pending",
    });
    expect(n.rpc("payment_opened")[0].p_ref).toBe("5077125051");
  });
  it("PayPal return: captures, records the captured amount and sends the client to the order page", async () => {
    const n = net();
    const r = await makeHandler(
      env,
      n.f,
    )(new Request(`https://db.test/functions/v1/payments?return=paypal&p=${PAY}&token=PP-1&PayerID=X`));
    expect(r.status).toBe(302);
    expect(r.headers.get("location")).toBe("https://shop.test/store/#/track/GH-PAYME001/paid");
    expect(n.rpc("payment_record")[0]).toMatchObject({
      p_provider: "paypal",
      p_payment: PAY,
      p_ref: "PP-1",
      p_status: "paid",
      p_txn: "CAP-9",
      p_amount: 49.5,
      p_currency: "USD",
    });
  });
  it("PayPal return with a pending capture says pending; cancel marks the attempt cancelled", async () => {
    let n = net({ capture: { status: "PENDING", amount: { value: "49.50", currency_code: "USD" } } });
    let r = await makeHandler(env, n.f)(new Request(`https://db.test/functions/v1/payments?return=paypal&p=${PAY}`));
    expect(r.headers.get("location")).toMatch(/\/pending$/);
    n = net();
    r = await makeHandler(env, n.f)(new Request(`https://db.test/functions/v1/payments?return=cancel&p=${PAY}`));
    expect(r.headers.get("location")).toMatch(/\/cancelled$/);
    expect(n.rpc("payment_record")[0].p_status).toBe("cancelled");
  });
  const hook = (ev, verify = "SUCCESS") => {
    const n = net({ verify });
    return {
      n,
      run: () =>
        makeHandler(
          env,
          n.f,
        )(
          post("?hook=paypal", ev, {
            "paypal-transmission-id": "t1",
            "paypal-transmission-sig": "s",
            "paypal-cert-url": "https://api.paypal.com/c",
            "paypal-auth-algo": "SHA256withRSA",
            "paypal-transmission-time": "2026-12-08T00:00:00Z",
          }),
        ),
    };
  };
  it("PayPal webhook: verified with PayPal, then the capture is recorded", async () => {
    const { n, run } = hook({
      id: "WH-EV-1",
      event_type: "PAYMENT.CAPTURE.COMPLETED",
      resource: {
        id: "CAP-9",
        status: "COMPLETED",
        custom_id: PAY,
        amount: { value: "49.50", currency_code: "USD" },
        supplementary_data: { related_ids: { order_id: "PP-1" } },
      },
    });
    const r = await run();
    expect(r.status).toBe(200);
    const v = n.calls.find((c) => c.url.includes("verify-webhook-signature")).body;
    expect(v).toMatchObject({ webhook_id: "WH1", transmission_id: "t1", auth_algo: "SHA256withRSA" });
    expect(v.webhook_event.id).toBe("WH-EV-1");
    expect(n.rpc("payment_record")[0]).toMatchObject({
      p_status: "paid",
      p_ref: "PP-1",
      p_txn: "CAP-9",
      p_amount: 49.5,
    });
  });
  it("PayPal webhook with a bad signature changes nothing", async () => {
    const { n, run } = hook(
      {
        event_type: "PAYMENT.CAPTURE.COMPLETED",
        resource: { id: "CAP-9", custom_id: PAY, amount: { value: "49.50", currency_code: "USD" } },
      },
      "FAILURE",
    );
    expect((await run()).status).toBe(401);
    expect(n.rpc("payment_record")).toHaveLength(0);
  });
  it("PayPal refund webhook finds the capture through its 'up' link", async () => {
    const { n, run } = hook({
      event_type: "PAYMENT.CAPTURE.REFUNDED",
      resource: {
        id: "RF-1",
        amount: { value: "49.50", currency_code: "USD" },
        links: [{ rel: "up", href: "https://api.paypal.com/v2/payments/captures/CAP-9" }],
      },
    });
    expect((await run()).status).toBe(200);
    expect(n.rpc("payment_record")[0]).toMatchObject({ p_status: "refunded", p_txn: "CAP-9", p_payment: null });
  });
  it("NOWPayments IPN: checks the HMAC of the sorted body, then records the status", async () => {
    const ev = {
      payment_status: "finished",
      order_id: PAY,
      invoice_id: 5077125051,
      payment_id: 4409701815,
      price_amount: 49.5,
      price_currency: "usd",
      pay_currency: "btc",
      actually_paid: 0.0005,
      fee: { depositFee: 0, currency: "btc" },
    };
    const sig = await hmacSha512Hex("ipnsecret", JSON.stringify(sortKeys(ev)));
    expect(JSON.stringify(sortKeys(ev)).startsWith('{"actually_paid"')).toBe(true);
    let n = net();
    let r = await makeHandler(env, n.f)(post("?hook=crypto", JSON.stringify(ev), { "x-nowpayments-sig": sig }));
    expect(r.status).toBe(200);
    expect(n.rpc("payment_record")[0]).toMatchObject({
      p_provider: "crypto",
      p_payment: PAY,
      p_ref: "5077125051",
      p_status: "paid",
      p_txn: "4409701815",
      p_amount: 49.5,
      p_currency: "usd",
    });
    n = net();
    r = await makeHandler(
      env,
      n.f,
    )(post("?hook=crypto", JSON.stringify({ ...ev, price_amount: 1 }), { "x-nowpayments-sig": sig }));
    expect(r.status).toBe(401);
    expect(n.rpc("payment_record")).toHaveLength(0);
  });
  it("maps NOWPayments statuses", async () => {
    for (const [s, want] of [
      ["partially_paid", "partial"],
      ["confirming", "pending"],
      ["expired", "expired"],
      ["failed", "failed"],
    ]) {
      const ev = { payment_status: s, order_id: PAY, invoice_id: 1, price_amount: 49.5, price_currency: "usd" };
      const n = net();
      await makeHandler(
        env,
        n.f,
      )(
        post("?hook=crypto", JSON.stringify(ev), {
          "x-nowpayments-sig": await hmacSha512Hex("ipnsecret", JSON.stringify(sortKeys(ev))),
        }),
      );
      expect(n.rpc("payment_record")[0].p_status).toBe(want);
    }
  });
});

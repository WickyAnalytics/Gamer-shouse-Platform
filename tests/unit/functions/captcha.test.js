import { describe, it, expect, vi } from "vitest";
import { makeHandler } from "../../../supabase/functions/captcha/core.js";

const env = { SUPABASE_URL: "https://db.test", SUPABASE_SERVICE_ROLE_KEY: "service", TURNSTILE_SECRET: "" };
const req = (body, method = "POST") =>
  new Request("https://fn.test/captcha", {
    method,
    body: method === "POST" ? JSON.stringify(body) : undefined,
    headers: { "cf-connecting-ip": "1.2.3.4" },
  });
function fakeFetch({ success = true, action = "order", secret = "sek" } = {}) {
  return vi.fn(async (url, init) => {
    if (url.endsWith("/rpc/captcha_secret")) return new Response(JSON.stringify(secret));
    if (url.endsWith("/rpc/captcha_issue"))
      return new Response(JSON.stringify("pass-" + JSON.parse(init.body).p_action));
    if (url.includes("siteverify")) {
      const f = init.body;
      expect(f.get("secret")).toBe(secret);
      expect(f.get("remoteip")).toBe("1.2.3.4");
      return new Response(JSON.stringify({ success, action }));
    }
    throw new Error("unexpected " + url);
  });
}
describe("captcha Edge Function", () => {
  it("returns a pass when Cloudflare accepts the token", async () => {
    const f = fakeFetch();
    const r = await makeHandler(env, f)(req({ token: "tok", action: "order" }));
    expect(r.status).toBe(200);
    expect(await r.json()).toEqual({ pass: "pass-order" });
  });
  it("refuses a failed token and never asks for a pass", async () => {
    const f = fakeFetch({ success: false });
    const r = await makeHandler(env, f)(req({ token: "tok", action: "order" }));
    expect(r.status).toBe(403);
    expect(f.mock.calls.some(([u]) => u.endsWith("captcha_issue"))).toBe(false);
  });
  it("refuses a token made for another form", async () => {
    const r = await makeHandler(env, fakeFetch({ action: "chat" }))(req({ token: "tok", action: "order" }));
    expect(r.status).toBe(403);
  });
  it("rejects bad input", async () => {
    const h = makeHandler(env, fakeFetch());
    expect((await h(req({ token: "", action: "order" }))).status).toBe(400);
    expect((await h(req({ token: "t", action: "admin" }))).status).toBe(400);
    expect((await h(req(null, "GET"))).status).toBe(405);
    expect((await h(new Request("https://fn.test", { method: "OPTIONS" }))).status).toBe(204);
  });
  it("says so when no secret is saved", async () => {
    const r = await makeHandler(env, fakeFetch({ secret: null }))(req({ token: "tok", action: "chat" }));
    expect(r.status).toBe(503);
  });
  it("prefers the TURNSTILE_SECRET env var", async () => {
    const f = fakeFetch({ secret: "envsek" });
    const r = await makeHandler({ ...env, TURNSTILE_SECRET: "envsek" }, f)(req({ token: "tok", action: "order" }));
    expect(r.status).toBe(200);
    expect(f.mock.calls.some(([u]) => u.endsWith("captcha_secret"))).toBe(false);
  });
});

// @vitest-environment jsdom
// 47_buyer_key_and_booster_privacy.sql: the private key of a guest order. The browser makes it, keeps it with the saved
// orders, sends it with every call about that order, and puts it only in the private link (after #).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { keyFor, keyForArgs, keyInHash, loadSaved, newOrderKey, ORDER_KEY_RE, rememberOrder, saveKey } from "@/lib/order-keys";
import { call, setRpcClient } from "@/lib/supabase/rpc";
import { claimOrder, createOrder } from "@/lib/supabase/rpc/orders";
import { customOfferAccept } from "@/lib/supabase/rpc/ranks";
import { orderText, trackLink } from "@/features/checkout/lib/order-text";
import { OrderCard } from "@/features/orders/OrderCard";
import type { ClientOrder } from "@/features/orders/types";
import { useAuth } from "@/features/auth/store";

const K1 = "a".repeat(43),
  K2 = "b".repeat(43);
type Sent = { fn: string; args: Record<string, unknown>; key?: string };
let sent: Sent[] = [];
const answer: Record<string, unknown> = {};
beforeEach(() => {
  localStorage.clear();
  sent = [];
  setRpcClient((() => ({
    rpc: (fn: string, args: Record<string, unknown>) => {
      const s: Sent = { fn, args };
      sent.push(s);
      const p = Promise.resolve({ data: answer[fn] ?? null, error: null });
      return Object.assign(p, { setHeader: (n: string, v: string) => ((s.key = n === "x-order-key" ? v : undefined), p) });
    },
  })) as never);
});
afterEach(cleanup);

describe("saved orders and their keys", () => {
  it("a new key is random, 43 characters, and safe in a link", () => {
    const a = newOrderKey();
    expect(a).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(a).not.toBe(newOrderKey());
    expect(ORDER_KEY_RE.test(a)).toBe(true);
  });
  it("remembering an order again keeps its key; old entries without a key still load", () => {
    localStorage.setItem("gh_orders", JSON.stringify([{ code: "GH-OLD", game: "wow", at: "2026-01-01" }]));
    saveKey("gh-new", K1);
    rememberOrder("GH-NEW", "WoW");
    expect(keyFor("gh-new ")).toBe(K1);
    expect(keyFor("GH-OLD")).toBeUndefined();
    expect(loadSaved().map((x) => [x.code, x.game])).toEqual([["GH-NEW", "WoW"], ["GH-OLD", "wow"]]);
  });
  it("more than 20 orders keep their keys, and a bad key is not saved", () => {
    for (let i = 0; i < 30; i++) saveKey(`GH-${i}`, K1);
    expect(keyFor("GH-0")).toBe(K1);
    saveKey("GH-BAD", "short");
    expect(keyFor("GH-BAD")).toBeUndefined();
  });
  it("reads the key of a private link only when it looks like one", () => {
    expect(keyInHash(`#k=${K1}`)).toBe(K1);
    expect(keyInHash("#k=short")).toBeUndefined();
    expect(keyInHash("#faq")).toBeUndefined();
  });
});

describe("the key goes with calls about that order only", () => {
  it("order calls, reviews and chat about it carry the key; other calls don't", async () => {
    saveKey("GH-AAAA1111", K1);
    await claimOrder("gh-aaaa1111");
    await claimOrder("GH-OTHER");
    await call("check_discount", { p_team: "t", p_code: "SAVE10" });
    await call("my_orders");
    expect(sent.map((s) => s.key)).toEqual([K1, undefined, undefined, undefined]);
    expect(keyForArgs({ p_body: "where is gh-aaaa1111 please" })).toBe(K1);
    expect(keyForArgs({ p_body: "hello", p_page: { order: "GH-AAAA1111" } })).toBe(K1);
    expect(keyForArgs({ p_body: "hello", p_page: {} })).toBeUndefined();
  });
  it("a new order and a custom link order get a new key, saved once the order exists", async () => {
    answer.create_order = "GH-NEW1";
    answer.custom_offer_accept = "GH-NEW2";
    expect(await createOrder({ name: "A", items: [] })).toBe("GH-NEW1");
    expect(await customOfferAccept("t", "A", "", "")).toBe("GH-NEW2");
    expect(sent[0]!.key).toMatch(ORDER_KEY_RE);
    expect(keyFor("GH-NEW1")).toBe(sent[0]!.key);
    expect(keyFor("GH-NEW2")).toBe(sent[1]!.key);
    expect(sent[0]!.key).not.toBe(sent[1]!.key);
  });
  it("the private link has the key after #; the text for Discord never has it", () => {
    saveKey("GH-AAAA1111", K1);
    expect(trackLink("GH-AAAA1111", "https://x.test", K1)).toMatch(new RegExp(`/track/\\?code=GH-AAAA1111#k=${K1}$`));
    const t = orderText({ data: { name: "WoW" } } as never, [], { name: "A", discord: "a" }, "GH-AAAA1111", "", "https://x.test");
    expect(t).toContain("code=GH-AAAA1111");
    expect(t).not.toContain(K1);
  });
  it("a saved key can be replaced on purpose", () => {
    saveKey("GH-A", K1);
    saveKey("GH-A", K2);
    expect(keyFor("GH-A")).toBe(K2);
  });
});

describe("what the order number alone shows", () => {
  const small = { code: "GH-A", game: "World of Warcraft", stage: "in_progress", created_at: "2026-12-01T10:00:00Z", completed_at: null, limited: true, has_account: false, can_act: false, can_claim: false, actions: [] } as unknown as ClientOrder;
  it("game, stage and dates, and how to open the rest; no chat, price or buttons", () => {
    render(<OrderCard o={small} refresh={() => {}} />);
    const t = document.querySelector("[data-limited]")!.textContent!;
    expect(t).toContain("World of Warcraft");
    expect(t).toContain("Sign in with the e-mail you ordered with, or contact support.");
    expect(t).not.toMatch(/Total|Quote|Chat|\$/);
    expect(screen.getAllByRole("button").map((b) => b.textContent)).toEqual(["Sign in"]);
    expect(sent).toEqual([]);
  });
  it("an order of an account asks for that account", () => {
    render(<OrderCard o={{ ...small, has_account: true }} refresh={() => {}} />);
    expect(document.body.textContent).toContain("Sign in with the account that placed it");
  });
  it("signed in with the e-mail of the order: one button adds it to the account", async () => {
    useAuth.setState({ session: { user: { id: "u1" } } as never });
    const refresh = vi.fn();
    render(<OrderCard o={{ ...small, can_claim: true }} refresh={refresh} />);
    fireEvent.click(screen.getByRole("button", { name: "Add this order to my account" }));
    await waitFor(() => expect(refresh).toHaveBeenCalled());
    expect(sent[0]).toMatchObject({ fn: "claim_order", args: { p_code: "GH-A" } });
    useAuth.setState({ session: null });
  });
});

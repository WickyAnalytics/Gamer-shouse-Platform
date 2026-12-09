// @vitest-environment jsdom
// The checkout, vault-form and cart-drawer tests of legacy phase4.test.js, now rendering the React components
// (the dialogs render into a portal, so these run in a browser-like DOM).
import { describe, it, expect, vi, afterEach } from "vitest";
import { render, cleanup, act } from "@testing-library/react";
import { renderToStaticMarkup } from "react-dom/server";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

const game = { id: "g1", kind: "game", visible: true, data: { slug: "g", name: "Game", accent: "#7fb2ff" } };
const svc = { id: "s1", kind: "service", visible: true, data: { game: "g", title: "Raid <b>", category: "Raids", price: "100", options: ["Mode: Selfplay | Piloted +15%"] } };
const store = {
  catalog: { items: [game, svc], site: { id: "site", kind: "site", visible: true, data: { payment_methods: ["Pay<Pal>"] } }, source: "db" },
  teams: [],
  runs: [],
  reviews: null,
  boosters: [],
  payConfig: null,
};
vi.mock("@/features/catalog/use-store", () => ({ useStore: () => ({ data: store }), STORE_KEY: ["store"] }));

const { useUi } = await import("@/lib/ui-store");
const { useCart } = await import("@/features/cart/store");
const { CheckoutDialog } = await import("@/features/checkout/CheckoutDialog");
const { CartDrawer } = await import("@/features/cart/CartDrawer");
const { VaultForm } = await import("@/features/orders/VaultForm");

const wrap = (n: ReactNode) => <QueryClientProvider client={new QueryClient()}>{n}</QueryClientProvider>;
afterEach(() => {
  cleanup();
  act(() => useUi.setState({ checkout: null, cartOpen: false }));
});

describe("checkout and cart (phase4)", () => {
  it("has three steps and only step 2 sends", () => {
    act(() => {
      useCart.setState({ cart: { g: { s1: 1 } } });
      useUi.setState({ checkout: { game: "g", step: 1 } });
    });
    render(wrap(<CheckoutDialog />));
    const s1 = document.body.innerHTML;
    expect(s1).toContain('data-step-go="2"');
    expect(s1).not.toContain('type="submit"');
    expect(s1).toContain("Raid &lt;b&gt;");
    cleanup();
    act(() => useUi.setState({ checkout: { game: "g", step: 2 } }));
    render(wrap(<CheckoutDialog />));
    const s2 = document.body.innerHTML;
    expect(s2).toContain('type="submit"');
    expect(s2).toContain("Pay&lt;Pal&gt;");
  });
  it("vault form never shows the secret, only the escaped hint", () => {
    const h = renderToStaticMarkup(<VaultForm code="GH-1" st={{ has: true, hint: "<i>ma", can_set: true, views: 2 }} />);
    expect(h).toContain("&lt;i&gt;ma");
    expect(h).toContain("opened 2 times");
    expect(h).toContain('type="password"');
    expect(renderToStaticMarkup(<VaultForm code="GH-1" st={{ has: false, can_set: false }} />)).toBe("");
  });
  it("cart drawer escapes titles and links to the service page", () => {
    act(() => {
      useCart.setState({ cart: { g: { s1: 1 } } });
      useUi.setState({ cartOpen: true });
    });
    render(wrap(<CartDrawer />));
    const h = document.body.innerHTML;
    expect(h).toContain("Raid &lt;b&gt;");
    expect(h).toMatch(/href="[^"]*\/service\/s1\/?"/);
    expect(h).toContain('data-checkout="g"');
  });
});

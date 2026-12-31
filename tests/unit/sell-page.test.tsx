// @vitest-environment jsdom
// /sell/ (22_seller_market.sql): every step of the seller journey renders and calls the right database function.
// The database checks everything again; these test the screens.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

let session: unknown = null;
vi.mock("@/features/auth/store", () => ({
  useAuth: (sel?: (s: unknown) => unknown) => {
    const s = { ready: true, session };
    return sel ? sel(s) : s;
  },
}));
const openLogin = vi.fn();
vi.mock("@/lib/ui-store", () => ({ useUi: (sel: (s: unknown) => unknown) => sel({ openLogin }) }));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({}) }));
vi.mock("@/lib/supabase/table-reads", () => ({
  marketGames: async () => [{ slug: "aion-2", name: "Aion 2", image: null, active: true, sort: 0 }],
  marketCategories: async () => [
    { id: "c1", game: "aion-2", name: "Kinah", kind: "currency", unit: "1M Kinah", active: true, sort: 0 },
  ],
}));
vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));
const api = vi.hoisted(() => ({
  mySeller: vi.fn(),
  applyAsSeller: vi.fn(),
  withdrawSellerApplication: vi.fn(),
  saveListing: vi.fn(),
  removeListing: vi.fn(),
  sellerSales: vi.fn(),
  sellerDeliver: vi.fn(),
  sellerMessage: vi.fn(),
  saveSellerProfile: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/market", async (orig) => ({ ...(await orig<object>()), ...api }));
vi.mock("@/components/ui/Toast", () => ({ toast: vi.fn() }));
vi.stubGlobal("confirm", () => true);

const { SellPage } = await import("@/features/sell/SellPage");
const { sellerGets } = await import("@/features/sell/lib");
const wrap = (n: ReactNode) => (
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
    {n}
  </QueryClientProvider>
);
const base = {
  application: null,
  seller: null,
  protection_days: 3,
  listings: [],
  balance: { pending: 0, available: 0, paid_out: 0 },
};
const sellerRow = {
  display_name: "Kinah King",
  slug: "kinah-king",
  status: "active",
  status_reason: null,
  payout_method: "PayPal",
  payout_details: "k@paypal.test",
  created_at: "2026-12-01",
  commission_percent: 10,
};
const listing = {
  id: "l1",
  category_id: "c1",
  category: "Kinah",
  game: "aion-2",
  game_name: "Aion 2",
  unit: "1M Kinah",
  title: "Kinah EU fast",
  description: null,
  price: 2.5,
  stock: 100,
  min_qty: 10,
  max_qty: 50,
  delivery_minutes: 30,
  region: "EU",
  status: "active",
  hidden_reason: null,
  updated_at: "2026-12-11",
};
const sale = {
  order: "o1",
  code: "MK-1A2B3C4D",
  game_name: "Aion 2",
  items: [{ title: "Kinah EU fast", qty: 20, price: 2.5, unit: "1M Kinah" }],
  notes: "Character Hero, server EU-1",
  buyer: "Buyer One",
  state: "paid",
  qty: 20,
  unit_price: 2.5,
  gross: 50,
  commission: 5,
  seller_amount: 45,
  delivered_at: null,
  delivery_note: null,
  release_after: null,
  completed_at: null,
  paid_out: false,
  created_at: "2026-12-11T10:00:00Z",
  dispute: false,
  messages: [{ sender: "client", name: "Buyer One", body: "I'm online", at: "2026-12-11T10:05:00Z" }],
};

beforeEach(() => {
  session = { user: { id: "me", email: "me@x.test" } };
  api.mySeller.mockResolvedValue(base);
  api.sellerSales.mockResolvedValue([sale]);
  api.applyAsSeller.mockResolvedValue("a1");
  api.saveListing.mockResolvedValue("l2");
  api.sellerDeliver.mockResolvedValue(null);
  api.sellerMessage.mockResolvedValue(null);
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("/sell/", () => {
  it("asks visitors to sign in", () => {
    session = null;
    render(wrap(<SellPage />));
    fireEvent.click(screen.getByRole("button", { name: /Sign in or create account/ }));
    expect(openLogin).toHaveBeenCalledWith("in");
    expect(api.mySeller).not.toHaveBeenCalled();
    expect(screen.getByText(/not open to buyers yet/)).toBeTruthy();
  });

  it("sends an application with the picked and typed games", async () => {
    render(wrap(<SellPage />));
    fireEvent.click(await screen.findByLabelText("Aion 2"));
    fireEvent.change(screen.getByLabelText(/Other games/), { target: { value: "WoW, Rob Run" } });
    fireEvent.change(screen.getByLabelText(/What do you want to sell/), { target: { value: "Kinah" } });
    fireEvent.change(screen.getByLabelText(/Discord username/), { target: { value: "me#1" } });
    fireEvent.submit(screen.getByRole("button", { name: "Send application" }).closest("form")!);
    await waitFor(() =>
      expect(api.applyAsSeller).toHaveBeenCalledWith({
        games: ["Aion 2", "WoW", "Rob Run"],
        sells: "Kinah",
        experience: "",
        discord: "me#1",
        note: "",
      }),
    );
  });

  it("shows a waiting application and lets the person withdraw it", async () => {
    api.mySeller.mockResolvedValue({
      ...base,
      application: { id: "a1", status: "pending", decision_note: null, created_at: "2026-12-11", decided_at: null },
    });
    render(wrap(<SellPage />));
    fireEvent.click(await screen.findByRole("button", { name: "Withdraw application" }));
    await waitFor(() => expect(api.withdrawSellerApplication).toHaveBeenCalled());
  });

  it("shows the reason of a rejection and offers to apply again", async () => {
    api.mySeller.mockResolvedValue({
      ...base,
      application: {
        id: "a1",
        status: "rejected",
        decision_note: "Need more detail",
        created_at: "2026-12-10",
        decided_at: "2026-12-11",
      },
    });
    render(wrap(<SellPage />));
    expect(await screen.findByText(/Need more detail/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Apply again" }));
    expect(screen.getByRole("button", { name: "Send application" })).toBeTruthy();
  });

  it("a seller sees money and offers, and adds an offer at their own price", async () => {
    api.mySeller.mockResolvedValue({
      ...base,
      seller: sellerRow,
      listings: [listing],
      balance: { pending: 45, available: 67.5, paid_out: 10 },
    });
    render(wrap(<SellPage />));
    expect(await screen.findByText("Kinah EU fast")).toBeTruthy();
    expect(screen.getByText("$67.50")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "+ New offer" }));
    const dlg = await screen.findByRole("dialog");
    await waitFor(() => expect(dlg.querySelector("select[name=category] option")).toBeTruthy());
    fireEvent.change(dlg.querySelector("[name=title]")!, { target: { value: "Kinah bulk" } });
    fireEvent.change(dlg.querySelector("[name=price]")!, { target: { value: "2.25" } });
    expect(dlg.textContent).toContain("You receive $2.02 per unit (10% commission)");
    fireEvent.change(dlg.querySelector("[name=stock]")!, { target: { value: "500" } });
    fireEvent.submit(dlg.querySelector("form")!);
    await waitFor(() =>
      expect(api.saveListing).toHaveBeenCalledWith(
        expect.objectContaining({
          id: undefined,
          category: "c1",
          title: "Kinah bulk",
          price: 2.25,
          stock: 500,
          min_qty: 1,
          status: "active",
        }),
      ),
    );
  });

  it("shows the rank, the way to the next one and the payout after the fee (53)", async () => {
    const rank = { rank: "silver", sales_60: 1500, commission_percent: 7.99, fee_percent: 2, fee_fixed: 1 };
    api.mySeller.mockResolvedValue({
      ...base,
      seller: { ...sellerRow, commission_percent: 7.99, rank, payout_fee: 3 },
      ranks: [
        { rank: "bronze", min_sales: 0, commission_percent: 8.99, fee_percent: 2, fee_fixed: 1 },
        { rank: "silver", min_sales: 1000, commission_percent: 7.99, fee_percent: 2, fee_fixed: 1 },
        { rank: "gold", min_sales: 3000, commission_percent: 6.99, fee_percent: 2, fee_fixed: 1 },
      ],
      balance: { pending: 0, available: 100, paid_out: 0 },
    });
    render(wrap(<SellPage />));
    const box = (await screen.findByRole("heading", { name: "Your seller rank: Silver" })).closest("section")!;
    expect(box.textContent).toContain("$1,500.00 more makes you Gold");
    expect(box.querySelector("[role=progressbar]")!.getAttribute("aria-valuenow")).toBe("50");
    expect(screen.getByText(/\$97.00 after the 2% \+ \$1.00 payout fee/)).toBeTruthy();
  });

  it("pausing keeps every other field of the offer", async () => {
    api.mySeller.mockResolvedValue({ ...base, seller: sellerRow, listings: [listing] });
    render(wrap(<SellPage />));
    fireEvent.click(await screen.findByRole("button", { name: "Pause" }));
    await waitFor(() =>
      expect(api.saveListing).toHaveBeenCalledWith(
        expect.objectContaining({ id: "l1", price: 2.5, stock: 100, min_qty: 10, max_qty: 50, status: "paused" }),
      ),
    );
  });

  it("delivers a paid sale with a note and writes to the buyer, without the buyer's contact details", async () => {
    api.mySeller.mockResolvedValue({ ...base, seller: sellerRow });
    render(wrap(<SellPage />));
    fireEvent.click(await screen.findByRole("tab", { name: "Sales" }));
    expect(await screen.findByText(/Character Hero, server EU-1/)).toBeTruthy();
    expect(screen.getByText("$45.00")).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/@/);
    fireEvent.change(screen.getByLabelText(/Delivery note/), { target: { value: "Traded 18:40" } });
    fireEvent.click(screen.getByRole("button", { name: "Mark delivered" }));
    await waitFor(() => expect(api.sellerDeliver).toHaveBeenCalledWith("o1", "Traded 18:40"));
    fireEvent.change(screen.getByLabelText("Message to the buyer"), { target: { value: "On my way" } });
    fireEvent.click(screen.getByRole("button", { name: "Send" }));
    await waitFor(() => expect(api.sellerMessage).toHaveBeenCalledWith("o1", "On my way"));
  });

  it("a suspended seller can't add offers", async () => {
    api.mySeller.mockResolvedValue({
      ...base,
      seller: { ...sellerRow, status: "suspended", status_reason: "Chargebacks" },
    });
    render(wrap(<SellPage />));
    expect(await screen.findByText(/suspended/)).toBeTruthy();
    expect((screen.getByRole("button", { name: "+ New offer" }) as HTMLButtonElement).disabled).toBe(true);
  });

  it("shows what the seller receives, rounded like the database", () => {
    expect(sellerGets(50, 10)).toBe(45);
    expect(sellerGets(2.25, 10)).toBe(2.02); // fee 0.225 → 0.23, as round(0.225, 2) in Postgres
    expect(sellerGets(19.99, 12.5)).toBe(17.49);
  });

  it("has no axe violations on each seller screen", async () => {
    const axe = (await import("axe-core")).default;
    const check = async (what: string) => {
      const r = await axe.run(document.body, {
        rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
      });
      expect(r.violations.map((v) => `${what}: ${v.id} ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual(
        [],
      );
    };
    render(wrap(<SellPage />));
    await screen.findByLabelText("Aion 2");
    await check("apply");
    cleanup();
    api.mySeller.mockResolvedValue({ ...base, seller: sellerRow, listings: [listing] });
    render(wrap(<SellPage />));
    await screen.findByText("Kinah EU fast");
    await check("offers");
    fireEvent.click(screen.getByRole("tab", { name: "Sales" }));
    await screen.findByText(/Character Hero/);
    await check("sales");
    fireEvent.click(screen.getByRole("tab", { name: "Shop & payouts" }));
    await screen.findByLabelText(/Shop name/);
    await check("shop");
  });
});

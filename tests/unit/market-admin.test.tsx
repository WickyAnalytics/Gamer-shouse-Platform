// @vitest-environment jsdom
// Members → Marketplace (22_seller_market.sql): each part shows only for the permission it needs, and the buttons call
// the right database functions. The database checks every permission again; this tests the screen.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

let perms: string[] = [];
vi.mock("@/features/auth/store", () => ({
  useAuth: (sel?: (s: unknown) => unknown) => {
    const s = { ready: true, session: { user: { id: "me" } }, access: { perms } };
    return sel ? sel(s) : s;
  },
  can: (_a: unknown, p: string) => perms.includes(p),
}));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({}) }));
vi.mock("@/lib/supabase/table-reads", () => ({
  marketGames: async () => [{ slug: "aion-2", name: "Aion 2", image: null, active: true, sort: 0 }],
  marketCategories: async () => [{ id: "c1", game: "aion-2", name: "Kinah", kind: "currency", unit: "1M Kinah", active: true, sort: 0 }],
}));
const api = vi.hoisted(() => ({
  sellerApplications: vi.fn(),
  reviewSellerApplication: vi.fn(),
  sellersAdmin: vi.fn(),
  setSeller: vi.fn(),
  paySeller: vi.fn(),
  ranksGet: vi.fn(),
  ranksSave: vi.fn(),
  listingsAdmin: vi.fn(),
  hideListing: vi.fn(),
  settingsGet: vi.fn(),
  settingsSave: vi.fn(),
  saveGame: vi.fn(),
  saveCategory: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/market", async (orig) => ({ ...(await orig<object>()), ...api }));
vi.mock("@/components/ui/Toast", () => ({ toast: vi.fn() }));

const { MarketAdmin } = await import("@/features/roles/MarketAdmin");
const wrap = (n: ReactNode) => <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>{n}</QueryClientProvider>;
const tabs = () => screen.getAllByRole("tab").map((t) => t.textContent);
const RANKS = [
  { rank: "bronze", min_sales: 0, commission_percent: 8.99, fee_percent: 2, fee_fixed: 1 },
  { rank: "silver", min_sales: 1000, commission_percent: 7.99, fee_percent: 2, fee_fixed: 1 },
];
const seller = (o: object = {}) => ({
  user_id: "s1",
  name: "Kinah King",
  slug: "kinah-king",
  email: "k@x.test",
  status: "active",
  status_reason: null,
  commission_percent: null,
  created_at: "2026-12-01",
  payout_method: "PayPal",
  payout_details: "k@paypal.test",
  offers: 2,
  sales: 3,
  pending: 22.5,
  available: 67.5,
  payout_fee: 2.35,
  rank: { rank: "bronze", sales_60: 75, commission_percent: 8.99, fee_percent: 2, fee_fixed: 1 },
  paid_out: 0,
  ...o,
});

beforeEach(() => {
  api.sellerApplications.mockResolvedValue([
    { id: "a1", user_id: "u1", email: "new@x.test", name: "New Seller", games: ["Aion 2"], sells: "Kinah", status: "pending", created_at: "2026-12-10" },
  ]);
  api.reviewSellerApplication.mockResolvedValue({ status: "approved" });
  api.sellersAdmin.mockResolvedValue([seller(), seller({ user_id: "s2", name: "Empty Shop", available: 0, payout_details: null, payout_method: null })]);
  api.paySeller.mockResolvedValue({ id: "p1", amount: 65.15 });
  api.ranksGet.mockResolvedValue(RANKS);
  api.ranksSave.mockImplementation(async (r) => r);
  api.listingsAdmin.mockResolvedValue([]);
  api.settingsGet.mockResolvedValue({ commission_percent: 10, protection_days: 3, unpaid_hours: 24 });
  api.settingsSave.mockImplementation(async (s) => s);
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("Members → Marketplace", () => {
  it("shows each part only to the permission that runs it", () => {
    perms = ["users"];
    render(wrap(<MarketAdmin owner={false} />));
    expect(tabs()).toEqual(["Seller applications", "Sellers & payouts", "Offers"]);
    cleanup();
    perms = ["payouts"];
    render(wrap(<MarketAdmin owner={false} />));
    expect(tabs()).toEqual(["Sellers & payouts"]);
    cleanup();
    perms = ["catalog"];
    render(wrap(<MarketAdmin owner={false} />));
    expect(tabs()).toEqual(["Games & categories", "Offers"]);
    cleanup();
    perms = [];
    render(wrap(<MarketAdmin owner />));
    expect(tabs()).toEqual(["Commission & protection"]);
    cleanup();
    render(wrap(<MarketAdmin owner={false} />));
    expect(screen.getByText(/no marketplace permissions/)).toBeTruthy();
  });

  it("approves a seller application with the note", async () => {
    perms = ["users"];
    render(wrap(<MarketAdmin owner={false} />));
    await screen.findByText("New Seller");
    fireEvent.change(screen.getByLabelText("Decision note"), { target: { value: "welcome" } });
    fireEvent.click(screen.getByRole("button", { name: "Approve" }));
    await waitFor(() => expect(api.reviewSellerApplication).toHaveBeenCalledWith("a1", "approve", "welcome"));
  });

  it("Users admins don't see payout details or the payout button; Payouts admins pay what is ready", async () => {
    perms = ["users"];
    render(wrap(<MarketAdmin owner={false} />));
    fireEvent.click(screen.getByRole("tab", { name: "Sellers & payouts" }));
    await screen.findByText("Kinah King");
    expect(screen.queryByText(/k@paypal.test/)).toBeNull();
    expect(screen.queryByRole("button", { name: "Record payout" })).toBeNull();
    cleanup();

    perms = ["payouts"];
    render(wrap(<MarketAdmin owner={false} />));
    await screen.findByText("Kinah King");
    expect(screen.getByText(/Pays to: PayPal · k@paypal.test/)).toBeTruthy();
    const pay = screen.getAllByRole("button", { name: "Record payout" });
    expect((pay[1] as HTMLButtonElement).disabled).toBe(true); // nothing ready for the empty shop
    fireEvent.click(pay[0]!);
    const dlg = await screen.findByRole("dialog");
    expect(dlg.textContent).toContain("Send $65.15 to the seller"); // 53: 67.50 minus the withdrawal fee
    fireEvent.change(dlg.querySelector("[name=reference]")!, { target: { value: "TX-1" } });
    fireEvent.submit(dlg.querySelector("form")!);
    await waitFor(() => expect(api.paySeller).toHaveBeenCalledWith("s1", 65.15, "PayPal", "TX-1", ""));
  });

  it("saves the ranks (53: they decide the commission), protection period and unpaid hours", async () => {
    perms = ["settings"];
    render(wrap(<MarketAdmin owner={false} />));
    const fee = (await screen.findByLabelText("Silver: Commission, %")) as HTMLInputElement;
    expect(fee.value).toBe("7.99");
    fireEvent.change(fee, { target: { value: "7.5" } });
    fireEvent.submit(fee.form!);
    await waitFor(() => expect(api.ranksSave).toHaveBeenCalledWith([RANKS[0], { ...RANKS[1], commission_percent: 7.5 }]));
    const days = screen.getByLabelText(/Protection period/) as HTMLInputElement;
    fireEvent.change(days, { target: { value: "4" } });
    fireEvent.submit(days.form!);
    await waitFor(() => expect(api.settingsSave).toHaveBeenCalledWith({ commission_percent: 10, protection_days: 4, unpaid_hours: 24 }));
  });

  it("lists games with their categories, and admins never set prices", async () => {
    perms = ["catalog"];
    render(wrap(<MarketAdmin owner={false} />));
    await screen.findByText("Aion 2");
    expect(screen.getByRole("button", { name: "Edit category Kinah" })).toBeTruthy();
    expect(document.querySelector("input[name*=price]")).toBeNull();
  });
});

describe("Members → Marketplace accessibility", () => {
  it("has no axe violations in each part (colour contrast is checked in the browser runs)", async () => {
    const axe = (await import("axe-core")).default;
    perms = ["users", "payouts", "catalog", "settings"];
    render(wrap(<MarketAdmin owner={false} />));
    for (const [tab, wait] of [
      ["Seller applications", "New Seller"],
      ["Sellers & payouts", "Kinah King"],
      ["Games & categories", "Aion 2"],
      ["Offers", "No offers"],
      ["Commission & protection", "Protection period, days"],
    ] as const) {
      fireEvent.click(screen.getByRole("tab", { name: tab }));
      await screen.findAllByText(wait);
      const r = await axe.run(document.body, { rules: { "color-contrast": { enabled: false }, region: { enabled: false } } });
      expect(r.violations.map((v) => `${tab}: ${v.id} ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
    }
  });
});

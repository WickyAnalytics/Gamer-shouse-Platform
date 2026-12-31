// @vitest-environment jsdom
// The marketplace for buyers (22_seller_market.sql, phase 4): live offers, the buy dialog and the MK- order panel on
// the track page. The database checks everything again; these test the screens and the calls they make.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

const st = vi.hoisted(() => ({
  session: null as unknown,
  access: {} as Record<string, unknown>,
  memberships: [] as Array<{ role: string }>,
  flags: { marketplace: false },
}));
vi.mock("@/features/auth/store", () => {
  const get = () => ({ ready: true, session: st.session, access: st.access, memberships: st.memberships, profile: { display_name: "Buyer B" } });
  return {
    useAuth: (sel?: (s: unknown) => unknown) => (sel ? sel(get()) : get()),
    can: (s: { access: { active_perms?: string[] } }, p: string) => !!s.access.active_perms?.includes(p),
  };
});
vi.mock("@/lib/features", () => ({ features: st.flags }));
vi.mock("@/lib/env", async (orig) => ({ ...(await orig<object>()), backendEnabled: true }));
const openLogin = vi.fn();
vi.mock("@/lib/ui-store", () => ({ useUi: (sel: (s: unknown) => unknown) => sel({ openLogin }) }));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({}) }));
vi.mock("@/lib/supabase/table-reads", () => ({
  marketGames: async () => [
    { slug: "aion-2", name: "Aion 2", image: null, active: true, sort: 0 },
    { slug: "wow", name: "WoW", image: null, active: true, sort: 1 },
    { slug: "old", name: "Old game", image: null, active: false, sort: 2 },
  ],
  loadMessages: async () => [],
}));
vi.mock("@/features/catalog/components/GameArt", () => ({ StageArt: () => <span>art</span> }));
vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));
const push = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, replace: vi.fn() }) }));
vi.mock("@/features/spam/turnstile", () => ({ formPass: vi.fn(async () => "pass-1") }));
const api = vi.hoisted(() => ({
  marketOffers: vi.fn(),
  marketBuy: vi.fn(),
  marketOrder: vi.fn(),
  marketConfirm: vi.fn(),
  marketCancelUnpaid: vi.fn(),
  settingsGet: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/market", async (orig) => ({ ...(await orig<object>()), ...api }));
const chat = vi.hoisted(() => ({ orderChat: vi.fn(), postOrderMessage: vi.fn() }));
vi.mock("@/lib/supabase/rpc/orders", async (orig) => ({ ...(await orig<object>()), ...chat }));
vi.mock("@/features/admin/admin-writes", () => ({ postStaffMessage: vi.fn() }));
vi.mock("@/components/ui/Toast", () => ({ toast: vi.fn() }));

const { MarketplacePage } = await import("@/features/homepage/MarketplacePage");
const { MarketPanel } = await import("@/features/orders/MarketPanel");
const { OrderChat } = await import("@/features/orders/OrderChat");
const wrap = (n: ReactNode) => (
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
    {n}
  </QueryClientProvider>
);
const catalog = [{ slug: "aion-2", name: "Aion 2", accent: "#0af" }] as never[];
const offer = (o: Record<string, unknown>) => ({
  id: "l1",
  game: "aion-2",
  game_name: "Aion 2",
  category_id: "c1",
  category: "Kinah",
  kind: "currency",
  unit: "1M Kinah",
  title: "Kinah EU fast",
  description: "Face to face",
  price: 2.5,
  stock: 100,
  min_qty: 10,
  max_qty: 50,
  delivery_minutes: 30,
  region: "EU",
  seller: { name: "Kinah King", slug: "kinah-king", since: "2026-11-01", sales: 12 },
  ...o,
});
const OFFERS = [
  offer({}),
  offer({
    id: "l2",
    title: "Kinah NA cheap",
    price: 1.9,
    region: "NA",
    seller: { name: "Cheap Co", slug: "c", since: "2026-12-01", sales: 0 },
  }),
  offer({
    id: "l3",
    category_id: "c2",
    category: "Accounts",
    kind: "account",
    unit: null,
    title: "Lvl 60 Templar",
    price: 120,
    stock: 1,
    min_qty: 1,
    max_qty: 1,
  }),
  offer({ id: "l4", game: "wow", game_name: "WoW", title: "WoW gold", price: 5 }),
];
const order = {
  code: "MK-ABCD1234",
  status: "pending",
  payment_status: "unpaid",
  payment_plan: "upfront",
  items: [],
} as never;

beforeEach(() => {
  st.session = null;
  st.access = {};
  st.memberships = [];
  st.flags.marketplace = false;
  api.marketOffers.mockResolvedValue(OFFERS);
  api.settingsGet.mockResolvedValue({ commission_percent: 10, protection_days: 3, unpaid_hours: 24 });
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("marketplace offers", () => {
  it("stays closed for buyers while the switch is off: no offers fetched, no fake listings", async () => {
    render(wrap(<MarketplacePage games={catalog} />));
    expect(screen.getByText("No offers yet")).toBeTruthy();
    expect(screen.getByText(/The marketplace is not open yet/)).toBeTruthy();
    expect((screen.getByLabelText("Search offers") as HTMLInputElement).disabled).toBe(true);
    expect(api.marketOffers).not.toHaveBeenCalled();
  });

  it("shows staff a preview of the real offers before it opens", async () => {
    st.session = { user: { id: "staff-1" } }; // permissions only count for somebody who is signed in
    st.access = { active_perms: ["catalog"] };
    render(wrap(<MarketplacePage games={catalog} />));
    expect(await screen.findByText("Kinah EU fast")).toBeTruthy();
    expect(screen.getByText("Staff preview")).toBeTruthy();
    // only active market games are tiles; the WoW offer is on its own game
    expect(screen.queryByText("Old game")).toBeNull();
    expect(screen.queryByText("WoW gold")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /WoW/ }));
    expect(await screen.findByText("WoW gold")).toBeTruthy();
  });

  it("filters by kind, category, region, budget and search, and sorts by price", async () => {
    st.flags.marketplace = true;
    render(wrap(<MarketplacePage games={catalog} />));
    await screen.findByText("Kinah EU fast");
    expect(screen.queryByText("Staff preview")).toBeNull();
    const titles = () => screen.queryAllByRole("heading", { level: 3 }).map((h) => h.textContent);
    // recommended: most sales first
    expect(titles().slice(0, 3)).toEqual(["Kinah EU fast", "Lvl 60 Templar", "Kinah NA cheap"]);
    fireEvent.click(screen.getByRole("button", { name: /Accounts/ }));
    expect(titles()).toContain("Lvl 60 Templar");
    expect(titles()).not.toContain("Kinah EU fast");
    fireEvent.click(screen.getByRole("button", { name: /All offers/ }));
    fireEvent.change(screen.getByLabelText("Category"), { target: { value: "c1" } });
    expect(titles()).not.toContain("Lvl 60 Templar");
    fireEvent.change(screen.getByRole("combobox", { name: /Sort/ }), { target: { value: "low" } });
    expect(titles().slice(0, 2)).toEqual(["Kinah NA cheap", "Kinah EU fast"]);
    fireEvent.click(screen.getByLabelText("NA"));
    expect(titles()).toEqual(expect.not.arrayContaining(["Kinah EU fast"]));
    fireEvent.click(screen.getByLabelText("NA"));
    fireEvent.change(screen.getByLabelText("Max price per unit"), { target: { value: "2" } });
    expect(screen.getByText(/1 offer$/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Max price per unit"), { target: { value: "" } });
    fireEvent.change(screen.getByLabelText("Search offers"), { target: { value: "king" } });
    expect(titles()).toContain("Kinah EU fast");
    expect(titles()).not.toContain("Kinah NA cheap");
    fireEvent.change(screen.getByLabelText("Search offers"), { target: { value: "zzz" } });
    expect(screen.getByText("No offers match")).toBeTruthy();
  });

  it("asks visitors to sign in before buying", async () => {
    st.flags.marketplace = true;
    render(wrap(<MarketplacePage games={catalog} />));
    fireEvent.click(await screen.findByRole("button", { name: "Buy Kinah EU fast from Kinah King" }));
    const d = await screen.findByRole("dialog");
    fireEvent.click(within(d).getByRole("button", { name: "Sign in or create account" }));
    expect(openLogin).toHaveBeenCalledWith("in");
    expect(api.marketBuy).not.toHaveBeenCalled();
  });

  it("buys with a pass, keeps the quantity inside the offer's limits and opens the order", async () => {
    st.flags.marketplace = true;
    st.session = { user: { id: "u1" } };
    api.marketBuy.mockResolvedValue("MK-ABCD1234");
    render(wrap(<MarketplacePage games={catalog} />));
    fireEvent.click(await screen.findByRole("button", { name: "Buy Kinah EU fast from Kinah King" }));
    const d = await screen.findByRole("dialog");
    expect(within(d).getByRole("button", { name: "Place order · $25.00" })).toBeTruthy();
    const qty = within(d).getByLabelText(/How many/);
    fireEvent.change(qty, { target: { value: "60" } });
    expect(within(d).getByText(/Choose between 10 and 50/)).toBeTruthy();
    expect((within(d).getByRole("button", { name: /Place order/ }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(qty, { target: { value: "20" } });
    expect(within(d).getByRole("button", { name: "Place order · $50.00" })).toBeTruthy();
    expect(await within(d).findByText(/3 days after/)).toBeTruthy();
    fireEvent.change(within(d).getByLabelText(/Where should it be delivered/), { target: { value: "Aria · Siel" } });
    fireEvent.change(within(d).getByLabelText(/Anything else/), { target: { value: "evenings" } });
    fireEvent.submit(
      within(d)
        .getByRole("button", { name: /Place order/ })
        .closest("form")!,
    );
    await waitFor(() => expect(push).toHaveBeenCalledWith("/track/?code=MK-ABCD1234"));
    expect(api.marketBuy).toHaveBeenCalledWith({
      pass: "pass-1",
      listing: "l1",
      qty: 20,
      name: "Buyer B",
      discord: "",
      notes: "Deliver to: Aria · Siel\n\nevenings",
    });
  });

  it("shows boosters one sentence in place of the form", async () => {
    st.flags.marketplace = true;
    st.session = { user: { id: "u1" } };
    st.memberships = [{ role: "booster" }];
    render(wrap(<MarketplacePage games={catalog} />));
    fireEvent.click(await screen.findByRole("button", { name: "Buy Kinah EU fast from Kinah King" }));
    const d = await screen.findByRole("dialog");
    expect(within(d).getByText(/Booster accounts can’t buy/)).toBeTruthy();
    expect(within(d).queryByRole("button", { name: /Place order/ })).toBeNull();
  });

  it("shows the database's reason when a purchase is refused", async () => {
    st.flags.marketplace = true;
    st.session = { user: { id: "u1" } };
    api.marketBuy.mockRejectedValue(new Error("Only 5 left"));
    render(wrap(<MarketplacePage games={catalog} />));
    fireEvent.click(await screen.findByRole("button", { name: "Buy Kinah EU fast from Kinah King" }));
    const d = await screen.findByRole("dialog");
    fireEvent.change(within(d).getByLabelText(/Where should it be delivered/), { target: { value: "Aria" } });
    fireEvent.submit(
      within(d)
        .getByRole("button", { name: /Place order/ })
        .closest("form")!,
    );
    expect((await within(d).findByRole("alert")).textContent).toBe("Only 5 left");
    expect(push).not.toHaveBeenCalled();
  });
});

describe("marketplace order on the track page", () => {
  const deal = (o: Record<string, unknown>) => ({
    state: "awaiting_payment",
    qty: 20,
    unit_price: 2.5,
    gross: 50,
    seller: "Kinah King",
    delivered_at: null,
    delivery_note: null,
    release_after: null,
    completed_at: null,
    ...o,
  });

  it("asks a visitor to sign in, and tells other accounts it is not theirs", async () => {
    render(wrap(<MarketPanel o={order} refresh={vi.fn()} />));
    fireEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(openLogin).toHaveBeenCalled();
    cleanup();
    st.session = { user: { id: "u2" } };
    api.marketOrder.mockResolvedValue(null);
    render(wrap(<MarketPanel o={order} refresh={vi.fn()} />));
    expect(await screen.findByText(/Only the account that bought this order/)).toBeTruthy();
  });

  it("lets the buyer cancel an unpaid order after a second click", async () => {
    st.session = { user: { id: "u1" } };
    api.marketOrder.mockResolvedValue(deal({}));
    const refresh = vi.fn();
    render(wrap(<MarketPanel o={order} refresh={refresh} />));
    expect(await screen.findByText(/Pay below and Kinah King is told to deliver/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "I received it" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Cancel order" }));
    expect(api.marketCancelUnpaid).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Yes, cancel this order" }));
    await waitFor(() => expect(api.marketCancelUnpaid).toHaveBeenCalledWith("MK-ABCD1234"));
    expect(refresh).toHaveBeenCalled();
  });

  it("shows the delivery note and confirms receipt", async () => {
    st.session = { user: { id: "u1" } };
    api.marketOrder.mockResolvedValue(
      deal({
        state: "delivered",
        delivered_at: "2026-12-12T10:00:00Z",
        delivery_note: "Traded at Elyos gate",
        release_after: "2026-12-15T10:00:00Z",
      }),
    );
    render(
      wrap(
        <MarketPanel
          o={{ ...(order as object), status: "in_progress", payment_status: "paid" } as never}
          refresh={vi.fn()}
        />,
      ),
    );
    expect(await screen.findByText("Traded at Elyos gate")).toBeTruthy();
    expect(screen.getByText(/Report a problem below before/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Cancel order" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "I received it" }));
    await waitFor(() => expect(api.marketConfirm).toHaveBeenCalledWith("MK-ABCD1234"));
  });

  it("labels seller messages in the order chat", async () => {
    chat.orderChat.mockResolvedValue([
      { sender: "seller", name: "Kinah King", body: "On my way", at: "2026-12-12T10:00:00Z" },
      { sender: "client", name: "Buyer B", body: "Thanks", at: "2026-12-12T10:01:00Z" },
    ]);
    render(wrap(<OrderChat code="MK-ABCD1234" />));
    expect(await screen.findByText("Kinah King · Seller")).toBeTruthy();
    expect(screen.getByText("Buyer B")).toBeTruthy();
  });

  it("has no axe violations on the offers, the buy dialog and the order panel", async () => {
    const axe = (await import("axe-core")).default;
    const check = async (what: string) => {
      const r = await axe.run(document.body, {
        rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
      });
      expect(r.violations.map((v) => `${what}: ${v.id} ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual(
        [],
      );
    };
    st.flags.marketplace = true;
    st.session = { user: { id: "u1" } };
    render(wrap(<MarketplacePage games={catalog} />));
    await screen.findByText("Kinah EU fast");
    await check("offers");
    fireEvent.click(screen.getByRole("button", { name: "Buy Kinah EU fast from Kinah King" }));
    await screen.findByRole("dialog");
    await check("buy");
    cleanup();
    api.marketOrder.mockResolvedValue(
      deal({
        state: "delivered",
        delivery_note: "Done",
        delivered_at: "2026-12-12T10:00:00Z",
        release_after: "2026-12-15T10:00:00Z",
      }),
    );
    render(wrap(<MarketPanel o={order} refresh={vi.fn()} />));
    await screen.findByText("Done");
    await check("panel");
  });
});

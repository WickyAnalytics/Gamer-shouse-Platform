// @vitest-environment jsdom
// Phase 7 (T-11): the ledger screens read what the database booked.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const rpc = vi.hoisted(() => ({
  myEarnings: vi.fn(),
  ledgerAdmin: vi.fn(),
  commissionSave: vi.fn(),
  ledgerBackfill: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/ledger", () => rpc);

import { LedgerAdminPanel, MyEarningsPanel } from "@/features/ledger/Ledger";
import { useAuth } from "@/features/auth/store";

const row = (id: string, kind: string, amount: number, extra = {}) => ({
  id,
  at: "2026-12-19T10:00:00Z",
  kind,
  amount,
  currency: "USD",
  note: null,
  job: "J-ABC123",
  reverses: null,
  ...extra,
});
const mount = (ui: React.ReactElement) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);
beforeEach(() => {
  useAuth.setState({ session: { user: { id: "u1" } } as never, isPlatform: true });
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
  vi.restoreAllMocks();
  useAuth.setState({ session: null, isPlatform: false });
});

describe("My earnings", () => {
  it("shows balance, earned and paid, and signed entries without any order code", async () => {
    rpc.myEarnings.mockResolvedValue({
      balance: 35,
      earned: 60,
      paid: 25,
      entries: [row("e1", "payout", -25), row("e2", "earning", 60)],
    });
    const { container } = mount(<MyEarningsPanel />);
    expect((await screen.findByText("$35")).closest("li")?.textContent).toContain("Balance");
    expect(container.textContent).toContain("−$25");
    expect(container.textContent).toContain("+$60");
    expect(container.textContent).toContain("J-ABC123");
    expect(container.textContent).toContain("Paid out");
  });
  it("says so when migration 32 is not run", async () => {
    rpc.myEarnings.mockRejectedValue(new Error("Could not find the function public.my_earnings"));
    mount(<MyEarningsPanel />);
    expect(await screen.findByText("Earnings aren’t switched on yet.")).toBeTruthy();
  });
  it("has no axe violations", async () => {
    rpc.myEarnings.mockResolvedValue({ balance: 0, earned: 0, paid: 0, entries: [] });
    mount(
      <main>
        <MyEarningsPanel />
      </main>,
    );
    await screen.findByText("Nothing here yet.");
    const axe = (await import("axe-core")).default;
    const r = await axe.run(document.body, {
      rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
    });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("Staff ledger", () => {
  const data = {
    commission_percent: 0,
    house: 20,
    owed: 80,
    boosters: [{ user_id: "b1", name: "Ann", earned: 100, paid: 20, balance: 80 }],
    entries: [
      row("e1", "earning", 80, { account: "booster", order_code: "GH-1" }),
      row("e2", "commission", 20, { account: "house", order_code: "GH-1" }),
    ],
  };
  it("shows totals, booster balances and entries with the order code", async () => {
    rpc.ledgerAdmin.mockResolvedValue(data);
    const { container } = mount(<LedgerAdminPanel />);
    await screen.findByText("Ann");
    expect(container.querySelector("[data-owed]")?.textContent).toBe("$80");
    expect(container.querySelector("[data-house]")?.textContent).toBe("$20");
    expect(container.textContent).toContain("GH-1");
    expect(container.textContent).toContain("house");
  });
  it("filtering by a booster asks the database for that booster", async () => {
    rpc.ledgerAdmin.mockResolvedValue(data);
    mount(<LedgerAdminPanel />);
    fireEvent.click(await screen.findByRole("button", { name: "Ann" }));
    await waitFor(() => expect(rpc.ledgerAdmin).toHaveBeenCalledWith("b1", 200));
  });
  it("book older orders asks first, and reports how many", async () => {
    rpc.ledgerAdmin.mockResolvedValue(data);
    rpc.ledgerBackfill.mockResolvedValue(3);
    const confirm = vi.spyOn(window, "confirm");
    mount(<LedgerAdminPanel />);
    const b = await screen.findByRole("button", { name: "Book older orders" });
    confirm.mockReturnValueOnce(false);
    fireEvent.click(b);
    expect(rpc.ledgerBackfill).not.toHaveBeenCalled();
    confirm.mockReturnValueOnce(true);
    fireEvent.click(b);
    await waitFor(() => expect(rpc.ledgerBackfill).toHaveBeenCalledTimes(1));
  });
  it("hides the owner button from a non-owner", async () => {
    useAuth.setState({ isPlatform: false });
    rpc.ledgerAdmin.mockResolvedValue(data);
    mount(<LedgerAdminPanel />);
    await screen.findByText("Ann");
    expect(screen.queryByRole("button", { name: "Book older orders" })).toBeNull();
  });
});

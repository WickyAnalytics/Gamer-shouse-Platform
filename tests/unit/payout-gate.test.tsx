// @vitest-environment jsdom
// Phase 4: buyer confirmation, protection period and payout gate (29_confirm_and_payout_gate.sql). The database decides
// the timeline, the confirmation date and whether a booster can be paid; these test that the screens show it.
import { describe, it, expect, vi, afterEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));
const toast = vi.hoisted(() => vi.fn());
vi.mock("@/components/ui/Toast", () => ({ toast }));
const jobs = vi.hoisted(() => ({
  jobSettingsGet: vi.fn(),
  jobSettingsSave: vi.fn(),
  jobProtectionSave: vi.fn(),
  jobBoostersAdmin: vi.fn(async () => []),
}));
vi.mock("@/lib/supabase/rpc/jobs", async (orig) => ({ ...(await orig<object>()), ...jobs }));
// the chat inside the order card is not part of this test
vi.mock("@/features/orders/OrderChat", () => ({ OrderChat: () => null }));

import { OrderCard, Timeline } from "@/features/orders/OrderCard";
import { OrderList, type Ctx } from "@/features/orders/dashboard/OrderList";
import { JobSettings } from "@/features/jobs/JobSettings";
import type { Order } from "@/features/orders/dashboard/lib";
import type { ClientOrder } from "@/features/orders/types";
import type { TimelineStep } from "@/lib/supabase/rpc/orders";

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});
const wrap = (ui: ReactNode) =>
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      {ui}
    </QueryClientProvider>,
  );

const steps = (states: TimelineStep["state"][]): TimelineStep[] =>
  (["paid", "assigned", "in_progress", "proof", "confirm", "completed"] as const).map((key, i) => ({
    key,
    label: {
      paid: "Paid",
      assigned: "Booster assigned: Gate",
      in_progress: "In progress",
      proof: "Proof under review",
      confirm: "Done, please confirm",
      completed: "Completed",
    }[key],
    state: states[i]!,
    at: states[i] === "done" ? "2026-12-18T10:00:00Z" : null,
  }));

describe("the client's timeline", () => {
  it("shows the six steps with their state, and marks the current one", () => {
    render(<Timeline steps={steps(["done", "done", "done", "done", "now", "todo"])} />);
    const items = screen.getAllByRole("listitem");
    expect(items.map((li) => li.className)).toEqual(["done", "done", "done", "done", "now", ""]);
    expect(items[4]!.getAttribute("aria-current")).toBe("step");
    expect(items[4]!.textContent).toContain("Done, please confirm");
    expect(items[4]!.textContent).toContain("(current step)");
    expect(items[5]!.textContent).toContain("(not yet)");
    expect(items[1]!.textContent).toContain("Booster assigned: Gate");
    // a date only under the done steps
    expect(items[0]!.querySelector("small")).not.toBeNull();
    expect(items[5]!.querySelector("small")).toBeNull();
  });
  it("replaces the old three-step bar on the order card, and tells when the order confirms itself", () => {
    const o = {
      code: "GH-TEST0001",
      status: "completed",
      payment_status: "paid",
      client_confirmed_at: null,
      actions: ["confirm", "chat"],
      timeline: steps(["done", "done", "done", "done", "now", "todo"]),
      confirm_due: "2026-12-21T10:00:00Z",
    } as unknown as ClientOrder;
    render(<OrderCard o={o} refresh={() => undefined} />);
    expect(screen.getByRole("list", { name: "Order progress" }).querySelectorAll("li")).toHaveLength(6);
    expect(screen.getByRole("button", { name: "Confirm the job is done" })).toBeTruthy();
    const due = document.querySelector("[data-confirm-due]")!;
    expect(due.textContent).toMatch(/confirms itself on/);
    expect(due.getAttribute("data-confirm-due")).toBe("2026-12-21T10:00:00Z");
  });
  it("keeps the old bar when the database sends no timeline (before 29, or My orders)", () => {
    const o = { code: "GH-TEST0002", status: "in_progress", payment_status: "paid" } as unknown as ClientOrder;
    render(<OrderCard o={o} refresh={() => undefined} />);
    expect(screen.getByRole("list", { name: "Order progress" }).querySelectorAll("li")).toHaveLength(3);
    expect(document.querySelector("[data-confirm-due]")).toBeNull();
  });
  it("has no axe violations", async () => {
    const axe = (await import("axe-core")).default;
    render(
      <main>
        <Timeline steps={steps(["done", "done", "now", "todo", "todo", "todo"])} />
      </main>,
    );
    const r = await axe.run(document.body, {
      rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
    });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("the payout gate on the dashboard", () => {
  const order = {
    id: "o1",
    code: "GH-PAY00001",
    status: "completed",
    payment_status: "paid",
    team_id: "t1",
    items: [],
    total: 20,
  } as unknown as Order;
  const ctx = (a: Partial<NonNullable<Ctx["acts"]>[string]>): Ctx =>
    ({
      admin: true,
      myTeams: [],
      host: "t1",
      proof: {},
      acts: { o1: { stage: "awaiting_customer", actions: ["view_proof"], ...a } },
    }) as unknown as Ctx;
  const list = (c: Ctx) =>
    render(<OrderList orders={[order]} ctx={c} me="u1" teams={[]} onAct={vi.fn()} onPass={vi.fn()} />);
  it("shows why the booster can't be paid yet, and no Pay button", () => {
    list(
      ctx({
        payout_wait:
          "Waiting for the client to confirm. If nobody reports a problem, the order confirms itself on Dec 21",
      }),
    );
    expect(screen.queryByRole("button", { name: "Pay booster" })).toBeNull();
    expect(document.querySelector("[data-payout-wait]")!.textContent).toMatch(/Waiting for the client to confirm/);
  });
  it("shows Pay booster once the database lists it", () => {
    list(ctx({ stage: "completed", actions: ["record_payout", "view_proof"], payout_wait: null }));
    expect(screen.getByRole("button", { name: "Pay booster" })).toBeTruthy();
    expect(document.querySelector("[data-payout-wait]")).toBeNull();
  });
});

describe("Jobs settings: buyer protection period", () => {
  const settings = {
    assignment_mode: "apply",
    max_active_jobs: 3,
    updated_at: null,
    can_edit: true,
    protection_days: 3,
  };
  it("saves a new number of days with its own function", async () => {
    jobs.jobSettingsGet.mockResolvedValue(settings);
    jobs.jobSettingsSave.mockResolvedValue(settings);
    jobs.jobProtectionSave.mockResolvedValue({ ...settings, protection_days: 5 });
    wrap(<JobSettings canLimits />);
    const input = await screen.findByLabelText("Buyer protection period (days)");
    fireEvent.change(input, { target: { value: "5" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(jobs.jobProtectionSave).toHaveBeenCalledWith(5));
    expect(jobs.jobSettingsSave).toHaveBeenCalledWith("apply", 3);
  });
  it("doesn't call it when the days didn't change", async () => {
    jobs.jobSettingsGet.mockResolvedValue(settings);
    jobs.jobSettingsSave.mockResolvedValue(settings);
    wrap(<JobSettings canLimits />);
    await screen.findByLabelText("Buyer protection period (days)");
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(jobs.jobSettingsSave).toHaveBeenCalled());
    expect(jobs.jobProtectionSave).not.toHaveBeenCalled();
  });
  it("hides the field before 29 is run", async () => {
    jobs.jobSettingsGet.mockResolvedValue({ ...settings, protection_days: undefined });
    wrap(<JobSettings canLimits />);
    await screen.findByRole("button", { name: "Save" });
    expect(screen.queryByLabelText("Buyer protection period (days)")).toBeNull();
  });
});

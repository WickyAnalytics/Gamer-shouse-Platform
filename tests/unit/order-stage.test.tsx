// @vitest-environment jsdom
// Phase 2: one order stage (26_order_stage.sql) — the badge, the buyer's buttons and the staff buttons are drawn
// from the stage and the `actions` list the database sends, never re-decided in the browser.
import { describe, it, expect, afterEach } from "vitest";
import { render, cleanup, screen } from "@testing-library/react";
import { ORDER_STAGES, type StaffAction } from "@/lib/supabase/rpc/orders";
import { StageBadge, BUYER_STAGE, STAFF_STAGE, isStage } from "@/features/orders/StageBadge";
import { buyerCan } from "@/features/orders/OrderCard";
import { OrderList, actsOf, type Ctx } from "@/features/orders/dashboard/OrderList";
import { applyFilters, DASH0, type Order } from "@/features/orders/dashboard/lib";
import type { ClientOrder } from "@/features/orders/types";

afterEach(cleanup);

describe("StageBadge", () => {
  it("has a buyer and a staff label for every stage", () => {
    for (const s of ORDER_STAGES) {
      expect(BUYER_STAGE[s], s).toBeTruthy();
      expect(STAFF_STAGE[s], s).toBeTruthy();
    }
    expect(isStage("proof_review")).toBe(true);
    expect(isStage("PROOF_REVIEW")).toBe(false);
  });
  it("shows the friendly label for each persona, and nothing for no stage (market orders)", () => {
    render(<StageBadge stage="awaiting_customer" />);
    expect(screen.getByText("Done: please confirm")).toBeTruthy();
    cleanup();
    render(<StageBadge stage="awaiting_customer" who="staff" />);
    expect(screen.getByText("Waiting for client")).toBeTruthy();
    cleanup();
    const { container } = render(<StageBadge stage={null} />);
    expect(container.innerHTML).toBe("");
    render(<StageBadge stage={"bogus" as never} />);
    expect(document.querySelector(".ah-stage")).toBeNull();
  });
  it("uses the design-system pill and a tone per stage", () => {
    render(<StageBadge stage="disputed" who="staff" />);
    const el = document.querySelector(".ah-stage")!;
    expect(el.className).toMatch(/\bis-alert\b/);
    expect(el.getAttribute("data-stage")).toBe("disputed");
  });
  it("has no axe violations (colour contrast is checked in the browser runs)", async () => {
    const axe = (await import("axe-core")).default;
    render(
      <main>
        {ORDER_STAGES.map((s) => (
          <p key={s}>
            <StageBadge stage={s} /> <StageBadge stage={s} who="staff" />
          </p>
        ))}
      </main>,
    );
    const r = await axe.run(document.body, { rules: { "color-contrast": { enabled: false }, region: { enabled: false } } });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("buyer buttons come from `actions`", () => {
  const base = { status: "completed", client_confirmed_at: null, can_review: true, can_dispute: true, pay: { can_pay: true } } as unknown as ClientOrder;
  it("follows the database's list when it is there", () => {
    const o = { ...base, actions: ["chat"] } as ClientOrder;
    for (const a of ["confirm", "review", "open_dispute", "pay"] as const) expect(buyerCan(o, a), a).toBe(false);
    expect(buyerCan({ ...base, actions: ["confirm", "pay", "chat"] } as ClientOrder, "confirm")).toBe(true);
  });
  it("falls back to today's flags when the database is older (no actions sent)", () => {
    expect(buyerCan(base, "confirm")).toBe(true);
    expect(buyerCan(base, "review")).toBe(true);
    expect(buyerCan(base, "open_dispute")).toBe(true);
    expect(buyerCan(base, "pay")).toBe(true);
    expect(buyerCan({ ...base, client_confirmed_at: "x" } as ClientOrder, "confirm")).toBe(false);
  });
});

describe("staff buttons come from `actions`", () => {
  const order = (p: Partial<Order> = {}) =>
    ({ id: "o1", code: "GH-1", status: "pending", payment_status: "unpaid", total: 10, archived: false, items: [], customer_name: "Ann", created_at: new Date().toISOString(), ...p }) as unknown as Order;
  const ctx = (actions: StaffAction[], stage = "open"): Ctx => ({ admin: true, myTeams: [], host: null, acts: { o1: { stage: stage as never, actions } } });
  const shown = () => [...document.querySelectorAll("[data-oact]")].map((b) => b.getAttribute("data-oact"));
  const draw = (c: Ctx, o = order()) => render(<OrderList orders={[o]} ctx={c} me="me" teams={[]} onAct={() => {}} onPass={() => {}} />);

  it("shows only the buttons the database lists, plus Details", () => {
    draw(ctx([]));
    expect(shown()).toEqual(["details"]);
    cleanup();
    draw(ctx(["assign", "cancel", "mark_paid", "archive"]));
    expect(shown()).toEqual(["paid", "archive", "cancel", "details"]);
  });
  it("keeps the same buttons as before for a booster's job", () => {
    draw(ctx(["start_job", "release_job"], "assigned"));
    expect(shown()).toEqual(["start", "release", "details"]);
    cleanup();
    draw(ctx(["send_proof", "view_proof"], "proof_review"));
    expect(screen.getByRole("button", { name: "Add more proof" })).toBeTruthy();
    expect(shown()).toEqual(["complete", "closeout", "details"]);
    cleanup();
    draw(ctx(["record_payout", "view_proof"], "completed"));
    expect(screen.getByRole("button", { name: "Pay booster" })).toBeTruthy();
    expect(shown()).toEqual(["closeout", "details"]);
  });
  it("shows a pass-to-team picker only with `pass`, and the staff stage badge", () => {
    draw(ctx(["take"]));
    expect(document.querySelector("[data-pass]")).toBeNull();
    cleanup();
    draw(ctx(["take", "pass"], "proof_review"));
    expect(document.querySelector("[data-pass]")).toBeTruthy();
    expect(screen.getByText("Proof to check")).toBeTruthy();
  });
  it("shows no action buttons before the database answers", () => {
    draw({ admin: true, myTeams: [], host: null });
    expect(shown()).toEqual(["details"]);
    expect(actsOf({}, "o1")).toEqual([]);
  });
  it("filters the list by stage", () => {
    const list = [order({ id: "1", stage: "open" } as never), order({ id: "2", stage: "proof_review" } as never)];
    expect(applyFilters(list, { ...DASH0, stage: "proof_review" }).map((x) => x.id)).toEqual(["2"]);
    expect(applyFilters(list, DASH0).map((x) => x.id)).toEqual(["1", "2"]);
  });
});

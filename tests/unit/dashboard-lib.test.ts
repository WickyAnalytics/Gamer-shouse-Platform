import { describe, expect, it } from "vitest";
import { applyFilters, DASH0, inQueue, kpisOf, statsOf, toCSV, type Order } from "@/features/orders/dashboard/lib";

const o = (p: Partial<Order>) => ({ id: "1", code: "GH-1", status: "pending", payment_status: "unpaid", total: 10, archived: false, items: [{ title: "Carry", qty: 2 }], customer_name: "Ann", ...p }) as unknown as Order;
describe("staff dashboard logic (legacy console.js)", () => {
  const list = [o({ id: "1" }), o({ id: "2", status: "completed", client_confirmed_at: "x", payment_status: "paid", total: 30 }), o({ id: "3", archived: true, code: "GH-3", customer_name: "Bob" }), o({ id: "4", status: "completed", total: 5, fulfil_team: "t" })];
  it("filters by view, status, search text and 'needs a team'", () => {
    expect(applyFilters(list, DASH0).map((x) => x.id)).toEqual(["1", "2", "4"]);
    expect(applyFilters(list, { ...DASH0, view: "archive" }).map((x) => x.id)).toEqual(["3"]);
    expect(applyFilters(list, { ...DASH0, view: "all", q: "bob" }).map((x) => x.id)).toEqual(["3"]);
    expect(applyFilters(list, { ...DASH0, status: "completed" }).map((x) => x.id)).toEqual(["2", "4"]);
    expect(applyFilters(list, { ...DASH0, team: "none" }).map((x) => x.id)).toEqual(["1", "2"]);
  });
  it("counts chips and KPIs from live orders only", () => {
    expect(statsOf(list, true).map((s) => [s.label, s.n])).toEqual([["Pending", 1], ["In progress", 0], ["Done, waiting for the client", 1], ["Done, awaiting payment", 1], ["Needs a team", 1]]);
    expect(statsOf(list, false)).toHaveLength(4);
    expect(kpisOf(list)).toEqual({ pending: 1, working: 0, waiting: 1, due: 5, paid: 30 });
  });
  it("exports CSV with quoted cells and an items column", () => {
    const csv = toCSV([o({ customer_name: 'A "B", C', fulfil_team: "t" })], [{ id: "t", name: "Team T" }]).split("\n");
    expect(csv[0]).toMatch(/^code,created_at,.*,notes,items$/);
    expect(csv[1]).toContain('"A ""B"", C"');
    expect(csv[1]).toContain("Team T");
    expect(csv[1]).toMatch(/Carry x2$/);
  });
});

describe("the parts of the Orders desk (48)", () => {
  const o = (p: object) => ({ archived: false, status: "pending", payment_status: "paid", stage: "open", ...p }) as unknown as Order;
  it("puts each order where its next step is", () => {
    expect(inQueue("check", o({ stage: "proof_review" }))).toBe(true);
    expect(inQueue("check", o({ stage: "in_progress" }), { actions: [], release_requested: true })).toBe(true);
    expect(inQueue("assign", o({ stage: "applied" }))).toBe(true);
    expect(inQueue("assign", o({ stage: "in_progress" }))).toBe(false);
    expect(inQueue("unpaid", o({ payment_status: "unpaid" }))).toBe(true);
    expect(inQueue("unpaid", o({ payment_status: "unpaid", status: "cancelled" }))).toBe(false);
    expect(inQueue("pay", o({ stage: "completed" }), { actions: ["record_payout"] })).toBe(true);
    expect(inQueue("pay", o({ stage: "completed" }), { actions: ["view_proof"] })).toBe(false);
    expect(inQueue("assign", o({ archived: true }))).toBe(false);
  });
});

import { describe, expect, it } from "vitest";
import { calc, ledgerCsv, rowsFromSheet, rstate, type LedgerRow } from "@/features/hub/lib";

describe("hub calc (preview of public.calc_shares)", () => {
  it("equal seats, leftover to finishers", () => {
    const r = calc({ total: 100, runs: 2, seats: 2, split_mode: "seats", leftover_mode: "finishers", house_percent: 10 }, [
      { done: 2 },
      { done: 1 },
    ]);
    expect(r.pool).toBeCloseTo(90);
    expect(r.rows[0]!.share).toBeCloseTo(45 + 22.5);
    expect(r.rows[1]!.share).toBeCloseTo(22.5);
    expect(r.paid + 0).toBeCloseTo(90);
  });
  it("by work done and manual", () => {
    expect(calc({ total: 90, runs: 1, split_mode: "units", house_percent: 0 }, [{ done: 1 }, { done: 2 }]).rows.map((x) => x.share)).toEqual([30, 60]);
    expect(calc({ total: 90, split_mode: "manual" }, [{ manual: "10" }, { manual: 5 }]).paid).toBe(15);
  });
  it("team keeps unfinished runs", () => {
    const r = calc({ total: 100, runs: 4, seats: 1, split_mode: "seats", leftover_mode: "house" }, [{ done: 1 }]);
    expect(r.rows[0]!.share).toBeCloseTo(25);
    expect(r.kept).toBeCloseTo(75);
  });
});

describe("sheet import and csv", () => {
  it("reads rows and booster blocks", () => {
    const csv = "Date,Code,Type,Runs,key,Price,Currency,Rate,Buyer,Ann,Done,Actual\n3/14/2025,X1,Pilot,2,raid,$40,USD,1,bob,TRUE,x,2\n";
    const rows = rowsFromSheet(csv);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ date: "2025-03-14", ref: "X1", runs: 2, price: 40, shares: [{ name: "Ann", done: 2 }] });
  });
  it("states and csv", () => {
    const r = { id: "1", code: "A", total: 10, runs: 1, created_at: "2025-01-01", shares: [{ booster_id: "b", name: "Ann, J", done: 1, share: 5 }] } as LedgerRow;
    expect(rstate(r)).toBe("draft");
    // 39: a finalized order the payout rule holds is not ready to pay
    expect(rstate({ ...r, locked: true, hold: null })).toBe("final");
    expect(rstate({ ...r, locked: true, hold: "Waiting for the client to confirm" })).toBe("held");
    expect(ledgerCsv([r])).toContain('"Ann, J",1,5.00,Draft');
    // 48: paid with "Pay booster" on the Orders desk, so the hub has nothing left to do, with or without a split
    const onOrder = 'Already paid with "Pay booster" on the order';
    expect(rstate({ ...r, shares: [], hold: onOrder })).toBe("paid");
    expect(rstate({ ...r, hold: onOrder })).toBe("paid");
    expect(rstate({ ...r, shares: [], hold: null })).toBe("todo");
    // 48: a team leader gets no price
    expect(ledgerCsv([{ ...r, total: null }])).toContain(",A,,,,,,1,");
  });
});

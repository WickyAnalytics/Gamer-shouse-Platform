import { describe, expect, it } from "vitest";
import { canBuy, canPayBoosters, type Me } from "@/lib/access";

const me = (p: Partial<Me> = {}): Me => ({
  signed: true,
  isPlatform: false,
  role: "user",
  activePerms: [],
  memberships: [],
  ...p,
});
const booster = [{ role: "booster" }];

describe("canBuy", () => {
  it("lets guests and clients buy", () => {
    expect(canBuy(me({ signed: false }))).toBe(true);
    expect(canBuy(me())).toBe(true);
  });
  it("refuses boosters, also with the support role", () => {
    expect(canBuy(me({ memberships: booster }))).toBe(false);
    expect(canBuy(me({ memberships: booster, role: "support", activePerms: ["chat"] }))).toBe(false);
  });
  it("refuses somebody who leads one team and boosts for another", () => {
    expect(canBuy(me({ memberships: [{ role: "owner" }, { role: "booster" }] }))).toBe(false);
  });
  it("lets team leaders, admins and the owner buy (test orders)", () => {
    expect(canBuy(me({ memberships: [{ role: "admin" }] }))).toBe(true);
    expect(canBuy(me({ memberships: booster, role: "admin", activePerms: ["orders"] }))).toBe(true);
    expect(canBuy(me({ memberships: booster, isPlatform: true, owner: true, role: "owner" }))).toBe(true);
  });
});

describe("canPayBoosters", () => {
  it("needs the Payouts permission, a team role is not enough", () => {
    expect(canPayBoosters(me({ memberships: [{ role: "owner" }] }))).toBe(false);
    expect(canPayBoosters(me({ role: "admin", activePerms: ["orders", "payments"] }))).toBe(false);
    expect(canPayBoosters(me({ role: "admin", activePerms: ["payouts"] }))).toBe(true);
    expect(canPayBoosters(me({ isPlatform: true, role: "owner" }))).toBe(true);
    expect(canPayBoosters(me({ signed: false, activePerms: ["payouts"] }))).toBe(false);
  });
});

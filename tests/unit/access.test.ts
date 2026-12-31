import { describe, expect, it, vi } from "vitest";
import { canBuy, canEditSite, canOpen, canPayBoosters, closedBecause, firstQueue, homeFor, homeOfWorkspace, isPublic, menuOf, onlyLeads, queuesOf, safeNext, seesMoney, tabsOf, toolsOf, whoFor, workspacesOf, type Me } from "@/lib/access";
import { PERMS } from "@/features/auth/types";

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

// ── the access table (roles and routing, phase 3) ──
const admin = (...perms: string[]) => me({ role: "admin", activePerms: perms, storedPerms: perms });
const WHO: Record<string, Me> = {
  guest: me({ signed: false }),
  client: me(),
  booster: me({ memberships: booster }),
  leader: me({ memberships: [{ role: "admin" }] }),
  seller: me({ seller: "active" }),
  support: me({ role: "support", activePerms: ["chat"] }),
  orders: admin("orders"),
  payments: admin("payments"),
  payouts: admin("payouts"),
  reports: admin("reports"),
  catalog: admin("catalog"),
  content: admin("content"),
  settings: admin("settings"),
  teams: admin("teams"),
  users: admin("users"),
  ai: admin("ai_agent"),
  full: me({ role: "admin", isPlatform: true, activePerms: PERMS }),
  owner: me({ role: "owner", isPlatform: true, owner: true, activePerms: PERMS }),
  suspended: me({ suspended: true, memberships: booster, seller: "active", storedPerms: ["orders"] }),
};
const FULL = ["full", "owner"];
const signedIn = Object.keys(WHO).filter((k) => k !== "guest");
/** page → everybody who may open it */
const TABLE: Record<string, string[]> = {
  "/account/": signedIn,
  "/two-factor/": signedIn,
  "/jobs/": ["booster", "leader"],
  "/me/profile/": ["booster", "leader"],
  "/me/verify/": signedIn,
  "/dashboard/": ["leader", "support", "orders", "payments", "payouts", ...FULL],
  "/hub/": ["leader", "payouts", "reports", ...FULL],
  "/support/": ["support", "ai", ...FULL],
  "/support/?tab=inbox": ["support", ...FULL],
  "/support/?tab=agent": ["ai", ...FULL],
  "/trust/reviews/": ["content", ...FULL],
  "/trust/settings/": ["content", ...FULL],
  "/trust/disputes/": ["support", "orders", "payments", ...FULL],
  "/trust/payments/": ["payments", ...FULL],
  "/trust/refunds/": ["payments", ...FULL],
  "/trust/payouts/": ["payouts", ...FULL],
  "/trust/ledger/": ["payments", "payouts", ...FULL],
  "/roles/": ["payouts", "catalog", "settings", "teams", "users", ...FULL],
  "/roles/?tab=people": ["users", ...FULL],
  "/roles/?tab=verify": ["users", ...FULL],
  "/roles/?tab=apps": ["teams", ...FULL],
  "/roles/?tab=signin": ["owner"],
  "/roles/?tab=audit": ["owner"],
  "/admin/": FULL,
  "/admin/catalog/import/": ["catalog", ...FULL],
  "/admin/catalog/bulk/": ["catalog", ...FULL],
  "/admin/homepage/": ["content", ...FULL],
  "/design/": ["content", ...FULL],
  "/admin/spam/": ["settings", ...FULL],
};
const PUBLIC = ["/", "/boosting/", "/games/", "/game/aion-2/", "/service/abc/", "/marketplace/", "/team/x/", "/booster/x/", "/page/x/", "/pages/", "/offer/?t=1", "/track/?code=GH-1", "/login/", "/signup/", "/reset/", "/sell/"];

describe("canOpen", () => {
  for (const [page, may] of Object.entries(TABLE))
    it(page, () => expect(Object.keys(WHO).filter((k) => canOpen(page, WHO[k]!))).toEqual(Object.keys(WHO).filter((k) => may.includes(k))));
  it("public pages are open to everybody, also while suspended", () => {
    for (const p of PUBLIC) {
      expect(isPublic(p)).toBe(true);
      for (const w of Object.values(WHO)) expect(canOpen(p, w)).toBe(true);
    }
  });
  it("an address that is not in the table is closed, also to the owner", () => {
    for (const p of ["/secret/", "/admin/other/", "/dashboard/x/", "/game/", "/game/a/b/"]) expect(canOpen(p, WHO.owner!)).toBe(false);
  });
  it("old and unknown sections of /trust/ open for whoever has a section there", () => {
    expect(canOpen("/trust/pages/", WHO.payments!)).toBe(true);
    expect(canOpen("/trust/pages/", WHO.client!)).toBe(false);
  });
  it("a team leader without the two-factor code has no team pages", () => {
    const l = me({ memberships: [{ role: "owner" }], mfaPending: true });
    expect(canOpen("/dashboard/", l)).toBe(false);
    expect(closedBecause("/dashboard/", l)).toBe("two-factor");
    expect(closedBecause("/admin/", l)).toBe("role");
  });
  it("a team rank does not open the storefront editor, Catalog or Content does", () => {
    expect(Object.keys(WHO).filter((k) => canEditSite(WHO[k]!))).toEqual(["catalog", "content", ...FULL]);
  });
});

describe("why a page is closed", () => {
  it("tells apart signed out, suspended, two-factor and the wrong role", () => {
    expect(closedBecause("/dashboard/", WHO.guest!)).toBe("signed-out");
    expect(closedBecause("/jobs/", WHO.suspended!)).toBe("suspended");
    expect(closedBecause("/dashboard/", WHO.client!)).toBe("role");
    const pending = me({ role: "admin", mfaPending: true, storedPerms: ["orders"] });
    expect(closedBecause("/dashboard/", pending)).toBe("two-factor");
    expect(closedBecause("/trust/payments/", pending)).toBe("role");
    expect(closedBecause("/admin/", me({ role: "owner", mfaPending: true, storedPerms: PERMS }))).toBe("two-factor");
  });
  it("says in one sentence who each page is for", () => {
    for (const p of Object.keys(TABLE)) expect(whoFor(p)).toMatch(/^[A-Z][^.]+\.$/);
  });
});

describe("tabsOf", () => {
  it("lists only the sections the person may open", () => {
    expect(tabsOf("/roles/", WHO.payouts!)).toEqual(["market", "jobs"]);
    expect(tabsOf("/roles/", WHO.full!)).toEqual(["people", "invites", "verify", "apps", "market", "jobs"]);
    expect(tabsOf("/roles/", WHO.owner!)).toEqual(["people", "invites", "verify", "apps", "market", "jobs", "signin", "audit"]);
    expect(tabsOf("/roles/", WHO.leader!)).toEqual([]);
    expect(tabsOf("/support/", WHO.support!)).toEqual(["inbox", "canned", "data"]);
    expect(tabsOf("/trust/", WHO.payments!)).toEqual(["disputes", "payments", "refunds", "ledger"]);
  });
});

describe("homeFor and workspacesOf", () => {
  const HOME: Record<string, string> = {
    guest: "/", client: "/account/", booster: "/jobs/", leader: "/dashboard/", seller: "/sell/", support: "/support/", orders: "/dashboard/",
    payments: "/trust/payments/", payouts: "/dashboard/", reports: "/hub/", catalog: "/roles/", content: "/trust/reviews/", settings: "/roles/", teams: "/roles/",
    users: "/roles/", ai: "/support/", full: "/admin/", owner: "/admin/", suspended: "/account/",
  };
  for (const [k, home] of Object.entries(HOME)) it(`${k} starts on ${home}`, () => expect(homeFor(WHO[k]!)).toBe(home));
  it("never sends anybody to a page they can't open", () => {
    const people = [...Object.values(WHO), admin("discounts"), admin(), ...PERMS.map((p) => admin(p)), me({ role: "owner", mfaPending: true, storedPerms: PERMS })];
    for (const w of people) for (const last of [null, "client", "booster", "seller", "staff"] as const) expect(canOpen(homeFor(w, last), w)).toBe(true);
  });
  it("somebody with several roles goes to the most senior, or to the workspace they used last if they still have it", () => {
    const both = me({ role: "admin", activePerms: ["orders"], memberships: booster, seller: "active" });
    expect(workspacesOf(both)).toEqual(["staff", "booster", "seller", "client"]);
    expect(homeFor(both)).toBe("/dashboard/");
    expect(homeFor(both, "booster")).toBe("/jobs/");
    expect(homeFor(both, "seller")).toBe("/sell/");
    expect(homeFor(both, "client")).toBe("/account/");
    expect(homeFor(WHO.client!, "staff")).toBe("/account/");
  });
  it("a plain client and a suspended account have only the client workspace", () => {
    expect(workspacesOf(WHO.client!)).toEqual(["client"]);
    expect(workspacesOf(WHO.suspended!)).toEqual(["client"]);
    expect(workspacesOf(WHO.guest!)).toEqual([]);
    expect(workspacesOf(me({ seller: "suspended" }))).toEqual(["client"]);
  });
});

describe("workspaces (phase 4)", () => {
  const names = (ws: Parameters<typeof menuOf>[0], w: Me) => menuOf(ws, w).map((l) => l.label);
  it("everybody in a team has the Booster workspace, because the database lets them take jobs", () => {
    expect(workspacesOf(WHO.booster!)).toEqual(["booster", "client"]);
    expect(workspacesOf(WHO.leader!)).toEqual(["staff", "booster", "client"]);
    expect(workspacesOf(WHO.seller!)).toEqual(["seller", "client"]);
  });
  it("each workspace has only its own links, and every link opens", () => {
    expect(names("client", WHO.owner!)).toEqual(["My orders"]);
    expect(names("booster", WHO.booster!)).toEqual(["Jobs", "My public profile"]);
    expect(names("seller", WHO.seller!)).toEqual(["Sell"]);
    expect(names("staff", WHO.leader!)).toEqual(["Orders desk", "Team hub"]);
    expect(names("staff", WHO.support!)).toEqual(["Orders desk", "Support inbox", "Reviews & problems"]);
    expect(names("staff", WHO.payments!)).toEqual(["Orders desk", "Reviews & problems", "Payments"]);
    expect(names("staff", WHO.owner!)).toEqual(["Orders desk", "Team hub", "Admin", "Support inbox", "Reviews & problems", "Payments", "Payment list", "Members"]);
    for (const w of Object.values(WHO))
      for (const ws of ["client", "booster", "seller", "staff"] as const) for (const l of menuOf(ws, w)) expect(canOpen(l.href, w)).toBe(true);
  });
  it("a plain client, a guest and a suspended account get no link of another workspace", () => {
    for (const k of ["client", "guest", "suspended"]) for (const ws of ["booster", "seller", "staff"] as const) expect(menuOf(ws, WHO[k]!)).toEqual([]);
  });
  it("every workspace a person has starts on a page they can open", () => {
    for (const w of Object.values(WHO)) for (const ws of workspacesOf(w)) expect(canOpen(homeOfWorkspace(ws, w)!, w)).toBe(true);
  });
  it("the staff bar's tools need the permission their save needs", () => {
    const tools = (w: Me) => toolsOf(w).map((t) => t.key);
    expect(tools(WHO.content!)).toEqual(["edit-site", "home-sections"]);
    expect(tools(WHO.catalog!)).toEqual(["add-game", "import-catalog"]);
    expect(tools(admin("discounts"))).toEqual(["discounts"]);
    for (const k of ["leader", "support", "orders", "payments", "payouts", "client", "booster"]) expect(tools(WHO[k]!)).toEqual([]);
    expect(tools(WHO.owner!)).toHaveLength(7);
  });
  it("the Orders desk by permission", () => {
    expect(queuesOf(WHO.orders!)).toEqual(["check", "assign"]);
    expect(firstQueue(WHO.payments!)).toBe("unpaid");
    expect(firstQueue(WHO.payouts!)).toBe("pay");
    expect(queuesOf(WHO.support!)).toEqual([]);
    expect(firstQueue(WHO.owner!)).toBe("");
    expect(Object.keys(WHO).filter((k) => seesMoney(WHO[k]!))).toEqual(["payments", "payouts", "reports", ...FULL]);
    expect(Object.keys(WHO).filter((k) => onlyLeads(WHO[k]!))).toEqual(["leader"]);
    expect(onlyLeads(me({ role: "admin", activePerms: ["orders"], memberships: [{ role: "admin" }] }))).toBe(false);
  });
});

describe("safeNext", () => {
  it("accepts pages of this site that the person may open, with their query", () => {
    expect(safeNext("/dashboard/", WHO.orders!)).toBe("/dashboard/");
    expect(safeNext("/dashboard", WHO.orders!)).toBe("/dashboard/");
    expect(safeNext("/support/?tab=inbox&thread=1", WHO.support!)).toBe("/support/?tab=inbox&thread=1");
    expect(safeNext("/track/?code=GH-1", WHO.client!)).toBe("/track/?code=GH-1");
    expect(safeNext("/two-factor/?next=%2Fadmin%2F", WHO.client!)).toBe("/two-factor/?next=%2Fadmin%2F");
  });
  it("takes the GitHub Pages folder off, because the router adds it", () => {
    vi.stubEnv("NEXT_PUBLIC_BASE_PATH", "/Repo");
    expect(safeNext("/Repo/account/", WHO.client!)).toBe("/account/");
    expect(safeNext("/Repo", WHO.client!)).toBe("/");
    expect(safeNext("/Repository/account/", WHO.client!)).toBeNull();
    vi.unstubAllEnvs();
  });
  it("drops what follows #, which can hold a private order key", () => {
    expect(safeNext("/track/?code=GH-1#k=secret", WHO.client!)).toBe("/track/?code=GH-1");
  });
  it("refuses pages the person may not open", () => {
    expect(safeNext("/dashboard/", WHO.client!)).toBeNull();
    expect(safeNext("/roles/?tab=audit", WHO.full!)).toBeNull();
    expect(safeNext("/nothing-here/", WHO.owner!)).toBeNull();
  });
  it("refuses the sign-in pages", () => {
    for (const p of ["/login/", "/login", "/signup/", "/reset/", "/login/?next=/admin/", "/%6cogin/"]) expect(safeNext(p, WHO.owner!)).toBeNull();
  });
  it("refuses other sites, however they are written", () => {
    const bad = [
      "", null, undefined, "https://evil.test/", "http:evil.test", "//evil.test/", "///evil.test", "/\\evil.test", "\\\\evil.test", "/\t/evil.test", "/\n/evil.test",
      "/%2Fevil.test/", "/%252Fevil.test/", "/%25252Fevil.test/", "/%5Cevil.test", "/%255Cevil.test", "/%09/evil.test", "/..//evil.test/", "/%2e%2e//evil.test", "/.%2e/%2fevil.test",
      "javascript:alert(1)", "/javascript:alert(1)", "data:text/html,x", " /account/", "account/", "/account/@evil.test", "/account/%", "/account/%00", "/" + "a".repeat(600),
      "/%2525252525252Fevil.test",
    ];
    for (const b of bad) expect([b, safeNext(b, WHO.owner!)]).toEqual([b, null]);
  });
});

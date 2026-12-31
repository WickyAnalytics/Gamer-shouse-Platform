import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { OWNER_EMAIL } from "./support/auth";

// Roles and routing, phase 3: the access table on the screens. Every role signs in, lands on its first page, and opens
// every private page by typing the address: it gets the page, or one sentence that says who the page is for.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

async function person(role: string, tag: string) {
  if (role === "owner") return OWNER_EMAIL;
  const email = `rt-${role}-${tag}@e2e.test`,
    uid = await ensureUser(email, `Rt ${role}`);
  const perms: Record<string, string> = { orders: "{orders}", payments: "{payments}", payouts: "{payouts}", content: "{content}", catalog: "{catalog}", support: "{}", full: "{catalog,content,orders,routing,payments,payouts,reports,chat,discounts,teams,users,settings,ai_agent}" };
  if (perms[role])
    await psql(`insert into platform_roles(user_id, role, perms) values (${lit(uid)}, ${lit(role === "support" ? "support" : "admin")}, ${lit(perms[role]!)}) on conflict (user_id) do nothing`);
  if (role === "booster" || role === "leader" || role === "suspended")
    await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, ${lit(role === "leader" ? "admin" : "booster")}, 'Rt' from teams where is_host on conflict do nothing`);
  if (role === "seller") await psql(`insert into sellers(user_id, display_name, slug, status) values (${lit(uid)}, 'Rt Seller', ${lit("rt-seller-" + tag)}, 'active') on conflict do nothing`);
  if (role === "suspended") await psql(`insert into account_status(user_id, reason) values (${lit(uid)}, 'test') on conflict do nothing`);
  return email;
}
async function fill(page: Page, email: string) {
  const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
}
const PAGES = ["account/", "two-factor/", "jobs/", "me/profile/", "me/verify/", "dashboard/", "hub/", "support/", "trust/reviews/", "trust/disputes/", "trust/settings/", "trust/payments/", "trust/refunds/", "trust/payouts/", "trust/ledger/", "roles/", "roles/?tab=audit", "admin/", "admin/catalog/import/", "admin/catalog/bulk/", "admin/homepage/", "admin/spam/", "design/"];
const MINE = ["account/", "two-factor/", "me/verify/"];
const ROLES: Array<{ role: string; home: RegExp; open: string[] }> = [
  { role: "client", home: /\/account\/$/, open: MINE },
  { role: "booster", home: /\/jobs\/$/, open: [...MINE, "jobs/", "me/profile/"] },
  { role: "leader", home: /\/dashboard\/$/, open: [...MINE, "jobs/", "me/profile/", "dashboard/", "hub/"] },
  { role: "seller", home: /\/sell\/$/, open: MINE },
  { role: "support", home: /\/support\/$/, open: [...MINE, "dashboard/", "support/", "trust/disputes/"] },
  { role: "orders", home: /\/dashboard\/$/, open: [...MINE, "dashboard/", "trust/disputes/"] },
  { role: "payments", home: /\/trust\/payments\/$/, open: [...MINE, "dashboard/", "trust/disputes/", "trust/payments/", "trust/refunds/", "trust/ledger/"] },
  { role: "payouts", home: /\/dashboard\/$/, open: [...MINE, "dashboard/", "hub/", "trust/payouts/", "trust/ledger/", "roles/"] },
  { role: "content", home: /\/trust\/reviews\/$/, open: [...MINE, "trust/reviews/", "trust/settings/", "admin/homepage/", "design/"] },
  { role: "catalog", home: /\/roles\/$/, open: [...MINE, "roles/", "admin/catalog/import/", "admin/catalog/bulk/"] },
  // full access without a team: everything but the booster pages and the owner's audit log
  { role: "full", home: /\/admin\/$/, open: PAGES.filter((p) => !["jobs/", "me/profile/", "roles/?tab=audit"].includes(p)) },
  { role: "owner", home: /\/admin\/$/, open: PAGES },
  { role: "suspended", home: /\/account\/$/, open: MINE },
];
for (const { role, home, open } of ROLES)
  test(`${role}: lands on the right page, and every address gives the page or the reason`, async ({ page }, info) => {
    test.setTimeout(120_000);
    await page.goto("./login/");
    await fill(page, await person(role, info.project.name));
    await expect(page).toHaveURL(home);
    for (const p of PAGES) {
      await page.goto("./" + p);
      const closed = page.locator("[data-closed]");
      // a booster's old links to the desk and the hub go to the jobs page (phase 2)
      if (role === "booster" && (p === "dashboard/" || p === "hub/")) {
        await expect(page).toHaveURL(/\/jobs\/$/);
        continue;
      }
      if (open.includes(p)) {
        await expect(page.locator("main h1").first(), `${role} ${p}`).toBeVisible();
        await expect(closed, `${role} ${p}`).toHaveCount(0);
      } else {
        await expect(closed, `${role} ${p}`).toBeVisible();
        await expect(closed).toHaveAttribute("data-closed", role === "suspended" ? "suspended" : "role");
        await expect(closed.getByRole("link", { name: /^Go to / })).toBeVisible();
      }
      await expect(page).toHaveURL((u) => (u.pathname + u.search).endsWith("/" + p)); // no redirect
    }
  });

test("a visitor: every private page asks to sign in and remembers the way back, public pages open", async ({ page }) => {
  test.setTimeout(120_000);
  for (const p of PAGES) {
    await page.goto("./" + p);
    await expect(page, p).toHaveURL((u) => u.pathname.endsWith("/login/") && u.searchParams.get("next") === "/" + p);
    await expect(page.locator("[name=password]").first()).toBeVisible();
  }
  for (const p of ["", "boosting/", "games/", "game/aion-2/", "marketplace/", "pages/", "track/", "sell/", "signup/", "reset/"]) {
    await page.goto("./" + p);
    await expect(page.locator("main h1, main h2").first(), p).toBeVisible();
    await expect(page).toHaveURL((u) => u.pathname.endsWith("/Gamer-shouse-Platform/" + p));
    await expect(page.locator("#admin-bar, [data-closed]")).toHaveCount(0);
  }
});

test("a booster still has the order they placed before, without a way to buy or the staff side of it", async ({ page }, info) => {
  const email = await person("client", "was-" + info.project.name);
  const code = await psql(`insert into orders(code, team_id, game_name, customer_name, client_id, items, total, staff_notes, imported)
    select ${lit("RT-WAS-" + info.project.name.toUpperCase())}, t.id, 'AION 2', 'Was Client', u.id, '[{"title":"Old raid","qty":1,"price":10}]', 10, 'SECRETNOTE', true
      from teams t, auth.users u where t.is_host and u.email = ${lit(email)} on conflict (code) do update set staff_notes = 'SECRETNOTE' returning code`);
  await psql(`insert into team_members(team_id, user_id, role, display_name) select t.id, u.id, 'booster', 'Was' from teams t, auth.users u where t.is_host and u.email = ${lit(email)} on conflict do nothing`);
  const answers: Promise<string>[] = [];
  page.on("response", (r) => { if (/\/rest\/v1\//.test(r.url())) answers.push(r.text().catch(() => "")); });
  await page.goto("./login/");
  await fill(page, email);
  await expect(page).toHaveURL(/\/jobs\/$/);
  await page.goto("./account/");
  await expect(page.getByText(code.split("\n")[0]!).first()).toBeVisible();
  await expect(page.locator(".hdr-cart")).toHaveCount(0);
  expect((await Promise.all(answers)).join("\n")).not.toContain("SECRETNOTE");
});

test("a plain client sees no staff link, tile, bar or button, also after choosing “booster or team” at sign-up", async ({ page }, info) => {
  const email = await person("client", "plain-" + info.project.name);
  await psql(`update profiles set account_type = 'team' where user_id = (select id from auth.users where email = ${lit(email)})`);
  await page.goto("./login/");
  await fill(page, email);
  await expect(page).toHaveURL(/\/account\/$/);
  const STAFF = /Orders desk|Team hub|Support inbox|Members|Editing mode|Admin\b|Payments desk|Design system|Job board|booster account is waiting/;
  for (const p of ["", "account/", "games/", "game/aion-2/", "boosting/", "marketplace/", "pages/", "track/", "sell/"]) {
    await page.goto("./" + p);
    await expect(page.locator("#acct-btn")).toBeAttached();
    await expect(page.locator("#admin-bar, .adm, #admin-link")).toHaveCount(0);
    expect(await page.locator("#acct-menu").textContent()).toBe("My ordersTwo-step sign-inSign out");
    expect(await page.locator("main").innerText()).not.toMatch(STAFF);
  }
  await page.locator("#menu-btn").click();
  for (const t of ["Settings", "Menu"]) {
    await page.locator(".site-menu").getByRole("tab", { name: t }).click();
    expect(await page.locator(".site-menu").innerText()).not.toMatch(STAFF);
  }
});

test("?next=: a closed page brings the person back after signing in; other sites and closed pages are refused", async ({ page }, info) => {
  const orders = await person("orders", "next-" + info.project.name);
  await page.goto("./trust/disputes/");
  await expect(page).toHaveURL(/\/login\/\?next=%2Ftrust%2Fdisputes%2F$/);
  await fill(page, orders);
  await expect(page).toHaveURL(/\/Gamer-shouse-Platform\/trust\/disputes\/$/); // the folder is there once
  // signed in already: the sign-in page forwards, and only to a page of this site that they may open
  for (const bad of ["https://evil.test/", "//evil.test", "/%2Fevil.test", "/\\evil.test", "/login/", "/admin/"]) {
    await page.goto("./login/?next=" + encodeURIComponent(bad));
    await expect(page).toHaveURL(/127\.0\.0\.1:4173\/Gamer-shouse-Platform\/dashboard\/$/);
  }
});

test("an unknown tab opens the first allowed one and corrects the address", async ({ page }, info) => {
  await page.goto("./login/");
  await fill(page, await person("payments", "tabs-" + info.project.name));
  await expect(page).toHaveURL(/payments\/$/);
  await page.goto("./trust/pages/");
  await expect(page).toHaveURL(/\/trust\/disputes\/$/);
  await page.goto("./trust/");
  await expect(page).toHaveURL(/\/trust\/disputes\/$/);
});

test("signing in from the pop-up at checkout stays on the page and keeps the cart; a booster is told they can't buy", async ({ page }, info) => {
  const bag = () => page.evaluate(() => localStorage.getItem("gh_cart"));
  await page.goto("./game/aion-2/");
  await page.locator(".svc [data-cart=add]").first().click();
  await expect.poll(bag).not.toBeNull();
  const before = await bag();
  if (info.project.name === "desktop") await page.locator(".sign-btn").click();
  else {
    // phones: the sign-in button is in the menu
    await page.locator("#menu-btn").click();
    await page.locator(".site-menu").getByRole("button", { name: "Sign in or create account" }).click();
  }
  await page.getByRole("dialog").locator("[name=email]").fill(await person("booster", "co-" + info.project.name));
  await page.getByRole("dialog").locator("[name=password]").fill("x");
  await page.getByRole("dialog").locator("[type=submit]").click();
  await expect(page.locator("#acct-btn")).toBeAttached();
  await expect(page).toHaveURL(/\/game\/aion-2\/$/);
  await expect(page.locator(".hdr-cart")).toHaveCount(0);
  expect(await bag()).toBe(before);
});

test("signing out leaves the private page, and Back shows no private data", async ({ page }, info) => {
  const slug = await psql(`select slug from teams where is_host`);
  const name = `Backcheck ${info.project.name}`;
  await rpc("create_order", { p_team: slug, p_game: "aion-2", p_name: name, p_discord: "d#1", p_email: null, p_items: [{ id: "e2e00000-0000-4000-8000-000000000012", qty: 1, opts: [] }], p_notes: "", p_plan: "upfront" });
  await page.goto("./login/");
  await fill(page, await person("orders", "out-" + info.project.name));
  await expect(page).toHaveURL(/\/dashboard\/$/);
  await expect(page.getByText(name).first()).toBeVisible();
  // another page inside the site, then the desk again, so the history holds private pages
  await page.locator("#admin-bar").getByRole("link", { name: "Reviews & problems" }).click();
  await expect(page).toHaveURL(/disputes\/$/);
  await page.locator("#admin-bar").getByRole("button", { name: "Sign out" }).click();
  await expect(page).toHaveURL(/\/Gamer-shouse-Platform\/$/);
  await page.goBack();
  await expect(page).toHaveURL(/\/login\/\?next=/);
  await expect(page.getByText(name)).toHaveCount(0);
});

test("two-factor: the sign-in page asks for the code, and a page that needs it says so", async ({ page }, info) => {
  const email = await person("orders", "mfa-" + info.project.name);
  const uid = await ensureUser(email);
  const user = { id: uid, email, aud: "authenticated", role: "authenticated", app_metadata: {}, user_metadata: {}, factors: [{ id: "f-1", factor_type: "totp", status: "verified", friendly_name: "Phone", created_at: new Date().toISOString() }] };
  await page.route("**/auth/v1/user", (r) => r.fulfill({ json: user }));
  const on = await psql("select public.mfa_required()");
  expect(on).toBe("f");
  const rule = await psql("select prosrc from pg_proc where proname = 'mfa_required'");
  await psql("create or replace function public.mfa_required() returns boolean language sql stable security definer set search_path = public as $x$ select true $x$");
  try {
    await page.goto("./login/?next=%2Fdashboard%2F");
    await fill(page, email);
    await expect(page.getByLabel("Code")).toBeVisible(); // still on the sign-in page, asking for the code
    await expect(page).toHaveURL(/\/login\//);
    await page.getByRole("button", { name: "Not now" }).click();
    await expect(page).toHaveURL(/\/account\/$/); // no rights without the code
    await page.goto("./dashboard/");
    await expect(page.locator("[data-closed=two-factor]")).toBeVisible();
    await page.getByRole("link", { name: "Enter my code" }).click();
    await expect(page).toHaveURL(/\/two-factor\/\?next=%2Fdashboard%2F$/);
    await expect(page.getByLabel("Code")).toBeVisible();
  } finally {
    await psql(`create or replace function public.mfa_required() returns boolean language sql stable security definer set search_path = public as $x$${rule}$x$`);
  }
});

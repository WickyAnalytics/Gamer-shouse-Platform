import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Roles and routing, phase 4 (48_team_desk_and_pay_place.sql): workspaces, the Orders desk by permission, the team desk,
// one place to pay a booster.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
async function person(tag: string, o: { perms?: string; support?: boolean; team?: string; seller?: boolean }) {
  const email = `ws-${tag}@e2e.test`,
    uid = await ensureUser(email, `Ws ${tag}`);
  if (o.perms || o.support)
    await psql(`insert into platform_roles(user_id, role, perms) values (${lit(uid)}, ${lit(o.support ? "support" : "admin")}, ${lit(`{${o.perms ?? ""}}`)}) on conflict (user_id) do nothing`);
  if (o.team) await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, ${lit(o.team)}, 'Ws' from teams where is_host on conflict do nothing`);
  if (o.seller) await psql(`insert into sellers(user_id, display_name, slug, status) values (${lit(uid)}, 'Ws Seller', ${lit("ws-" + tag)}, 'active') on conflict do nothing`);
  return email;
}
async function order(name: string, sql = "") {
  const slug = await psql("select slug from teams where is_host");
  const code = (await rpc("create_order", { p_team: slug, p_game: "aion-2", p_name: name, p_discord: "secret#77", p_email: "secret@client.test", p_items: [{ id: PACK, qty: 2, opts: [] }], p_notes: "my phone is 0100", p_plan: "upfront" })) as string;
  if (sql) await psql(sql.replaceAll(":code", lit(code)));
  return code;
}
const menu = async (page: Page) => {
  if (!(await page.locator("#acct-menu").isVisible())) await page.locator("#acct-btn").click();
  return page.locator("#acct-menu");
};
const paid = "update orders set payment_status = 'paid' where code = :code;";

test("somebody with several roles switches workspace: the menu changes, the rights do not", async ({ page }, info) => {
  test.skip(info.project.name === "mobile", "phones use the side panel (next test)");
  await signIn(page, await person("many-" + info.project.name, { perms: "content", team: "booster", seller: true }));
  await page.goto("./");
  await expect(page.locator("#admin-bar")).toContainText("Editing mode");
  let m = await menu(page);
  await expect(m.locator("[data-ws]")).toHaveText(["Staff", "Booster", "Seller", "Client"]);
  await expect(m.locator("[data-ws=staff]")).toHaveAttribute("aria-pressed", "true");
  await expect(m.getByRole("link")).toHaveText(["Reviews & problems", "Two-step sign-in"]);
  await m.locator("[data-ws=booster]").click();
  await expect(page).toHaveURL(/\/jobs\/$/);
  await expect(page.locator("#admin-bar")).toHaveCount(0);
  m = await menu(page);
  await expect(m.getByRole("link")).toHaveText(["Jobs", "My public profile", "Two-step sign-in"]);
  await m.locator("[data-ws=seller]").click();
  await expect(page).toHaveURL(/\/sell\/$/);
  m = await menu(page);
  await expect(m.getByRole("link")).toHaveText(["Sell", "Two-step sign-in"]);
  await m.locator("[data-ws=client]").click();
  await expect(page).toHaveURL(/\/account\/$/);
  // the store looks like it does for a client, also after a reload
  await page.goto("./");
  await expect(page.locator("#acct-btn")).toBeVisible();
  await expect(page.locator("#admin-bar, .adm")).toHaveCount(0);
  m = await menu(page);
  await expect(m.getByRole("link")).toHaveText(["My orders", "Two-step sign-in"]);
  // the rights are the same: a staff page still opens, and brings the Staff workspace back
  await page.goto("./trust/reviews/");
  await expect(page.locator("#admin-bar")).toContainText("Editing mode");
});

test("the side panel has the same switcher and links", async ({ page }, info) => {
  await signIn(page, await person("panel-" + info.project.name, { team: "booster" }));
  await page.goto("./");
  await expect(page.locator("#acct-btn")).toBeAttached();
  await page.locator("#menu-btn").click();
  const p = page.locator(".site-menu");
  await expect(p.locator("[data-ws]")).toHaveText(["Booster", "Client"]);
  await expect(p.getByRole("link", { name: "Jobs" })).toBeVisible();
  await expect(p.getByRole("link", { name: "My orders" })).toHaveCount(0);
  await p.locator("[data-ws=client]").click();
  await expect(page).toHaveURL(/\/account\/$/);
  await page.locator("#menu-btn").click();
  await expect(p.getByRole("link", { name: "My orders" })).toBeVisible();
  await expect(p.getByRole("link", { name: "Jobs" })).toHaveCount(0);
});

test("one workspace: no switcher", async ({ page }, info) => {
  await signIn(page, await person("one-" + info.project.name, {}));
  await page.goto("./");
  await expect(page.locator("#acct-btn")).toBeAttached();
  await expect(page.locator("[data-ws]")).toHaveCount(0);
});

test("a team leader gets the team's orders without the client, the price or the code, also in the answers", async ({ page }, info) => {
  const code = await order(`Hidden Client ${info.project.name}`, paid);
  const ref = await psql(`select job_ref(id) from orders where code = ${lit(code)}`);
  await psql(`update orders set status = 'in_progress', completed_at = null where code = ${lit(code)}`);
  const seen: string[] = [];
  page.on("response", async (r) => {
    if (/\/rest\/v1\//.test(r.url())) seen.push(await r.text().catch(() => ""));
  });
  await signIn(page, await person("lead-" + info.project.name, { team: "admin" }));
  await page.goto("./dashboard/");
  const card = page.locator(`[data-team-order="${ref}"]`);
  await expect(card).toBeVisible();
  await expect(card).toContainText("In progress");
  await expect(page.locator(".kpi")).toHaveCount(0);
  await expect(page.locator("#admin-bar")).not.toContainText("Editing mode");
  await page.goto("./hub/");
  await expect(page.locator("tr[data-oid]", { hasText: ref })).toBeVisible();
  await expect(page.getByRole("columnheader", { name: "Total" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: /Finalize|Import history|Create payout/ })).toHaveCount(0);
  const all = seen.join("\n");
  expect(all).toContain(ref);
  for (const s of ["Hidden Client", "secret#77", "secret@client.test", "my phone is", code]) expect(all, s).not.toContain(s);
});

test("the Orders desk by permission: parts, money tiles, and support reads only", async ({ page, browser }, info) => {
  test.setTimeout(120_000);
  const tag = info.project.name;
  const unpaid = await order(`Desk unpaid ${tag}`),
    open = await order(`Desk open ${tag}`, paid);
  const card = (p: Page, code: string) => p.locator("article[data-oid]", { hasText: code });
  await signIn(page, await person("pay-" + tag, { perms: "payments" }));
  await page.goto("./dashboard/");
  await expect(page.locator("[data-queue=unpaid]")).toHaveAttribute("aria-pressed", "true");
  await expect(card(page, unpaid)).toBeVisible();
  await expect(card(page, open)).toHaveCount(0);
  await expect(page.locator("#dash-kpi")).toContainText("Collected");

  const as = async (who: Parameters<typeof person>[1], name: string) => {
    const c = await browser.newContext({ baseURL: info.project.use.baseURL, viewport: page.viewportSize() });
    const p = await c.newPage();
    await mockSupabase(p);
    await p.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
    await signIn(p, await person(name + "-" + tag, who));
    await p.goto("./dashboard/");
    return p;
  };
  const o = await as({ perms: "orders" }, "ord");
  await expect(o.locator("[data-queue]")).toHaveCount(3);
  await o.locator("[data-queue=assign]").click();
  await expect(card(o, open)).toBeVisible();
  await expect(card(o, unpaid)).toHaveCount(0);
  await expect(o.locator("#dash-kpi")).not.toContainText("Collected");
  // an Orders admin assigns in Details without any catalog permission
  await card(o, open).getByRole("button", { name: "Details" }).click();
  await expect(o.locator("#od-assign")).toBeEnabled();
  await o.close();

  const s = await as({ support: true }, "sup");
  await expect(card(s, open)).toBeVisible();
  await expect(s.locator("[data-queue]")).toHaveCount(0);
  await expect(s.locator("#dash-kpi")).not.toContainText("Collected");
  await expect(s.locator("[data-oact]:not([data-oact=details]):not([data-oact=refresh])")).toHaveCount(0);
  await card(s, open).getByRole("button", { name: "Details" }).click();
  const d = s.getByRole("dialog");
  await expect(d).toContainText("You can read this order, not change it.");
  await expect(d.getByRole("button", { name: "Save changes" })).toHaveCount(0);
  await s.close();
});

test("one place to pay: a split moves the order from the Orders desk to the Team hub", async ({ page }, info) => {
  const uid = await ensureUser(`ws-split-${info.project.name}@e2e.test`, "Split Booster");
  const code = await order(`Split ${info.project.name}`, paid);
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Split' from teams where is_host on conflict do nothing;
    insert into boosters(team_id, name, user_id) select id, ${lit("Split " + info.project.name)}, ${lit(uid)} from teams where is_host on conflict do nothing;
    update orders set assigned_to = ${lit(uid)}, assigned_name = 'Split' where code = ${lit(code)};
    update orders set status = 'in_progress' where code = ${lit(code)};
    insert into order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) select id, ${lit(uid)}, 'Split', 'checked', now(), true, now() from orders where code = ${lit(code)};
    update orders set status = 'completed' where code = ${lit(code)}`);
  await rpc("confirm_order", { p_code: code });
  await signIn(page, await person("fin-" + info.project.name, { perms: "payouts" }));
  await page.goto("./dashboard/");
  await expect(page.locator("[data-queue=pay]")).toHaveAttribute("aria-pressed", "true");
  const card = page.locator("article[data-oid]", { hasText: code });
  await expect(card.getByRole("button", { name: "Pay booster" })).toBeVisible();
  await psql(`insert into order_shares(order_id, booster_id, done) select o.id, b.id, 1 from orders o, boosters b where o.code = ${lit(code)} and b.user_id = ${lit(uid)}`);
  await page.getByRole("button", { name: "Refresh" }).click();
  await expect(card).toHaveCount(0);
  await page.locator("[data-queue='']").click();
  await expect(card.locator("[data-payout-wait]")).toContainText("Team hub");
  await expect(card.getByRole("button", { name: "Pay booster" })).toHaveCount(0);
  await page.goto("./hub/");
  await expect(page.locator("tr[data-oid]", { hasText: code })).toContainText("Draft");
});

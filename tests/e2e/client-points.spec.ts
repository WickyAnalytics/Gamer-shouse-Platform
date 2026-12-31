import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";

// 44_client_points.sql: the client's rank and points on My orders.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("a client sees their rank and the points from a confirmed order", async ({ page }, info) => {
  const email = `points-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Points Client");
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(uid)}`);
  await psql(`delete from client_points where user_id = ${lit(uid)}; delete from orders where client_id = ${lit(uid)}`);
  const code = `PT-${info.project.name.toUpperCase()}-${Date.now() % 100000}`;
  await psql(`insert into orders(code, team_id, game, game_name, customer_name, items, total, payment_status, client_id, status)
    select ${lit(code)}, id, 'aion-2', 'AION 2', 'Points Client', '[]', 100, 'paid', ${lit(uid)}, 'completed' from teams where is_host;
    select set_config('app.confirm', '1', false);
    update orders set client_confirmed_at = now() where code = ${lit(code)};
    select set_config('app.confirm', '', false)`);
  await page.goto("./login/");
  const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
  await expect(page.getByText("Signed in").first()).toBeVisible();
  await page.goto("./account/");
  await expect(page.getByRole("heading", { name: /Your rank/ })).toContainText("Silver");
  await expect(page.getByText("Boosting points").locator("xpath=following-sibling::dd")).toContainText("1,000");
  await expect(page.getByText("Marketplace points can't be spent yet")).toBeVisible();
  await expect.poll(() => psql(`select sum(delta) from client_points where user_id = ${lit(uid)}`)).toBe("1000");
});

// 45_points_at_checkout.sql: use points on an unpaid boosting order before paying.
test("a client pays part of an unpaid order with points", async ({ page }, info) => {
  const email = `usepts-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Points Spender");
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(uid)}`);
  await psql(`delete from client_points where user_id = ${lit(uid)}; delete from orders where client_id = ${lit(uid)}`);
  const code = `UP-${info.project.name.toUpperCase()}-${Date.now() % 100000}`;
  await psql(`insert into orders(code, team_id, game, game_name, customer_name, items, total, subtotal, payment_status, client_id, status)
    select ${lit(code)}, id, 'aion-2', 'AION 2', 'Points Spender', '[{"title":"Raid","qty":1,"price":100}]', 100, 100, 'unpaid', ${lit(uid)}, 'pending' from teams where is_host;
    insert into client_points(user_id, pool, delta, kind, ref, note) values (${lit(uid)}, 'boosting', 30000, 'earn', 'seed', 'test')`);
  const before = await psql(`select paypal_on || '|' || coalesce(site_url, '') || '|' || paypal_mode from payment_settings limit 1`);
  await psql(`update payment_settings set paypal_on = true, paypal_mode = 'live', site_url = coalesce(site_url, 'https://example.test')`);
  try {
    await page.goto("./login/");
    const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
    await f.locator("[name=email]").fill(email);
    await f.locator("[name=password]").fill("any-password");
    await f.locator("[type=submit]").click();
    await expect(page.getByText("Signed in").first()).toBeVisible();
    await page.goto(`./track/?code=${code}`);
    const box = page.getByRole("region", { name: "Use your points" });
    await expect(box).toContainText("30,000 boosting points");
    await box.getByRole("button", { name: /Use 30,000 points/ }).click();
    await expect(box).toContainText("You are using 30,000 points");
    await expect.poll(() => psql(`select total || '|' || points_used from orders where code = ${lit(code)}`)).toBe("70.00|30000");
    await box.getByRole("button", { name: "Take my points back" }).click();
    await expect.poll(() => psql(`select total from orders where code = ${lit(code)}`)).toBe("100.00");
  } finally {
    const [on, url, mode] = before.split("|");
    await psql(`update payment_settings set paypal_on = ${on === "t" || on === "true" ? "true" : "false"}, paypal_mode = ${lit(mode!)}, site_url = ${url ? lit(url) : "null"}`);
  }
});

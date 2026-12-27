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
  await expect(page.getByText("Spending points at checkout is coming soon")).toBeVisible();
  await expect.poll(() => psql(`select sum(delta) from client_points where user_id = ${lit(uid)}`)).toBe("1000");
});

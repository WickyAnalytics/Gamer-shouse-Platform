import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";
import { OWNER_EMAIL } from "./support/auth";

// 40_team_applications_and_roles.sql: a team leader applies with a games drop-down; the owner gives a role by hand.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

async function signInAs(page: import("@playwright/test").Page, email: string) {
  await page.goto("./login/");
  const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
  await expect(page.getByText("Signed in").first()).toBeVisible();
}

test("a team leader applies and picks games from the drop-down", async ({ page }, info) => {
  const email = `leader-${info.project.name}-${Date.now() % 100000}@x.test`;
  const id = await ensureUser(email, "Team Lead");
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(id)}`);
  await signInAs(page, email);
  await page.goto("./account/");
  await page.getByRole("button", { name: "Become a booster" }).click();
  const dlg = page.getByRole("dialog", { name: "Become a booster" });
  await dlg.getByLabel(/I have a team/).check();
  await dlg.getByLabel("Team name").fill("Night Owls");
  await dlg.getByLabel("Team size").selectOption("community");
  await dlg.locator(".gpick summary").click();
  await dlg.locator(".gpick-list input").first().check();
  await dlg.getByLabel("Discord username").fill("lead#1");
  await dlg.getByRole("button", { name: "Send application" }).click();
  await expect
    .poll(() => psql(`select new_team_name || ',' || team_size || ',' || cardinality(games) from booster_applications where user_id = ${lit(id)}`))
    .toBe("Night Owls,community,1");
});

test("the owner makes a member a seller", async ({ page }, info) => {
  const email = `byhand-${info.project.name}-${Date.now() % 100000}@x.test`;
  const id = await ensureUser(email, "By Hand");
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(id)}`);
  await signInAs(page, OWNER_EMAIL);
  await page.goto("./roles/");
  await page.getByLabel("Search members").fill(email);
  await page.getByRole("button", { name: "Search" }).last().click();
  await page.locator(`li[data-user="${id}"] button`).click();
  page.once("dialog", (d) => void d.accept());
  await page.getByRole("button", { name: "Make seller" }).click();
  await expect.poll(() => psql(`select status from sellers where user_id = ${lit(id)}`)).toBe("active");
});

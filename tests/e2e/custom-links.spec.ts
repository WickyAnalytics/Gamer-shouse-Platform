import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 43_ranks_and_custom_links.sql: an admin ranks a booster; the booster makes a custom link; a client opens it and orders.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
async function booster(email: string, name: string) {
  const uid = await ensureUser(email, name);
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(uid)};
    insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', ${lit(name)} from teams where is_host on conflict do nothing`);
  return uid;
}

test("admin: set a booster's rank", async ({ page }, info) => {
  const name = `Rank Booster ${info.project.name}`;
  const uid = await booster(`rank-${info.project.name}@e2e.test`, name);
  await signIn(page);
  await page.goto("./roles/?tab=jobs");
  const pick = page.getByLabel(`Rank for ${name}`);
  await expect(pick).toHaveValue("pro");
  await pick.selectOption("legendary");
  await expect.poll(() => psql(`select rank from booster_ranks where user_id = ${lit(uid)}`)).toBe("legendary");
  await expect(page.getByLabel("Legendary share (%)")).toHaveValue("65");
});

test("booster makes a custom link, the client opens it and orders", async ({ page, browser }, info) => {
  const email = `links-${info.project.name}@e2e.test`;
  const name = `Link Booster ${info.project.name}`;
  const uid = await booster(email, name);
  const title = `Two raids ${info.project.name} ${Date.now() % 100000}`;
  await signIn(page, email);
  await page.goto("./jobs/");
  await page.getByRole("tab", { name: "Custom links" }).click();
  await page.getByLabel("What you will do").fill(title);
  await page.getByLabel(/Price the client pays/).fill("50");
  await expect(page.getByText("you receive")).toContainText("$35");
  await page.getByRole("button", { name: "Make link" }).click();
  await expect(page.getByText(title)).toBeVisible();
  const token = await psql(`select token from custom_offers where booster_id = ${lit(uid)} and title = ${lit(title)}`);
  expect(token).toHaveLength(32);

  // the client: not signed in, a fresh browser
  const ctx = await browser.newContext({ baseURL: info.project.use.baseURL });
  const cp = await ctx.newPage();
  await mockSupabase(cp);
  await cp.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
  await cp.goto(`./offer/?t=${token}`);
  await expect(cp.getByRole("heading", { name: title })).toBeVisible();
  await expect(cp.getByText(/^Price:/)).toContainText("$50");
  await cp.getByLabel("Your name").fill("Sam Client");
  await cp.getByLabel("Discord username").fill("sam#1");
  await cp.getByRole("button", { name: /Continue to payment/ }).click();
  await expect(cp).toHaveURL(/track\/\?code=/);
  const row = await psql(
    `select o.total || ',' || o.house_percent || ',' || o.share_percent || ',' || (o.assigned_to = ${lit(uid)}) || ',' || o.payment_status
       from custom_offers c join orders o on o.id = c.order_id where c.token = ${lit(token)}`,
  );
  expect(row).toBe("50.00,30,70,true,unpaid");
  // the same link cannot be used twice
  await cp.goto(`./offer/?t=${token}`);
  await expect(cp.getByText("This link was already used")).toBeVisible();
  await ctx.close();
});

test("a made-up link says it is not valid", async ({ page }) => {
  await page.goto("./offer/?t=notarealtoken");
  await expect(page.getByText("This link is not valid")).toBeVisible();
});

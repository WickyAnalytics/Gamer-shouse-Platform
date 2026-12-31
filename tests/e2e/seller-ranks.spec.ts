import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 53_seller_ranks.sql: a seller sees the rank and the fee, an admin records the payout after the fee. Real SQL.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
const check = async (page: Page) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  // nothing makes the page itself scroll sideways
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
};

test("a Ruby seller sees the rank; the admin pays after the fee", async ({ page }, info) => {
  const n = `${info.project.name}-${Date.now() % 100000}`;
  const email = `rank-${n}@e2e.test`;
  const uid = await ensureUser(email, "Ruby Seller");
  const buyer = await ensureUser(`rank-buyer-${n}@e2e.test`, "Rank Buyer");
  await psql(`insert into sellers(user_id, display_name, slug, payout_method) values (${lit(uid)}, ${lit("Ruby " + n)}, ${lit("ruby-" + n)}, 'PayPal');
    with o as (insert into orders(code, team_id, client_id, customer_name, items, total, kind, status, payment_status)
      select ${lit("MK-" + n)}, id, ${lit(buyer)}, 'Rank Buyer', '[]', 6000, 'market', 'pending', 'unpaid' from teams where is_host returning id)
    insert into market_deals(order_id, seller_id, buyer_id, qty, unit_price, gross, commission_percent, commission, seller_amount, state, completed_at)
      select id, ${lit(uid)}, ${lit(buyer)}, 1, 6000, 6000, 5.99, 359.40, 5640.60, 'completed', now() from o`);
  await signIn(page, email);
  await page.goto("./sell/");
  const box = page.locator("[data-seller-rank=ruby]");
  await expect(box).toContainText("$9,000.00 more makes you Diamond");
  await box.getByText("All ranks and what they cost").click();
  await expect(box.locator(".ladder li")).toHaveCount(5);
  await expect(page.locator(".sell-money")).toContainText("$5,554.99 after the 1.5% + $1.00 payout fee");
  await check(page);

  await page.evaluate(() => localStorage.clear());
  await signIn(page);
  await page.goto("./roles/?tab=market");
  await page.getByRole("tab", { name: "Sellers & payouts" }).click();
  const row = page.locator(`[data-seller="${uid}"]`);
  await expect(row).toContainText("Ruby");
  await check(page);
  await row.getByRole("button", { name: "Record payout" }).click();
  const dlg = page.getByRole("dialog");
  await expect(dlg).toContainText("Send $5,554.99 to the seller");
  await dlg.getByLabel("Transaction reference").fill("TX-RANK");
  await dlg.getByRole("button", { name: "Record payout" }).click();
  await expect(row).toContainText("$5,554.99");
  expect(await psql(`select amount || ' ' || gross || ' ' || fee || ' ' || rank from seller_payouts where seller_id = ${lit(uid)}`)).toBe("5554.99 5640.60 85.61 ruby");
  await page.getByRole("tab", { name: "Commission & protection" }).click();
  await expect(page.getByLabel("Diamond: Commission, %")).toHaveValue("4.99");
  await check(page);
});

import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9c: team hub (ledger, split, payouts) and the platform Admin page, signed in as the owner, against real SQL.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("signed out: hub and admin are gated", async ({ page }) => {
  await page.goto("./hub/");
  await expect(page.getByRole("heading", { name: "Team hub" })).toBeVisible();
  await page.goto("./admin/");
  await expect(page.getByRole("heading", { name: "Admin" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Sign in" }).last()).toBeVisible();
});

test("ledger: add booster, split, finalize, pay out", async ({ page }, info) => {
  const slug = (await psql(`select slug from teams where is_host`)).trim();
  const code = (await rpc("create_order", { p_team: slug, p_game: "aion-2", p_name: `Hub ${info.project.name}`, p_discord: "d#1", p_email: null, p_items: [{ id: PACK, qty: 2, opts: [] }], p_notes: "hub test", p_plan: "after" })) as string;
  await psql(`update orders set status='completed', payment_status='paid', completed_at=now() where code=${lit(code)}`);
  const bname = `Ann ${info.project.name} ${Date.now() % 10000}`;
  await signIn(page);
  await page.goto("./hub/");
  await expect(page.getByRole("heading", { name: "Team hub" })).toBeVisible();

  await page.getByRole("button", { name: "Boosters" }).click();
  await page.getByRole("button", { name: "Add booster" }).click();
  await page.getByLabel("Name").fill(bname);
  await page.getByRole("button", { name: "Save" }).click();
  await expect(page.getByRole("row", { name: new RegExp(bname) })).toBeVisible();

  await page.getByRole("button", { name: "Ledger" }).click();
  const row = page.locator(`tr[data-oid]`, { hasText: code });
  await expect(row).toBeVisible();
  await row.getByRole("button", { name: "Split" }).click();
  await page.locator("#sp-pick").selectOption({ label: bname });
  await expect(page.locator("#sp-sum")).toContainText("To boosters");
  await page.getByRole("button", { name: "Save and finalize" }).click();
  await expect.poll(() => psql(`select count(*) from order_shares s join orders o on o.id=s.order_id where o.code=${lit(code)}`)).toBe("1");
  await page.getByRole("button", { name: /^Ready to pay/ }).click();
  await expect(row.getByText("Ready to pay")).toBeVisible();

  await page.getByRole("button", { name: "Payouts" }).click();
  await expect(page.getByRole("heading", { name: "Pay boosters" })).toBeVisible();
  page.once("dialog", (d) => void d.accept());
  await page.getByRole("button", { name: "Create payout batch" }).click();
  await expect(page.getByRole("heading", { name: "Payment history" })).toBeVisible();
  await expect(page.locator("details.batch").first()).toBeVisible();
  await expect.poll(() => psql(`select bool_and(s.batch_id is not null and s.paid_at is not null) from order_shares s join orders o on o.id=s.order_id where o.code=${lit(code)}`)).toBe("t");
});

test("admin page: teams, house percent, spam form", async ({ page }) => {
  await signIn(page);
  await page.goto("./admin/");
  await expect(page.getByRole("heading", { name: "Admin", exact: true })).toBeVisible();
  const host = page.locator("tr[data-tid]").first();
  await expect(host).toBeVisible();
  const inp = host.getByLabel(/House percent/);
  await inp.fill("7");
  await inp.blur();
  await expect.poll(() => psql(`select house_percent from teams where is_host`)).toMatch(/^7/);
  await inp.fill("0");
  await inp.blur();
  await expect(page.getByRole("heading", { name: "Spam protection (Cloudflare Turnstile)" })).toBeVisible();
  await page.getByRole("button", { name: /Update bot|Turn the bot on/ }).waitFor();
});

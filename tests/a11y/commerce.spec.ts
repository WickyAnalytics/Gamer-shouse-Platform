import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { mockSupabase } from "../e2e/support/mock-supabase";

// Step 7: cart drawer, checkout dialog, track page and My orders have no serious or critical accessibility problems.
const PACK = "e2e00000-0000-4000-8000-000000000012";
const axe = async (page: Page) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
};
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("axe: cart drawer, checkout steps, order sent, track page", async ({ page }) => {
  await page.goto("./game/aion-2/");
  await page.locator(`.svc[data-id="${PACK}"] [data-cart=add]`).first().click();
  await page.locator(".hdr-cart").click();
  await page.locator(".k-drawer .cd-game").waitFor();
  await axe(page);
  await page.locator("[data-checkout=aion-2]").click();
  await page.locator("#order-form").waitFor();
  await axe(page);
  await page.locator("#order-form [name=name]").fill("A11y");
  await page.locator("#order-form [name=discord]").fill("a11y");
  await page.locator("[data-step-go='2']").click();
  await axe(page);
  await page.locator("#order-form [type=submit]").click();
  await page.locator(".big-code").waitFor();
  await axe(page);
  await page.getByRole("link", { name: "Track this order" }).click();
  await page.locator(".order-card .chat-form").waitFor();
  await axe(page);
});
test("axe: my orders (signed out)", async ({ page }) => {
  await page.goto("./account/");
  await page.waitForURL(/\/login\/\?next=%2Faccount%2F$/); // RoleGate: signed out goes to the sign-in page
  await page.locator("form input[type=password]").first().waitFor();
  await axe(page);
});

import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { mockSupabase } from "../e2e/support/mock-supabase";

// Step 8: the support chat panel (start form, conversation with menu-bot choices, rating form) has no serious problems.
const axe = async (page: Page) => {
  const r = await new AxeBuilder({ page }).include("#chat-panel").withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
};
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("axe: support chat", async ({ page }) => {
  await page.goto("./");
  await page.locator("#chat-fab").click();
  const panel = page.locator("#chat-panel");
  await panel.locator(".hd-body").waitFor();
  await axe(page); // the help-desk home screen
  await panel.locator(".hd-tabs").getByRole("button", { name: "Messages" }).click();
  await panel.locator("#cp-name").waitFor();
  await axe(page);
  await panel.locator("#cp-name").fill("Ally");
  await panel.locator("[name=email]").fill(`ally-${test.info().project.name}@example.com`);
  await panel.locator("#cp-text").fill("hello");
  await panel.getByRole("button", { name: "Start chat" }).click();
  await panel.locator(".cp-choice").first().waitFor();
  await axe(page);
  await panel.locator("[data-chat=end]").click();
  await panel.locator("#cp-rate").waitFor();
  await axe(page);
});

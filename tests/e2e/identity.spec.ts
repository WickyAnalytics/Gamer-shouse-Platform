import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 52_identity_check_first_access.sql: a new booster sends an ID and a selfie, the owner decides, the photos are gone. Real SQL.
const PNG1 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
const photo = (name: string) => ({ name, mimeType: "image/png", buffer: Buffer.from(PNG1, "base64") });
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});
const required = (on: boolean) => psql(`update identity_settings set required = ${on}`);
test.afterEach(() => required(false));
const switchTo = async (page: Page, email?: string) => {
  await page.evaluate(() => localStorage.clear());
  await signIn(page, email);
};
const axe = async (page: Page) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
};
const send = async (page: Page) => {
  await page.getByLabel("Full name").fill("Nora New");
  await page.getByLabel("Country").fill("Egypt");
  await page.getByLabel("Front of the document").setInputFiles(photo("id.png"));
  await page.getByLabel(/^Selfie/).setInputFiles(photo("me.png"));
  await page.getByLabel(/18 or older/).check();
  await page.locator("form.card").getByRole("button", { name: "Send" }).click();
  await expect(page.locator("[data-verify=pending]")).toBeVisible();
};

test("new booster: told to verify, refused once, sends again, approved; the photos are deleted", async ({
  page,
}, info) => {
  await required(true);
  const email = `idc-${info.project.name}-${Date.now() % 100000}@e2e.test`;
  const uid = await ensureUser(email, "New Nora");
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'New Nora' from teams where is_host;
    insert into booster_profiles(user_id, slug, display_name, games) values (${lit(uid)}, ${lit("idc-" + uid.slice(0, 8))}, 'New Nora', array['aion-2'])`);
  await signIn(page, email);
  await page.goto("./jobs/");
  await expect(page.locator("[data-identity=none]")).toContainText("Verify your identity first");
  await page.getByRole("link", { name: "Verify now" }).click();
  await expect(page.getByRole("heading", { name: "Verify your identity" })).toBeVisible();
  await expect(page.getByLabel("Full name")).toBeVisible();
  await axe(page);
  await send(page);
  expect(
    await psql(`select count(*) from storage.objects where bucket_id = 'id-checks' and name like ${lit(uid + "/%")}`),
  ).toBe("2");

  await switchTo(page);
  await page.goto("./roles/?tab=verify");
  const card = page.locator(`[data-identity="${uid}"]`);
  await expect(card).toContainText("Nora New");
  await expect(card.locator("img")).toHaveCount(0);
  await card.getByRole("button", { name: "Open photos" }).click();
  await expect(card.locator("img")).toHaveCount(2);
  // the page itself must not scroll sideways on a phone
  expect(
    await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth),
  ).toBeLessThanOrEqual(0);
  await axe(page);
  page.once("dialog", (d) => void d.accept("the selfie is dark"));
  await card.getByRole("button", { name: "Refuse" }).click();
  await expect(page.locator(`[data-identity-missing="${uid}"]`)).toContainText("the selfie is dark");
  await expect
    .poll(() =>
      psql(`select count(*) from storage.objects where bucket_id = 'id-checks' and name like ${lit(uid + "/%")}`),
    )
    .toBe("0");

  await switchTo(page, email);
  await page.goto("./me/verify/");
  await expect(page.locator(".verify")).toContainText("the selfie is dark");
  await send(page);
  await switchTo(page);
  await page.goto("./roles/?tab=verify");
  await card.getByRole("button", { name: "Open photos" }).click();
  page.once("dialog", (d) => void d.accept());
  await card.getByRole("button", { name: "Approve" }).click();
  await expect(page.locator(`[data-identity-done="${uid}"]`)).toContainText("Verified");
  await expect
    .poll(() =>
      psql(`select count(*) from storage.objects where bucket_id = 'id-checks' and name like ${lit(uid + "/%")}`),
    )
    .toBe("0");
  await switchTo(page, email);
  await page.goto("./jobs/");
  await expect(page.locator(".jobs-games")).toBeVisible();
  await expect(page.locator("[data-identity]")).toHaveCount(0);
});

test("a client has nothing to verify", async ({ page }, info) => {
  await required(true);
  const email = `idc-client-${info.project.name}@e2e.test`;
  await ensureUser(email, "Plain Client");
  await signIn(page, email);
  await page.goto("./me/verify/");
  await expect(page.locator("[data-verify=nobody]")).toBeVisible();
  await expect(page.locator("input[type=file]")).toHaveCount(0);
});

test("settings: Legendary first access minutes", async ({ page }) => {
  await signIn(page);
  await page.goto("./roles/?tab=jobs");
  const form = page.locator("form.job-settings");
  const first = form.getByLabel("Legendary first access (minutes)");
  await expect(first).toHaveValue("10");
  await first.fill("15");
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql("select first_access_minutes from job_settings")).toBe("15");
  await first.fill("10");
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql("select first_access_minutes from job_settings")).toBe("10");
});

import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9f: reviews moderation, problem reports, trust settings and payment settings, as the owner, against real SQL.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("signed out: gate", async ({ page }) => {
  await page.goto("./trust/reviews/");
  await expect(page).toHaveURL(/\/login\/\?next=%2Ftrust%2Freviews%2F$/); // RoleGate: signed out goes to the sign-in page
  await expect(page.locator("form input[type=password]").first()).toBeVisible();
});

test("reviews: add, hide, restore, reply, remove", async ({ page }, info) => {
  const who = `Rev ${info.project.name} ${Date.now() % 10000}`;
  await signIn(page);
  await page.goto("./trust/reviews/");
  await page.getByRole("button", { name: "+ Add review" }).click();
  await page.getByLabel("Customer name").fill(who);
  await page.getByLabel("Review", { exact: true }).fill("Fast and friendly boost, thanks!");
  await page.getByLabel("5★").check();
  await page.getByRole("button", { name: "Save", exact: true }).click();
  await expect.poll(() => psql(`select status from reviews where author_name=${lit(who)}`)).toBe("published");

  await page.locator("#tr-q").fill(who);
  await page.getByRole("button", { name: "Filter" }).click();
  const item = page.locator("li.tr-item", { hasText: who });
  await expect(item).toBeVisible();
  await item.getByRole("button", { name: "Hide" }).click();
  await expect.poll(() => psql(`select status from reviews where author_name=${lit(who)}`)).toBe("hidden");
  await item.getByRole("button", { name: "Publish" }).click();
  await expect.poll(() => psql(`select status from reviews where author_name=${lit(who)}`)).toBe("published");

  await item.getByRole("button", { name: "Reply" }).click();
  await page.locator("textarea[name=reply]").fill("Thank you!");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  await expect.poll(() => psql(`select reply from reviews where author_name=${lit(who)}`)).toBe("Thank you!");

  await item.getByRole("button", { name: "Remove" }).click();
  await expect.poll(() => psql(`select status from reviews where author_name=${lit(who)}`)).toBe("removed");
});

test("settings and payments tabs save", async ({ page }) => {
  await signIn(page);
  await page.goto("./trust/settings/");
  await page.getByLabel(/Clients can report a problem/).fill("21");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  await expect.poll(() => psql(`select dispute_days from trust_settings limit 1`)).toBe("21");
  await page.getByLabel(/Clients can report a problem/).fill("14");
  await page.getByRole("button", { name: "Save", exact: true }).click();

  await page.goto("./trust/payments/");
  await expect(page.getByRole("heading", { name: "Payments", exact: true })).toBeVisible();
  await page.locator("textarea[name=manual_text]").fill("Pay by InstaPay e2e");
  await page.getByRole("button", { name: "Save payment settings" }).click();
  await expect.poll(() => psql(`select manual_text from payment_settings limit 1`)).toBe("Pay by InstaPay e2e");
  await expect(page.getByRole("heading", { name: "Payment attempts" })).toBeVisible();
});

test("problem reports tab loads", async ({ page }) => {
  await signIn(page);
  await page.goto("./trust/disputes/");
  await expect(page.getByLabel("Show")).toBeVisible();
  await expect(page.getByText(/No problem reports here|Team:/).first()).toBeVisible();
});

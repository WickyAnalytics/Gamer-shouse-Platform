import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Phase 5: password reset (T-08) and "who am I" kept in step with the database (A1, 30_my_context.sql).
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});

test("forgot password: asks for a link that comes back to /reset/, and says the same thing for any address", async ({
  page,
}) => {
  await page.goto("./login/");
  await page.locator("[data-forgot]").click();
  const sent = page.waitForRequest((r) => r.url().includes("/auth/v1/recover"));
  await page.getByLabel("Email").fill("whoever@example.com");
  await page.getByRole("button", { name: "Send reset link" }).click();
  const req = await sent;
  expect(req.postDataJSON()).toMatchObject({ email: "whoever@example.com" });
  expect(decodeURIComponent(req.url())).toMatch(/redirect_to=.*\/reset\/?/);
  await expect(page.locator("p.err")).toContainText("If that address has an account");
  await page.getByRole("button", { name: "Back to sign in" }).click();
  await expect(page.getByRole("button", { name: "Sign in" }).last()).toBeVisible();
});

test("reset page: an expired link, then a valid link sets the new password", async ({ page }, info) => {
  // no session = the link expired or was already used
  await page.goto("./reset/");
  await expect(page.getByText("This link doesn’t work any more")).toBeVisible();
  await expect(page.getByRole("link", { name: "Go to sign in" })).toBeVisible();
  // a recovery link signs the person in; here the sign-in page stands in for that
  const email = `reset-${info.project.name}@e2e.test`;
  await ensureUser(email, "Reset Person");
  await page.goto("./login/");
  const f = page
    .locator("form")
    .filter({ has: page.locator("[name=password]") })
    .first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("old-password-1");
  await f.locator("[type=submit]").click();
  await page.waitForURL((u) => !u.pathname.endsWith("/login/"));
  await page.goto("./reset/");
  await page.getByLabel("New password", { exact: true }).fill("brand-new-pass-1");
  await page.getByLabel("New password again").fill("something-else-2");
  await page.getByRole("button", { name: "Save password" }).click();
  await expect(page.locator("p.err")).toContainText("not the same");
  const saved = page.waitForRequest((r) => r.url().includes("/auth/v1/user") && r.method() === "PUT");
  await page.getByLabel("New password again").fill("brand-new-pass-1");
  await page.getByRole("button", { name: "Save password" }).click();
  expect((await saved).postDataJSON()).toMatchObject({ password: "brand-new-pass-1" });
  await expect(page).not.toHaveURL(/\/reset\/?$/);
});

test("a role taken away by an admin shows up without reloading the page", async ({ page }, info) => {
  const email = `role-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Role Booster");
  await psql(
    `insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Role Booster' from teams where is_host on conflict do nothing`,
  );
  await page.clock.install();
  await signIn(page, email);
  await page.goto("./jobs/");
  await expect(page.getByRole("tab", { name: /My jobs/ })).toBeVisible();
  // the admin removes the booster from the team
  await psql(`delete from team_members where user_id = ${lit(uid)}`);
  // one minute later the page asks again (no reload)
  await page.clock.fastForward(61_000);
  await expect(page.getByText("The job board is for approved boosters.")).toBeVisible({ timeout: 15_000 });
});

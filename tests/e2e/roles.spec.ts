import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";
import { OWNER_EMAIL, signIn } from "./support/auth";

// Step 9d: Members (was Team & roles: people, invites, audit log, two-factor tab), signed in as the owner, against the real SQL.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});

test("signed out: goes to the sign-in page and comes back", async ({ page }) => {
  await page.goto("./roles/?tab=audit");
  await expect(page).toHaveURL(/\/login\/\?next=%2Froles%2F%3Ftab%3Daudit$/);
  const f = page.locator("form").filter({ has: page.locator("[name=password]") });
  await f.locator("[name=email]").fill(OWNER_EMAIL);
  await f.locator("[name=password]").fill("x");
  await f.locator("[type=submit]").click();
  await expect(page).toHaveURL(/\/roles\/\?tab=audit$/);
  await expect(page.locator(".audit-t")).toBeVisible();
});

test("people: search, give and remove a support role; suspend toggle", async ({ page }, info) => {
  const email = `roles.${info.project.name}.${Date.now() % 100000}@example.com`;
  await psql(
    `insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values (gen_random_uuid(), ${lit(email)}, now(), '{"name":"Role Tester"}')`,
  );
  await signIn(page);
  await page.goto("./roles/?tab=people");
  await expect(page.getByRole("heading", { name: "Members", exact: true })).toBeVisible();
  await page.getByLabel("Search members").fill(email);
  await page.getByRole("button", { name: "Search" }).click();
  const row = page.locator("li[data-user]", { hasText: email });
  await expect(row).toBeVisible();
  const dlg = page.getByRole("dialog");
  // the details view holds the actions
  await row.getByRole("button").click();
  await dlg.getByRole("button", { name: "Change role" }).click();
  await page.locator("select[name=role]").selectOption("support");
  await page.getByRole("button", { name: "Save" }).click();
  await expect
    .poll(() =>
      psql(`select r.role from platform_roles r join auth.users u on u.id=r.user_id where u.email=${lit(email)}`),
    )
    .toBe("support");
  await expect(row.getByText("Support agent")).toBeVisible();

  await row.getByRole("button").click();
  await page.getByRole("dialog").getByRole("button", { name: "Suspend", exact: true }).first().click();
  await page.getByLabel(/Reason/).fill("e2e");
  await page.getByRole("button", { name: "Suspend", exact: true }).last().click();
  await expect(row.getByText("Suspended")).toBeVisible();
  await row.getByRole("button").click();
  await page.getByRole("dialog").getByRole("button", { name: "Unsuspend" }).click();
  await expect(row.getByText("Suspended")).toBeHidden();
});

test("invites and audit log", async ({ page }, info) => {
  const email = `invite.${info.project.name}.${Date.now() % 100000}@example.com`;
  await signIn(page);
  await page.goto("./roles/?tab=invites");
  await page.getByLabel("E-mail").fill(email);
  await page.getByRole("button", { name: "Send invite" }).click();
  const li = page.locator("li", { hasText: email });
  await expect(li).toBeVisible();
  await li.getByRole("button", { name: "Cancel" }).click();
  await expect(li).toBeHidden();
  await page.goto("./roles/?tab=audit");
  await expect(page.locator(".audit-t tbody tr").first()).toBeVisible();
  await page.getByLabel("Filter actions").fill("role");
  await page.getByRole("button", { name: "Filter" }).click();
  await expect(page.locator(".audit-t tbody tr").first()).toBeVisible();
});

test("two-step sign-in has its own page (the old address leads there); the site rule stays with the owner", async ({ page }) => {
  await signIn(page);
  await page.goto("./roles/?tab=security");
  await expect(page).toHaveURL(/\/two-factor\/$/);
  await expect(page.getByRole("heading", { name: "Your authenticator app" })).toBeVisible();
  await page.getByRole("link", { name: "Members → Sign-in rule" }).click();
  await expect(page).toHaveURL(/\/roles\/\?tab=signin$/);
  await expect(page.getByRole("heading", { name: "Rule for the whole site" })).toBeVisible();
});

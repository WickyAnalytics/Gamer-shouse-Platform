import { expect, test } from "@playwright/test";

// Step 4: header, footer, cookie banner, sign-in pages and the old #/ link redirects.
const OLD_LINKS: Array<[string, RegExp]> = [
  ["#/game/aion-2", /\/game\/aion-2\/$/],
  ["#/track/GH-3F9A27C1/paid", /\/track\/\?code=GH-3F9A27C1&pay=paid$/],
  ["#/track/GH-3F9A27C1/cancelled", /\/track\/\?code=GH-3F9A27C1&pay=cancelled$/],
  ["#/dashboard", /\/dashboard\/$/],
  ["#/support", /\/support\/$/],
  ["#/page/cookies", /\/page\/cookies\/$/],
  ["#/roles/security", /\/two-factor\/|\/login\/\?next=%2Ftwo-factor%2F$/],
  ["#admin", /\/login\/$/],
  ["#/", /\/$/],
  ["#/service/e2e00000-0000-4000-8000-000000000011", /\/service\/e2e00000-0000-4000-8000-000000000011\/$/],
  ["#/track", /\/track\/$/],
  ["#/track/gh-3f9a27c1", /\/track\/\?code=GH-3F9A27C1$/],
  ["#/team/gamers-house", /\/team\/gamers-house\/$/],
  ["#/booster/some-booster", /\/booster\/some-booster\/$/],
  ["#/me/profile", /\/me\/profile\/$/],
  ["#/trust", /\/trust\/reviews\/$/],
  ["#/trust/disputes", /\/trust\/disputes\/$/],
  ["#/trust/payments", /\/trust\/payments\/$/],
  ["#/trust/pages", /\/trust\/pages\/$/],
  ["#/pages", /\/pages\/$/],
  ["#/hub", /\/hub\/$/],
  ["#/admin", /\/admin\/$/],
  ["#/account", /\/account\/$/],
  ["#/design", /\/design\/$/],
  ["#/roles", /\/roles\/$/],
  ["#/roles/people", /\/roles\/\?tab=people$/],
  ["#/roles/audit", /\/roles\/\?tab=audit$/],
  ["#/support/inbox", /\/support\/\?tab=inbox$/],
  ["#/support/agent", /\/support\/\?tab=agent$/],
  ["#/support/inbox/0f2c1a3e-1111-4222-8333-444455556666", /\/support\/\?tab=inbox&thread=0f2c1a3e-1111-4222-8333-444455556666$/],
  ["#/something-unknown", /\/$/],
];

test.describe("old links", () => {
  for (const [hash, to] of OLD_LINKS)
    test(`${hash} redirects`, async ({ page }) => {
      await page.goto(`./${hash}`);
      await expect(page).toHaveURL(to);
    });
  test("section anchors are left alone", async ({ page }) => {
    await page.goto("./#faq");
    await expect(page).toHaveURL(/\/#faq$/);
  });
});

test.describe("shell", () => {
  test("header and footer render", async ({ page }) => {
    await page.goto("./");
    await expect(page.locator("header.top .brand")).toContainText("Gamer's House");
    await expect(page.locator("footer#footer nav[aria-label=Games]")).toContainText("Aion 2");
    await expect(page.locator("footer#footer")).toContainText(`© ${new Date().getFullYear()}`);
    // the animated house mark (both faces drawn inline, decorative)
    const logo = page.locator("header.top .brand .hm-jelly");
    await expect(logo).toBeVisible();
    await expect(logo).toHaveAttribute("aria-hidden", "true");
    await expect(logo.locator("svg")).toHaveCount(2);
  });

  test("games menu opens and closes with Escape", async ({ page, isMobile }) => {
    test.skip(isMobile, "the phone layout uses the menu sheet");
    await page.goto("./");
    const btn = page.locator("#mega-btn");
    await btn.click();
    await expect(btn).toHaveAttribute("aria-expanded", "true");
    await expect(page.locator("#mega")).toBeVisible();
    await expect(page.locator("#mega")).toContainText("Aion 2");
    await page.keyboard.press("Escape");
    await expect(page.locator("#mega")).toBeHidden();
    await expect(btn).toBeFocused();
  });

  test("search finds a game", async ({ page, isMobile }) => {
    test.skip(isMobile, "the phone layout uses the menu sheet");
    await page.goto("./");
    await page.locator("#gs-q").fill("aion");
    await expect(page.locator(".gs-res")).toContainText("Aion 2");
  });

  test("phone menu sheet", async ({ page, isMobile }) => {
    test.skip(!isMobile, "phone only");
    await page.goto("./");
    await page.locator("#menu-btn").click();
    const sheet = page.getByRole("dialog", { name: "Menu" });
    await expect(sheet).toBeVisible();
    await expect(sheet).toContainText("Track order");
    await expect(sheet).toContainText("Sign in or create account");
    await page.keyboard.press("Escape");
    await expect(sheet).toBeHidden();
  });

  test("cookie banner remembers the choice", async ({ page }) => {
    await page.goto("./");
    const bar = page.locator("#cookie-bar");
    await expect(bar).toBeVisible();
    await bar.getByRole("button", { name: "Essential only" }).click();
    await expect(bar).toBeHidden();
    expect(JSON.parse((await page.evaluate(() => localStorage.getItem("gh_cookies"))) ?? "{}").choice).toBe(
      "essential",
    );
    await page.reload();
    await expect(page.locator("footer#footer")).toBeVisible();
    await expect(bar).toBeHidden();
    await page.getByRole("button", { name: "Cookie settings" }).click();
    await expect(bar).toBeVisible();
    await expect(bar.getByRole("button", { name: "Essential only" })).toBeFocused();
  });

  test("sign-in dialog and pages", async ({ page }) => {
    await page.goto("./");
    await page.locator("#admin-link").click();
    await expect(page).toHaveURL(/\/login\/$/);
    await expect(page.locator("form.dlg-form")).toContainText("Welcome back");
    await page.goto("./signup/");
    await expect(page.locator("form.dlg-form")).toContainText("Create your account");
  });
});

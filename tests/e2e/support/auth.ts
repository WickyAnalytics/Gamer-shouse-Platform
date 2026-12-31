import { expect, type Page } from "@playwright/test";

export const OWNER_EMAIL = "mostafa_hussien350@yahoo.com";
/** Signs in through the real sign-in page (the mock accepts any password and returns a local token). */
export async function signIn(page: Page, email = OWNER_EMAIL) {
  await page.goto("./login/");
  const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
  // the account button is there for everybody who is signed in (a plain booster has no staff bar, 47); the owner's bar
  // shows once the role is loaded
  await expect(page.locator("#acct-btn")).toBeAttached({ timeout: 15_000 }); // hidden on phones
  if (email === OWNER_EMAIL) await expect(page.locator("#admin-bar")).toBeVisible({ timeout: 15_000 });
}

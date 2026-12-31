import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { mockSupabase } from "../e2e/support/mock-supabase";
import { signIn } from "../e2e/support/auth";

// Step 10: every staff screen, signed in as the owner, has no serious axe problems at phone, tablet, desktop and 2560 px.
const PAGES = [
  "dashboard/", "hub/", "admin/", "roles/?tab=people", "roles/?tab=invites", "roles/?tab=apps", "roles/?tab=signin", "two-factor/", "roles/?tab=audit",
  "support/?tab=inbox", "support/?tab=agent", "support/?tab=kb", "support/?tab=canned", "support/?tab=data",
  "trust/reviews/", "trust/disputes/", "trust/settings/", "trust/payments/", "admin/spam/", "admin/homepage/", "admin/catalog/import/", "admin/catalog/bulk/", "me/profile/",
];
const WIDTHS = [360, 768, 1280, 2560];
const found: string[] = [];
const axe = async (page: Page, where: string) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  for (const v of r.violations.filter((x) => x.impact === "serious" || x.impact === "critical"))
    found.push(`${where} ${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(" ") + " [" + (n.any[0]?.message ?? "").slice(0, 90) + "]").join(", ")}`);
};
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
// one test per width: all four together need about 290 s on a slow laptop, more than one test may take
for (const w of WIDTHS) {
  test(`axe: staff screens at ${w} px`, async ({ page }) => {
    test.setTimeout(240_000);
    found.length = 0;
    await signIn(page);
    await page.setViewportSize({ width: w, height: 900 });
    for (const p of PAGES) {
      await page.goto(`./${p}`);
      await page.locator("main h1, main h2, #page h1").first().waitFor();
      await page.waitForTimeout(400);
      await axe(page, `${p} @${w}`);
    }
    expect(found).toEqual([]);
  });
}

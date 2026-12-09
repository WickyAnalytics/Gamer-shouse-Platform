import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

// No serious or critical accessibility problems in the site shell (pages get their own checks as they arrive).
for (const path of ["./", "./login/", "./design/"])
  test(`axe: ${path}`, async ({ page }) => {
    await page.goto(path);
    await page.locator("footer#footer").waitFor();
    const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
    const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  });

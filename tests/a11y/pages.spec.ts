import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

// Step 6 public pages: no serious or critical accessibility problems.
const team = {
  team: {
    id: "t1",
    slug: "night-owls",
    name: "Night Owls",
    tagline: "Raids every night",
    games: [],
    listed: true,
    views: 1,
  },
  members: [{ slug: "mira", name: "Mira", roles: "Healer", leader: true }],
  stats: { completed: 4, avg_hours: 5, response_minutes: 12 },
  rating: { avg: 4.5, count: 2 },
  reviews: [{ id: "r1", rating: 5, body: "Great", author: "Gina", verified: true, at: "2026-11-01T10:00:00Z" }],
  can_edit: false,
};
for (const [path, ready] of [
  ["./game/aion-2/", "aside, .svc-list, #svc-list, h1"],
  ["./service/seed-15/", "aside.build"],
  ["./pages/", "h1"],
  ["./team/night-owls/", ".tr-stats"],
  ["./no/such/page/", "h1"],
] as const)
  test(`axe: ${path}`, async ({ page }) => {
    await page.route("**/*.supabase.co/**", (r) =>
      r.fulfill({
        json: r.request().url().includes("/rpc/team_profile") ? team : r.request().url().includes("/rpc/") ? null : [],
      }),
    );
    await page.goto(path);
    await page.locator(ready).first().waitFor();
    await page.locator("footer#footer").waitFor();
    const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
    const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  });

// Phase 5: the password-reset screens (the expired-link page, and the "Forgot your password?" form on /login/)
test("axe: /reset/ (expired link)", async ({ page }) => {
  await page.route("**/*.supabase.co/**", (r) => r.fulfill({ json: r.request().url().includes("/rpc/") ? null : [] }));
  await page.goto("./reset/");
  await page.getByText("This link doesn’t work any more").waitFor();
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
});
test("axe: /login/ forgot-password form", async ({ page }) => {
  await page.route("**/*.supabase.co/**", (r) => r.fulfill({ json: r.request().url().includes("/rpc/") ? null : [] }));
  await page.goto("./login/");
  await page.locator("[data-forgot]").click();
  await page.getByRole("button", { name: "Send reset link" }).waitFor();
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
});

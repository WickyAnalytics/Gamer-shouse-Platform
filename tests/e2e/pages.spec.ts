import { expect, test, type Page } from "@playwright/test";

// Step 6: service, team, booster and legal pages, the 404 fallback for things added after the build, sitemap/robots.
const team = {
  team: { id: "t1", slug: "night-owls", name: "Night Owls", tagline: "Raids <b>every</b> night", games: ["aion-2"], listed: true, views: 12 },
  members: [{ slug: "mira", name: "Mira", roles: "Healer", leader: true }],
  stats: { completed: 40, avg_hours: 5, response_minutes: 12 },
  rating: { avg: 4.8, count: 2 },
  reviews: [{ id: "r1", rating: 5, body: "<script>x</script> great", author: "Gina", verified: true, at: "2026-11-01T10:00:00Z" }],
  can_edit: false,
};
const booster = {
  booster: { slug: "mira", name: "Mira", roles: "Healer", region: "EU", games: ["Aion 2"], visible: true, views: 3, since: "2025-05-01T00:00:00Z" },
  teams: [{ slug: "night-owls", name: "Night Owls", leader: true }],
  stats: { completed: 9, avg_hours: 30, response_minutes: 70 },
  rating: { avg: 5, count: 1 },
  reviews: [],
  mine: false,
};
// No real Supabase here: every other call answers "nothing found" (no site team → starter content), so pages don't
// wait for supabase-js network retries.
test.beforeEach(async ({ page }) => {
  await page.route("**/*.supabase.co/**", (r) => r.fulfill({ json: r.request().url().includes("/rpc/") ? null : [] }));
});
async function mockProfiles(page: Page) {
  const views: string[] = [];
  await page.route("**/rest/v1/rpc/team_profile", (r) => r.fulfill({ json: JSON.parse(r.request().postData() || "{}").p_slug === "night-owls" ? team : null }));
  await page.route("**/rest/v1/rpc/booster_profile", (r) => r.fulfill({ json: JSON.parse(r.request().postData() || "{}").p_slug === "mira" ? booster : null }));
  await page.route("**/rest/v1/rpc/profile_view", (r) => {
    views.push(r.request().postData() || "");
    return r.fulfill({ json: null });
  });
  return views;
}

test.describe("service page", () => {
  test("pre-rendered with title, metadata and the build box", async ({ page, request }) => {
    // which services are pre-rendered depends on the catalog the site was built with: take one from the sitemap
    const sm = await (await request.get("./sitemap.xml")).text();
    const id = /\/service\/([^/<]+)\/<\/loc>/.exec(sm)![1];
    const html = await (await request.get(`./service/${id}/`)).text();
    expect(html).toMatch(/<h1>[^<]+/);
    expect(html).toMatch(/<title>[^<]+ · [^<]+<\/title>/);
    expect(html).toContain(`rel="canonical" href="https://wickyanalytics.github.io/Gamer-shouse-Platform/service/${id}/"`);
    await page.goto("./service/seed-15/");
    await expect(page.locator("aside.build")).toBeVisible();
    await expect(page.locator("nav.crumbs")).toContainText("Aion 2");
  });
  test("add to cart updates the header and says how many", async ({ page }) => {
    await page.goto("./service/seed-15/");
    await page.locator("aside.build [data-act=svc-add]").click();
    await expect(page.getByText(/Added to your cart \(1 in cart\)/)).toBeVisible();
    await page.locator("aside.build [data-act=svc-add]").click();
    await expect(page.getByText(/Added to your cart \(2 in cart\)/)).toBeVisible();
  });
  test("unknown service shows not found", async ({ page }) => {
    await page.goto("./service/does-not-exist/");
    await expect(page.locator("h1")).toHaveText("Service not found");
  });
});

test.describe("profiles", () => {
  test("team page loads live, escapes reviews and counts one view", async ({ page }) => {
    const views = await mockProfiles(page);
    await page.goto("./team/night-owls/");
    await expect(page.locator("h1")).toContainText("Night Owls");
    await expect(page.locator(".tr-members")).toContainText("Mira");
    await expect(page.locator(".tr-rev blockquote")).toHaveText("<script>x</script> great");
    await expect(page.locator(".tr-stats")).toContainText("12 min");
    await expect.poll(() => views.length).toBe(1);
    expect(views[0]).toContain("night-owls");
  });
  test("booster page loads live", async ({ page }) => {
    await mockProfiles(page);
    await page.goto("./booster/mira/");
    await expect(page.locator("h1")).toContainText("Mira");
    await expect(page.locator(".tr-teams")).toContainText("Night Owls · leader");
    await expect(page.locator(".tr-stats")).toContainText("30 h");
  });
  test("missing team says so", async ({ page }) => {
    await mockProfiles(page);
    await page.goto("./team/nobody/");
    await expect(page.locator("h1")).toHaveText("Team not found");
  });
});

test.describe("pages", () => {
  test("pages list and draft page", async ({ page }) => {
    await page.goto("./pages/");
    await expect(page.locator("h1")).toHaveText("Pages");
    await page.goto("./page/none/");
    await expect(page.locator("h1")).toHaveText("Page not found");
  });
  test("an unknown address gets the 404 page", async ({ page }) => {
    const r = await page.goto("./no/such/thing/");
    expect(r?.status()).toBe(404);
    await expect(page.locator("h1")).toHaveText("Page not found");
  });
  test("sitemap and robots", async ({ request }) => {
    const sm = await (await request.get("./sitemap.xml")).text();
    expect(sm).toContain("/Gamer-shouse-Platform/game/aion-2/</loc>");
    expect(sm).toMatch(/\/Gamer-shouse-Platform\/service\/[^/<]+\/<\/loc>/);
    expect(sm).not.toContain("dashboard");
    const rb = await (await request.get("./robots.txt")).text();
    expect(rb).toContain("Disallow: /Gamer-shouse-Platform/admin/");
    expect(rb).toContain("Sitemap: https://wickyanalytics.github.io/Gamer-shouse-Platform/sitemap.xml");
  });
  test("header turns solid after scrolling", async ({ page }) => {
    await page.goto("./");
    await expect(page.locator("header.top")).not.toHaveClass(/scrolled/);
    await page.mouse.wheel(0, 600);
    await expect(page.locator("header.top")).toHaveClass(/scrolled/);
  });
});

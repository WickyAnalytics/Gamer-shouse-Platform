import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9g: bulk edit, catalog import, tool pages and "My public profile", as the owner, against the real SQL.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

test("bulk edit: percent change then save", async ({ page }) => {
  const before = Number((await psql(`select data->>'price' from items where id=${lit(PACK)}`)).replace(/[^0-9.]/g, ""));
  await signIn(page);
  await page.goto("./admin/catalog/bulk/?game=aion-2");
  await page.getByRole("button", { name: /AION/i }).first().click();
  await expect(page.getByRole("heading", { name: /Bulk edit · / })).toBeVisible();
  const row = page.locator("tr[data-id='" + PACK + "']");
  await expect(row).toBeVisible();
  await row.getByLabel(/^Select /).check();
  await page.locator("#g-pct").fill("10");
  await page.getByRole("button", { name: "Apply" }).first().click();
  await expect(page.locator("#grid-dirty")).toContainText("1 rows changed");
  await page.getByRole("button", { name: "Save changes" }).click();
  await expect.poll(async () => Number((await psql(`select data->>'price' from items where id=${lit(PACK)}`)).replace(/[^0-9.]/g, ""))).toBeCloseTo(Math.round(before * 110) / 100, 1);
  await psql(`update items set data = jsonb_set(data,'{price}', to_jsonb(${before}::numeric)) where id=${lit(PACK)}`);
});

test("import catalog: preview then import adds hidden items", async ({ page }, info) => {
  const game = `E2E Import ${info.project.name} ${Date.now() % 10000}`;
  const file = { games: [{ slug: game.toLowerCase().replace(/[^a-z0-9]+/g, "-"), name: game }], categories: [{ game: game.toLowerCase().replace(/[^a-z0-9]+/g, "-"), name: "Raids" }], services: [{ game: game.toLowerCase().replace(/[^a-z0-9]+/g, "-"), category: "Raids", title: "Imported Raid", price: 12 }] };
  await signIn(page);
  await page.goto("./admin/catalog/import/");
  await page.getByRole("button", { name: "Choose a catalog file…" }).click();
  await page.locator("#cat-file").setInputFiles({ name: "catalog-import.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(file)) });
  await expect(page.locator("#cat-rep")).toContainText("Preview (nothing changed yet)");
  expect(await psql(`select count(*) from items where kind='game' and data->>'name'=${lit(game)}`)).toBe("0");
  await page.locator("#cat-go").click();
  await expect(page.locator("#cat-rep")).toContainText("Done");
  expect(await psql(`select visible from items where kind='game' and data->>'name'=${lit(game)}`)).toBe("f");
  await psql(`delete from items where data->>'game'=${lit(file.games[0]!.slug)} or data->>'name'=${lit(game)}`);
});

test("tool pages and my profile", async ({ page }) => {
  await signIn(page);
  await page.goto("./admin/homepage/");
  await expect(page.getByRole("heading", { name: "Arrange homepage" })).toBeVisible();
  await page.goto("./admin/spam/");
  await expect(page.getByRole("heading", { name: "Spam protection", exact: true })).toBeVisible();
  await expect(page.locator("#ts-form")).toBeVisible();
  await page.goto("./me/profile/");
  await expect(page.getByRole("heading", { name: "My public profile" })).toBeVisible();
  await expect(page.locator("#tr-me").or(page.getByText("Public profiles are for boosters"))).toBeVisible();
  if (await page.locator("#tr-me").count()) {
    await page.locator("input[name=bio], textarea[name=bio]").first().fill("E2E bio");
    await page.getByRole("button", { name: "Save my profile" }).click();
    await expect.poll(() => psql(`select bio from booster_profiles where bio='E2E bio' limit 1`)).toBe("E2E bio");
  }
});

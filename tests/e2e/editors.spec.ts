import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9a: the storefront editors, signed in as the owner, against the real SQL and row rules.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
const q = (sql: string) => psql(sql);

test("game, category, service, price import, hide, reorder and delete", async ({ page }, info) => {
  const name = `Edit Test ${info.project.name}`;
  const slug = `edit-test-${info.project.name}`;
  await q(`delete from items where data->>'game' = ${lit(slug)} or data->>'slug' = ${lit(slug)}`); // a failed earlier run
  await signIn(page);
  await page.goto("./");
  await page.locator("#admin-bar").getByRole("button", { name: "+ Game" }).click();
  const dlg = page.getByRole("dialog", { name: "Add game" });
  await dlg.locator("#f_name").fill(name);
  await dlg.locator("#f_tagline").fill("made by a test");
  await dlg.getByRole("button", { name: "Save" }).click();
  await expect(page).toHaveURL(new RegExp(`/game/${slug}/$`));
  expect(await q(`select data->>'tagline' from items where kind='game' and data->>'slug'=${lit(slug)}`)).toBe("made by a test");

  // + category, then a service in it (price in the item row; the competitor price only in item_private)
  await page.locator(".adm-add", { hasText: "Category" }).first().click();
  await page.getByRole("dialog", { name: "Add category" }).locator("#f_name").fill("Raids");
  await page.getByRole("dialog", { name: "Add category" }).getByRole("button", { name: "Save" }).click();
  await expect(page.locator("#svc-cats")).toContainText("Raids");
  expect(await q(`select count(*) from items where kind='category' and data->>'game'=${lit(slug)} and data->>'name'='Raids'`)).toBe("1");

  await page.locator("[data-cat='Raids'] .adm-add, .adm-add", { hasText: /service/i }).first().click();
  const sd = page.getByRole("dialog", { name: "Add service" });
  await sd.locator("#f_category").fill("Raids");
  await sd.locator("#f_title").fill("Test Carry");
  await sd.locator("#ref_price").fill("40");
  await sd.locator("[data-ref-use]").click();
  await expect(sd.locator("#f_price")).toHaveValue("36");
  await sd.getByRole("button", { name: "Save" }).click();
  await expect(page.locator(".svc", { hasText: "Test Carry" })).toBeVisible();
  const sid = await q(`select id from items where kind='service' and data->>'game'=${lit(slug)} and data->>'title'='Test Carry'`);
  expect(await q(`select data->>'price' from items where id=${lit(sid)}`)).toBe("36");
  expect(await q(`select ref_price::numeric::text from item_private where item_id=${lit(sid)}`)).toMatch(/^40(\.0+)?$/);
  expect(await q(`select data ? 'ref_price' from items where id=${lit(sid)}`)).toBe("f");

  // price import from pasted spreadsheet rows
  await page.locator("button", { hasText: "Import prices" }).first().click();
  const imp = page.getByRole("dialog", { name: `Import prices for ${name}` });
  await imp.locator("#imp-text").fill("Category\tService\tPrice\tETA\nRaids\tImported A\t$12\t1 day\nDungeons\tImported B\tQuote\t");
  await expect(imp.locator("#imp-sum")).toHaveText("2 services in 2 categories, ready to import.");
  await imp.getByRole("button", { name: "Import" }).click();
  await expect(page.locator(".svc", { hasText: "Imported B" })).toBeVisible();
  expect(await q(`select count(*) from items where kind='category' and data->>'game'=${lit(slug)}`)).toBe("2");

  // edit the service through its row tools
  const row = page.locator(`article[data-id="${sid}"]`);
  await row.getByRole("button", { name: "Edit" }).click();
  const ed = page.getByRole("dialog", { name: "Edit service" });
  await expect(ed.locator("#ref_price")).toHaveValue("40");
  await ed.locator("#f_eta").fill("2 days");
  await ed.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => q(`select data->>'eta' from items where id=${lit(sid)}`)).toBe("2 days");

  // hide the game, then delete it with its categories and services
  page.on("dialog", (d) => void d.accept());
  await page.locator("button", { hasText: /^Hide/ }).first().click();
  await expect.poll(() => q(`select visible from items where kind='game' and data->>'slug'=${lit(slug)}`)).toBe("f");
  await page.locator("button.danger", { hasText: /Delete/ }).first().click();
  await expect(page).toHaveURL(/\/Gamer-shouse-Platform\/$/);
  await expect.poll(() => q(`select count(*) from items where data->>'game'=${lit(slug)} or data->>'slug'=${lit(slug)}`)).toBe("0");
});

test("site settings, arrange homepage, discounts, teams list, new run", async ({ page }, info) => {
  await signIn(page);
  await page.goto("./");
  const bar = page.locator("#admin-bar");
  const before = await q(`select data->>'status' from items where kind='site'`);
  await bar.getByRole("button", { name: "Site & icons" }).click();
  const sd = page.getByRole("dialog", { name: "Edit site settings" });
  await sd.locator("#f_status").fill(`Status ${info.project.name}`);
  await sd.getByRole("button", { name: "Save" }).click();
  await expect(page.locator("body")).toContainText(`Status ${info.project.name}`);
  await q(`update items set data = jsonb_set(data, '{status}', to_jsonb(${lit(before)}::text)) where kind='site'`);

  await bar.getByRole("button", { name: "Arrange homepage" }).click();
  const hd = page.getByRole("dialog", { name: "Arrange homepage" });
  await hd.locator("[data-mv='1'][data-i='0']").click();
  await expect(hd.locator("[data-mv='1'][data-i='1']")).toBeFocused();
  await hd.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => q(`select jsonb_array_length(data->'home_sections') > 0 from items where kind='site'`)).toBe("t");
  await q(`update items set data = data - 'home_sections' where kind='site'`);

  const code = `TEST${info.project.name.toUpperCase().slice(0, 3)}${Date.now() % 1000}`;
  await bar.getByRole("button", { name: "Discounts" }).click();
  const dd = page.getByRole("dialog", { name: "Discount codes" });
  await dd.locator("[name=code]").fill(code);
  await dd.locator("[name=percent]").fill("15");
  await dd.getByRole("button", { name: "Add code" }).click();
  await expect(dd.locator("li", { hasText: code })).toContainText("15% off");
  await dd.locator("li", { hasText: code }).getByRole("button", { name: "Turn off" }).click();
  await expect(dd.locator("li", { hasText: code })).toContainText("Off");
  await dd.locator("li", { hasText: code }).getByRole("button", { name: "Delete" }).click();
  await expect(dd.locator("li", { hasText: code })).toHaveCount(0);
  await dd.getByRole("button", { name: "Close" }).last().click();

  await bar.getByRole("button", { name: "Teams" }).click();
  const td = page.getByRole("dialog", { name: "Teams" });
  await expect(td.locator(".tm-list li").first()).toContainText("main team");
  await td.getByRole("button", { name: "Close" }).last().click();

  await page.goto("./game/aion-2/");
  await page.locator("button", { hasText: "+ Add run" }).first().click();
  const rd = page.getByRole("dialog", { name: "New run" });
  await rd.locator("[name=title]").fill(`Run ${info.project.name}`);
  await rd.locator("[name=flex]").check();
  await rd.locator("[name=price]").fill("25");
  // Enter submits (on phones the signed-in header makes the page wider than the screen, as on the old site)
  await rd.locator("[name=price]").press("Enter");
  await expect.poll(() => q(`select price::text from runs where title = ${lit(`Run ${info.project.name}`)}`)).toBe("25.00");
  await q(`delete from runs where title = ${lit(`Run ${info.project.name}`)}`);
});

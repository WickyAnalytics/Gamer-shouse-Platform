import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9b: the staff order dashboard ("Booster console"), signed in as the owner, against the real SQL and row rules.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
async function newOrder(name: string) {
  const slug = (await psql(`select slug from teams where is_host`)).trim();
  return (await rpc("create_order", { p_team: slug, p_game: "aion-2", p_name: name, p_discord: "d#1", p_email: null, p_items: [{ id: PACK, qty: 2, opts: [] }], p_notes: "dash test", p_plan: "after" })) as string;
}

test("signed out: staff only", async ({ page }) => {
  await page.goto("./dashboard/");
  await expect(page.getByRole("heading", { name: "Staff only" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Sign in" }).last()).toBeVisible();
});

test("board: start, complete, paid, detail with notes and chat, archive, csv, delete", async ({ page }, info) => {
  const name = `Dash ${info.project.name} ${Date.now() % 10000}`;
  const code = await newOrder(name);
  await signIn(page);
  await page.goto("./dashboard/");
  await expect(page.getByRole("heading", { name: "Booster console" })).toBeVisible();
  const card = page.locator(`article[data-oid]`, { hasText: code });
  await expect(card).toBeVisible();
  await expect(page.locator(".bcol.c-new").locator("article", { hasText: code })).toBeVisible();

  await card.getByRole("button", { name: "Start work" }).click();
  await expect(page.locator(".bcol.c-work").locator("article", { hasText: code })).toBeVisible();
  expect(await psql(`select status || ',' || coalesce(assigned_name,'') from orders where code=${lit(code)}`)).toMatch(/^in_progress,.+/);

  await page.locator(".bcol.c-work").locator("article", { hasText: code }).getByRole("button", { name: "Mark completed" }).click();
  await expect.poll(() => psql(`select status from orders where code=${lit(code)}`)).toBe("completed");
  await page.locator("article", { hasText: code }).getByRole("button", { name: "Mark paid" }).click();
  await expect.poll(() => psql(`select payment_status from orders where code=${lit(code)}`)).toBe("paid");

  // details: internal notes, staff chat, history
  await page.locator("article", { hasText: code }).getByRole("button", { name: "Details" }).click();
  const dlg = page.getByRole("dialog", { name: `Order ${code}` });
  await expect(dlg).toContainText("Total");
  await dlg.locator("#od-notes").fill("call the client");
  await dlg.locator(".chat-form input").fill("Hello from the team");
  await dlg.locator("[data-chat-send]").click();
  await expect(dlg.locator(".chat-log .msg.me")).toContainText("Hello from the team");
  expect(await psql(`select sender from order_messages m join orders o on o.id=m.order_id where o.code=${lit(code)} and body='Hello from the team'`)).toBe("team");
  await dlg.getByRole("button", { name: "Save changes" }).click();
  await expect.poll(() => psql(`select staff_notes from orders where code=${lit(code)}`)).toBe("call the client");

  // list view, search, archive
  await page.getByRole("tab", { name: "List" }).click();
  await page.locator("#dash-q").fill(name);
  await expect(page.locator("#dash-list article")).toHaveCount(1);
  await page.locator("#dash-list article").getByRole("button", { name: "Archive" }).click();
  await expect(page.locator("#dash-list article")).toHaveCount(0);
  await page.getByRole("tab", { name: "Archive" }).click();
  await expect(page.locator("#dash-list article", { hasText: code })).toBeVisible();

  // CSV export
  const dl = page.waitForEvent("download");
  await page.getByRole("button", { name: "Export CSV" }).click();
  const file = await dl;
  expect(file.suggestedFilename()).toMatch(/^orders-\d{4}-\d{2}-\d{2}\.csv$/);

  // delete from the details dialog
  page.on("dialog", (d) => void d.accept());
  await page.locator("#dash-list article", { hasText: code }).getByRole("button", { name: "Details" }).click();
  await page.getByRole("dialog", { name: `Order ${code}` }).getByRole("button", { name: "Delete order" }).click();
  await expect.poll(() => psql(`select count(*) from orders where code=${lit(code)}`)).toBe("0");
});

test("discord & members dialog: team code and members list", async ({ page }) => {
  await signIn(page);
  await page.goto("./dashboard/");
  await page.getByRole("button", { name: "Discord & members" }).first().click();
  const dlg = page.getByRole("dialog", { name: "Discord & members" });
  await expect(dlg.locator("#tm-code-val")).toBeVisible();
  await expect(dlg.locator(".members li").first()).toContainText("owner");
  await dlg.locator("#tm-chan [name=channel]").fill("123456789012345678");
  await dlg.getByRole("button", { name: "Save channel" }).click();
  await expect(dlg.locator("#ed-err")).toHaveText("Channel saved");
});

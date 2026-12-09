import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9b: the staff order dashboard ("Booster console"), signed in as the owner, against the real SQL and row rules.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});
async function newOrder(name: string) {
  const slug = (await psql(`select slug from teams where is_host`)).trim();
  return (await rpc("create_order", {
    p_team: slug,
    p_game: "aion-2",
    p_name: name,
    p_discord: "d#1",
    p_email: null,
    p_items: [{ id: PACK, qty: 2, opts: [] }],
    p_notes: "dash test",
    p_plan: "after",
  })) as string;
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
  expect(await psql(`select status || ',' || coalesce(assigned_name,'') from orders where code=${lit(code)}`)).toMatch(
    /^in_progress,.+/,
  );

  await page
    .locator(".bcol.c-work")
    .locator("article", { hasText: code })
    .getByRole("button", { name: "Mark completed" })
    .click();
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
  expect(
    await psql(
      `select sender from order_messages m join orders o on o.id=m.order_id where o.code=${lit(code)} and body='Hello from the team'`,
    ),
  ).toBe("team");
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
  await page
    .getByRole("dialog", { name: `Order ${code}` })
    .getByRole("button", { name: "Delete order" })
    .click();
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

// 18_lockdown.sql: a plain booster only gets the job buttons; the database refuses anything else.
test("booster: job buttons only, start, complete with proof, release", async ({ page }, info) => {
  const email = `booster-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Lock Booster");
  await psql(
    `insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Lock Booster' from teams where is_host on conflict do nothing`,
  );
  const a = await newOrder(`Job A ${info.project.name} ${Date.now() % 10000}`);
  const b = await newOrder(`Job B ${info.project.name} ${Date.now() % 10000}`);
  await signIn(page, email);
  await page.goto("./dashboard/");
  const card = (code: string) => page.locator(`article[data-oid]`, { hasText: code }).first();
  await expect(card(a)).toBeVisible();
  await expect(card(a).getByRole("button", { name: "Mark paid" })).toHaveCount(0);

  await card(a).getByRole("button", { name: "Start work" }).click();
  await expect
    .poll(() => psql(`select status || ',' || assigned_name from orders where code=${lit(a)}`))
    .toBe("in_progress,Lock Booster");

  page.once("dialog", (d) => void d.accept("https://example.com/proof.png"));
  await card(a).getByRole("button", { name: "Mark completed" }).click();
  await expect.poll(() => psql(`select status from orders where code=${lit(a)}`)).toBe("completed");
  expect(
    await psql(
      `select detail from order_events e join orders o on o.id=e.order_id where o.code=${lit(a)} and e.kind='proof'`,
    ),
  ).toBe("https://example.com/proof.png");
  await expect(card(a).getByRole("button", { name: "Reopen" })).toHaveCount(0);

  await card(b).getByRole("button", { name: "Start work" }).click();
  await expect.poll(() => psql(`select status from orders where code=${lit(b)}`)).toBe("in_progress");
  page.once("dialog", (d) => void d.accept());
  await card(b).getByRole("button", { name: "Release job" }).click();
  await expect
    .poll(() => psql(`select status || ',' || coalesce(assigned_name, '-') from orders where code=${lit(b)}`))
    .toBe("pending,-");

  // details: status and payment are read-only for a booster
  await card(a).getByRole("button", { name: "Details" }).click();
  const dlg = page.getByRole("dialog", { name: `Order ${a}` });
  await expect(dlg.locator("#od-pay")).toBeDisabled();
  await expect(dlg.locator("#od-status")).toBeDisabled();
  expect(await psql(`select payment_status from orders where code=${lit(a)}`)).toBe("unpaid");
});

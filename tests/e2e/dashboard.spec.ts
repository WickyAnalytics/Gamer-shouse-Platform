import { expect, test, type Dialog } from "@playwright/test";
import { ensureUser, lit, mockSupabase, PNG1, psql, rpc } from "./support/mock-supabase";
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

test("signed out: the sign-in page, with the way back", async ({ page }) => {
  await page.goto("./dashboard/");
  await expect(page).toHaveURL(/\/login\/\?next=%2Fdashboard%2F$/);
  await expect(page.getByText("Welcome back")).toBeVisible();
});

test("orders desk: start, complete, paid, detail with notes and chat, archive, csv, no delete", async ({ page }, info) => {
  const name = `Dash ${info.project.name} ${Date.now() % 10000}`;
  const code = await newOrder(name);
  await signIn(page);
  await page.goto("./dashboard/");
  await expect(page.getByRole("heading", { name: "Booster console" })).toBeVisible();
  const card = page.locator(`article[data-oid]`, { hasText: code });
  await expect(card).toBeVisible();
  // two views of the same orders: List (default) and Table; there is no Board any more
  await expect(page.getByRole("tab", { name: "Board" })).toHaveCount(0);
  await page.getByRole("tab", { name: "Table" }).click();
  const row = page.locator(".ord-table tr[data-oid]", { hasText: code });
  await expect(row.getByRole("button", { name: "Details" })).toBeVisible();
  await page.getByRole("tab", { name: "List" }).click();

  // 19_pay_first.sql: an unpaid order can't be started; mark it paid first
  await expect(card).toContainText("Waiting for payment");
  await expect(card.getByRole("button", { name: "Start work" })).toHaveCount(0);
  // Phase 1 (25_admin_order_rpcs.sql): "Mark paid" asks how it was paid and saves it in the order history
  page.once("dialog", (d) => void d.accept("bank transfer, seen in the account"));
  await card.getByRole("button", { name: "Mark paid" }).click();
  await expect.poll(() => psql(`select payment_status from orders where code=${lit(code)}`)).toBe("paid");
  expect(
    await psql(
      `select count(*) from order_events e join orders o on o.id=e.order_id where o.code=${lit(code)} and e.detail ilike '%bank transfer%'`,
    ),
  ).toBe("1");
  // 46 (rule changed on purpose): the owner may take, check and pay their own job, but each step asks for a written reason
  const asked: string[] = [];
  const answer = (d: Dialog) => {
    if (d.type() === "prompt") asked.push(d.message());
    void d.accept(d.type() === "prompt" ? "no other admin today" : undefined);
  };
  page.on("dialog", answer);
  await card.getByRole("button", { name: "Start work" }).click();
  await expect(card).toContainText("In progress");
  expect(await psql(`select status || ',' || coalesce(assigned_name,'') from orders where code=${lit(code)}`)).toMatch(
    /^in_progress,.+/,
  );

  // proof → admin "Checked" completes the order → "Payment sent" with a screenshot (20_closeout.sql)
  await card.getByRole("button", { name: "Send proof" }).click();
  const pf = page.getByRole("dialog", { name: `Send proof for ${code}` });
  await pf
    .locator("#proof-files")
    .setInputFiles({ name: "done.png", mimeType: "image/png", buffer: Buffer.from(PNG1, "base64") });
  await pf.getByRole("button", { name: "Send proof" }).click();
  await expect
    .poll(() =>
      psql(`select c.work_state from order_closeout c join orders o on o.id=c.order_id where o.code=${lit(code)}`),
    )
    .toBe("submitted");
  expect(await psql(`select status from orders where code=${lit(code)}`)).toBe("in_progress");
  await page.locator("article", { hasText: code }).getByRole("button", { name: "Check proof" }).click();
  const ck = page.getByRole("dialog", { name: `Check order ${code}` });
  await expect(ck.locator(".proof-grid img")).toHaveCount(1);
  await ck.locator('[data-ck="checked"]').click();
  await expect.poll(() => psql(`select status from orders where code=${lit(code)}`)).toBe("completed");
  // 29 (payout gate, D9): the booster is paid only after the client confirms (here the guest, with the order code)
  await rpc("confirm_order", { p_code: code });
  // 51 (changed on purpose): boosters are paid on the payment list. Own work is not ticked, so it isn't paid by accident
  await ck.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("link", { name: "Payment list" }).first().click();
  await expect(page.getByRole("heading", { name: "Payment list" })).toBeVisible();
  const own = page.locator("[data-pay]", { hasText: code });
  const box = own.locator("li", { hasText: code }).getByRole("checkbox");
  await expect(box).not.toBeChecked();
  await box.check();
  await own
    .locator("input[type=file]")
    .setInputFiles({ name: "paypal.png", mimeType: "image/png", buffer: Buffer.from(PNG1, "base64") });
  await own.getByRole("button", { name: /^Record/ }).click();
  await expect
    .poll(() =>
      psql(
        `select c.payout_sent || ',' || (c.payout_amount > 0) from order_closeout c join orders o on o.id=c.order_id where o.code=${lit(code)}`,
      ),
    )
    .toBe("true,true");
  page.off("dialog", answer);
  expect(asked).toHaveLength(3);
  expect(
    await psql(`select count(*) from order_events e join orders o on o.id=e.order_id where o.code=${lit(code)} and e.kind='own_job'`),
  ).toBe("3");
  await page.goto("./dashboard/");
  await expect(page.locator("article", { hasText: code }).getByText("Booster paid").first()).toBeVisible();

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

  // Phase 1 (23_archive_only.sql): orders are archived, never deleted. The details dialog has no Delete button,
  // and the database refuses a delete even if someone tries it by hand.
  await page.locator("#dash-list article", { hasText: code }).getByRole("button", { name: "Details" }).click();
  const od = page.getByRole("dialog", { name: `Order ${code}` });
  await expect(od.getByRole("button", { name: "Delete order" })).toHaveCount(0);
  await expect(od.getByRole("button", { name: "Save changes" })).toBeVisible();
  await od.locator("button[data-cancel]").last().click();
  expect(await psql(`select count(*) from orders where code=${lit(code)}`)).toBe("1");
  expect(await psql(`select archived from orders where code=${lit(code)}`)).toBe("t");
  // the order history has the archive entry (the older row trigger and admin_archive each write one)
  expect(
    Number(
      await psql(
        `select count(*) from order_events e join orders o on o.id=e.order_id where o.code=${lit(code)} and e.kind='archive'`,
      ),
    ),
  ).toBeGreaterThanOrEqual(1);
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
// 27_job_board.sql: open jobs are only on the job board (tests/e2e/jobs.spec.ts); an admin assigns them, and after the
// start "Release" becomes a request to an admin. 47: the Orders desk is closed for boosters, the same work is in /jobs/.
test("booster: job buttons only, start, complete with proof, release", async ({ page }, info) => {
  const email = `booster-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Lock Booster");
  await psql(
    `insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Lock Booster' from teams where is_host on conflict do nothing`,
  );
  const a = await newOrder(`Job A ${info.project.name} ${Date.now() % 10000}`);
  const b = await newOrder(`Job B ${info.project.name} ${Date.now() % 10000}`);
  const ref = (code: string) => psql(`select job_ref(id) from orders where code = ${lit(code)}`);
  const ra = await ref(a),
    rb = await ref(b);
  await signIn(page, email);
  await page.goto("./dashboard/");
  await expect(page).toHaveURL(/\/jobs\/$/);
  const mine = () => page.getByRole("tab", { name: /My jobs/ }).click();
  const card = (r: string) => page.locator(`[data-myjob="${r}"]`);
  await mine();
  await expect(card(ra)).toHaveCount(0);
  await psql(`update orders set payment_status = 'paid' where code in (${lit(a)}, ${lit(b)})`);
  await page.reload();
  await mine();
  await expect(page.getByText("No jobs yet")).toBeVisible();
  await expect(card(ra)).toHaveCount(0);
  await psql(
    `update orders set assigned_to = ${lit(uid)}, assigned_name = 'Lock Booster' where code in (${lit(a)}, ${lit(b)})`,
  );
  await page.reload();
  await mine();
  await expect(card(ra)).toBeVisible();
  await expect(card(ra).getByRole("button", { name: "Mark paid" })).toHaveCount(0);

  await card(ra).getByRole("button", { name: "Start work" }).click();
  await expect
    .poll(() => psql(`select status || ',' || assigned_name from orders where code=${lit(a)}`))
    .toBe("in_progress,Lock Booster");

  // "Mark completed" is now "Send proof": the order waits for an admin's check (20_closeout.sql)
  await card(ra).getByRole("button", { name: "Send proof" }).click();
  const pf = page.getByRole("dialog", { name: `Send proof for ${ra}` });
  await pf
    .locator("#proof-files")
    .setInputFiles({ name: "done.png", mimeType: "image/png", buffer: Buffer.from(PNG1, "base64") });
  await pf.getByLabel("Note for the admin").fill("https://example.com/proof.png");
  await pf.getByRole("button", { name: "Send proof" }).click();
  await expect
    .poll(() =>
      psql(
        `select detail from order_events e join orders o on o.id=e.order_id where o.code=${lit(a)} and e.kind='proof'`,
      ),
    )
    .toMatch(/proof screenshot for admin check: https:\/\/example\.com\/proof\.png$/);
  expect(await psql(`select status from orders where code=${lit(a)}`)).toBe("in_progress");
  await expect(card(ra).getByRole("button", { name: "Add more proof" })).toBeVisible();
  await expect(card(ra).getByRole("button", { name: "Check proof" })).toHaveCount(0);
  await expect(card(ra).getByRole("button", { name: "Reopen" })).toHaveCount(0);

  // running: no instant release any more, only "Ask to release"
  await expect(card(ra).getByRole("button", { name: "Release job" })).toHaveCount(0);
  await expect(card(ra).getByRole("button", { name: "Ask to release" })).toBeVisible();
  // not started yet: Release puts it back on the job board at once
  page.once("dialog", (d) => void d.accept());
  await card(rb).getByRole("button", { name: "Release job" }).click();
  await expect
    .poll(() => psql(`select status || ',' || coalesce(assigned_name, '-') from orders where code=${lit(b)}`))
    .toBe("pending,-");
  await expect(card(rb)).toHaveCount(0);
  expect(await psql(`select payment_status from orders where code=${lit(a)}`)).toBe("paid");
});

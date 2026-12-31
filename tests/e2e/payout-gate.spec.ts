import { expect, test } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc, trackUrl } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Phase 4 (29_confirm_and_payout_gate.sql): the client's timeline and confirmation date on the track page, the confirm
// button, and the payout gate on the dashboard. Against the real SQL.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});

// a guest order that is done: paid, assigned, started, proof checked, completed (as the database, like the SQL Editor)
async function doneOrder(tag: string) {
  const uid = await ensureUser(`gate-${tag}@e2e.test`, "Gate Booster Smith");
  await psql(
    `insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Gate Booster Smith' from teams where is_host on conflict do nothing`,
  );
  const slug = await psql(`select slug from teams where is_host`);
  const code = (await rpc("create_order", {
    p_team: slug,
    p_game: "aion-2",
    p_name: `Gate Client ${tag}`,
    p_discord: "gate#1",
    p_email: "gate@e2e.test",
    p_items: [{ id: PACK, qty: 1, opts: [] }],
    p_notes: "",
    p_plan: "upfront",
  })) as string;
  const w = `where code = ${lit(code)}`;
  await psql(`update orders set payment_status = 'paid' ${w};
    update orders set assigned_to = ${lit(uid)}, assigned_name = 'Gate Booster Smith' ${w};
    update orders set status = 'in_progress' ${w};
    insert into order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at)
      select id, ${lit(uid)}, 'Gate Booster Smith', 'checked', now(), true, now() from orders ${w};
    update orders set status = 'completed' ${w}`);
  return code;
}

test("client: timeline, confirmation date, confirm → the booster can be paid", async ({ page }, info) => {
  const code = await doneOrder(`${info.project.name}-${Date.now() % 100000}`);
  expect(await psql(`select stage from orders where code = ${lit(code)}`)).toBe("awaiting_customer");
  await page.goto(trackUrl(code));
  const tl = page.getByRole("list", { name: "Order progress" });
  await expect(tl.locator("li")).toHaveCount(6);
  await expect(tl.locator("li.now")).toContainText("Done, please confirm");
  await expect(tl.locator("li").nth(1)).toContainText("Booster assigned: Gate");
  await expect(tl).not.toContainText("Smith");
  await expect(page.locator("[data-confirm-due]")).toContainText("confirms itself on");

  await page.getByRole("button", { name: "Confirm the job is done" }).click();
  await expect.poll(() => psql(`select stage from orders where code = ${lit(code)}`)).toBe("completed");
  await expect(tl.locator("li.done")).toHaveCount(6);
  await expect(page.locator("[data-confirm-due]")).toHaveCount(0);
});

test("admin: no payout while the client hasn't confirmed; Ready to pay out after", async ({ page }, info) => {
  const code = await doneOrder(`adm-${info.project.name}-${Date.now() % 100000}`);
  await signIn(page);
  await page.goto("./dashboard/");
  await page.locator("[data-dlayout=list]").click();
  const card = page.locator(`article[data-oid]`, { hasText: code }).first();
  await expect(card).toBeVisible();
  await expect(card.getByRole("button", { name: "Pay booster" })).toHaveCount(0);
  await expect(card.locator("[data-payout-wait]")).toContainText("Waiting for the client to confirm");

  // the protection period ends (the "moved clock": the completion date and the gate start set back); the next load confirms it
  await psql(`update job_settings set gate_start = least(gate_start, now() - interval '30 days');
    update orders set completed_at = now() - interval '5 days' where code = ${lit(code)}`);
  await page.getByRole("button", { name: "Refresh" }).click();
  await expect.poll(() => psql(`select stage from orders where code = ${lit(code)}`)).toBe("completed");
  expect(
    await psql(
      `select count(*) from order_events e join orders o on o.id = e.order_id where o.code = ${lit(code)} and e.kind = 'confirmed' and e.actor_name = 'System'`,
    ),
  ).toBe("1");
  await expect(card.getByRole("button", { name: "Pay booster" })).toBeVisible();
  await expect(card.locator("[data-payout-wait]")).toHaveCount(0);
  // 48: the part "Ready to pay out" replaces the old button of the same name
  const ready = page.locator("[data-queue=pay]");
  await expect(ready).toContainText("Ready to pay out");
  await ready.click();
  await expect(ready).toHaveAttribute("aria-pressed", "true");
  await expect(card).toBeVisible();
});

test("settings: the buyer protection period (Settings permission)", async ({ page }) => {
  await signIn(page);
  await page.goto("./roles/?tab=jobs");
  const form = page.locator("form.job-settings");
  const days = form.getByLabel("Buyer protection period (days)");
  await expect(days).toHaveValue("4");
  await days.fill("5");
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql(`select protection_days from job_settings`)).toBe("5");
  await days.fill("4");
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql(`select protection_days from job_settings`)).toBe("4");
});

test("admin: Confirm for buyer in the order details, with a reason", async ({ page }, info) => {
  const code = await doneOrder(`cfb-${info.project.name}-${Date.now() % 100000}`);
  await signIn(page);
  await page.goto("./dashboard/");
  await page.locator("[data-dlayout=list]").click();
  const card = page.locator("article[data-oid]", { hasText: code }).first();
  await card.getByRole("button", { name: "Details" }).click();
  const dlg = page.getByRole("dialog");
  await dlg.getByRole("button", { name: "Confirm for buyer" }).click();
  await expect(dlg.locator("#ed-err")).toContainText("why you confirm");
  expect(await psql(`select stage from orders where code = ${lit(code)}`)).toBe("awaiting_customer");
  await dlg.getByLabel("Why do you confirm for the buyer?").fill("Buyer confirmed on Discord");
  page.once("dialog", (d) => void d.accept());
  await dlg.getByRole("button", { name: "Confirm for buyer" }).click();
  await expect.poll(() => psql(`select stage from orders where code = ${lit(code)}`)).toBe("completed");
  await expect(card.getByRole("button", { name: "Pay booster" })).toBeVisible();
});

// 40: the booster share and the bulk "Confirm for buyers"
test("admin: booster share settings, and confirm several orders for their buyers", async ({ page }, info) => {
  const a = await doneOrder(`bulk-a-${info.project.name}-${Date.now() % 100000}`);
  const b = await doneOrder(`bulk-b-${info.project.name}-${Date.now() % 100000}`);
  await signIn(page);
  await page.goto("./roles/?tab=jobs");
  const share = page.getByLabel("Default share (%)");
  await expect(share).toHaveValue("60");
  await page.getByRole("button", { name: "Save Default share" }).click();
  await expect(page.getByText("Saved").first()).toBeVisible();
  await page.screenshot({ path: `test-results/shares-${info.project.name}.png`, fullPage: true });

  await page.goto("./dashboard/");
  await page.getByRole("button", { name: "Confirm for buyers" }).click();
  const dlg = page.getByRole("dialog", { name: "Confirm for buyers" });
  await dlg.getByRole("checkbox", { name: new RegExp(a) }).check();
  await dlg.getByRole("checkbox", { name: new RegExp(b) }).check();
  await dlg.getByLabel(/^Why/).fill("Old orders, checked with the clients");
  await page.screenshot({ path: `test-results/confirm-${info.project.name}.png` });
  await dlg.getByRole("button", { name: "Confirm 2 for buyers" }).click();
  await expect(dlg).toHaveCount(0);
  await expect
    .poll(() => psql(`select count(*) from orders where code in (${lit(a)}, ${lit(b)}) and client_confirmed_at is not null`))
    .toBe("2");
});

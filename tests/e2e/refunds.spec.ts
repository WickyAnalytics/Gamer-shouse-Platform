import { expect, test, type Page } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Phase 8 (33_refunds.sql): the Refunds tab. Against the real SQL. PayPal itself is not called: the payments function is
// stood in for by a route that does what the real one does after PayPal says yes (refund_finish).
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});

// a paid order; with a PayPal payment row when `paypal` (as the webhook leaves it)
async function paidOrder(tag: string, paypal: boolean) {
  const slug = await psql(`select slug from teams where is_host`);
  const code = (await rpc("create_order", {
    p_team: slug,
    p_game: "aion-2",
    p_name: `Refund Client ${tag}`,
    p_discord: "refund#1",
    p_email: "refund@e2e.test",
    p_items: [{ id: PACK, qty: 1, opts: [] }],
    p_notes: "",
    p_plan: "upfront",
  })) as string;
  const w = `where code = ${lit(code)}`;
  await psql(`update orders set payment_status = 'paid' ${w}`);
  if (paypal)
    await psql(`insert into payments(order_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
      select id, 'paypal', 'sandbox', 'paid', total, total, ${lit("PP-" + tag)}, ${lit("CAP-" + tag)}, now() from orders ${w}`);
  return code;
}
const axe = async (page: Page) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
};

test("a refund by hand: ask, mark refunded; the order is refunded and the buyer is told", async ({ page }, info) => {
  const code = await paidOrder(`h-${info.project.name}-${Date.now() % 100000}`, false);
  await signIn(page);
  await page.goto("./trust/refunds/");
  await expect(page.getByRole("heading", { name: "Refunds", level: 1 })).toBeVisible();
  await page.getByLabel("Order code").fill(code);
  await page.getByLabel("Why is it refunded?").fill("Client cancelled before the start");
  await page.getByRole("button", { name: "Ask for a refund" }).click();
  const row = page.locator(`[data-refund="${code}"]`);
  await expect(row).toBeVisible();
  await expect(row).toContainText("By hand");
  await expect(row).toContainText("Waiting");
  await expect(row.getByRole("button", { name: "Send through PayPal" })).toHaveCount(0);
  expect(await psql(`select payment_status from orders where code = ${lit(code)}`)).toBe("paid");
  await axe(page);

  page.once("dialog", (d) => void d.accept("Bank transfer 8841"));
  await row.getByRole("button", { name: "Mark refunded" }).click();
  await expect(row).toContainText("Refunded");
  await expect(row).toContainText("Bank transfer 8841");
  expect(await psql(`select payment_status || ',' || stage from orders where code = ${lit(code)}`)).toBe(
    "refunded,refunded",
  );
  expect(
    await psql(
      `select count(*) from order_events e join orders o on o.id = e.order_id where o.code = ${lit(code)} and e.kind = 'refund'`,
    ),
  ).toBe("2");
});

test("a PayPal refund: the button asks the payments function, and the row turns Refunded", async ({ page }, info) => {
  const tag = `p-${info.project.name}-${Date.now() % 100000}`;
  const code = await paidOrder(tag, true);
  let body: { action?: string; refund?: string } = {};
  let auth = "";
  await page.route("**/functions/v1/payments", async (route) => {
    const req = route.request();
    body = req.postDataJSON();
    auth = req.headers()["authorization"] ?? "";
    // what the real function does after PayPal says yes
    await psql(`select refund_finish(${lit(body.refund!)}::uuid, 'PP-REFUND-E2E', '{}'::jsonb)`);
    await route.fulfill({ json: { ok: true, status: "done" } });
  });
  await signIn(page);
  await page.goto("./trust/refunds/");
  await page.getByLabel("Order code").fill(code);
  await page.getByLabel("Why is it refunded?").fill("Duplicate order by mistake");
  await page.getByRole("button", { name: "Ask for a refund" }).click();
  const row = page.locator(`[data-refund="${code}"]`);
  await expect(row).toContainText("PayPal");
  page.once("dialog", (d) => void d.accept());
  await row.getByRole("button", { name: "Send through PayPal" }).click();
  await expect(row).toContainText("Refunded");
  expect(body.action).toBe("refund");
  expect(auth).toMatch(/^Bearer .+/);
  expect(await psql(`select status from payments where provider_txn = ${lit("CAP-" + tag)}`)).toBe("refunded");
  expect(await psql(`select payment_status from orders where code = ${lit(code)}`)).toBe("refunded");
});

test("a pending refund stops the payout; a client cannot ask for one", async ({ page }, info) => {
  const code = await paidOrder(`x-${info.project.name}-${Date.now() % 100000}`, false);
  const uid = await ensureUser(`refund-booster-${info.project.name}@e2e.test`, "Refund Booster");
  await psql(`update orders set assigned_to = ${lit(uid)}, assigned_name = 'Refund Booster' where code = ${lit(code)}`);
  const oid = await psql(`select id from orders where code = ${lit(code)}`);
  const owner = {
    role: "authenticated" as const,
    sub: await psql(`select id from auth.users where email = 'mostafa_hussien350@yahoo.com'`),
    email: "mostafa_hussien350@yahoo.com",
  };
  await rpc("refund_request", { p_order: oid, p_reason: "Client left before the work" }, owner);
  expect(await psql(`select order_payout_problem(o) from orders o where code = ${lit(code)}`)).toContain(
    "A refund is waiting",
  );
  await expect(
    rpc(
      "refund_request",
      { p_order: oid, p_reason: "A client trying" },
      { role: "authenticated", sub: uid, email: "x@e2e.test" },
    ),
  ).rejects.toThrow(/Payments permission/);
  await signIn(page);
  await page.goto("./trust/refunds/");
  const row = page.locator(`[data-refund="${code}"]`);
  page.once("dialog", (d) => void d.accept());
  await row.getByRole("button", { name: "Cancel" }).click();
  await expect(row).toContainText("Cancelled");
  expect(
    await psql(`select coalesce(order_payout_problem(o), 'none') from orders o where code = ${lit(code)}`),
  ).not.toContain("refund");
});

test("a partial refund of a marketplace sale lowers the seller's share (54)", async ({ page }, info) => {
  const tag = `mk-${info.project.name}-${Date.now() % 100000}`;
  const code = `MK-${tag}`.toUpperCase();
  const seller = await ensureUser(`${tag}@e2e.test`, "Part Seller");
  const buyer = await ensureUser(`${tag}-buyer@e2e.test`, "Part Buyer");
  await psql(`insert into sellers(user_id, display_name, slug) values (${lit(seller)}, ${lit("Part " + tag)}, ${lit(tag)});
    insert into orders(code, team_id, client_id, customer_name, items, total, kind) select ${lit(code)}, id, ${lit(buyer)}, 'Part Buyer', '[]', 100, 'market' from teams where is_host;
    insert into market_deals(order_id, seller_id, buyer_id, qty, unit_price, gross, commission_percent, commission, seller_amount)
      select id, ${lit(seller)}, ${lit(buyer)}, 1, 100, 100, 8.99, 8.99, 91.01 from orders where code = ${lit(code)};
    update orders set payment_status = 'paid' where code = ${lit(code)};
    insert into refunds(order_id, amount, reason, method, partial) select id, 40, 'Problem report decided: partial refund', 'manual', true from orders where code = ${lit(code)}`);
  await signIn(page);
  await page.goto("./trust/refunds/");
  const row = page.locator(`[data-refund="${code}"]`);
  await row.getByRole("button", { name: "Mark refunded" }).press("Enter"); // BUG-20, as below
  const dlg = page.getByRole("dialog");
  await expect(dlg).toContainText("the seller is paid as if the sale was that much smaller");
  await dlg.getByLabel("How you sent it").fill("Cash, receipt 13");
  await dlg.getByRole("button", { name: "Save" }).click();
  await expect(row).toContainText("Refunded");
  expect(await psql(`select commission || ' ' || seller_amount from market_deals d join orders o on o.id = d.order_id where o.code = ${lit(code)}`)).toBe("5.39 54.61");

  await page.evaluate(() => localStorage.clear());
  await signIn(page, `${tag}@e2e.test`);
  await page.goto("./sell/");
  await page.getByRole("tab", { name: "Sales" }).click();
  const sale = page.locator(`[data-sale="${code}"]`);
  await expect(sale).toContainText("Sent back to the buyer");
  await expect(sale).toContainText("$54.61");
  await axe(page);
});

test("a partial refund from a problem report: payout waits for the recorded amount", async ({ page }, info) => {
  const tag = `pt-${info.project.name}-${Date.now() % 100000}`;
  const code = await paidOrder(tag, false);
  const w = `where code = ${lit(code)}`;
  const uid = await ensureUser(`partial-${tag}@e2e.test`, "Partial Booster");
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', 'Partial Booster' from teams where is_host on conflict do nothing;
    update orders set assigned_to = ${lit(uid)}, assigned_name = 'Partial Booster' ${w};
    update orders set status = 'in_progress' ${w};
    insert into order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at)
      select id, ${lit(uid)}, 'Partial Booster', 'checked', now(), true, now() from orders ${w};
    update orders set status = 'completed' ${w}`);
  await rpc("open_dispute", { p_code: code, p_reason: "not_finished", p_details: "One part was missing" });
  const blocked = () => psql(`select coalesce(order_payout_problem(o), 'none') from orders o ${w}`);

  await signIn(page);
  await page.goto("./trust/disputes/");
  const report = page.locator("li.tr-item", { hasText: code });
  // pressed with the keyboard: on phones this page lays out side by side (BUG-20) and a pointer click lands on a neighbour
  await report.getByRole("button", { name: "Decide" }).press("Enter");
  const dlg = page.getByRole("dialog");
  await dlg.getByLabel("Partial refund", { exact: true }).check();
  await dlg.getByLabel("Partial refund amount ($)").fill("5");
  await dlg.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql(`select count(*) from refunds r join orders o on o.id = r.order_id where o.code = ${lit(code)} and r.partial and r.status = 'pending'`)).toBe("1");
  expect(await blocked()).toContain("A refund is waiting");

  await page.goto("./trust/refunds/");
  const row = page.locator(`[data-refund="${code}"]`);
  await expect(row).toContainText("Partial");
  await row.getByRole("button", { name: "Mark refunded" }).press("Enter"); // BUG-20, as above
  await expect(dlg.getByLabel("Amount you sent ($)")).toHaveValue("5");
  await dlg.getByLabel("How you sent it").fill("Cash, receipt 12");
  await axe(page);
  await dlg.getByRole("button", { name: "Save" }).click();
  await expect(row).toContainText("Refunded");
  await expect(row).toContainText("Cash, receipt 12");
  expect(await psql(`select payment_status from orders ${w}`)).toBe("paid");
  expect(await psql(`select amount from ledger_entries l join orders o on o.id = l.order_id where o.code = ${lit(code)} and l.kind = 'refund'`)).toBe("-5.00");
  expect(await blocked()).not.toContain("refund");

  await page.goto("./dashboard/");
  await page.locator("[data-dlayout=list]").click();
  await page.locator("article[data-oid]", { hasText: code }).getByRole("button", { name: "Details" }).click();
  await expect(page.locator("[data-od-refund]")).toContainText("Partial refund $5");
  await expect(page.locator("[data-od-refund]")).toContainText("sent");
});

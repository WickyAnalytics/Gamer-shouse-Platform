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

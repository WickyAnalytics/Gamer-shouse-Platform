import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 51_auto_start_pause_paylist.sql: proof by link, the paused badge on the Orders desk, and paying a booster for several orders
// at once. Against the real SQL.
const PACK = "e2e00000-0000-4000-8000-000000000012";
const PNG1 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});
const axe = async (page: Page) => {
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
};
/** another person signs in on the same browser */
async function switchTo(page: Page, email?: string) {
  await page.evaluate(() => localStorage.clear());
  await signIn(page, email);
}
async function booster(email: string, name: string) {
  const uid = await ensureUser(email, name);
  await psql(
    `insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', ${lit(name)} from teams where is_host on conflict do nothing`,
  );
  return uid;
}
async function order(tag: string) {
  const code = (await rpc("create_order", {
    p_team: await psql("select slug from teams where is_host"),
    p_game: "aion-2",
    p_name: `Pay Client ${tag}`,
    p_discord: "pay#1",
    p_email: "pay@e2e.test",
    p_items: [{ id: PACK, qty: 1, opts: [] }],
    p_notes: "",
    p_plan: "upfront",
  })) as string;
  await psql(`update orders set payment_status = 'paid' where code = ${lit(code)}`);
  return code;
}
const running = (code: string, uid: string, name: string) =>
  psql(`update orders set assigned_to = ${lit(uid)}, assigned_name = ${lit(name)} where code = ${lit(code)};
    update orders set status = 'in_progress' where code = ${lit(code)}`);

test("booster sends links as proof; the admin opens them; a paused job stands out on the Orders desk", async ({ page }, info) => {
  const tag = `${info.project.name}-${Date.now() % 100000}`;
  const email = `plink-${tag}@e2e.test`;
  const uid = await booster(email, "Link Booster");
  const code = await order(tag);
  await running(code, uid, "Link Booster");
  await rpc(
    "set_job_hold",
    { p_order: await psql(`select id from orders where code = ${lit(code)}`), p_state: "not_started", p_reason: "waiting for the login" },
    { role: "authenticated", sub: uid, email },
  );
  await signIn(page);
  await page.goto("./dashboard/");
  const card = page.locator("article[data-oid]", { hasText: code });
  await expect(card.locator("[data-hold=not_started]")).toContainText("has not started yet");
  await expect(card).toContainText("waiting for the login");
  await expect(card.getByRole("button", { name: "Set back to in progress" })).toBeVisible();

  await switchTo(page, email);
  await page.goto("./jobs/");
  await page.getByRole("tab", { name: /My jobs/ }).click();
  await page.locator("[data-myjob]").getByRole("button", { name: "Send proof" }).click();
  const dlg = page.getByRole("dialog");
  await dlg.getByRole("button", { name: "Send proof" }).click();
  await expect(dlg.getByRole("alert")).toContainText("one screenshot or one link");
  await dlg.getByLabel(/links to your screenshots/).fill("https://evil.test/a");
  await dlg.getByRole("button", { name: "Send proof" }).click();
  await expect(dlg.getByRole("alert")).toContainText("Imgur");
  await dlg.getByLabel(/links to your screenshots/).fill("https://imgur.com/a/AbC123\nhttps://ibb.co/xyz");
  await axe(page);
  await dlg.getByRole("button", { name: "Send proof" }).click();
  await expect.poll(() => psql(`select stage from orders where code = ${lit(code)}`)).toBe("proof_review");
  expect(await psql(`select work_hold is null from orders where code = ${lit(code)}`)).toBe("t");

  await switchTo(page);
  await page.goto("./dashboard/");
  await card.getByRole("button", { name: "Check proof" }).click();
  const a = page.getByRole("dialog").getByRole("link", { name: "imgur.com/a/AbC123" });
  await expect(a).toHaveAttribute("href", "https://imgur.com/a/AbC123");
  await expect(a).toHaveAttribute("rel", /noopener/);
});

test("payment list: three orders of one booster, one is taken out, two are paid at once", async ({ page }, info) => {
  const tag = `${info.project.name}-${Date.now() % 100000}`;
  const name = `Bulk ${tag}`;
  const email = `pbulk-${tag}@e2e.test`;
  const uid = await booster(email, name);
  const codes: string[] = [];
  for (let i = 0; i < 3; i++) {
    const code = await order(tag);
    codes.push(code);
    await running(code, uid, name);
    await psql(`insert into order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) select id, ${lit(uid)}, ${lit(name)}, 'checked', now(), true, now() from orders where code = ${lit(code)};
      update orders set status = 'completed' where code = ${lit(code)}`);
    await rpc("confirm_order", { p_code: code });
  }
  await signIn(page);
  await page.goto("./trust/payouts/");
  const card = page.locator(`[data-pay="${uid}"]`);
  await expect(card.getByRole("checkbox")).toHaveCount(3);
  await axe(page);
  const one = Number(await psql(`select amount from ledger_entries l join orders o on o.id = l.order_id where o.code = ${lit(codes[0]!)} and l.kind = 'earning'`));
  const sum = async () => Number((await card.locator("[data-pay-sum]").innerText()).replace(/[$,]/g, ""));
  expect(await sum()).toBeCloseTo(one * 3, 2);
  await card.locator("li", { hasText: codes[2]! }).getByRole("checkbox").uncheck();
  expect(await sum()).toBeCloseTo(one * 2, 2);
  await card.getByRole("button", { name: /^Record/ }).click();
  await expect(card.getByRole("alert")).toContainText("screenshot of the payment");
  await card.locator("input[type=file]").setInputFiles({ name: "pay.png", mimeType: "image/png", buffer: Buffer.from(PNG1, "base64") });
  await card.getByLabel(/Paid with/).fill("InstaPay");
  page.once("dialog", (d) => void d.accept());
  await card.getByRole("button", { name: /^Record/ }).click();
  await expect(card.getByRole("checkbox")).toHaveCount(1);
  await expect(page.locator("[data-payment]", { hasText: name })).toContainText("InstaPay");
  expect(await psql(`select string_agg(stage, ',' order by stage) from orders where assigned_to = ${lit(uid)}`)).toBe("completed,paid_out,paid_out");
  expect(await psql(`select orders || ',' || (amount = ${one * 2}) from booster_payments where payee_user = ${lit(uid)}`)).toBe("2,true");
  expect(await psql(`select count(*) from notifications where user_id = ${lit(uid)} and kind = 'paid_out'`)).toBe("1");

  // the booster sees the payment and its screenshot on a job that was part of it
  await switchTo(page, email);
  await page.goto("./jobs/");
  await page.getByRole("tab", { name: /My jobs/ }).click();
  await expect(page.locator("[data-job-paid]")).toHaveCount(2);
  await page.locator("[data-myjob]", { has: page.locator("[data-job-paid]") }).last().getByRole("button", { name: /Proof/ }).click();
  await expect(page.getByRole("dialog").locator("[data-paid]")).toContainText("BP-");
  await expect(page.getByRole("dialog").locator("figure")).toHaveCount(1);
});

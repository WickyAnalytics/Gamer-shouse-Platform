import { expect, test, type Page } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { OWNER_EMAIL } from "./support/auth";

// Phase 6: the whole loop, against the real SQL and row rules, on desktop and mobile.
//   buyer orders and pays (the payment webhook is mocked: payment_status becomes paid, as payment_record does)
//   → the booster hears about the job → applies on the job board → admin accepts → booster starts → sends proof
//   → admin hears about it and checks it → buyer is asked to confirm and confirms on the track page
//   → admin records the payout → booster hears about it → buyer leaves a review.
// Each person's bell is read in the browser; the steps with no screen worth testing here (the admin's accept, the proof
// upload, the check) go straight to the database function, as jobs.spec.ts does.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});

/** Sign in through the real sign-in page as someone else (the previous session is dropped first). */
async function loginAs(page: Page, email: string) {
  await page.goto("./");
  await page.evaluate(() => localStorage.clear());
  await page.goto("./login/");
  const f = page
    .locator("form")
    .filter({ has: page.locator("[name=password]") })
    .first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
  await expect(page.locator("button.hdr-bell")).toBeVisible({ timeout: 15_000 });
}
const bell = (page: Page) => page.locator("button.hdr-bell");
async function openBell(page: Page) {
  await bell(page).click();
  const panel = page.locator("#bell-panel");
  await expect(panel).toBeVisible();
  return panel;
}
const as = (sub: string, email: string) => ({ role: "authenticated" as const, sub, email });

test("the whole loop: order → job → proof → confirm → payout → review, with a bell for each person", async ({
  page,
}, info) => {
  const tag = `${info.project.name}-${Date.now() % 100000}`;
  const clientEmail = `jn-client-${tag}@e2e.test`;
  const boosterEmail = `jn-booster-${tag}@e2e.test`;
  const client = await ensureUser(clientEmail, "Journey Client");
  const boosterId = await ensureUser(boosterEmail, "Journey Booster");
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(boosterId)}, 'booster', 'Journey Booster' from teams where is_host on conflict do nothing;
    insert into booster_profiles(user_id, slug, display_name, games) values (${lit(boosterId)}, ${lit(`journey-${tag.toLowerCase()}`)}, 'Journey Booster', array['aion-2'])
      on conflict (user_id) do update set games = excluded.games`);
  const ownerId = await psql(`select id from auth.users where email = ${lit(OWNER_EMAIL)}`);
  const owner = as(ownerId, OWNER_EMAIL);

  // 1. the buyer orders (signed in, so they hear about their order) and the payment arrives
  const slug = await psql(`select slug from teams where is_host`);
  const code = (await rpc(
    "create_order",
    {
      p_team: slug,
      p_game: "aion-2",
      p_name: "Journey Client",
      p_discord: "journey#1",
      p_email: clientEmail,
      p_items: [{ id: PACK, qty: 1, opts: [] }],
      p_notes: "",
      p_plan: "upfront",
    },
    as(client, clientEmail),
  )) as string;
  const w = `where code = ${lit(code)}`;
  const oid = await psql(`select id from orders ${w}`);
  expect(await psql(`select stage from orders ${w}`)).toBe("awaiting_payment");
  await psql(`update orders set payment_status = 'paid' ${w}`); // the mocked webhook
  expect(await psql(`select stage from orders ${w}`)).toBe("open");
  const ref = await psql(`select 'J-' || upper(left(replace(id::text, '-', ''), 6)) from orders ${w}`);

  // 2. the booster's bell: a new job, named by job number only
  await loginAs(page, boosterEmail);
  let panel = await openBell(page);
  const open = panel.locator("li", { hasText: ref });
  await expect(open).toContainText("New job");
  await expect(panel).not.toContainText(code);
  await expect(panel).not.toContainText("journey#1");
  await open.getByRole("link").click(); // marks it read and opens the job board
  await expect(page).toHaveURL(/\/jobs\/$/);
  await expect(bell(page)).toHaveAccessibleName(/^Notifications(: \d+ unread)?$/);

  // 3. the booster applies; the admin accepts → "You got the job"
  const card = page.locator(`[data-job="${ref}"]`);
  await card.getByRole("button", { name: "Apply" }).click();
  await expect(card.getByText("You applied")).toBeVisible();
  const app = await psql(
    `select a.id from order_applications a join orders o on o.id = a.order_id where o.code = ${lit(code)} and a.booster_id = ${lit(boosterId)}`,
  );
  await rpc("accept_application", { p_application: app }, owner);
  await page.reload();
  panel = await openBell(page);
  await expect(panel.locator("li", { hasText: "You got the job" })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(panel).toBeHidden();

  // 4. the job runs already (51: no Start step); the booster sends proof; the owner hears about it
  await page.getByRole("tab", { name: /My jobs/ }).click();
  const mine = page.locator(`[data-myjob="${ref}"]`);
  await expect(mine.locator("[data-stage=in_progress]")).toBeVisible();
  await expect.poll(() => psql(`select status from orders ${w}`)).toBe("in_progress");
  await psql(
    `insert into storage.objects(bucket_id, name) values ('order-proofs', ${lit(`${oid}/work/one.png`)}), ('order-proofs', ${lit(`${oid}/payout/sent.png`)})`,
  );
  await rpc(
    "submit_job_proof",
    { p_order: oid, p_paths: [`${oid}/work/one.png`], p_note: "done" },
    as(boosterId, boosterEmail),
  );
  expect(await psql(`select stage from orders ${w}`)).toBe("proof_review");
  expect(
    await psql(
      `select count(*) from notifications where user_id = ${lit(ownerId)} and order_id = ${lit(oid)} and kind = 'proof_sent'`,
    ),
  ).toBe("1");

  // 5. the admin checks it → the buyer's bell asks them to confirm, and the link opens their order
  await rpc("review_order_proof", { p_order: oid, p_checked: true }, owner);
  expect(await psql(`select stage from orders ${w}`)).toBe("awaiting_customer");
  await loginAs(page, clientEmail);
  panel = await openBell(page);
  const ask = panel.locator("li", { hasText: "Please confirm your order" });
  await expect(ask).toBeVisible();
  await ask.getByRole("link").click();
  await expect(page).toHaveURL(new RegExp(`/track/\\?code=${code}`));
  await page.getByRole("button", { name: "Confirm the job is done" }).click();
  await expect.poll(() => psql(`select stage from orders ${w}`)).toBe("completed");

  // 6. the payout → the booster's bell; the buyer leaves a review
  await rpc(
    "record_payout",
    { p_order: oid, p_paths: [`${oid}/payout/sent.png`], p_amount: 20, p_method: "PayPal" },
    owner,
  );
  expect(await psql(`select stage from orders ${w}`)).toBe("paid_out");
  await loginAs(page, boosterEmail);
  panel = await openBell(page);
  await expect(panel.locator("li", { hasText: ref }).filter({ hasText: "Payout recorded" })).toBeVisible();
  await rpc("submit_review", { p_code: code, p_rating: 5, p_body: "Fast and friendly" }, as(client, clientEmail));
  // 7. the ledger: earned when the work was checked, paid out when the admin paid; the booster sees both
  const earned = Number(
    await psql(`select amount from ledger_entries where order_id = ${lit(oid)} and kind = 'earning'`),
  );
  expect(await psql(`select sum(amount) from ledger_entries where order_id = ${lit(oid)} and kind = 'payout'`)).toBe(
    "-20.00",
  );
  await page.goto("./jobs/");
  await page.getByRole("tab", { name: "My earnings" }).click();
  const money = (n: number) => "$" + (Number.isInteger(n) ? n : n.toFixed(2));
  // 47: waiting, ready and paid (this admin paid more than the share: nothing is waiting, and the page says so)
  await expect(page.locator("[data-paid]")).toHaveText("$20");
  await expect(page.locator("[data-waiting]")).toHaveText("$0");
  await expect(page.locator("[data-ready]")).toHaveText("$0");
  await expect(page.locator(".ledger")).toContainText(`Your balance is −${money(20 - earned)}`);
  const rows = page.locator(".ledger-tbl tbody tr");
  await expect(rows.filter({ hasText: "Earned" }).first()).toContainText(ref);
  await expect(rows.filter({ hasText: "Paid out" }).first()).toContainText("−$20");
  await expect(page.locator(".ledger")).not.toContainText(code);
  {
    const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
    const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  }
  // staff see the same entries on the Money ledger page
  await loginAs(page, OWNER_EMAIL);
  await page.goto("./trust/ledger/");
  await expect(page.getByRole("heading", { name: "Money ledger", level: 1 })).toBeVisible();
  await expect(page.locator(".ledger-tbl tbody tr", { hasText: code }).first()).toBeVisible();
  {
    const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
    const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  }
  expect(await psql(`select count(*) from order_events where kind = 'review' and order_id = ${lit(oid)}`)).not.toBe(
    "0",
  );
});

test("the bell: mark all read, and it stays hidden for a signed-out visitor", async ({ page }, info) => {
  await page.goto("./");
  await expect(bell(page)).toHaveCount(0);
  const email = `jn-bell-${info.project.name}-${Date.now() % 100000}@e2e.test`;
  const uid = await ensureUser(email, "Bell Reader");
  await psql(
    `insert into notifications(user_id, kind, title, body, link) values (${lit(uid)}, 'x', 'First thing', 'Body one', '/jobs/'), (${lit(uid)}, 'x', 'Second thing', null, null)`,
  );
  await loginAs(page, email);
  await expect(bell(page)).toHaveAccessibleName("Notifications: 2 unread");
  const panel = await openBell(page);
  await expect(panel.locator("li.new")).toHaveCount(2);
  const r = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21aa"]).analyze();
  const bad = r.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
  expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  await panel.getByRole("button", { name: "Mark all read" }).click();
  await expect(bell(page)).toHaveAccessibleName("Notifications");
  await expect(panel.locator("li.new")).toHaveCount(0);
  expect(await psql(`select count(*) from notifications where user_id = ${lit(uid)} and read_at is null`)).toBe("0");
});

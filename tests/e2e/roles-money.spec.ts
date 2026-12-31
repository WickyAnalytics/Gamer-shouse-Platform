import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 46_roles_money_and_permissions.sql on the screens: boosters don't buy, a team leader only reads the money, an admin
// with only the Payouts permission can use the Team hub and the Orders desk, the owner writes a reason for their own job.
const PACK = "e2e00000-0000-4000-8000-000000000012";
const SENTENCE = "Booster accounts can’t buy";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});

async function member(email: string, name: string, role: "booster" | "admin") {
  const uid = await ensureUser(email, name);
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(uid)};
    insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, ${lit(role)}, ${lit(name)} from teams where is_host on conflict do nothing`);
  return uid;
}
async function paidOrder(name: string) {
  const slug = await psql(`select slug from teams where is_host`);
  return (await rpc("create_order", { p_team: slug, p_game: "aion-2", p_name: name, p_discord: "d#1", p_email: null, p_items: [{ id: PACK, qty: 1, opts: [] }], p_notes: "", p_plan: "after" })) as string;
}
const seedCart = (page: Page) =>
  page.addInitScript((id) => localStorage.setItem("gh_cart", JSON.stringify({ "aion-2": { [id]: 1 } })), PACK);

test("booster: no cart, no buy buttons, one friendly sentence", async ({ page }, info) => {
  const email = `nobuy-${info.project.name}@e2e.test`;
  await member(email, "No Buy", "booster");
  await seedCart(page);
  await signIn(page, email);
  await expect(page.locator(".hdr-cart")).toHaveCount(0);

  await page.goto("./game/aion-2/");
  await expect(page.locator("#svc-list")).toBeVisible();
  await expect(page.getByText(SENTENCE).first()).toBeVisible();
  await expect(page.locator("[data-cart], [data-act=order], [data-run-book]")).toHaveCount(0);

  await page.goto(`./service/${PACK}/`);
  await expect(page.locator(".build")).toContainText(SENTENCE);
  await expect(page.locator("[data-act=svc-add], [data-act=svc-buy]")).toHaveCount(0);

  await page.goto("./boosting/");
  await expect(page.locator("#contact")).toContainText(SENTENCE);
  await expect(page.locator("#req-form")).toHaveCount(0);
});

test("client and guest still see the cart and the buy buttons", async ({ page }) => {
  await page.goto(`./service/${PACK}/`);
  await expect(page.locator(".build [data-act=svc-buy]")).toBeVisible();
  await expect(page.locator(".hdr-cart")).toBeVisible();
  await expect(page.locator("[data-cant-buy]")).toHaveCount(0);
});

test("team leader: reads the ledger, no money buttons, can still add a booster", async ({ page }, info) => {
  const email = `lead-${info.project.name}@e2e.test`;
  await member(email, "Team Leader", "admin");
  const code = await paidOrder(`Lead ${info.project.name}`);
  await psql(`update orders set payment_status = 'paid', status = 'completed', completed_at = now() where code = ${lit(code)}`);
  await signIn(page, email);
  await page.goto("./hub/");
  // 48 (changed on purpose): a leader sees the job reference, not the order code
  const row = page.locator("tr[data-oid]", { hasText: await psql(`select job_ref(id) from orders where code = ${lit(code)}`) });
  await expect(row).toBeVisible();
  await expect(row.getByRole("checkbox")).toHaveCount(0);
  await expect(row.getByRole("button", { name: "View" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Import history" })).toHaveCount(0);
  await page.getByRole("button", { name: "Payouts" }).click();
  await expect(page.getByRole("heading", { name: "Payment history" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Pay boosters" })).toHaveCount(0);
  await page.getByRole("button", { name: "Boosters" }).click();
  await expect(page.getByRole("button", { name: "Add booster" })).toBeVisible();
});

test("admin with only Payouts: opens the hub and the Orders desk, splits and finalizes", async ({ page }, info) => {
  const email = `fin-${info.project.name}@e2e.test`;
  const uid = await ensureUser(email, "Finance");
  await psql(`update auth.users set email_confirmed_at = now() where id = ${lit(uid)};
    insert into platform_roles(user_id, role, perms) values (${lit(uid)}, 'admin', '{payouts}') on conflict (user_id) do update set role = 'admin', perms = '{payouts}'`);
  const bname = `Fin Ann ${info.project.name} ${Date.now() % 10000}`;
  await psql(`insert into boosters(team_id, name) select id, ${lit(bname)} from teams where is_host`);
  const code = await paidOrder(`Fin ${info.project.name}`);
  await psql(`update orders set status = 'completed', payment_status = 'paid', completed_at = now() where code = ${lit(code)}`);
  await rpc("confirm_order", { p_code: code });
  await signIn(page, email);
  await page.goto("./hub/");
  const row = page.locator("tr[data-oid]", { hasText: code });
  await row.getByRole("button", { name: "Split" }).click();
  await page.locator("#sp-pick").selectOption({ label: bname });
  await page.getByRole("button", { name: "Save and finalize" }).click();
  await expect.poll(() => psql(`select split_locked_at is not null from orders where code = ${lit(code)}`)).toBe("t");
  await page.getByRole("button", { name: "Boosters" }).click();
  await expect(page.getByRole("button", { name: "Add booster" })).toHaveCount(0);
  await page.goto("./dashboard/");
  await expect(page.getByRole("heading", { name: "Booster console" })).toBeVisible();
  await expect(page.getByText("This account is not a member of this team.")).toHaveCount(0);
});

test("owner: checking the proof of their own job asks for a reason and keeps it", async ({ page }, info) => {
  const code = await paidOrder(`Own ${info.project.name}`);
  const w = `where code = ${lit(code)}`;
  const own = await psql(`select user_id from platform_roles where role = 'owner' order by (select email = 'mostafa_hussien350@yahoo.com' from auth.users u where u.id = user_id) desc limit 1`);
  await psql(`update orders set payment_status = 'paid' ${w}; update orders set assigned_to = ${lit(own)}, assigned_name = 'Owner' ${w};
    update orders set status = 'in_progress' ${w};
    insert into order_closeout(order_id, payee_user, payee_name, work_state, submitted_at) select id, ${lit(own)}, 'Owner', 'submitted', now() from orders ${w}`);
  await signIn(page);
  await page.goto("./dashboard/");
  await page.getByRole("button", { name: /Check/ }).first().waitFor();
  const card = page.locator("[data-order], article, li, tr").filter({ hasText: code }).last();
  await card.getByRole("button", { name: /Check/ }).click();
  const seen: string[] = [];
  page.on("dialog", (d) => {
    seen.push(d.message());
    void d.accept(d.type() === "prompt" ? "nobody else is online" : undefined);
  });
  await page.locator("[data-ck=checked]").click();
  await expect.poll(() => psql(`select status from orders ${w}`)).toBe("completed");
  expect(seen.join(" ")).toMatch(/write the reason/);
  expect(await psql(`select count(*) from audit_log where action = 'order.own_job' and note = 'nobody else is online'`)).not.toBe("0");
});

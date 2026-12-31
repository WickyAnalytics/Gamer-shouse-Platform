import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc, TEST_KEY, trackUrl } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// 47_buyer_key_and_booster_privacy.sql on the screens: a guest order belongs to whoever has its private link, the code
// alone shows only the status, and a booster works in /jobs/ without ever receiving the client's contacts or the total.
const PACK = "e2e00000-0000-4000-8000-000000000012";
const consent = (page: Page) =>
  page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await consent(page);
});
async function guestOrder(name: string, email: string, state: "new" | "paid" = "new") {
  const slug = await psql(`select slug from teams where is_host`);
  const code = (await rpc("create_order", {
    p_team: slug,
    p_game: "aion-2",
    p_name: name,
    p_discord: "hidden#77",
    p_email: email,
    p_items: [{ id: PACK, qty: 1, opts: [] }],
    p_notes: "EU server",
    p_plan: "upfront",
  })) as string;
  if (state === "paid") await psql(`update orders set payment_status = 'paid' where code = ${lit(code)}`);
  return code;
}
async function booster(email: string, name: string) {
  const uid = await ensureUser(email, name);
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', ${lit(name)} from teams where is_host on conflict do nothing`);
  return uid;
}

test("guest: checkout gives a private link; the code alone shows only the status", async ({ page, browser }, info) => {
  await page.goto("./boosting/");
  const f = page.locator("#req-form");
  await f.locator("[name=name]").fill("Gwen Guest");
  await f.locator("[name=discord]").fill("gwen#1");
  await f.locator("[name=message]").fill("Please quote a full gear run");
  await f.getByRole("button", { name: "Send request" }).click();
  await expect(page.locator("#req-msg")).toContainText("Your reference is GH-");
  const code = (await page.locator("#req-msg").innerText()).match(/GH-[A-Z0-9]+/)![0];
  await expect(page.locator("[data-private-link]")).toContainText("Keep your private link");
  const key = await page.evaluate((c) => (JSON.parse(localStorage.getItem("gh_orders")!) as Array<{ code: string; key: string }>).find((x) => x.code === c)!.key, code);
  expect(key).toMatch(/^[A-Za-z0-9_-]{43}$/);
  expect(await psql(`select key_hash = chat_hash(${lit(key)}) from order_keys k join orders o on o.id = k.order_id where o.code = ${lit(code)}`)).toBe("t");

  // the same browser: the whole order, the chat works
  await page.goto(`./track/?code=${code}`);
  await expect(page.locator("[data-chat]")).toBeVisible();
  await expect(page.locator("[data-private-link]")).toBeVisible();
  // somebody who only knows the code
  const other = await browser.newContext({ baseURL: info.project.use.baseURL });
  const op = await other.newPage();
  await mockSupabase(op);
  await consent(op);
  await op.goto(`./track/?code=${code}`);
  const small = op.locator(`[data-limited="${code}"]`);
  await expect(small).toContainText("Is this your order?");
  await expect(small).toContainText("Sign in with the e-mail you ordered with, or contact support.");
  await expect(op.locator("[data-chat], .pay-box, #vault-box, [data-confirm]")).toHaveCount(0);
  await expect(op.locator(".track")).not.toContainText("Gwen");
  // the private link opens it there too, and the key leaves the address bar
  await op.goto("./");
  await op.goto(`./track/?code=${code}#k=${key}`);
  await expect(op.locator("[data-chat]")).toBeVisible();
  await expect(op).toHaveURL(new RegExp(`/track/\\?code=${code}$`));
  await op.reload();
  await expect(op.locator("[data-chat]")).toBeVisible();
  await other.close();
});

test("guest who lost the link: signs in with the same e-mail and adds the order", async ({ page }, info) => {
  const email = `lost-${info.project.name}@e2e.test`;
  const code = await guestOrder("Lost Link", email);
  await signIn(page, email);
  await page.goto(`./track/?code=${code}`);
  await page.getByRole("button", { name: "Add this order to my account" }).click();
  await expect(page.locator("[data-chat]")).toBeVisible();
  expect(await psql(`select client_id = (select id from auth.users where email = ${lit(email)}) from orders where code = ${lit(code)}`)).toBe("t");
});

test("admin gives a guest order to the buyer's account", async ({ page }, info) => {
  const email = `buyer-${info.project.name}@e2e.test`;
  await ensureUser(email, "Buyer");
  const code = await guestOrder(`Attach ${info.project.name}`, "typo@e2e.test");
  const oid = await psql(`select id from orders where code = ${lit(code)}`);
  const ref = "J-" + oid.replace(/-/g, "").slice(0, 6).toUpperCase();
  await signIn(page);
  await page.goto("./dashboard/");
  await page.locator("#dash-q").fill(ref); // the job reference finds it (Discord shows only that)
  const card = page.locator(`article[data-oid="${oid}"]`);
  await expect(card).toContainText(ref);
  await expect(page.locator("article[data-oid]")).toHaveCount(1);
  await card.getByRole("button", { name: "Details" }).click();
  const box = page.locator(`[data-attach="${code}"]`);
  await box.locator("summary").click();
  await box.getByLabel("E-mail of the buyer's account").fill(email);
  await box.getByRole("button", { name: "Add to the buyer's account" }).click();
  await expect(box.getByRole("alert")).toContainText("how you checked");
  await box.getByLabel("How did you check it is theirs?").fill("sent the payment receipt");
  page.once("dialog", (d) => void d.accept());
  await box.getByRole("button", { name: "Add to the buyer's account" }).click();
  await expect.poll(() => psql(`select client_id = (select id from auth.users where email = ${lit(email)}) from orders where id = ${lit(oid)}`)).toBe("t");
  expect(await psql(`select count(*) from order_events where order_id = ${lit(oid)} and kind = 'attached'`)).toBe("1");
});

test("booster: works in /jobs/ with chat, login and history, and never receives contacts, code or total", async ({ page }, info) => {
  const email = `priv-${info.project.name}@e2e.test`;
  const uid = await booster(email, `Priv ${info.project.name}`);
  const code = await guestOrder("Carla Hiddenname", "carla.hidden@e2e.test", "paid");
  const oid = await psql(`select id from orders where code = ${lit(code)}`);
  await rpc("set_order_login", { p_code: code, p_login: "carla.game", p_password: "pw-1", p_extra: null });
  await psql(`update orders set assigned_to = ${lit(uid)}, assigned_name = 'Priv' where id = ${lit(oid)}; update orders set status = 'in_progress' where id = ${lit(oid)}`);
  await rpc("post_order_message", { p_code: code, p_body: "Hello, when do you start?" });

  // everything the browser receives from the database while the booster works
  const seen: string[] = [];
  page.on("response", async (r) => {
    if (/supabase\.co\/rest/.test(r.url())) seen.push(await r.text().catch(() => ""));
  });
  await signIn(page, email);
  await page.goto("./dashboard/"); // old links go to the jobs page
  await expect(page).toHaveURL(/\/jobs\/$/);
  await page.goto("./hub/");
  await expect(page).toHaveURL(/\/jobs\/$/);
  await expect(page.locator("#admin-bar")).toHaveCount(0);

  await page.getByRole("tab", { name: /My jobs/ }).click();
  const job = page.locator("[data-myjob]").first();
  await expect(job).toContainText("Client: Carla");
  await expect(job).toContainText("EU server");
  await job.locator('[data-job-fold="chat"] summary').click();
  await expect(job.locator("[data-job-chat]")).toContainText("Hello, when do you start?");
  await job.locator("[data-job-chat] input").fill("Right now!");
  await job.locator("[data-chat-send]").click();
  await expect(job.locator("[data-job-chat] .msg.me")).toContainText("Right now!");
  await job.locator('[data-job-fold="history"] summary').click();
  await expect(job.locator('[data-job-fold="history"] li').first()).toContainText("yours");
  await job.locator("[data-vault-open]").click();
  await expect(job.locator("[data-vault-out]")).toContainText("carla.game");
  await page.getByRole("tab", { name: "My earnings" }).click();
  await expect(page.locator("[data-waiting]")).toBeVisible();
  await expect(page.locator("[data-ready]")).toBeVisible();
  await expect(page.locator("[data-paid]")).toBeVisible();

  const all = seen.join("\n");
  expect(all).toContain("Carla");
  for (const secret of ["Hiddenname", "carla.hidden@e2e.test", "hidden#77", code, TEST_KEY]) expect(all).not.toContain(secret);
  // the code alone, for the booster: the small view, no Confirm
  await page.goto(`./track/?code=${code}`);
  await expect(page.locator(`[data-limited="${code}"]`)).toBeVisible();
  await expect(page.locator("[data-confirm]")).toHaveCount(0);
  await page.goto("./");
  await page.goto(trackUrl(code)); // even with the client's link
  await expect(page.locator(`[data-limited="${code}"]`)).toBeVisible();
});

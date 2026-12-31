import { expect, test, type Page } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";

// Step 7: cart drawer, 3-step checkout, discount, order text, tracking, order chat and the login vault, against the
// real SQL (create_order prices the order in the database; the browser total is only a preview).
const RAID = "e2e00000-0000-4000-8000-000000000011";
const PACK = "e2e00000-0000-4000-8000-000000000012";

test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  // the cookie bar sits over the cart bar on phones until it is answered (same as the old site)
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});
const fillDetails = async (page: Page) => {
  await page.locator("#order-form [name=name]").fill("Gina Test");
  await page.locator("#order-form [name=discord]").fill("gina#1");
};
const orderRow = async (code: string) =>
  JSON.parse(
    await psql(
      `select row_to_json(o) from (select code, total, subtotal, discount_code, discount_percent, customer_name, payment_plan, items from orders where code = ${lit(code)}) o`,
    ),
  ) as {
    total: number;
    subtotal: number;
    discount_code: string | null;
    discount_percent: number | null;
    customer_name: string;
    payment_plan: string;
    items: Array<{ title: string; qty: number; price: number }>;
  };

test("cart drawer: add, change, checkout per game", async ({ page }) => {
  await page.goto("./game/aion-2/");
  const card = page.locator(`.svc[data-id="${PACK}"]`).first();
  await card.locator("[data-cart=add]").click();
  await page.locator(".hdr-cart").click();
  const drawer = page.locator(".k-drawer");
  await expect(drawer).toContainText("Your cart");
  await expect(drawer.locator(`[data-sid="${PACK}"]`)).toContainText("E2E Gear Pack");
  await drawer.locator(`[data-sid="${PACK}"] [data-cd=inc]`).click();
  await expect(drawer.locator(`[data-sid="${PACK}"] .qty span`)).toHaveText("2");
  await expect(drawer.locator(`[data-sid="${PACK}"] [data-cd=inc]`)).toBeFocused();
  await expect(drawer.locator(".cd-foot")).toContainText("$40");
  await drawer.locator("[data-checkout=aion-2]").click();
  await expect(page.locator("#order-form h3")).toHaveText("Checkout · AION 2");
});

test("checkout: step 1 needs details, discount applies, the database prices the order", async ({ page }) => {
  await page.goto(`./service/${RAID}/`);
  await expect(page.locator("h1")).toContainText("E2E Raid Carry");
  await page.locator("aside.build [data-act=svc-buy]").click();
  const form = page.locator("#order-form");
  await expect(form.locator('[data-panel="1"] .o-total')).toContainText("$50");
  await form.locator("[data-step-go='2']").click();
  await expect(form.locator('[data-panel="2"]')).toBeHidden(); // name is required
  await fillDetails(page);
  const before = await psql("select count(*) from orders");
  await form.locator("[data-step-go='2']").click();
  await expect(form.locator('[data-panel="2"]')).toBeVisible();
  await page.waitForTimeout(500);
  expect(await psql("select count(*) from orders")).toBe(before); // "Continue" must not send the order
  await expect(form.locator("[data-pay-first]")).toBeFocused();
  await expect(form.locator("[data-pay-first]")).toContainText("Payment comes first");
  await expect(form.locator("[name=plan][type=radio]")).toHaveCount(0); // no "pay after" choice any more
  await form.locator("[name=discount]").fill("nope");
  await form.locator("[data-act=apply-discount]").click();
  await expect(form.locator("#disc-msg")).not.toBeEmpty();
  await form.locator("[name=discount]").fill("save10");
  await form.locator("[data-act=apply-discount]").click();
  await expect(form).toContainText("Code SAVE10 applied: 10% off");
  await expect(form.locator('[data-panel="2"] .o-total')).toContainText("$45");
  await form.locator("[type=submit]").click();
  const code = (await page.locator(".big-code").textContent())!.trim();
  expect(code).toMatch(/^GH-[0-9A-F]{8}$/);
  await expect(page.locator(".big-code")).toBeFocused();
  await expect(page.locator(".order.done")).toContainText("You don't need to send us anything");
  await expect(page.locator("#order-text, [data-copy]")).toHaveCount(0); // no message to copy into Discord any more
  await expect(page.locator(".order.done").getByRole("link", { name: "Track this order" })).toHaveAttribute("href", new RegExp(`/track/\\?code=${code}`));
  const o = await orderRow(code);
  expect(+o.subtotal).toBe(50);
  expect(+o.total).toBe(45);
  expect(o.discount_percent).toBe(10);
  expect(o.payment_plan).toBe("upfront");
  expect(o.customer_name).toBe("Gina Test");
  await expect(page.locator(".hdr-cart")).not.toHaveClass(/has/); // this game's cart is emptied
  await expect(page.locator("#acct-new")).toBeVisible(); // guests are offered an account
});

test("piloted order: the vault form saves the login without showing it again", async ({ page }) => {
  await page.goto(`./service/${RAID}/`);
  await page
    .locator("aside.build")
    .getByRole("radio", { name: /Piloted/ })
    .check();
  await expect(page.locator("aside.build")).toContainText("$60");
  await page.locator("aside.build [data-act=svc-buy]").click();
  await fillDetails(page);
  await page.locator("[data-step-go='2']").click();
  await page.locator("#order-form [type=submit]").click();
  const code = (await page.locator(".big-code").textContent())!.trim();
  expect(+(await orderRow(code)).total).toBe(60);
  const vault = page.locator(".vault");
  await expect(vault).toContainText("Account login for piloted orders");
  await vault.locator("[name=login]").fill("gina@example.com");
  await vault.locator("[name=password]").fill("s3cret-Pass");
  await vault.locator("[type=submit]").click();
  await expect(vault.locator(".ok")).toContainText("Saved:");
  await expect(vault.locator(".ok")).toContainText("not opened yet");
  await expect(page.locator("body")).not.toContainText("s3cret-Pass");
  expect(await page.evaluate(() => JSON.stringify(localStorage) + JSON.stringify(sessionStorage))).not.toContain(
    "s3cret",
  );
  const n = await psql(
    `select count(*) from order_logins l join orders o on o.id = l.order_id where o.code = ${lit(code)} and l.deleted_at is null`,
  );
  expect(n).toBe("1");
});

test("track page: finds an order, chat works, old links and pay notes", async ({ page }) => {
  await page.goto("./game/aion-2/");
  await page.locator(`.svc[data-id="${PACK}"] [data-cart=add]`).first().click();
  await page.locator(".cart-bar [data-act=order]").click();
  await fillDetails(page);
  await page.locator("[data-step-go='2']").click();
  await page.locator("#order-form [type=submit]").click();
  const code = (await page.locator(".big-code").textContent())!.trim();
  await page.getByRole("link", { name: "Track this order" }).click();
  await expect(page).toHaveURL(new RegExp(`/track/\\?code=${code}$`));
  const card = page.locator(".order-card");
  await expect(card.locator(".code")).toHaveText(code);
  await expect(card.locator(".badge.s-pending")).toHaveText("Pending");
  await expect(card.locator(".o-list")).toContainText("E2E Gear Pack ×1");
  await expect(card.locator(".oc-foot")).toContainText("$20");
  await expect(page.locator(".saved")).toContainText(code);
  // order chat
  await card.locator(".chat-form input").fill("Hello team");
  await card.locator("[data-chat-send]").click();
  await expect(card.locator(".chat-log .msg.me")).toContainText("Hello team");
  expect(
    await psql(`select count(*) from order_messages m join orders o on o.id = m.order_id where o.code = ${lit(code)}`),
  ).toBe("1");
  // the old PayPal return link
  await page.goto(`./#/track/${code}/paid`);
  await expect(page).toHaveURL(new RegExp(`/track/\\?code=${code}$`));
  await expect(page.getByText("Payment received. Thank you!")).toBeVisible();
  // unknown code
  await page.locator("#track-form input").fill("GH-00000000");
  await page.locator("#track-form button").click();
  await expect(page.locator(".track > p.err")).toHaveText(
    "We couldn’t find that order number. Check it and try again.",
  );
});

test("my orders asks visitors to sign in", async ({ page }) => {
  await page.goto("./account/");
  await expect(page).toHaveURL(/\/login\/\?next=%2Faccount%2F$/); // RoleGate: signed out goes to the sign-in page
  await expect(page.locator("form input[type=password]").first()).toBeVisible();
});

test("guest creates an account after the order; signed-in orders show in My orders", async ({ page }, info) => {
  const email = `gina.${info.project.name}.${Date.now()}@example.com`;
  await page.goto("./game/aion-2/");
  await page.locator(`.svc[data-id="${PACK}"] [data-cart=add]`).first().click();
  await page.locator(".cart-bar [data-act=order]").click();
  await fillDetails(page);
  await page.locator("#order-form [name=email]").fill(email);
  await page.locator("[data-step-go='2']").click();
  await page.locator("#order-form [type=submit]").click();
  const guestCode = (await page.locator(".big-code").textContent())!.trim();
  const acct = page.locator("#acct-new");
  await expect(acct.locator("[name=email]")).toHaveValue(email);
  await acct.locator("[name=password]").fill("long-enough-pw");
  await acct.locator("[type=submit]").click();
  await expect(page.locator(".co-acct .ok")).toContainText("Account created");
  await page.locator(".co-acct .ok a").click();
  await expect(page).toHaveURL(/\/account\/$/);
  // claim_order works since 18_lockdown.sql: creating the account added the guest order, so adding it again is refused
  await expect(page.locator(".order-card .code")).toHaveText(guestCode);
  await page.locator("#claim-form input").fill(guestCode);
  await page.locator("#claim-form button").click();
  await expect(page.getByText("That order is not available to claim")).toBeVisible();
  // a signed-in checkout fills in the e-mail, doesn't offer an account again, and the order shows in My orders
  await page.goto("./game/aion-2/");
  await page.locator(`.svc[data-id="${PACK}"] [data-cart=add]`).first().click();
  await page.locator(".cart-bar [data-act=order]").click();
  await expect(page.locator("#order-form [name=email]")).toHaveValue(email);
  await fillDetails(page);
  await page.locator("[data-step-go='2']").click();
  await page.locator("#order-form [type=submit]").click();
  const code = (await page.locator(".big-code").textContent())!.trim();
  await expect(page.locator("#acct-new")).toHaveCount(0);
  await page.goto("./account/");
  await expect(page.locator(".order-card .code")).toHaveText([code, guestCode]);
  await expect(page.locator(".a-kpis .kpi").first()).toContainText("2");
});

// 21_no_zero_orders.sql: a service without a fixed price is not added to the cart; "Ask for a price" opens the chat with
// the service named. The database refuses a customer order for it.
const QUOTE = "e2e00000-0000-4000-8000-000000000013";
test("no fixed price: Ask for a price opens the chat, the database refuses a $0 order", async ({ page }) => {
  await page.goto("./game/aion-2/");
  const card = page.locator(`article.svc[data-id="${QUOTE}"]`);
  await expect(card.locator("[data-act=ask-price]")).toBeVisible();
  await expect(card.locator("[data-cart=add]")).toHaveCount(0);
  await card.locator("[data-act=ask-price]").click();
  await expect(page.locator("#cp-text")).toHaveValue(/price for E2E Custom Quote/);
  const err = await psql(
    `select public.create_order('gamers-house', 'aion-2', 'X', 'x#1', null, '[{"id":"${QUOTE}","qty":1}]', null, null)`,
  ).then(
    () => "worked",
    (e: Error) => e.message,
  );
  expect(err).toMatch(/no fixed price/);
});

// 41: the legal pages are hidden drafts until the owner presses Show; then the footer and the checkout link them
test("legal pages: hidden drafts, then linked from the footer and the checkout once shown", async ({ page }) => {
  const slugs = `('terms', 'refund', 'privacy')`;
  const openStep2 = async () => {
    await page.goto(`./service/${RAID}/`);
    await page.locator("aside.build [data-act=svc-buy]").click();
    await fillDetails(page);
    await page.locator("#order-form [data-step-go='2']").click();
    await expect(page.locator('#order-form [data-panel="2"]')).toBeVisible();
  };
  await psql(`update items set visible = false where kind = 'page' and data->>'slug' in ${slugs}`);
  await openStep2();
  await expect(page.locator("[data-agree]")).toHaveCount(0);
  await page.keyboard.press("Escape");
  await expect(page.locator("#footer")).not.toContainText("coming soon");
  try {
    await psql(`update items set visible = true where kind = 'page' and data->>'slug' in ${slugs}`);
    await openStep2();
    const agree = page.locator("[data-agree]");
    await expect(agree).toContainText("By paying you agree to the Terms of Service and the Refund Policy");
    await expect(agree.getByRole("link", { name: "Refund Policy" })).toHaveAttribute("href", /\/page\/refund\/$/);
    await page.keyboard.press("Escape");
    await expect(page.locator("#footer").getByRole("link", { name: "Privacy Policy" })).toBeVisible();
    await page.goto("./page/terms/");
    await expect(page.getByRole("heading", { name: "Terms of Service" })).toBeVisible();
    await expect(page.locator("article")).toContainText("confirms itself 4 days after we checked the proof");
    await expect(page.locator("article")).toContainText("[COMPANY LEGAL NAME]");
  } finally {
    await psql(`update items set visible = false where kind = 'page' and data->>'slug' in ${slugs}`);
  }
});

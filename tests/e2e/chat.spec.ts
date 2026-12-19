import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql, rpc } from "./support/mock-supabase";

// Step 8: the floating support chat, against the real SQL (14_support_chat + 15_chat_menu_bot: free menu bot).
const OWNER = { role: "authenticated" as const, sub: "00000000-0000-0000-0000-00000000000a", email: "mostafa_hussien350@yahoo.com" };

test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
const threadOf = async (page: import("@playwright/test").Page) =>
  (JSON.parse((await page.evaluate(() => localStorage.getItem("gh_chat"))) || "null") as { thread: string } | null)?.thread;

test("guest chat: start, menu bot, human, team reply, end and a reply after the end", async ({ page }) => {
  await page.goto("./");
  const fab = page.locator("#chat-fab");
  await fab.click();
  const panel = page.locator("#chat-panel");
  await expect(panel).toBeVisible();
  await expect(fab).toBeHidden(); // body.chat-open hides the button, as before
  await expect(panel.locator("#cp-sub")).toHaveText("Assistant · instant answers, or a human");
  // the panel opens on the help-desk home screen; "Messages" holds the conversation
  await panel.locator(".hd-tabs").getByRole("button", { name: "Messages" }).click();

  await panel.locator("#cp-name").fill("Chad Guest");
  await panel.locator("[name=email]").fill(`chad-${test.info().project.name}@example.com`);
  await panel.locator("#cp-text").fill("hello");
  await panel.getByRole("button", { name: "Start chat" }).click();
  await expect(panel.locator(".cp-msg.me")).toContainText("hello");
  // the menu bot answers from the database with numbered choices
  await expect(panel.locator(".cp-msg.bot .cp-tag").first()).toHaveText("Bot");
  await expect(panel.locator(".cp-choice").first()).toBeVisible();
  const thread = await threadOf(page);
  expect(thread).toBeTruthy();

  // Talk to a human
  await panel.locator("[data-chat=human]").click();
  await expect(panel.locator("#cp-sub")).toContainText("An admin has been notified");
  await expect(panel.locator("[data-chat=human]")).toBeDisabled();

  // a team member answers from the inbox
  await rpc("chat_staff_post", { p_thread: thread, p_body: "Hi Chad, Mostafa here.", p_internal: false, p_meta: {} }, OWNER);
  await expect(panel.locator(".cp-msg.staff")).toContainText("Hi Chad, Mostafa here.", { timeout: 10_000 });
  await expect(panel.locator("#cp-sub")).toContainText("Chatting with");

  // Enter sends, Shift+Enter would make a new line
  await panel.locator("#cp-text").fill("thanks");
  await panel.locator("#cp-text").press("Enter");
  await expect(panel.locator(".cp-msg.me").last()).toContainText("thanks");
  await expect(panel.locator("#cp-text")).toHaveValue("");

  // End chat → rating → thanks
  await panel.locator("[data-chat=end]").click();
  await panel.locator("#cp-rate label").nth(4).click();
  await panel.locator("#cp-rate").getByRole("button", { name: "Send" }).click();
  await expect(panel.locator(".cp-sys", { hasText: "Thanks for your feedback!" })).toBeVisible();
  await expect(panel.locator("#cp-sub")).toHaveText("Chat ended");
  expect(await psql(`select status || ',' || rating from chat_threads where id = ${lit(thread!)}`)).toBe("resolved,5");

  // george's report: "Chat ended" stayed after an admin replied. A reply after the end re-opens the chat for the client.
  await rpc("chat_staff_post", { p_thread: thread, p_body: "One more thing.", p_internal: false, p_meta: {} }, OWNER);
  await expect(panel.locator(".cp-msg.staff").last()).toContainText("One more thing.", { timeout: 10_000 });
  await expect(panel.locator("#cp-sub")).toContainText("Chatting with");

  // the conversation survives a reload (gh_chat)
  await page.reload();
  await page.locator("#chat-fab").click();
  await expect(page.locator("#chat-panel .cp-msg.staff").last()).toContainText("One more thing.");
  await expect(page.locator("#cp-text")).toBeFocused(); // Escape closes only while focus is in the panel, as before
  await page.keyboard.press("Escape");
  await expect(page.locator("#chat-panel")).toBeHidden();
  await expect(page.locator("#chat-fab")).toBeFocused();
});

test("unread replies show on the closed button", async ({ page }) => {
  test.setTimeout(70_000);
  await page.goto("./");
  await page.locator("#chat-fab").click();
  const panel = page.locator("#chat-panel");
  await panel.locator(".hd-tabs").getByRole("button", { name: "Messages" }).click();
  await panel.locator("#cp-name").fill("Una Read");
  await panel.locator("[name=email]").fill(`una-${test.info().project.name}@example.com`);
  await panel.locator("#cp-text").fill("is anyone there");
  await panel.getByRole("button", { name: "Start chat" }).click();
  await expect(panel.locator(".cp-msg.me")).toBeVisible();
  const thread = await threadOf(page);
  await panel.locator("[data-chat=human]").click();
  await expect(panel.locator("#cp-sub")).toContainText("An admin has been notified");
  await panel.locator("[data-chat=close]").click();
  await rpc("chat_staff_post", { p_thread: thread, p_body: "Yes, we are here.", p_internal: false, p_meta: {} }, OWNER);
  // closed: the chat checks every 30 s, so wait up to 35 s for the dot
  await expect(page.locator("#chat-fab .chat-dot")).toHaveText("1", { timeout: 35_000 });
  await page.locator("#chat-fab").click();
  await expect(page.locator("#chat-fab .chat-dot")).toHaveCount(0);
  await expect(panel.locator(".cp-msg.staff")).toContainText("Yes, we are here.");
});


import { expect, test } from "@playwright/test";
import { lit, mockSupabase, psql } from "./support/mock-supabase";
import { signIn } from "./support/auth";

// Step 9e: the support inbox and its other tabs, signed in as the owner, against the real SQL.
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() => localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })));
});
async function thread(name: string) {
  const id = (await psql(`insert into chat_threads(guest_name, guest_email, token_hash, status, waiting_since, unread_staff, game) values (${lit(name)}, 'g@example.com', 'x', 'waiting', now(), 1, 'aion-2') returning id`)).split("\n")[0]!.trim();
  await psql(`insert into chat_messages(thread_id, role, author_name, body) values (${lit(id)}, 'client', ${lit(name)}, 'I need help with my order please')`);
  return id;
}

test("signed out: gate", async ({ page }) => {
  await page.goto("./support/");
  await expect(page).toHaveURL(/\/login\/\?next=%2Fsupport%2F$/); // RoleGate: signed out goes to the sign-in page
  await expect(page.locator("form input[type=password]").first()).toBeVisible();
});

test("inbox: open a waiting chat, take over, reply, note, canned, resolve", async ({ page }, info) => {
  const name = `Cli ${info.project.name} ${Date.now() % 10000}`;
  const id = await thread(name);
  await signIn(page);
  await page.goto("./support/");
  await expect(page.getByRole("heading", { name: "Support" })).toBeVisible();
  await page.getByRole("button", { name: "Waiting", exact: true }).click();
  await page.getByRole("link", { name: new RegExp(name) }).click();
  await expect(page.getByRole("heading", { name })).toBeVisible();
  await expect(page.locator(".cp-msg.me")).toContainText("I need help");

  await page.getByRole("button", { name: "Take over" }).click();
  await expect.poll(() => psql(`select status from chat_threads where id=${lit(id)}`)).toBe("assigned");
  await page.locator("#ib-text").fill("Hello from staff");
  await page.getByRole("button", { name: "Send", exact: true }).click();
  await expect(page.locator(".cp-msg.staff")).toContainText("Hello from staff");

  await page.getByLabel("Internal note").check();
  await page.locator("#ib-text").fill("secret note");
  await page.getByRole("button", { name: "Add note" }).click();
  await expect(page.locator(".cp-msg.note")).toContainText("secret note");
  expect(await psql(`select count(*) from chat_messages where thread_id=${lit(id)} and role='internal_note'`)).toBe("1");

  await page.getByRole("button", { name: "Resolve", exact: true }).click();
  await expect.poll(() => psql(`select status from chat_threads where id=${lit(id)}`)).toBe("resolved");
});

test("canned replies and knowledge base: add and delete", async ({ page }, info) => {
  const t = `Canned ${info.project.name} ${Date.now() % 10000}`;
  await signIn(page);
  await page.goto("./support/?tab=canned");
  const add = page.locator(".sup-can-f[data-can='']");
  await add.getByLabel("Title").fill(t);
  await add.getByLabel("Text").fill("Thanks for waiting");
  await add.getByRole("button", { name: "Add" }).click();
  await expect.poll(() => psql(`select count(*) from chat_canned where title=${lit(t)}`)).toBe("1");
  const form = page.locator(".sup-can-f", { has: page.locator(`input[value="${t}"]`) });
  page.once("dialog", (d) => void d.accept());
  await form.getByRole("button", { name: "Delete" }).click();
  await expect.poll(() => psql(`select count(*) from chat_canned where title=${lit(t)}`)).toBe("0");

  const q = `Kb ${info.project.name} ${Date.now() % 10000}?`;
  await page.goto("./support/?tab=kb");
  const kb = page.locator(".sup-kb-f[data-kb='']");
  await kb.getByLabel("Question").fill(q);
  await kb.getByLabel("Answer").fill("Yes.");
  await kb.getByRole("button", { name: "Add" }).click();
  await expect.poll(() => psql(`select count(*) from chat_kb where question=${lit(q)}`)).toBe("1");
  await psql(`delete from chat_kb where question=${lit(q)}`);
});

test("agent settings save, transcripts export", async ({ page }) => {
  await signIn(page);
  await page.goto("./support/?tab=agent");
  await expect(page.getByRole("button", { name: "Save assistant" })).toBeVisible();
  await page.locator("#sup-agent [name=agent_name]").fill("Gamer Helper");
  await page.getByRole("button", { name: "Save agent settings" }).click();
  await expect.poll(() => psql(`select agent_name from chat_settings where id=1`)).toBe("Gamer Helper");
  await page.goto("./support/?tab=data");
  const [dl] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: "Download CSV" }).click()]);
  expect(dl.suggestedFilename()).toMatch(/^chats-.*\.csv$/);
});

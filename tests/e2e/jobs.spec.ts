import { expect, test, type Page } from "@playwright/test";
import { ensureUser, lit, mockSupabase, psql, rpc } from "./support/mock-supabase";
import { OWNER_EMAIL, signIn } from "./support/auth";

// Phase 3 (27_job_board.sql): the booster job board, applying, the admin accepting in the order details, release
// requests, and the job settings. Against the real SQL and row rules.
const PACK = "e2e00000-0000-4000-8000-000000000012";
test.beforeEach(async ({ page }) => {
  await mockSupabase(page);
  await page.addInitScript(() =>
    localStorage.setItem("gh_cookies", JSON.stringify({ choice: "essential", at: Date.now() })),
  );
});
async function paidOrder(name: string) {
  const slug = await psql(`select slug from teams where is_host`);
  const code = (await rpc("create_order", {
    p_team: slug,
    p_game: "aion-2",
    p_name: name,
    p_discord: "secret#1",
    p_email: "secret@e2e.test",
    p_items: [{ id: PACK, qty: 2, opts: [] }],
    p_notes: "call me on 555-0100",
    p_plan: "upfront",
  })) as string;
  await psql(`update orders set payment_status = 'paid' where code = ${lit(code)}`);
  const ref = await psql(
    `select 'J-' || upper(left(replace(id::text, '-', ''), 6)) from orders where code = ${lit(code)}`,
  );
  return { code, ref };
}
async function booster(email: string, name: string, games: string[]) {
  const uid = await ensureUser(email, name);
  await psql(`insert into team_members(team_id, user_id, role, display_name) select id, ${lit(uid)}, 'booster', ${lit(name)} from teams where is_host on conflict do nothing;
    insert into booster_profiles(user_id, slug, display_name, games) values (${lit(uid)}, ${lit(name.toLowerCase().replace(/[^a-z0-9]+/g, "-"))}, ${lit(name)}, ${lit(`{${games.map((g) => `"${g}"`).join(",")}}`)}::text[])
      on conflict (user_id) do update set games = excluded.games`);
  return uid;
}
const owner = async () => ({
  role: "authenticated" as const,
  sub: await psql(`select id from auth.users where email = ${lit(OWNER_EMAIL)}`),
  email: OWNER_EMAIL,
});
const jobCard = (page: Page, ref: string) => page.locator(`[data-job="${ref}"]`);

test("booster: the board hides the customer, apply, accepted job with the first name only, start, ask to release", async ({
  page,
}, info) => {
  const email = `jobs-${info.project.name}@e2e.test`;
  const uid = await booster(email, `Job Booster ${info.project.name}`, ["Aion 2"]);
  const name = `Hidden Client ${info.project.name} ${Date.now() % 100000}`;
  const { code, ref } = await paidOrder(name);
  await signIn(page, email);
  await page.goto("./jobs/");
  await expect(page.getByRole("heading", { name: "Jobs", level: 1 })).toBeVisible();
  const card = jobCard(page, ref);
  await expect(card).toBeVisible();
  await expect(card).toContainText("E2E Gear Pack");
  await expect(card).toContainText("You receive");
  // the board never shows who ordered, how to reach them, their notes or the order code
  const text = (await page.locator(".jobs").innerText()).toLowerCase();
  for (const secret of [name.toLowerCase(), "secret#1", "secret@e2e.test", "555-0100", code.toLowerCase()])
    expect(text).not.toContain(secret);

  await card.locator("textarea").fill("I can start tonight");
  await card.getByRole("button", { name: "Apply" }).click();
  await expect(card.getByText("You applied")).toBeVisible();
  expect(
    await psql(
      `select a.status || ',' || a.note from order_applications a join orders o on o.id = a.order_id where o.code = ${lit(code)} and a.booster_id = ${lit(uid)}`,
    ),
  ).toBe("applied,I can start tonight");
  expect(await psql(`select stage from orders where code = ${lit(code)}`)).toBe("applied");

  // an admin accepts (here straight through the database function, as the owner)
  const app = await psql(
    `select a.id from order_applications a join orders o on o.id = a.order_id where o.code = ${lit(code)} and a.booster_id = ${lit(uid)}`,
  );
  await rpc("accept_application", { p_application: app }, await owner());
  await page.reload();
  await page.getByRole("tab", { name: /My applications/ }).click();
  await expect(page.locator("[data-app-status]").first()).toHaveAttribute("data-app-status", "accepted");
  await page.getByRole("tab", { name: /My jobs/ }).click();
  const mine = page.locator(`[data-myjob="${ref}"]`);
  // 47: the job is theirs now: the first name and the notes, never the contacts or the order code
  await expect(mine).toContainText("Client: Hidden");
  await expect(mine).toContainText("555-0100");
  const own = (await page.locator(".jobs").innerText()).toLowerCase();
  for (const secret of [name.toLowerCase(), "secret#1", "secret@e2e.test", code.toLowerCase()]) expect(own).not.toContain(secret);
  // 51 (changed on purpose): an accepted job runs at once, there is no Start step
  await expect(mine.getByRole("button", { name: "Start work" })).toHaveCount(0);
  expect(await psql(`select status from orders where code = ${lit(code)}`)).toBe("in_progress");
  // Pause with a reason: the admins get an alert; Continue work ends it
  page.once("dialog", (d) => void d.accept("the client is offline"));
  await mine.getByRole("button", { name: "Pause" }).click();
  await expect(mine.locator("[data-hold=paused]")).toHaveText("Paused");
  await expect(mine.getByRole("status")).toContainText("the client is offline");
  expect(
    await psql(`select count(*) > 0 from notifications n join orders o on o.id = n.order_id where o.code = ${lit(code)} and n.kind = 'job_hold' and n.body like '%the client is offline%'`),
  ).toBe("t");
  await mine.getByRole("button", { name: "Continue work" }).click();
  await expect(mine.locator("[data-stage=in_progress]")).toBeVisible();
  await expect(mine.getByRole("button", { name: "Release job" })).toHaveCount(0);
  page.once("dialog", (d) => void d.accept("family emergency"));
  await mine.getByRole("button", { name: "Ask to release" }).click();
  await expect(mine.getByRole("status")).toContainText("You asked to give this job back");
  expect(
    await psql(
      `select r.status || ',' || r.reason from order_release_requests r join orders o on o.id = r.order_id where o.code = ${lit(code)}`,
    ),
  ).toBe("pending,family emergency");
  expect(await psql(`select status from orders where code = ${lit(code)}`)).toBe("in_progress");
});

test("booster without games: told to add them", async ({ page }, info) => {
  const email = `jobs-nogames-${info.project.name}@e2e.test`;
  await booster(email, `No Games ${info.project.name}`, []);
  await signIn(page, email);
  await page.goto("./jobs/");
  await expect(page.getByText("Add your games first")).toBeVisible();
  await expect(page.getByRole("link", { name: "Add my games" })).toHaveAttribute("href", /\/me\/profile\/$/);
});

test("admin: applicants in the order details, accept one, approve a release", async ({ page }, info) => {
  const u1 = await booster(`jobs-a-${info.project.name}@e2e.test`, `Appl One ${info.project.name}`, ["aion-2"]);
  const u2 = await booster(`jobs-b-${info.project.name}@e2e.test`, `Appl Two ${info.project.name}`, ["aion-2"]);
  const { code } = await paidOrder(`Admin Pick ${info.project.name} ${Date.now() % 100000}`);
  const oid = await psql(`select id from orders where code = ${lit(code)}`);
  for (const u of [u1, u2])
    await rpc("apply_for_job", { p_order: oid }, { role: "authenticated", sub: u, email: "x@e2e.test" });
  await signIn(page);
  await page.goto("./dashboard/");
  await page.locator("#dash-stage").selectOption("applied");
  const card = page.locator(`article[data-oid]`, { hasText: code }).first();
  await expect(card.getByRole("button", { name: "2 applicants" })).toBeVisible();
  await card.getByRole("button", { name: "2 applicants" }).click();
  const dlg = page.getByRole("dialog", { name: `Order ${code}` });
  await expect(dlg.getByText(`Appl One ${info.project.name}`).first()).toBeVisible();
  await dlg.getByRole("button", { name: `Accept Appl One ${info.project.name}` }).click();
  await expect.poll(() => psql(`select assigned_to::text from orders where code = ${lit(code)}`)).toBe(u1);
  expect(
    await psql(`select string_agg(status, ',' order by status) from order_applications where order_id = ${lit(oid)}`),
  ).toBe("accepted,declined");

  // the booster starts and asks to be released; the admin approves in the details
  await rpc("start_job", { p_order: oid }, { role: "authenticated", sub: u1, email: "x@e2e.test" });
  await rpc(
    "request_release",
    { p_order: oid, p_reason: "cannot finish" },
    { role: "authenticated", sub: u1, email: "x@e2e.test" },
  );
  await page.locator("#dash-stage").selectOption("");
  await page.getByRole("button", { name: "Refresh" }).click();
  const card2 = page.locator(`article[data-oid]`, { hasText: code }).first();
  await card2.getByRole("button", { name: "Release request" }).click();
  const dlg2 = page.getByRole("dialog", { name: `Order ${code}` });
  await expect(dlg2.getByText("cannot finish").first()).toBeVisible(); // also in the order history
  // first the confirm, then the optional note
  const answers = [undefined, "ok"];
  page.on("dialog", (d) => void d.accept(answers.shift()));
  await dlg2.getByRole("button", { name: "Approve release" }).click();
  await expect
    .poll(() =>
      psql(
        `select status || ',' || coalesce(assigned_to::text, '-') || ',' || stage from orders where code = ${lit(code)}`,
      ),
    )
    .toBe("pending,-,open");
});

test("settings: assignment mode and job limit (Settings permission)", async ({ page }) => {
  await signIn(page);
  await page.goto("./roles/?tab=jobs");
  const form = page.locator("form.job-settings");
  await expect(form).toBeVisible();
  await form.locator("input[value=first_come]").check();
  await form.locator("input[name=max]").fill("4");
  await form.getByRole("button", { name: "Save" }).click();
  await expect
    .poll(() => psql(`select assignment_mode || ',' || max_active_jobs from job_settings`))
    .toBe("first_come,4");
  await form.locator("input[value=apply]").check();
  await form.locator("input[name=max]").fill("3");
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => psql(`select assignment_mode || ',' || max_active_jobs from job_settings`)).toBe("apply,3");
});

test("a signed-in customer sees why the Jobs page is closed, not a blank page", async ({ page }, info) => {
  const email = `plain-${info.project.name}@e2e.test`;
  await ensureUser(email, "Plain Customer");
  // signIn() waits for the staff bar, which a customer never gets: sign in by hand
  await page.goto("./login/");
  const f = page.locator("form").filter({ has: page.locator("[name=password]") }).first();
  await f.locator("[name=email]").fill(email);
  await f.locator("[name=password]").fill("any-password");
  await f.locator("[type=submit]").click();
  await expect(f).toBeHidden({ timeout: 15_000 });
  await page.goto("./jobs/");
  await expect(page.getByText("The job board is for approved boosters.")).toBeVisible();
});

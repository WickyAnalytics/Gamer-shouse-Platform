# Gamers House: project handoff for Claude Code

> **The platform owns the catalog, pricing, customer relationships, orders, payments, and financial operations. Boosters
> only execute assigned platform orders. Boosters cannot create services, listings, or prices.**

**Phase 13 (2026-12-19): launch check, in progress.** The owner tests the live journey with `LAUNCH_CHECK.md`; problems found are fixed afterwards. Checked from outside first: 18 public pages answer 200; `captcha`, `payments`, `discord` functions answer; **the `support` function (AI chat) is not deployed on live** (the menu bot does not need it); live payment settings: PayPal off, crypto off, by hand on; anti-spam check on.

**Phase 12 (2026-12-19): LIVE** (merged as c8879e5; GitHub run green including the SQL tests; live = 01–37). Safety net (owner's choice): the published build (CI, or `STRICT_BUILD=1`) retries a failed database read 3 times and then fails instead of publishing starter content; GitHub runs `test:sql:lite` before each deploy (T-22); `docs/SETUP.md` rewritten and `supabase/APPLIED.md` added (T-23, `docs/PROJECT_AUDIT.md` not updated). `37_discord_start_mode.sql` restores 28's Discord Start rule that 35 removed: the owner ran it (not checkable from outside).

**Phase 11 (2026-12-19): LIVE** (owner ran `36_spam_limits.sql`; merged as 98b41fd; live = 01–36). Spam protection (owner's choice). SEC-10: one customer (account, else network address) may place 5 orders a minute and 30 an hour; staff, chat-created orders and imports are exempt; the 30-a-minute team cap stays. SEC-9: an unpaid order holds its coupon use for 24 hours (owner's choice), a cancelled one gives it back at once, paying later counts it again (a code can rarely go slightly over its limit). Only orders placed after 36 are tracked. Still open: unpaid orders keep their run seats until cancelled.

**Phase 10 (2026-12-19): LIVE** (owner reported running `35_discord_privacy.sql`, not checkable from outside; merged as 5fcc14e; live = 01–35). Discord privacy (owner's choice). SEC-16: order posts no longer show the customer's name, Discord, e-mail or notes; a relayed client chat message is signed "Client" (the message text is still relayed). BUG-13: Discord Start keeps an already assigned booster; an unassigned order follows the assignment mode again (37). No Edge Function change. **Correction:** 28 had already been run on live (2026-12-18), so 35 removed its "apply mode" refusal by mistake; `37_discord_start_mode.sql` brings it back (the owner ran 37). Messages already in Discord keep their old text until the bot next edits them.

**Phase 9 (2026-12-19): LIVE** (owner ran `34_privacy.sql`; merged as f874f07; live = 01–34). Privacy and bug fixes (owner's choice). SEC-15 + SEC-17: a plain booster's Team hub now lists only their own orders (assigned, or with their share) and only their own share rows; leaders, admins and permission holders are unchanged. Owner decision: **boosters can no longer add themselves to other orders** (`join_order` refuses; an admin adds helpers in the split window), because joining opened the customer's details. Also fixed: the game page footer covered the **Order** bar on short pages (BUG-5), outdated browser tests (BUG-10, 11, 12). BUG-14 did not reproduce (test added). Discord is not touched (SEC-16 and BUG-13 stay open).

**Phase 8 (2026-12-19): LIVE** (website and database: the owner ran `33_refunds.sql`; merged as 1141eef; live = 01–33). **Except Send through PayPal:** the `payments` Edge Function on live is still the old one; re-deploy it only after the T-06 sandbox test. Refunds (T-16), **full refunds only** (owner's choice of Phase 8). Flow: an admin with the Payments permission asks for a refund (`refund_request`, a reason is required; no money moves) -> PayPal payments: the **Send through PayPal** button calls the `payments` function (new door `action: "refund"`, uses the admin's own sign-in; PayPal-Request-Id makes it safe to retry) which asks PayPal and then calls `refund_finish`; crypto and hand-paid orders: the admin sends the money back and presses **Mark refunded** (`refund_complete`). When done: payment + order become `refunded` (the same state a provider refund event already sets), the ledger reverses the booster's earning (32), the buyer gets a bell message, a dispute it settles gets `ledger_done`. A refund made directly in PayPal's dashboard finishes a waiting request by itself (trigger on `payments`). A failed PayPal refund is kept as `failed` with PayPal's reason and can be asked again. **One new payout rule:** `order_payout_problem` (29) now also refuses a payout while a refund is pending. A refund after the booster was paid is allowed (their ledger balance goes negative). UI: **Refunds** tab at `/trust/refunds/` (Payments permission) and a **Start the refund** button on a problem report decided as "full refund". **Owner steps:** run `33_refunds.sql`, merge, then re-paste `supabase/functions/payments/paste-in-dashboard.ts` into the `payments` function (keep Verify JWT OFF) ONLY after the T-06 sandbox payment passes; until then the Send through PayPal button answers with an error and "Mark refunded" still works. **Next free migration number: 34.**

**Phase 7 (2026-12-19): LIVE** (owner ran `32_ledger.sql`; merged as f84e9ef; live = 01–32). The money ledger (T-11, decision D6): append-only `ledger_entries` (nobody can update, delete or truncate a row; a mistake is a reversal row). **Record only** (owner's choice): no payout, payment, refund or marketplace rule changed. A booster's earning (+ the house commission) is booked when a paid order is completed; a payout entry (negative) is booked when `record_payout` runs; a refund, or a reopen before the payout, books reversals; a reopen after the payout keeps the earning. Commission default **0%** (`job_settings.commission_percent`, set by the Settings permission; order `house_percent` and a team `house_percent` above 0 win over it); `job_earnings` now uses the same rule (same answer at 0%). UI: booster tab **My earnings** on `/jobs/`; staff page **Money ledger** at `/trust/ledger/` (Payments or Payouts permission). Orders from before 32 are NOT booked automatically: paying one out books its earning first; the owner may press **Book older orders** (writes ledger lines only, no money moves, safe twice). A ledger failure never blocks an order action: it leaves an order-history line "Ledger: …" and `ledger_sync_order` fixes it. (Phase 8 took 33.)

**Phase 6 (2026-12-19): LIVE** (owner ran `31_notifications.sql`; merged as d6cfa7b; live = 01–31). In-app notifications (T-18): a `notifications` table (RLS: you read only your own, nobody writes directly), a bell in the header (polls every 30 s and on tab focus; hidden until 31 runs), and database triggers that tell the right person: new open job (boosters of that game, by job number only), application accepted/declined (booster), proof sent and problem reported (owner + admins with Orders), proof sent back and payout recorded (booster), "please confirm" (buyer with an account; guests have the order link). A notification failing never blocks an order action. No e-mail yet (needs a provider the owner picks). One full-journey Playwright test (`tests/e2e/journey.spec.ts`: order → paid (mocked webhook) → job → apply → accept → start → proof → check → confirm → payout → review), desktop + mobile. **T-06 (PayPal and NOWPayments sandbox payments on the live site) is still open: it needs the owner.** (Phase 7 took 32.)

**Phase 5 (2026-12-19): LIVE** (owner ran `30_my_context.sql`; merged as 46a9404; live = 01–30). Still to confirm with the owner: the `/reset/` redirect URL in Supabase. "Who am I" is one call (`my_context()`, with a fallback to the five older calls until 30 runs) cached under the query key `["me", uid]`, refreshed on every auth event, on tab focus and every minute (a role changed by an admin shows without a reload). Password reset (T-08): "Forgot your password?" on the sign-in form → e-mail link → `/reset/`. One place for order query keys, polling and the action/refresh pattern (`features/orders/api.ts`, `lib/poll.ts`). Decisions: **no Realtime** (shared polling instead: nothing to switch on in the live database, and it can't leak rows past RLS); `profiles.account_type` checked (A7): cosmetic only, grants nothing. **Owner step for password reset:** Supabase → Authentication → URL Configuration → add `https://wickyanalytics.github.io/Gamer-shouse-Platform/reset/` to Redirect URLs. (Phase 7 took 32.)

**Phase 4 (2026-12-18): LIVE** (the owner ran `29_confirm_and_payout_gate.sql`; merged as `17e56ce`; the Pages deploy was green; live = 01–29). Decision D9 (owner, 2026-12-18): a booster is paid only after the client confirms, or after the protection period (default **3 days**, setting in Members → Roles → Jobs) ends with no open problem report; never while a dispute is open. Orders already checked and waiting when 29 first runs get the full 3 days from that moment. Old orders (completed before 20, or already paid out) are left as they are. Track page: six-step timeline + "confirms itself on …"; dashboard: "Ready to pay out" filter, payout note on waiting orders.

**Update 2026-12-18 (later): Phase 3 is LIVE.** The owner ran 27 and 28 in the Supabase SQL Editor (27 confirmed from outside: `job_board` and `job_settings_get` exist on live; 28 can only be called by the Discord function, so it is taken from the owner's report). `phase-3-jobs` was merged into `main` as `b778f5b` and the Pages deploy is green. **Live = 01–28.** Next free migration number: 29.

## 1. Current project snapshot

| Item | Value |
|---|---|
| Report date | 2026-12-11 (Africa/Cairo). **Refreshed 2026-12-12** by reading the repo (branch `fix/add-gitignore`, HEAD `3e72792`). The test suites were NOT re-run for this refresh, so the "Most recently verified" row is still the 2026-12-11 run |
| Project | Gamers House (package name `gamers-house`, version `9.0.0`) |
| Repository | `github.com/wickyanalytics/Gamer-shouse-Platform`, branch `main`. First inspected at commit `d2f9d51` (2026-12-11 00:09 +02:00); refreshed 2026-12-12 at `3e72792` (seller marketplace phase 3). Phase 4 (buyers, `c3713c6`) was merged into `main` in a later pull request |
| Live site | `https://wickyanalytics.github.io/Gamer-shouse-Platform/` (GitHub Pages, static export). Reachability of this commit: NEEDS VERIFICATION |
| Repository structure | `src/app` (routes), `src/features` (feature modules), `src/components`, `src/lib`, `src/styles`, `src/types`, `src/data/seed.json`, `supabase/` (SQL 01–22, `functions/`, `tests/`, `catalog/`), `tests/` (unit, e2e, a11y, fixtures), `tools/`, `scripts/`, `docs/`, `.github/workflows/deploy.yml` |
| Frontend | Next.js ^16.5.1 (App Router, `output: "export"`), React ^19.3.1, TypeScript ^6.0.3 strict, Tailwind CSS ^4.3.3, Radix UI, TanStack Query ^5.108.7, Zustand ^5.1.0, react-hook-form ^7.93.0, DOMPurify |
| Backend | Supabase: PostgreSQL (RLS + `security definer` RPCs), Edge Functions (Deno) `captcha`, `payments`, `discord`, `support`; supabase-js ^2.120.0. No Node server |
| Database | PostgreSQL on Supabase project ref `lheplpdetvmlyhgcxkaq`. 28 migrations in the repo (01–28; 27 and 28 are Phase 3 on branch `phase-3-jobs`, not live; 28 is optional and needs the owner's OK). **Live has 01–26** (the owner ran 26 on 2026-12-15). Counts measured on 01–18: 49 tables, 79 RLS policies, 249 functions. Migration 20 adds 2 tables and 22 adds 8 (about 59 tables now; not re-counted). **Live has 01–25** (the owner ran 22, 23, 24 and 25 in order on 2026-12-12, all succeeded; see `DATABASE_STATUS.md` §1) |
| Authentication | Supabase Auth: email + password, optional TOTP MFA, optional Cloudflare Turnstile captcha |
| Storage | Supabase Storage: public bucket `site` and private bucket `order-proofs` (migration 20: proof and payout screenshots) |
| Realtime | Supabase Realtime on `chat_threads`, `chat_messages`, `runs` |
| Payments | PayPal Orders v2 + NOWPayments (crypto) through the `payments` Edge Function; sandbox/live switch in admin. **Not production-verified** |
| Application status | Live storefront with catalog, cart, checkout, order tracking, support chat, staff dashboard, roles, reviews, disputes. Pay-first (19), admin-only closeout (20) and no-$0-orders (21) are in the repo. The whole site was restyled as "Arcade House" (redesign stages 1–8). A **seller marketplace** (22) is being built: database, admin screens (Members → Marketplace) and the seller page `/sell/` are in the repo; the buyer side (phase 4: offers on `/marketplace/`, `BuyDialog`, `MarketPanel`) is in too. Still open from the original roadmap: archive-only orders, platform-owned pricing, job board without customer contacts, password reset, order stages, assignments, ledger, refunds (see `REMAINING_TASKS.md`) |
| Phase 11 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (incl. new `test_spam_limits.sql`), typecheck ✔, `npm test` 246 passed / 82 skipped, build ✔. Playwright (`E2E_PGLITE=1`) all specs: 217 passed, 2 failed, 3 skipped; the 2 were a build that could not reach the live catalog and pre-rendered starter pages; after a rebuild `pages.spec.ts` passed 20/20. |
| Phase 10 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (incl. new `test_discord_privacy.sql`; `test_job_board.sql` section J now follows 35). No website code changed, so the browser and unit tests were not rerun. Not tried against real Discord. |
| Phase 9 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (incl. new `test_privacy.sql`), typecheck ✔, lint ✔, `npm test` 246 passed / 82 skipped, build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile, all specs: **219 passed, 0 failed, 3 skipped**. |
| Phase 8 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (01–33, 08+ twice, incl. new `test_refunds.sql`), typecheck ✔, lint ✔, `npm test` 246 passed / 82 skipped, payments function unit tests 14/14, build + check-build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile: 199 passed, 18 failed, 3 skipped. 16 failures are the known ones (BUG-5, 10, 11, 12); the other 2 (mobile staff a11y timeout, desktop jobs applicants) passed when rerun alone (10/10). The PayPal refund call was **never run against PayPal** and the Edge Function is **not deployed**. |
| Phase 7 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (01–32, 08–32 twice, all SQL test files incl. new `test_ledger.sql`: booking, 0% and 20% commission, order/team/platform percent order, payout, older-order catch-up, reopen before/after payout, refund before/after payout, append-only (update/delete/truncate refused), RLS, owner tools, failure never blocks the order), typecheck ✔, lint ✔, `npm test` 242 passed / 82 skipped (new `ledger.test.tsx` 7), build + check-build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile, all specs: **194 passed, 17 failed, 3 skipped**: the 16 known (BUG-5, 10, 11, 12) plus `jobs.spec.ts` "admin: applicants…" on mobile (a text locator matched the order history line too in that run: strict-mode, passed alone 4/4). `journey.spec.ts` 4/4 incl. step 7 (booster balance, staff Money ledger) and axe on both ledger screens |
| Phase 6 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (01–31, 08–31 twice, all SQL test files incl. new `test_notifications.sql`), typecheck ✔, lint ✔, `npm test` 235 passed / 82 skipped (new `bell.test.tsx` 9), build + check-build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile, all specs: **194 passed, 17 failed, 3 skipped**: the 16 known (BUG-5, 10, 11, 12) plus `a11y/staff.spec.ts` on mobile, which timed out at 240 s under full-suite load and passed alone (1.6 min): slow, not broken. New `e2e/journey.spec.ts` 4/4 (the whole loop + bell) on desktop and mobile; the bell passes axe (wcag2a/2aa/21aa) with real data |
| Phase 5 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` ✔ (01–30, 08–30 twice, 19 SQL test files incl. new `test_my_context.sql`), typecheck ✔, lint ✔, `npm test` 226 passed / 82 skipped (no `GH_TEST_DB`; new `auth-state` 22 + `auth-events` 6), build + check-build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile, all specs: **191 passed, 16 failed, 3 skipped**; the 16 are the same known ones (BUG-5, BUG-10, BUG-11, BUG-12), none new. New `e2e/auth-state.spec.ts` 6/6 (forgot password, reset page, a role removed shows without a reload); a11y for the two reset screens pass |
| Phase 4 checks (2026-12-18, local, no Postgres server) | `npm run test:sql:lite` ✔ (01–29, 08–29 twice, 19 SQL test files incl. new `test_payout_gate.sql`), typecheck ✔, lint ✔, `npm test` 198 passed / 82 skipped (no `GH_TEST_DB`), new `payout-gate.test.tsx` 9/9, build + check-build ✔. Playwright (`E2E_PGLITE=1`) desktop + mobile, all specs: **181 passed, 16 failed, 3 skipped**; the 16 are the same known ones as Phase 3 (BUG-5, BUG-10, BUG-11, BUG-12), none new. New `e2e/payout-gate.spec.ts` 6/6; dashboard, jobs and a11y staff/commerce/pages pass |
| Phase 3 checks (2026-12-18, local, Windows, no Postgres server) | `npm run test:sql:lite` ✔ (01–28 load, 08–28 run twice, **18/18** SQL test files incl. new `test_job_board.sql`), `npm run typecheck` ✔, `npm run lint` ✔, `npm test` **189 passed / 82 skipped** (skipped need `GH_TEST_DB`, not set: no Postgres on this machine), new `tests/unit/jobs.test.tsx` 18/18 (incl. axe), `npm run build` + `check-build` ✔. Playwright with the new `E2E_PGLITE=1` backend (NOTE-12), desktop + mobile, every spec: **175 passed, 16 failed, 3 skipped**. New `e2e/jobs.spec.ts` 8/8, `e2e/dashboard` all pass, `a11y/staff`, `a11y/commerce`, `a11y/pages` all pass. Failures, none in Phase 3 code: commerce "track page…" + "guest creates an account…" (BUG-5), shell "header and footer" (BUG-10), chat ×2 + a11y chat (BUG-11, panel redesign), pages "pre-rendered" + "sitemap" (BUG-12, built without the test catalog) — each ×2 devices |
| Phase 2 checks (2026-12-15, local, Windows) | `npm run test:sql:lite` ✔ (01–26 load, 08–26 run twice, 16/16 SQL test files incl. new `test_order_stage.sql`), `npx tsc --noEmit` ✔, `npm run lint` ✔, `npm test` 170 passed / 82 skipped (the skipped ones need `GH_TEST_DB`, not set), new `tests/unit/order-stage.test.tsx` 11/11 ✔ (incl. axe), `npm run build` + `check-build` ✔. On a throwaway local Postgres 16.6 (portable binaries, 127.0.0.1 only): `supabase/tests/run.sh` ✔ 16/16 (01–26, 08–26 twice); `npm test` with `GH_TEST_DB` 250/252 (the 2 failures are option lines with `×` and Arabic text: Windows `psql` cannot take non-ASCII command-line text; on Windows also pass `GH_TEST_DB=-dpostgresql://…` because Windows `psql` ignores options after a bare connection string); Playwright (`E2E_SKIP_DB=1` after running `setup-db.sh` by hand, because the apostrophe in the folder name breaks `global-setup.ts` on Windows) `e2e/dashboard`, `e2e/commerce`, `e2e/shell`, `a11y/commerce`, `a11y/staff`, desktop + mobile: **95 passed, 6 failed, 3 skipped**. All dashboard (4/4 ×2) and a11y (3/3 ×2, staff now finishes in ~2 min) pass. Failures, none in Phase 2 code: commerce "track page…" and "guest creates an account…" (BUG-5, cart bar covered by the footer) and shell "header and footer render" (header shows "Gamer's House", test expects "Gamer's House Store"; BUG-10) |
| Most recently verified (2026-12-11, local) | `npm run typecheck` ✔, `npm run lint` ✔, `npm test` 214/214 ✔ (with `GH_TEST_DB`), `npm run test:sql` 9/9 files ✔, 01–20 together 11/11 SQL files ✔, `npm run build` + `check-build` ✔, Playwright 177 passed / 4 failed (2 = a parallel-run flake that passes alone, 2 = one real contrast regression on staff screens, fixed the same day: staff a11y now passes) |
| Latest change | **Phase 3 job board (2026-12-18, branch `phase-3-jobs`, IN REPO, NOT LIVE until the owner runs `27_job_board.sql` and merges):** decision D8 — boosters apply on `/jobs/` (Job board / My applications / My jobs), an Orders admin accepts or declines in the order details; setting "assignment mode" apply (default) or first come; max active jobs (default 3, per-booster override); eligibility by the booster's games; release before start at once, after start by admin-approved request; stage `applied`; SEC-5 fixed (boosters no longer read open orders; the board shows no contacts or order code). Estimated earnings = order total today (commission 0%, D6). Optional `28_discord_assignment_mode.sql` (Discord Start follows the mode, keeps the assignee) waits for the owner's OK. Found, not fixed: SEC-15–17, BUG-11–14. Before that, **Phase 2 one stage (2026-12-15, merged and LIVE since the owner ran 26):** `orders.stage` (13 lowercase stages, market orders NULL) kept in sync quietly by the database, `order_events.actor_id`, `assert_stage`, `order_view` / `order_views` / `order_view_code` returning `stage` + `actions`. `StageBadge` on track page, My orders and dashboard (list, board, detail, filter by stage); dashboard and buyer buttons are drawn from `actions`. No business rule changed. Found-but-not-fixed: BUG-6 to BUG-9 in `KNOWN_ISSUES.md`. Before that, **Phase 1 safety (2026-12-12, PR #6 merged as `109a691`, Pages deploy green, migrations LIVE):** migrations `23_archive_only.sql`, `24_booster_model.sql`, `25_admin_order_rpcs.sql` (orders are archived, never deleted; booster approval always joins the host team; only Catalog/Discounts permission write prices and codes; customers order from the host team only; admin order actions are checked functions). Dashboard: Archive/Unarchive, Mark paid asks for a note, no Delete. SQL tests: `npm run test:sql:lite` all green (new `test_solo_booster.sql`, `test_admin_orders.sql`). Next: Phase 2 of `MVP_CORE_FLOW_PLAN.md`. Earlier: 2026-12-12: seller marketplace phases 1–3 (`22_seller_market.sql`, admin screens, `/sell/`), SQL tests without a Postgres server (`npm run test:sql:lite`, PGlite) and DB types generated from all 22 migrations (`npm run gen:types`); phase 4 buyer side merged into `main`. Before that, 2026-12-11: redesign stages 1–8, `21_no_zero_orders.sql` + "Ask for a price", 19 + 20 merged and run live, gold button contrast fixed |
| Highest-priority blocker | None blocking. **2026-12-19:** Phases 3 and 4 are live (01–29). Phase 5 is live (01–30); Phase 6 is live (01–31); T-06 sandbox payments need the owner. Boosters with no games on their profile still see no jobs. New migrations start at **`34_`**. Earlier note: Phase 1 is live (01–25). Open follow-up: BUG-5 (browser tests that already failed before Phase 1: the cart bar is covered by the footer, and the staff axe test times out). Previously: live had 01–20; the owner ran 21 and 22 on 2026-12-12, so **live now has 01–22**. After Phase 1 the next code tasks are T-05 job board without customer contacts and the rest of the roadmap. New migrations start at **`27_`** (26 = Phase 2, in repo, not live until the owner runs it) |

**Feature matrix totals** (162 rows in `IMPLEMENTATION_STATUS.md`): IMPLEMENTED 96 · PARTIALLY IMPLEMENTED 47 ·
NOT IMPLEMENTED 15 · BROKEN 1 · UI ONLY 1 · MOCKED 1 · NEEDS VERIFICATION 1 (plus many rows that note a live check is needed).
Approximate engineering estimate of MVP completion: **about 68%** for the managed boosting MVP (unchanged on 2026-12-12: no task from T-03 to T-24 has been finished since the 2026-12-11 estimate; money ledger, refunds, payouts, assignment rules, archive-only orders and platform-owned pricing remain). The matrix totals above were counted on 2026-12-11 and not recounted. The seller marketplace and the redesign are extra work outside that estimate.

## 2. Product

A multi-game **boosting and coaching** store, inspired by blazingboost.com. Customers buy services such as rank boosting,
win boosting, leveling, coaching, placement matches, raids/dungeon "runs" with seats, and other game-specific services. The
catalog holds 58 games, 533 categories and 109 services (`supabase/12_catalog_data.sql`). A separate player-to-player
**seller marketplace** (coins, items, accounts) is being built (migration 22, see §3a). It stays hidden behind `src/lib/features.ts` → `marketplace: false` until the owner switches it on.

Customer journey: home → game → service → configure options (ranges, add-ons, run seats) → cart → 3-step checkout (details,
optional account, payment) → pay (PayPal or crypto) → track order by code or in My orders → chat with the team → confirm →
review or dispute.

Staff journey: booster applies → admin approves → booster takes or is assigned jobs → works → submits proof → admin checks
proof → admin pays booster and records the payout → order completed.

## 3. Business model (managed marketplace)

The platform owns and controls games, categories, services, listings, pricing and pricing rules, discounts and coupons,
customers and the customer relationship, orders, payments, refunds, booster commissions, earnings, payouts and disputes.

Boosters **can**: apply; submit profile (and later documents); choose games; set availability (to build); receive eligible
jobs; take or release jobs under platform rules; execute; talk to the customer in the order chat; submit completion proof;
see earnings; request payouts (to build).

Boosters **cannot**: create services or listings, set or change prices, receive customer payments, or manage customers on
their own.

Owner decisions (binding):
- **Payment before service** (2026-12-10). No "pay after we agree" option for new orders.
- **Only the admin ends an order** (2026-12-10): booster uploads a proof screenshot → admin reviews and ticks *Checked* →
  admin pays the booster and ticks *Paid* with a payout screenshot → order completed.
- **Boosters act on orders only through job buttons** (18_lockdown, 2026-12-09).
- **Legacy direct table writes stay fenced** in `src/lib/supabase/table-writes.ts` (2026-12-08).
- **Teams**: recommended to treat them as internal squads run by the platform (decision D1 still open). Today team leaders
  can still edit their team's catalog items, coupons and run prices: this conflicts with the business model (SEC-4).

## 3a. Seller marketplace (owner's decisions, 2026-12-11; separate from the boosting rules above)

The boosting rule "boosters cannot set prices" is unchanged. The marketplace is a second product with its own rules:

- Admins run the marketplace games and categories. **Approved sellers set their own offers and prices**; offers go live at once, admins (Catalog perm) can hide any offer or suspend a seller.
- A signed-in user applies to sell; an admin with the Users perm approves or rejects.
- The buyer pays Gamer's House first (same pay-first rule). The site keeps **10% commission** (setting in `market_settings`). The seller is paid after the buyer confirms delivery, or after a **3-day protection period** with no open dispute.
- A purchase is a normal `orders` row with `kind = 'market'` (order codes `MK-…`), so payments, track page, chat and disputes work as before; `market_deals` holds the seller side. Boosters never see market orders.
- Phases: 1 database (`22_seller_market.sql`) ✔ · 2 admin screens (Members → Marketplace, `src/features/roles/MarketAdmin.tsx`) ✔ · 3 seller page `/sell/` (`src/features/sell/`) ✔ · 4 buyers (offers on `/marketplace/`, `BuyDialog`, `MarketPanel` on the track page) ✔ (`c3713c6`, merged into `main`).
- Owner to-do: 21 and 22 are live (2026-12-12); switch `features.marketplace` on when real offers exist.

## 4. Confirmed architectural decisions

- Keep Supabase (Postgres, Auth, Storage, Realtime, Edge Functions). Do **not** migrate to Express/NestJS or replace Supabase.
- Keep the Next.js static export on GitHub Pages. No Route Handlers or Server Actions (none can run). Trusted logic goes into
  Postgres RPCs (`security definer` + `set search_path`) or Edge Functions.
- Typed data access only through `src/lib/supabase/rpc/*.ts`, `table-reads.ts`, `table-writes.ts` (enforced by ESLint).
- Incremental strategy: Understand → Audit → Map → Preserve → Refactor → Extend → Test → Document.
- Migrations are additive, numbered, idempotent; no destructive change without the owner's written approval.
- Truthful content only on the site (no invented numbers, fake offers or fake live activity).
- Accessibility WCAG 2.2 AA (contrast ≥ 4.5:1, 44 px targets, visible focus); RTL-ready logical CSS properties.
- `HOME_SECTIONS` keys are stable (append only).

## 5. Verification run on 2026-12-11

Ran in a sandbox on a copy of commit `d2f9d51` (no access to live Supabase; network to supabase.co and github.io blocked):

| Check | Result |
|---|---|
| `npm run typecheck` | pass |
| `npm run lint` | pass |
| `npm test` without DB | 132 passed, 82 skipped (they need `GH_TEST_DB`) |
| `GH_TEST_DB=postgresql:///gh_handoff npm test` | **214/214 passed** |
| `npm run test:sql` (01–18) | 9/9 test files pass |
| 01–20 (repo + fix-3 + fix-4 SQL) | 11/11 test files pass |
| `npm run build` | pass; `check-build`: no secrets, env allow-list respected; Supabase unreachable so seed data was pre-rendered |
| Public first-load JS | 366.1 KB gzip (budget about 363 KB) |
| Playwright e2e + axe (desktop + mobile, 184 tests, mock Supabase on local Postgres) | **177 passed, 4 failed, 3 skipped** (10.4 min, 2 workers). `editors.spec.ts:74` (new run price) failed on both projects with 2 workers and **passed 2/2 when re-run alone**: a parallel-run timing flake. `tests/a11y/staff.spec.ts` failed on both projects: **real regression**, 88 axe `color-contrast` violations per project, all the gold primary button in the staff bottom bar (`#admin-bar`) and staff pages showing light text `#edebf7` on gold (contrast 1.22). Introduced by the redesign Stage 1 `Button` change (`src/components/ui/Button.tsx`); see BUG-0. **Fixed 2026-12-11**: re-run of a11y + shell + pages + commerce + dashboard = 137 passed, 0 failed |

## 6. Project structure

```
src/app/(store)/   /, account, booster/[slug], boosting, game/[slug], games, login, marketplace, me/profile, page/[slug], pages,
                   sell, service/[id], signup, team/[slug], track, two-factor
src/app/(staff)/   admin (+ catalog/import, catalog/bulk, homepage, spam), dashboard, design, hub, roles, support,
                   trust/[tab] (reviews, disputes, payments, profiles)
src/features/      account admin auth cart catalog chat checkout design game homepage hub orders pages payments pricing
                   product roles runs sell spam support trust
src/components/    ui, layout (Header, MobileSheetMenu, SideTabs, AdminBottomBar), brand (HouseMark, HotFlame), system
src/lib/           env, site, routes, features.ts, supabase/{client,build-client,rpc,rpc/*,table-reads,table-writes,edge,storage}
src/styles/        tokens.css, arcade.css, shell.css, pages.css, boosting.css, rest.css, globals.css, brand.css, legacy/*.css (10 files, being retired)
supabase/          01–22 SQL, functions/{captcha,discord,payments,support}, tests/*.sql + run.sh + run-pglite.mjs, catalog/catalog-import.json
tests/             unit (Vitest), e2e (Playwright, mock Supabase via psql), a11y (axe), fixtures
tools/             gen-db-types.mjs, paste-functions.mjs, prepare-catalog.mjs
scripts/           check-build.mjs
docs/              SETUP.md, MIGRATION_NOTES.md, MIGRATION_INVENTORY.md, PROJECT_AUDIT.md, DESIGN_SYSTEM.md, ORDER_CLOSEOUT.md, design/shots/ (+ this HANDOFF folder)
```

## 7. Work that was outside the repo

Update 2026-12-11: fix-3 and fix-4 are now in the repo (pull request "Pay first and admin-only closeout"). They were delivered to the owner as zips and were **not** in `main` at `d2f9d51`. Ask the owner for them, or rebuild them
from the descriptions in `DATABASE_STATUS.md` §1, if they are not available to you.

| Package | Contents | Status |
|---|---|---|
| fix-3 "pay first" (`fix-3-pay-first.zip`, `README-fix-3-pay-first.md`) | `supabase/19_pay_first.sql`, `tests/test_pay_first.sql`, updated `OrderList/OrderDetail/DashboardPage`, `CheckoutDialog`, `order-text.ts`, `OrderCard.tsx`, `rpc/orders.ts`, `types/database.ts` | Tested; not in repo |
| fix-4 "admin closeout" (`fix-4-admin-closeout.zip`, `README-fix-4.md`, `docs/ORDER_CLOSEOUT.md`) | `supabase/20_closeout.sql`, `tests/test_closeout.sql`, `Closeout.tsx`, updated dashboard files, `storage.ts`, e2e | Tested; built **on top of fix-3**; not in repo |
| Redesign concepts | `DESIGN_DIRECTION.md`, `stage0/concepts/*` (desks: `view-booster3`, `view-admin-review`) | Reference for T-15/T-25 |

In the owner's project these live under `nextjs/fixes/` and `nextjs/docs/`.

## 8. Implementation summary

**Done and verified in code:** catalog with admin editors and import; server-side pricing with option parser and order
snapshot; cart and checkout; Turnstile; customer accounts, My orders, tracking, claim guest order; order chat; support chat
with SQL menu bot and staff inbox; roles/permissions, invites, suspend, MFA rule, audit log; booster applications and review;
booster public profiles; booster lockdown (job buttons, scoped reads, row lock on start); scheduled runs with seats; Vault
login storage; reviews with eligibility and moderation; disputes; payments create/capture/webhooks with signature checks
(sandbox-level); team payout batches; Discord notifications; pay-first and admin-only closeout with proof screenshots (19, 20); no $0 orders (21); the Arcade House redesign, stages 1–8 (shell, home, Boosting, All games, game and service pages, sign-in, track, account, checkout, profiles, Members screen, help-center chat); seller marketplace phases 1–3 (database, admin screens, `/sell/`).

**Partial:** booster permissions (open jobs show contacts; team leaders still mark paid); status model; commission/earnings (computed, default 0%); payouts (team batches plus per-order payout with screenshot); coupons; notifications (Discord only); refunds (recorded, not executed); assignment (manual only, no eligibility); seller marketplace (phases 1–4 in the repo; 22 not run live).

**Missing:** password reset; financial ledger; payout requests; admin refunds; booster documents and availability;
assignment eligibility/offer/history; in-app and email notifications; dispute evidence uploads; server quote; full status
list; archive-only orders; platform-owned pricing; job board without customer contacts; CI for SQL tests.

Full matrix: `IMPLEMENTATION_STATUS.md`.

## 9. How to run

Requirements: Node 22 (CI uses `actions/setup-node` with node-version 22), npm, a local PostgreSQL 15+ for SQL and e2e tests.

```bash
npm ci
cp .env.example .env.local        # .env.example is missing from the repo: create it with the names below
npm run dev                       # http://localhost:3000/<basePath>/
npm run typecheck && npm run lint
npm test                          # unit; DB-backed tests skip unless GH_TEST_DB is set
TEST_DB=gh_test npm run test:sql  # builds a throwaway local DB from supabase/*.sql and runs supabase/tests/*.sql
GH_TEST_DB=postgresql:///gh_test npm test   # all 214 unit tests
npm run test:sql:lite             # same SQL tests on PGlite, no Postgres server needed (run npm ci first so @electric-sql/pglite is installed)
npm run gen:types                 # regenerate src/types/database.ts from all migrations (PGlite)
npm run build                     # static export to out/ + scripts/check-build.mjs
npx playwright test               # e2e: tests/e2e/support/mock-supabase.ts serves RPCs from local Postgres (E2E_SKIP_DB=1 skips the DB rebuild)
```

Never point `run.sh` or the e2e setup at Supabase: they drop and recreate the database.

**Environment variables (names only; all public):**
`NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY` (the publishable key), `NEXT_PUBLIC_TURNSTILE_SITE_KEY`,
`NEXT_PUBLIC_BASE_PATH` (`/Gamer-shouse-Platform` on Pages), `NEXT_PUBLIC_SITE_URL`. In CI the first three are GitHub
Actions repository **variables**; the last two come from the repo name.

**Supabase Edge Function secrets (names only, set in Supabase, never in the repo):** `TURNSTILE_SECRET`, `PAYPAL_CLIENT_ID`,
`PAYPAL_SECRET`, `PAYPAL_WEBHOOK_ID`, `NOWPAYMENTS_API_KEY`, `NOWPAYMENTS_IPN_SECRET`, `DISCORD_BOT_TOKEN`,
`DISCORD_PUBLIC_KEY`, `SYNC_SECRET`, `ANTHROPIC_API_KEY` (optional). `SUPABASE_URL`, `SUPABASE_ANON_KEY`,
`SUPABASE_SERVICE_ROLE_KEY` are provided by Supabase. Some settings (Discord webhooks, support webhook) are stored in
`platform_secrets`/`team_secrets` through admin RPCs.

**Deploying (how the owner does it):** upload changed files in the GitHub web UI (new files must be uploaded too, into the
right folder) → Actions "Deploy to GitHub Pages" runs. SQL: paste each new migration into Supabase → SQL Editor in number
order. Edge Functions: paste `supabase/functions/<name>/paste-in-dashboard.ts` into the dashboard editor (Verify JWT off).

## 10. External services

Supabase (DB/Auth/Storage/Realtime/Functions) · GitHub Pages + Actions · PayPal (Orders v2, webhooks) · NOWPayments (crypto
invoices, IPN) · Cloudflare Turnstile · Discord (bot + webhooks) · Anthropic API (optional support AI) · Google Fonts (via
`next/font`, self-hosted at build).

## 11. Known issues and security risks (top)

1. SEC-1 Team admins can hard-delete orders and cascade-delete payment history.
2. SEC-2/SEC-3 Boosters complete orders and work can start unpaid: fixed (19/20 in repo and live since 2026-12-11).
3. SEC-4 Team leaders control catalog prices, coupons and run prices.
4. SEC-5 Boosters see customer contacts on open jobs.
5. (Fixed 2026-12-11) BUG-0 staff screens contrast.
6. Payments not verified end to end; repo vs live DB drift; Turnstile secret rotation pending.

Full list: `KNOWN_ISSUES.md`.

## 12. Database overview

Areas: users/roles (`profiles`, `platform_roles`, `platform_admins`, `account_status`, `role_invites`, `audit_log`); teams and
boosters (`teams`, `team_members`, `team_invites`, `team_codes`, `team_secrets`, `boosters`, `booster_private`,
`booster_applications`, `booster_profiles`, `profile_hits`); catalog (`items`, `item_private`, `runs`, `run_bookings`);
orders (`orders`, `order_events`, `order_messages`, `order_logins`, `order_login_views`); money (`payments`,
`payment_events`, `payment_settings`, `order_shares`, `payout_batches`, `payout_lines`, `discount_codes`, `order_closeout`, `order_proofs`); marketplace (22: `market_settings`, `market_games`, `market_categories`,
`seller_applications`, `sellers`, `market_listings`, `market_deals`, `seller_payouts`); support and trust
(`chat_*` ×9, `reviews`, `disputes`, `trust_settings`); platform (`platform_secrets`, `captcha_passes`). Details:
`DATABASE_STATUS.md`.

## 13. Next recommended tasks

(T-00a, T-00, T-01, T-02 done) → T-03 archive only → T-04 platform-owned pricing → T-05 job board without contacts →
T-06 sandbox payment run → T-07 owner config → T-08 password reset → T-09 order stage → T-10 assignment → T-11 ledger.
Phase 1 (23, 24, 25) is merged and live along with 21 and 22. New
migrations start at `26_`. Full list with acceptance criteria: `REMAINING_TASKS.md`.

## 13a. Design system: Arcade House (redesign, from 2026-12-11)

**Status 2026-12-12: stages 1–8 are done** (see the list below). What remains is owner feedback and deleting the legacy CSS that the new stages replace (`src/styles/legacy/*`, TD-6).

The site was moved, stage by stage, to one design system called **Arcade House**: Boosting is Player 1 on the
left (violet), Marketplace is Player 2 on the right (blue), home is the house in the middle. Read
`docs/DESIGN_SYSTEM.md` before touching any styling.

- Every colour, font, radius, shadow and motion value lives in `src/styles/tokens.css` (Arcade House names such as
  `--p1`, `--p2`, `--cta`, `--neon-cyan`, `--sh-sticker`). Components are the `ah-` classes in
  `src/styles/arcade.css`. The live style board is `/design`.
- Gold (`--cta`) is for the one main button per screen. Neon cyan/magenta only for outlines and tiny labels. The pixel
  font (Silkscreen, `--pixel`) only for tiny labels such as P1, HOT, NEW.
- Stages (all done 2026-12-11): 1 audit + system (`/design`) → 2 shell (shared components, `shell.css`) → 3 simple home, Boosting, All games and Marketplace pages (`pages.css`) → 4 game and service pages (`boosting.css`) → 6 sign-in, track, account, checkout, profiles, 404, staff toggles (`rest.css`) → 7 polish, dead CSS removed, bundle back under budget → 8 owner feedback (interactive house, Members screen, help-center chat). There is no stage 5 commit: the Marketplace page shell came in stage 3 and its G2G-style look in stage 8; the real seller marketplace is separate work (§3a). One branch and pull request per stage; the owner approves screenshots at 390, 768 and
  1440 px before the next stage. Screenshots: `node tools/design-shots.mjs <url> <folder>`.
- Visual work only: never change prices, order logic, payments, roles, SQL or RPCs as part of the redesign. (Stage 8 also renamed Team & roles to Members and added screens; the seller marketplace is separate work with its own migration.)

## 14. Continuation instructions

Claude Code should continue development based on the actual implementation and the confirmed product decisions.

Claude Code must not assume that every planned feature already exists.

Claude Code must not recreate existing features.

Claude Code must inspect the relevant files before modifying them.

Claude Code must preserve the existing Supabase backend and frontend architecture.

Claude Code must not delete existing files, features, tables, columns, or data without explicit approval.

Claude Code must use the remaining tasks list as the development roadmap.

After implementing a task, it must update the handoff documents to reflect the new state.

The handoff is a living project record and must remain accurate as development progresses.

Working with the owner (george): he is a beginner with GitHub and Supabase, on Cairo time (UTC+2). Give browser-only,
step-by-step instructions, list exact files and target folders for uploads, never ask him to paste secrets into a chat, and
ask before irreversible steps.

## Phase 14 (2026-12-19): ranks, points, verification — owner's decisions and batch 1

**Batch 1 is LIVE** (merged 9c72723, deploy green; 38 run by the owner; Site URL and Redirect URLs set, seen in his screenshot). Owner decisions (written in chat):

- Boosters start **Pro** (apply, admin approves); only an admin ranks up to Elite/Legendary (instant pickup). Shares: Pro 60, Elite 60, Legendary 65.
- Booster **custom service** link with own price, showing the cut (100 → site 30, booster 70).
- **4-day warranty**: no dispute after it, booster withdraws only after it (replaces the 3-day payout gate D9).
- Application: solo, or team "Small" 2-5 / "Community" 10+. ID + selfie verification for sellers and boosters.
- Seller commission by 60-day sales: 8.99 / 7.99 / 6.99 / 5.99 / 4.99 % (from $0 / 1k / 3k / 6k / 15k); withdrawal 2%+$1, Ruby and Diamond 1.5%+$1.
- Client rank by lifetime spend 0 / 100 / 300 / 2000 / 10000; points per $1 10..50; 1000 points = $0.50 market, $1 boosting.

Batch 1 done: sign-up link returns to `/account/` and says when an e-mail is taken; dashboard List/Table (Board removed);
Two-step sign-in link in the account menu; `38_application_notify.sql` (bell for new booster applications).
Not yet re-tested by the owner on live: sign-up link, existing-e-mail message, Table view, application bell.
Next: Members gives Booster/Seller role; application form (solo / team size, games drop-down); then ranks and shares,
custom-service links, client points, seller ranks, verification (decide provider vs own storage of ID photos).

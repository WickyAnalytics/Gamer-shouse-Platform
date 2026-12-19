# Claude Code: start here

> **2026-12-19: Phase 14 money (`40_booster_share_and_money.sql`). LIVE (the owner ran 40; merged as `0908e0c`; the Pages deploy was green; live = 01–40). The new `payments` function is NOT pasted (waits for T-06).** Booster share default 60% of the amount paid (own share per booster: Members → Jobs; only orders first paid after 40); protection 4 days; PayPal partial refunds stay partial (BUG-18, needs the new `payments` function, paste only with T-06); dashboard "Confirm for buyers" (one Discord message). 39 is live. Read-only checks that went with 40: `supabase/read_only/40_*.sql`. Next migration: **41** (the unmerged `phase-14-batch-2` branch also has a file numbered 40: renumber it). The older lines below about open share/protection decisions are superseded.

> **Business rule (never break it):**
> **The platform owns the catalog, pricing, customer relationships, orders, payments, and financial operations. Boosters only execute assigned platform orders. Boosters cannot create services, listings, or prices.**

This is the Gamers House managed boosting and coaching marketplace (Next.js static export on GitHub Pages + Supabase).
The handoff was written on 2026-12-11 from an actual inspection of the GitHub repo `wickyanalytics/Gamer-shouse-Platform`
at commit `d2f9d51`, and **refreshed on 2026-12-12** against the repo at `3e72792` (migrations 01–22, redesign stages 1–8,
seller marketplace phases 1–3). Phase 4 of the marketplace (`c3713c6`) was merged into `main` afterwards.
The 2026-12-12 refresh was done by reading code and SQL; the test suites were not re-run.

**2026-12-19: fix 39 (refund from a problem report + confirm for buyer). IN REPO on `fix-39-refund-confirm`, NOT LIVE until the owner runs `39_refund_disputes_admin_confirm.sql` and merges.** Live was checked with a read-only query the same day: 01–36 and 38 present, **37 missing**, which 39 now contains (do not run 37 after 39). Once 39 is run: live = 01–39. **Next free migration number: 40.** Phases 1–6 of `MVP_CORE_FLOW_PLAN.md` are done. Details: `KNOWN_ISSUES.md` (BUG-16 to BUG-21).

**Open owner decisions (nothing built):** (1) D6, the platform commission: the code's default is still 0%; Phase 14 decided booster shares of 60/60/65%. (2) The protection period: the code pays boosters after 3 days (and takes problem reports for 14); Phase 14 decided a 4-day warranty.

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

## Read these, in this order

1. `docs/HANDOFF/CLAUDE_HANDOFF.md`: the product, business rules, stack, status and how to run everything.
2. `docs/HANDOFF/IMPLEMENTATION_STATUS.md`: feature-by-feature matrix with evidence.
3. `docs/HANDOFF/REMAINING_TASKS.md`: the ordered roadmap. This is your backlog.
4. `docs/HANDOFF/DATABASE_STATUS.md`: tables, policies, migrations, and safe next migrations.
5. `docs/HANDOFF/ARCHITECTURE_STATUS.md`: how the frontend, Supabase, auth, storage and realtime fit together.
6. `docs/HANDOFF/KNOWN_ISSUES.md`: bugs, security concerns and debt.
7. `docs/HANDOFF/MVP_CORE_FLOW_PLAN.md`: review of the buyer → booster → admin flow, auth and state, and the phased plan to finish the core loop (2026-12-12).

## Rules for every change

1. **Inspect the actual repository before changing anything.** Open the files you will touch. Do not trust this handoff
   over the code: if they disagree, the code wins, and you fix the handoff.
2. **Continue with the highest-priority unfinished task** in `REMAINING_TASKS.md` (lowest ID whose dependencies are done).
   State on 2026-12-19: T-01 to T-05 and T-08 to T-11 are done (T-11 as record-only), T-16 for refunds, T-18 in-app, T-20, T-22. Phases 1–13 are merged; batch 1 of Phase 14 is live. Open: T-06, T-07, the rest of Phase 14 and the items in `REMAINING_TASKS.md` "Current state".
3. **Preserve all existing functionality.** Do not recreate features that already exist. Reuse the existing components,
   RPC wrappers (`src/lib/supabase/rpc/*`) and SQL functions.
4. **Never reset the database or delete existing work.** No `drop table`, `drop column`, `truncate`, renames, or data
   deletes without explicit written approval from the owner (george).
5. **Use safe, additive, idempotent migrations.** New file `supabase/NN_name.sql` with the next free number
   (**`40_` is next** as of 2026-12-19; check `supabase/` for the highest number). Use `create ... if not exists`, `create or replace`, `drop policy if exists`
   + `create policy`. Each new migration must survive running twice (`supabase/tests/run.sh` re-runs 08+).
6. **Keep the architecture.** Supabase stays (Postgres, Auth, Storage, Realtime, Edge Functions). Do not add Express,
   NestJS or another backend. The site is a **static export**: there are no Next.js API routes or Server Actions.
   Trusted logic goes into Postgres RPCs (`security definer`, `set search_path`) or Supabase Edge Functions.
7. **Never put secrets in the frontend.** Only `NEXT_PUBLIC_*` values may reach the browser; `scripts/check-build.mjs`
   fails the build if it finds a secret.
8. **Test before you hand over**: `npm run typecheck`, `npm run lint`, `npm test` (with `GH_TEST_DB`),
   `npm run test:sql`, `npm run build`, and the Playwright suite for the areas you touched.
9. **Update the handoff after each phase**: `IMPLEMENTATION_STATUS.md`, `REMAINING_TASKS.md`, `KNOWN_ISSUES.md`,
   `DATABASE_STATUS.md`, and the snapshot at the top of `CLAUDE_HANDOFF.md`. The handoff is a living record.

## How the owner works

- george is a beginner with GitHub and Supabase. He deploys by uploading files in the GitHub web UI and pastes SQL into the
  Supabase SQL Editor. Give plain, browser-only, step-by-step instructions, and say which files to upload to which folder.
- Never ask him to paste secrets (keys, passwords, tokens) into a chat. Secrets go into Supabase or GitHub settings directly.
- Ask before any destructive or irreversible step (production data, deleting files, live payments).

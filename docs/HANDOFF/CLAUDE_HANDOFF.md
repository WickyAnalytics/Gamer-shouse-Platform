# Gamers House: project handoff for Claude Code

> **2026-12-31: PayPal test (T-06) started: 55 LIVE** (`supabase/55_test_payments_admins_only.sql` run by the owner, checked from outside, merged on 2026-12-31; the test payment itself is still open). Found: PayPal was ON in test mode on live, and any visitor could pay an order with a free PayPal test account. 55 makes test mode visible and usable only for the owner and Payments admins. Steps for the owner: `docs/PAYPAL_TEST.md` (replaces `T06_SANDBOX_CHECKLIST.md`; no crypto). The `payments` function on live is still the old one (no refund door). Never switch to Live without the owner's written OK.

> **2026-12-31: partial refunds of marketplace sales: LIVE** (`supabase/54_market_partial_refunds.sql` run by the owner and merged on 2026-12-31; it has nothing that can be probed from outside). The seller's share and the commission are worked out from what the buyer really paid. Boosting orders unchanged. Rules: `docs/SELLER_RANKS.md`.

> **2026-12-31: seller ranks and withdrawal fee: LIVE** (`supabase/53_seller_ranks.sql` run by the owner and merged on 2026-12-31). Bronze to Diamond by completed sales of 60 days, commission 8.99% to 4.99%, every seller payout costs 2% + $1 (Ruby, Diamond 1.5% + $1); replaces the flat 10%. All rules: `docs/SELLER_RANKS.md`. The marketplace switch stays off.

> **2026-12-31: identity check and Legendary first access: LIVE** (`supabase/52_identity_check_first_access.sql` run by the owner and merged on 2026-12-31). New boosters and sellers send an ID and a selfie on `/me/verify/`; the owner and Members admins decide on Members → Verification; the photos are deleted after the decision; everybody from before is exempt. Legendary boosters see a new paid job 10 minutes earlier. All rules: `docs/IDENTITY_CHECK.md`. Tests switch the check off (`identity_settings.required`) except `test_identity.sql` and `identity.spec.ts`. Next: seller ranks.

> **2026-12-31: jobs start by themselves, pause, proof links, payment list, LIVE** (owner ran `supabase/51_auto_start_pause_paylist.sql`, checked from outside; live = 01–51). A paid order with a booster goes to `in_progress` at once (last guard-side trigger `orders_zzzzzz_c_autostart`; changes by hand in the SQL Editor start nothing; orders already waiting keep Start). The booster can say Paused or Not started yet with a reason (`set_job_hold`, `orders.work_hold`, bell `job_hold`, Discord title). Proof = screenshots, links to a fixed list of image sites, or both (`send_job_proof`). Boosters are paid in bulk on `/trust/payouts/` (`payout_list`, `pay_booster`, `booster_payments`); orders with a split stay in the Team hub. Open: how many minutes Legendary sees jobs before Elite; ID + selfie verification; seller ranks.

> **2026-12-31: one Discord post per order, and jobs by rank, LIVE** (owner ran `supabase/50_discord_one_post_and_ranks.sql`, checked from outside; merged as 6b8258d; live = 01–50). The Discord bot itself still has to be switched on by the owner (`docs/DISCORD.md`). Owner's decisions: an order is in Discord only once it is paid; one post, edited by the bot (webhook mode: one post when paid, a second only for cancelled, refunded, marked unpaid or another team); no total or prices; an unpaid order rings the bell of the owner and Orders admins (`order_unpaid`); a client's chat message rings the bell (`client_message`) instead of a post. Pro applies, Elite and Legendary take a paid job at once (`job_mode_for`). A team leader starts only their own jobs (`order_starts_any`). Checkout no longer asks the client to copy a message into Discord. The Edge Function `discord` did not change; setup: `docs/DISCORD.md`. Tests: `test_discord_one_post.sql`, `discord-bot.test.ts`. **Not built from the owner's rank tables:** ID + selfie verification, "first access" for Legendary, seller ranks (commission and withdrawal fee by 60-day sales).

> **2026-12-31: roles and routing, phase 5 of 5, is LIVE** (owner ran `supabase/49_order_fields.sql`; merged as 1d7b53d; live = 01–49). **No website change.** The rules are written down in `docs/ROLES_AND_ROUTING.md`: **read it before touching roles, menus or order access.** `test_role_matrix.sql` now walks one order through all 13 stages for 13 people (section 8) and calls every other line of "what must never happen" directly (section 9), with a marketplace sale from start to end. It found two gaps, both closed by 49: an admin with only Orders or Payments could write the house share, booster share, split, dates and team of an order straight into the table (SEC-18; new first trigger `orders_00_direct_fields`, which looks at `current_user`, so writes by our own functions pass), and a booster or leader who once ordered here could read the whole row of that order (SEC-19). `routing.spec.ts` now also covers a visitor, a Catalog admin, a full admin and the owner. Open decisions of the owner: section 9 of the new document.

> **2026-12-31: roles and routing, phase 4 of 5, is LIVE.** The owner ran `48_team_desk_and_pay_place.sql` (probe: `team_orders` exists); merged and deployed (38a1b9f). **Switcher:** `WorkspaceSwitch.tsx` (Client / Booster / Seller / Staff) shows only when there is a choice; `menuOf` and `toolsOf` in `src/lib/access.ts` give the links of the account menu, the phone menu and the staff bar. It changes what is shown, never permissions; opening a private page switches to its workspace. The staff bar and the editing pencils show only in the Staff workspace; "Editing mode" needs Catalog or Content. **Orders desk:** lists by permission (`queuesOf`: To check and To assign = Orders, Not paid yet = Payments, Ready to pay out = Payouts); support reads only; money tiles need Payments, Payouts or Reports. **Team leaders** get `TeamDesk.tsx` from the new `team_orders()` (job reference, no client, no prices). 48 takes the order rows, chat, history, payments, proof files and login hints away from them, blanks client, notes and prices in `team_ledger`, and stops the booster-application bell for them. **One place to pay:** an order with a split (`order_shares`) is paid in the Team hub; `order_payout_problem` refuses "Pay booster" for it, and the hub does not offer an order without a split. **Not changed:** `review_booster_application` still allows leaders in the database, Discord posts still show totals, support can still write in the order chat. Tests: `test_role_matrix.sql` section 7, `tests/e2e/workspaces.spec.ts`.

> **2026-12-31: roles and routing, phase 3 of 5, is LIVE.** Merged and deployed (35e928d); website only, no SQL. **`src/lib/access.ts` is the ONE table** of who may open what (`canOpen`, `homeFor`, `workspacesOf`, `canBuy`, `safeNext`, `tabsOf`, `closedBecause`): menus, staff bar, tabs, guard and the after-sign-in redirect read it; add a page there or it is closed to everybody. **`RoleGate`** replaced `StaffGate`: nothing private mounts before it says yes; signed out → `/login/?next=…`; wrong role, suspended and two-factor each get one sentence and a button. The store has `meFor` (whose roles these are) and `meFailed`. **Landing:** only the sign-in page redirects (safe `next` → last workspace on this device, `gh_workspace` → first page of the role); the pop-up stays on the page. **Two-step sign-in** moved to `/two-factor/` (`/roles/?tab=security` forwards); the site rule is Members → Sign-in rule. **Sign-out** clears cached private data and the saved chat. **Decided here:** `/jobs/` and `/me/profile/` stay open to team leaders too, because the database lets every team member take jobs; leaders lost the Reviews page and the Booster applications tab (the owner's table), while the database still allows them both and `38_application_notify.sql` still sends them a bell link to that tab (phase 4). Editing buttons need Catalog or Content; a team rank is not enough. **Trap:** a Windows build names Next's prefetch files differently from Linux; without `nested()` in `tests/e2e/support/serve.mjs` an early redirect sometimes shows a blank page locally (the live site has the right names). Tests: `tests/unit/access.test.ts`, `tests/unit/role-gate.test.tsx`, `tests/e2e/routing.spec.ts`.

> **2026-12-31: roles and routing, phase 2 of 5, is LIVE.** Website merged and deployed (4e3d152), `47_buyer_key_and_booster_privacy.sql` applied. Still open: the owner runs `read_only/47_open_guest_orders.sql` and the live test list. **Buyer key:** a guest order has a random key made by the browser (`src/lib/order-keys.ts`, header `x-order-key` added in `lib/supabase/rpc.ts`); the database keeps only its sha256 in `order_keys`. `order_client_ok(o)` is the ONE check for "may act as the buyer": the account, or the key. The code alone gives `order_card(o, false)`: game, stage, dates (`limited: true`). Private link: `/track/?code=…#k=…`. Lost link: sign in with the confirmed e-mail of the order (keep "Confirm email" ON in Supabase Auth) or `admin_attach_order` (Orders permission, Orders desk → order details). **Boosters:** `my_jobs()` returns a fixed list of fields (no contacts, code, total); chat, game login and history are in `/jobs/` (`job_chat`, `job_chat_post`, `job_history`); boosters read no `orders`, message or event rows; `/dashboard/` and `/hub/` send plain boosters to `/jobs/`; hub functions refuse them. **Discord** posts show the J-reference (Edge Function unchanged). It also closes an older hole: any signed-in account could call the inner helper `admin_order_lock` and read a whole order by its id. Tests: `supabase/tests/test_role_matrix.sql` section 6, `tests/unit/order-keys.test.tsx`, `tests/e2e/roles-privacy.spec.ts`. Next: phase 3 (routing), only when the owner says "start phase 3".

> **2026-12-31: roles and routing, phase 1 of 5, is LIVE.** Migration `46_roles_money_and_permissions.sql` was run by the owner (probe: the new functions exist). Splits, finalizing, payout batches, fees and the history import need the Payouts permission (team leaders only read them); Discord paid/unpaid needs Payments. Nobody assigns, checks, sends back, confirms or pays a job they are part of: other admins are refused, the owner must write a reason (order event `own_job` + audit `order.own_job`). Boosters can't place orders (trigger `orders_no_booster_buyer`; screens use `canBuy` in `src/lib/access.ts`). A marketplace refund now creates a waiting `refunds` row and the seller can't be paid meanwhile. A Payouts-only admin can use the Orders desk and the Team hub. It also fixes a bug from 43: a SIGNED-IN client could not accept a booster's custom link. Tests: `supabase/tests/test_role_matrix.sql`, `tests/e2e/roles-money.spec.ts`. Phases 2 to 5 (privacy, routing, workspaces, docs) are not started.

> **2026-12-28: batch 5 of Phase 14 (spending points at checkout) is LIVE.** Migration `45_points_at_checkout.sql` was run by the owner (probe: the new functions exist). A client can pay part of an UNPAID BOOSTING order with boosting points (1000 points = $1.00, at most 50% of the order, steps of 100), on the order page and on the order-sent screen; they can take the points back until it is paid. Owner decisions: the HOUSE pays the points (the booster is paid on the price before points, the house commission is reduced by the points), boosting points only. The owner approved it. The total on the order is what the client pays (PayPal, refunds read it); `orders.points_value` is the part points paid. A cancelled unpaid order and a full refund give the points back. NOT built: spending marketplace points (a seller would carry the cost, needs the owner OK), admin screen for the cap (setting `points_settings.max_percent_boosting`), perks beyond points.
>
> **2026-12-28: batch 4 of Phase 14 (client ranks and points) is LIVE.** Migration `44_client_points.sql` was run by the owner (probe: `my_client_status` exists). One client rank for boosting and marketplace together from lifetime spend (Bronze 0, Silver 100, Gold 300, Platinum 2000, Diamond 10000), points per $1 10/20/30/40/50 by the rank held BEFORE the order, earned when an order is confirmed (client, admin, or auto), separate boosting and market balances, taken back on full refund (all left) and partial refund (same share). Shown on My orders. NOT built yet: spending points at checkout (1000 points = $1 boosting / $0.50 market; touches create_order and the market order function, needs the owner OK first), perks beyond points (promotions, priority support, VIP offers), admin screen to adjust points or tiers.

> **2026-12-27: batch 3 of Phase 14 (ranks and custom links) is LIVE (owner ran 43, merged).** Migration `43_ranks_and_custom_links.sql` (not run on live). Ranks: Pro/Elite/Legendary, every booster starts Pro, admin (Payouts or Teams) sets it in Members → Jobs; Legendary share is a setting (default 65); an own share beats the rank. Custom links: a booster makes a link with their own price (Jobs → Custom links); the client opens /offer/?t=TOKEN, an order is made for that booster and paid first; fixed 70/30 (setting custom_link_share_percent). A link works once, for 7 days. Not built yet: client points/ranks, seller ranks, ID/selfie checks, public rank badge on booster profiles.

> **2026-12-24: batch 2 of Phase 14 finished on branch `phase-14-batch-2` (LIVE: owner ran 41 and 42, merged).** Migration is `42_team_applications_and_roles.sql` (not run on live). Also: orders table restyle, team application form with games drop-down, Members "Make booster/seller", phone fix for the sign-up and apply choices. 41 was fixed to ignore Windows line endings when it looks for the old draft text; owner should run 41 again (safe).

> **2026-12-24: branch B `polish-legal-ui` (LIVE: owner ran 41, merged as 9d6a8c3, deploy green).** Adds `41_legal_pages.sql` (Terms of Service, Refund Policy, Privacy Policy as hidden draft pages, never overwrites edits), the footer no longer says "coming soon", the checkout says "By paying you agree to the Terms and Refund Policy" once those pages are shown, and BUG-20 (`/trust/` layout on phones) is fixed (wrapper class renamed to `trust-admin`, 44 px targets). **State of the project:** live = 01–40 (after 41: 01–41). Done: Phases 1–13, fix 39, Phase 14 money (40). **Open:** T-06 sandbox payments (owner); paste the new `payments` function only with T-06; fill the legal placeholders (`[COMPANY LEGAL NAME]`, `[CONTACT EMAIL]`, `[COUNTRY]`, `[REFUND TIMING…]`, `[CRYPTO REFUND DETAILS…]`, `[LIABILITY, GAME PUBLISHER RULES AND GOVERNING LAW…]`, `[RETENTION PERIODS…]`), read the three pages and press Show in Admin → Pages; unmerged `phase-14-batch-2` (its file `42_team_applications_and_roles.sql` must be renumbered to 42+ and its table restyle and phone fix are not live). **Next migration: 42.**

> **2026-12-19: Phase 14 money (`40_booster_share_and_money.sql`). LIVE (the owner ran 40; merged as `0908e0c`; the Pages deploy was green; live = 01–40). The new `payments` function is NOT pasted (waits for T-06).** Booster share default 60% of the amount paid (own share per booster: Members → Jobs; only orders first paid after 40); protection 4 days; PayPal partial refunds stay partial (BUG-18, needs the new `payments` function, paste only with T-06); dashboard "Confirm for buyers" (one Discord message). 39 is live. Read-only checks that went with 40: `supabase/read_only/40_*.sql`. Next migration: **41** (the unmerged `phase-14-batch-2` branch also has a file numbered 40: renumber it). The older lines below about open share/protection decisions are superseded.

> **The platform owns the catalog, pricing, customer relationships, orders, payments, and financial operations. Boosters
> only execute assigned platform orders. Boosters cannot create services, listings, or prices.**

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

## 1. Current project snapshot

| Item | Value |
|---|---|
| Report date | 2026-12-19 (Africa/Cairo), refreshed with fix 39. Older rows below the latest checks are history |
| Project | Gamers House (package name `gamers-house`, version `9.0.0`) |
| Repository | `github.com/wickyanalytics/Gamer-shouse-Platform`, branch `main`. First inspected at commit `d2f9d51` (2026-12-11 00:09 +02:00); refreshed 2026-12-12 at `3e72792` (seller marketplace phase 3). Phase 4 (buyers, `c3713c6`) was merged into `main` in a later pull request |
| Live site | `https://wickyanalytics.github.io/Gamer-shouse-Platform/` (GitHub Pages, static export). Reachability of this commit: NEEDS VERIFICATION |
| Repository structure | `src/app` (routes), `src/features` (feature modules), `src/components`, `src/lib`, `src/styles`, `src/types`, `src/data/seed.json`, `supabase/` (SQL 01–39, `functions/`, `tests/`, `read_only/`, `catalog/`), `tests/` (unit, e2e, a11y, fixtures), `tools/`, `scripts/`, `docs/`, `.github/workflows/deploy.yml` |
| Frontend | Next.js ^16.5.1 (App Router, `output: "export"`), React ^19.3.1, TypeScript ^6.0.3 strict, Tailwind CSS ^4.3.3, Radix UI, TanStack Query ^5.108.7, Zustand ^5.1.0, react-hook-form ^7.93.0, DOMPurify |
| Backend | Supabase: PostgreSQL (RLS + `security definer` RPCs), Edge Functions (Deno) `captcha`, `payments`, `discord`, `support`; supabase-js ^2.120.0. No Node server |
| Database | PostgreSQL on Supabase project ref `lheplpdetvmlyhgcxkaq`. 39 SQL files (01–39). Live: 01–36 and 38 (checked 2026-12-19); 37 and 39 wait for the owner. See `supabase/APPLIED.md` |
| Authentication | Supabase Auth: email + password, optional TOTP MFA, optional Cloudflare Turnstile captcha |
| Storage | Supabase Storage: public bucket `site` and private bucket `order-proofs` (migration 20: proof and payout screenshots) |
| Realtime | Supabase Realtime on `chat_threads`, `chat_messages`, `runs` |
| Payments | PayPal Orders v2 + NOWPayments (crypto) through the `payments` Edge Function; sandbox/live switch in admin. **Not production-verified** |
| Application status | Live: catalog, cart, checkout, order tracking, pay-first, job board with applications, admin proof check, buyer confirmation and payout gate, password reset, in-app notifications, money ledger, refunds, spam limits, support chat, roles, reviews, problem reports. The seller marketplace is built but switched off (`features.marketplace`). PayPal and crypto are off on live (payment by hand); the `support` AI function is not deployed |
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
| Fix 39 checks (2026-12-19, local, no Postgres server) | `npm run test:sql:lite` (01–39, 08+ twice, incl. new `test_refund_disputes.sql`), typecheck, lint and `npm test` (250 passed, 82 skipped without `GH_TEST_DB`) passed. Browser tests (`E2E_PGLITE=1`, desktop + mobile): a11y staff 8/8; dashboard, refunds, payout gate, trust admin, journey, commerce and jobs specs all passed (two mobile ones after the test was changed around BUG-20). Other specs not rerun |
| Latest change | **Fix 39 (2026-12-19):** a problem report decided with a refund opens a waiting refund instead of marking the order refunded; partial refunds are recorded by hand with a ledger entry; admin "Confirm for buyer"; the a11y staff test is split per screen width (it was only too slow) |
| Highest-priority blocker | Owner: run 39 (it contains 37). Then the launch check (`LAUNCH_CHECK.md`) and the sandbox payments (T-06). New migrations start at **`40_`** |

**Feature matrix:** `IMPLEMENTATION_STATUS.md` (rows for Phases 1–13 were updated on 2026-12-19; the totals and the old 68% estimate were not recounted).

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

1. BUG-20: the `/trust/` pages lay out wrongly (cards cut off on a phone).
2. BUG-18: a refund sent from the provider's own screen (even a partial one) marks the whole order refunded. MUST fix before PayPal is switched on (T-06).
3. Payments not verified end to end (T-06).
4. Turnstile secret rotation not confirmed (SEC-7).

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

1. Owner: run 39 (it contains 37), then `LAUNCH_CHECK.md` and `T06_SANDBOX_CHECKLIST.md`.
2. BUG-18 (payment behaviour: ask first).
3. The rest of Phase 14 (ranks and booster shares, 4-day warranty, custom-service links, client points, seller ranks, verification). See the Phase 14 section at the end. Full backlog: `REMAINING_TASKS.md`.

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

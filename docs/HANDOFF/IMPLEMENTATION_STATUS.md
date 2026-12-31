# Implementation status (feature matrix)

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

Generated 2026-12-11 from repo `wickyanalytics/Gamer-shouse-Platform` @ `d2f9d51` (the code on GitHub, migrations 01–18).
**Refreshed 2026-12-12** against the repo at `3e72792` (migrations 01–22) by reading code and SQL. Rows that this refresh checked and found still true are unchanged; rows it changed are marked in the text. Test results and counts below are from the 2026-12-11 runs and were not re-run.
Live Supabase could not be reached from the inspection sandbox, so anything that depends on what was actually run in the
live database or set in the Supabase dashboard is marked NEEDS VERIFICATION.

> **Update 2026-12-19:** rows touched by Phases 1–13 and fix 39 were brought up to date. Live = 01–36 and 38 (37 and 39 wait for the owner). Rows not listed there date from 2026-12-12.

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

**Statuses:** IMPLEMENTED · PARTIALLY IMPLEMENTED · UI ONLY · BACKEND ONLY · MOCKED · BROKEN · NOT IMPLEMENTED · NEEDS VERIFICATION
**Priority** (of the missing work): P0 critical · P1 core MVP · P2 operational · P3 later · – nothing to do.

> Update 2026-12-11: `19_pay_first.sql` (payment before service) and `20_closeout.sql` (admin-only completion with proof
> and payout screenshots) and their screens are now **in the repo**. The owner ran 19 and 20 on live Supabase on 2026-12-11 (confirmed by query).
> `21_no_zero_orders.sql` and `22_seller_market.sql` are in the repo and must be run by the owner (21 first, 22 refuses to run without it) before they are relied on. Not confirmed live as of 2026-12-12.

## A. Project foundation

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Application architecture | IMPLEMENTED | Next.js 16 App Router, `src/app/(store)`, `src/app/(staff)`, `next.config.ts` (`output: "export"`) | – | – |
| Environment configuration | PARTIALLY IMPLEMENTED | `.github/workflows/deploy.yml` reads 3 Actions variables; `src/lib/env*` + `tests/unit/env.test.ts` | `.env.example` is **not in the repo** (it was in the delivery zip; GitHub web upload drops dotfiles) | P2 |
| Supabase connection | IMPLEMENTED | `src/lib/supabase/client.ts`, `build-client.ts` (build falls back to `src/data/seed.json` when Supabase is unreachable) | Live connection NEEDS VERIFICATION by the owner | – |
| Database migrations | IMPLEMENTED | `supabase/01` to `39`, idempotent, tested by `npm run test:sql:lite` (also run by GitHub before each deploy) | No migration history table; `supabase/APPLIED.md` is kept by hand | – |
| Shared utilities | IMPLEMENTED | `src/lib/*`, `src/lib/supabase/rpc/*.ts` (typed RPC wrappers), `src/features/pricing/lib/*` | – | – |
| Error handling | PARTIALLY IMPLEMENTED | SQL `raise exception` with plain messages, shown as toasts; `ok()` helper in `table-writes.ts` | No error boundary reporting or monitoring service | P2 |
| Logging | PARTIALLY IMPLEMENTED | `audit_log` (triggers on money, roles, teams, catalog), `order_events`, `payment_events`, `chat_events` | No app/runtime log collection (Edge Function logs only in Supabase dashboard) | P3 |
| Validation | PARTIALLY IMPLEMENTED | Server side in RPCs (`create_order`, `opt_price`, `submit_review` …); client react-hook-form | zod was removed for bundle size; client validation is ad hoc | P3 |
| Reusable UI components | IMPLEMENTED | `src/components/ui/*` (Button, Icon, Drawer…), Radix dialogs/popovers/tabs, `src/styles/tokens.css` | – | – |

## B. Authentication and RBAC

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Registration | IMPLEMENTED | `src/features/auth/actions.ts` `signUp`, `/signup`, `handle_new_user` → `profiles`; sign-up at checkout `CheckoutDialog.tsx` | – | – |
| Login | IMPLEMENTED | `actions.ts` `signIn` (`signInWithPassword`, optional Turnstile captcha), `/login` | – | – |
| Logout | IMPLEMENTED | `actions.ts` `signOut`, header menu, `AdminBottomBar.tsx` | – | – |
| Password reset | LIVE (Phase 5, 2026-12-19); needs the Supabase redirect URL | "Forgot your password?" in the sign-in form (`requestPasswordReset`, same answer for any address) → e-mail link → `/reset/` (`ResetPage`: new password twice, expired-link message). `tests/unit/auth-state.test.tsx`, `tests/e2e/auth-state.spec.ts`, `tests/a11y/pages.spec.ts` | Owner: add `…/Gamer-shouse-Platform/reset/` to Supabase → Authentication → URL Configuration → Redirect URLs; check the e-mail template and sender | P1 |
| One "who am I" call | LIVE (Phase 5; 30 ran) | `30_my_context.sql` `my_context()`: user, platform flag, team role, `my_access()`, memberships, profile, booster games/workload, seller status in one answer; `features/auth/me.ts` loads it under `["me", uid]` and falls back to the five older calls; refreshed on auth events, focus and every minute (A1, A2, A3). `test_my_context.sql`, `tests/unit/auth-events.test.tsx` | `useCtx` still derives its flags in the browser (the database enforces everything) | – |
| Order query layer | LIVE (Phase 5) | `features/orders/api.ts`: key factories (`orderKeys`, `jobKeys`), one `ordersQuery`, `useOrderRefresh`, `useOrderAction` (a `useMutation` that refreshes and toasts); `lib/poll.ts` (one polling policy) (A5) | Other features (support, market, roles) keep their own keys | – |
| Notifications (T-18) | LIVE (Phase 6; 31 ran) | `31_notifications.sql`; bell in the header (`features/notifications/Bell.tsx`, `lib/supabase/rpc/notifications.ts`): list, unread count, mark one / all read; polls every 30 s and on focus. `test_notifications.sql`, `tests/unit/bell.test.tsx`, `tests/e2e/journey.spec.ts` | No e-mail (owner picks a provider); no browser push; old messages are never deleted | P1 |
| Full-journey test | LIVE (Phase 6) | `tests/e2e/journey.spec.ts`: the whole loop, desktop + mobile, against the real SQL | The payment webhook is mocked (`payment_status = 'paid'`); the admin accept, proof upload and check go straight to the database functions | – |
| Money ledger (T-11) | LIVE (Phase 7; 32 ran) | `32_ledger.sql`; `features/ledger/Ledger.tsx` (booster tab **My earnings** on `/jobs/`; staff **Money ledger** at `/trust/ledger/`), `lib/supabase/rpc/ledger.ts`. `test_ledger.sql`, `tests/unit/ledger.test.tsx`, `tests/e2e/journey.spec.ts` (step 7) | Record only; refunds are not triggered from the ledger (T-16); booster payout requests (T-17) and the `/hub` team balances still use the older `payout_batches` system | P1 |
| Refunds (T-16, full only) | LIVE (Phase 8); PayPal sending still needs the `payments` function re-deployed | `33_refunds.sql`; `features/refunds/Refunds.tsx` (`/trust/refunds/`), `lib/supabase/rpc/refunds.ts`, `paymentRefund` in `lib/supabase/edge.ts`; Edge Function door `action: refund` in `functions/payments/core.js` (+ regenerated `paste-in-dashboard.ts`). `test_refunds.sql`, `tests/unit/functions/payments.test.js`, `tests/e2e/refunds.spec.ts` | Partial refunds still by hand; NOWPayments has no refund API here (by hand); the real PayPal refund call is untested until T-06 sandbox passes | P1 |
| Email verification | NEEDS VERIFICATION | Code handles both cases (`signUp` returns `signedIn:false` when confirmation is on) | Depends on Supabase dashboard "Confirm email" setting and redirect URLs (pending item) | P1 |
| Password recovery | IMPLEMENTED (live) | `features/auth/actions.ts`, `/reset/` (Phase 5) | The owner's live e-mail test is still to do | – |
| Session handling | IMPLEMENTED | supabase-js browser session; `src/features/auth/AuthBootstrap.tsx` (`onAuthStateChange`), `features/auth/store.ts` | – | – |
| Supabase SSR authentication | NOT IMPLEMENTED | By design: static export has no server; sessions are client-side only | Not needed while on GitHub Pages | – |
| Profiles | IMPLEMENTED | table `profiles` (own read/update RLS), `/account`, `/me/profile` (booster public profile) | – | – |
| User roles | IMPLEMENTED | `platform_roles` (owner/admin/support + perms), `team_members` (owner/admin/booster), `10_roles.sql` | – | – |
| Admin permissions | IMPLEMENTED | `has_perm()`, `preset_perms`, `mfa_ok()` requires TOTP for owners/admins/team leaders when the MFA rule is on, `/roles` | – | – |
| Booster permissions | IMPLEMENTED (live) | 18, 25, 27, 34: job buttons only; a booster reads only their own orders and shares | – | – |
| Protected routes | IMPLEMENTED | Client gates (`src/features/admin/StaffGate.tsx`, page-level checks); real enforcement is RLS + RPC checks | – | – |
| RLS enforcement | IMPLEMENTED | RLS is on for all 49 public tables; 79 policies (see `DATABASE_STATUS.md`) | Some policies too broad (see Security) | P0 |
| Privilege-escalation prevention | IMPLEMENTED | `set_platform_role`, owner-transfer guard, `profiles` cannot set role; `supabase/tests/test_roles.sql` passes | – | – |
| Two-factor (TOTP) | IMPLEMENTED | `actions.ts` `mfa.enroll/challenge`, `/two-factor`, `set_mfa_required` | – | – |

## C. Games and catalog

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Games management | IMPLEMENTED | `items` kind `game`; admin editors `src/features/catalog/editor` | – | – |
| Categories management | IMPLEMENTED | `items` kind `category` | – | – |
| Services management | IMPLEMENTED | `items` kind `service`; `save_catalog_rows`, `import_catalog` (`11_catalog.sql`), `/admin/catalog/import`, `/admin/catalog/bulk` | – | – |
| Service details | IMPLEMENTED | `/service/[id]`, `src/features/product` | – | – |
| Service media | PARTIALLY IMPLEMENTED | Image URLs in `items.data`; public bucket `site` (`01_schema.sql:376`) | No gallery/video model; no media library | P3 |
| Service options | IMPLEMENTED | Option text grammar parsed by `opt_parse`/`opt_price` (SQL) and `src/features/pricing/lib` (JS); parity test `tests/unit/options-parity.test.ts` | – | – |
| Dynamic service configuration | IMPLEMENTED | Ranges `"Name: range MIN-MAX step N @ RATE"`, add-ons `"+Group: A +5 | B +10%"` (`09`, `11`, `13`) | – | – |
| Admin catalog management | IMPLEMENTED | Writes need `catalog` perm (`items perm *` policies) or team admin | Team admins can also edit their team's items (business-model conflict D1) | P1 |
| Public catalog pages | IMPLEMENTED | `/`, `/game/[slug]`, `/service/[id]`, statically pre-rendered + refreshed in browser | – | – |
| Scheduled runs (raids) | IMPLEMENTED | `runs`, `run_bookings`, `save_run`, `delete_run` (`13_runs_checkout.sql`), `src/features/runs` | Team leaders set run prices (conflict, S5) | P1 |

## D. Pricing engine

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Base pricing | IMPLEMENTED | `items.data.price`, `create_order` reads DB price | – | – |
| Option-based pricing | IMPLEMENTED | `opt_price()` | – | – |
| Quantity-based pricing | IMPLEMENTED | Range options, qty caps in `create_order` | – | – |
| Add-ons | IMPLEMENTED | `opt_addon()` (`13`) | – | – |
| Discounts | PARTIALLY IMPLEMENTED | `discount_codes` (percent, max uses, min total, expiry) | Percent only; per team, not platform-wide; uses counted at order creation (S6) | P1 |
| Coupons | PARTIALLY IMPLEMENTED | `check_discount` RPC, checkout field | No per-customer limit, no `coupon_usages`, no fixed amount | P2 |
| Currency | UI ONLY | `src/features/pricing/lib/money.ts`: display currency only; charges are USD (`payments.currency check = 'USD'`) | Fine for MVP; document it to customers | P3 |
| Server-side price calculation | IMPLEMENTED | `create_order` / `create_order_checked` compute totals in SQL; browser price is ignored | – | – |
| Price validation | IMPLEMENTED | Triggers `orders_freeze` / `orders_guard` stop later edits of `items/subtotal/total` | – | – |
| Quote generation | PARTIALLY IMPLEMENTED | Staff quote in chat (`chat_quote_order`, 21); cart shows JS-computed price (same parser, parity-tested) | Server breakdown RPC before checkout (T-13) | P2 |
| Historical pricing snapshots | IMPLEMENTED | `orders.items` JSON snapshot + `subtotal`, `discount_code`, `discount_percent`, `total` | – | – |
| Services without a fixed price | IMPLEMENTED | `21_no_zero_orders.sql`: trigger `orders_need_prices` refuses customer lines without a price; site shows "Ask for a price" (opens support chat with the service named, `askForPrice` in `chat/widget/state.ts`); staff set a price in the inbox → `chat_quote_order` (Orders/Catalog perm, logged as order event `quote`) | Needs SQL 21 live. Homepage "describe what you need" requests (no services) still create $0 requests | P2 |

## E. Customer experience

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Public homepage | IMPLEMENTED | `src/features/homepage`, HOME_SECTIONS; redesign stages 1–8 are in the repo (home, `/boosting/`, `/games/`, `/marketplace/`, game and service pages, sign-in, track, account, checkout) | Owner feedback was applied in Stage 8 (2026-12-11); the old "50% happy" remark (Stage 2) is out of date. Remaining: owner check of staff screens, delete the legacy CSS the stages replaced | P3 |
| Design system (Arcade House) | IMPLEMENTED | Stage 1 (2026-12-11): tokens in `src/styles/tokens.css`, components in `src/styles/arcade.css` (`ah-` classes), style board on `/design`, audit in `docs/DESIGN_SYSTEM.md`. Stage 2 (2026-12-11): shared Button, Card, Badge, Tabs, Chip, Dialog, Drawer, fields and the shell (`src/styles/shell.css`) use it. Stage 3 (2026-12-11): simple home, new `/boosting/`, `/games/`, `/marketplace/` pages (`src/styles/pages.css`). Stage 4 (2026-12-11): game and service pages (`src/styles/boosting.css`). Stage 6 (2026-12-11): sign-in, track, account, checkout, profiles, 404, staff toggles (`src/styles/rest.css`). Stage 7 (2026-12-11): dead CSS removed, bundle back under budget, loading states. Stage 8 (2026-12-11): owner feedback: interactive house on Home, new Boosting hero and How it works, G2G-style Marketplace shell, Team & roles renamed Members with filters and a details dialog per person, help-center chat (Home / Help / Messages) | Owner: fix CNT-1/CNT-2 in admin; check staff screens signed in and all other pages to it, then delete the legacy CSS it replaces | P3 |
| Seller marketplace | IN PROGRESS | Owner's rules (2026-12-11): admins run games/categories, approved sellers set their own prices, offers live at once (admins can hide), buyer pays the site first, 10% commission, seller paid after buyer confirms or a 3-day protection period with no dispute. Phase 1 database `supabase/22_seller_market.sql` + `tests/test_seller_market.sql`. Phase 2 admin: Members → Marketplace tab (`src/features/roles/MarketAdmin.tsx`: seller applications, sellers & payouts, games & categories, offers, commission & protection) and the Members "Sellers" filter. Phase 3 seller page `/sell/` (`src/features/sell/`): sign in → apply (or see/withdraw the application, re-apply after a rejection) → approved: money on hold / ready / paid, offers (add, edit, pause, remove; live "you receive" after commission), sales (buyer details, mark delivered with a note, messages with the buyer; no buyer contact details), shop name and payout details; linked from My orders and the Marketplace page; screenshots `docs/design/shots/seller/`. **Phase 4 (buyers)** (commit `c3713c6`, merged into `main` with the 2026-12-12 PR): `/marketplace/` shows live offers from `market_offers` (filters: kind, game, category, region, budget, search, sort; buyers see them once `features.marketplace` is on, staff with Catalog/Users see a "Staff preview" before), `BuyDialog` (sign-in required, quantity inside the offer's limits, delivery details, anti-spam pass, `market_buy` → track page to pay), and on the track page `MK-` orders get `MarketPanel` (seller, delivery note, auto-complete date, "I received it" = `market_confirm`, two-step cancel while unpaid = `market_cancel_unpaid`) instead of the boosting text and vault; seller messages are labelled in the order chat. Tests `tests/unit/marketplace-buy.test.tsx`. | Owner: run 21 then 22 in SQL Editor; switch `features.marketplace` on when real offers exist | P1 |
| Games browsing | IMPLEMENTED | `/game/[slug]`, `src/features/game` | – | – |
| Service browsing | IMPLEMENTED | `ServiceList.tsx`, sort/filters | – | – |
| Service configuration | IMPLEMENTED | Build box in `src/features/product` | – | – |
| Price breakdown | PARTIALLY IMPLEMENTED | Client-side breakdown | Server quote (see D) | P1 |
| Checkout | IMPLEMENTED | `src/features/checkout/CheckoutDialog.tsx` (3 steps), `create_order_checked` (Turnstile) | – | – |
| Payment flow | PARTIALLY IMPLEMENTED | `payment_start` + Edge Function `payments` (PayPal Orders v2, NOWPayments) | Mode (sandbox/live) set in admin; live keys and live mode NEEDS VERIFICATION. Not production-verified | P0 |
| Customer dashboard | PARTIALLY IMPLEMENTED | `/account` (My orders, profile) | No dedicated dashboard with payments/receipts | P2 |
| Order history | IMPLEMENTED | `my_orders` RPC | – | – |
| Order details | IMPLEMENTED | `/track?code=` (`track_order`), order chat, payments list | – | – |
| Order tracking | IMPLEMENTED | `track_order`, old `#/track/` links redirected (`HashRedirect.tsx`) | – | – |
| Customer profile | PARTIALLY IMPLEMENTED | `profiles` (name, discord); `set_my_discord_id` | No profile edit for email/password from the site | P2 |
| Support | IMPLEMENTED | Chat widget `src/features/chat`, SQL menu bot (`15_chat_menu_bot.sql`), staff inbox `/support`, optional Claude AI (`support` Edge Function) | – | – |

## F. Orders

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Order creation | IMPLEMENTED | `create_order`, `create_order_checked`, `chat_create_order` | – | – |
| Order number generation | IMPLEMENTED | `PREFIX-` + 8 random hex (`teams.code_prefix`, `01_schema.sql:243`) | – | – |
| Order items | PARTIALLY IMPLEMENTED | JSON array `orders.items`, no `order_items` table | Acceptable; a view could expose rows for reporting | P3 |
| Selected options | IMPLEMENTED | Picks stored per line in the snapshot | – | – |
| Pricing snapshots | IMPLEMENTED | See D | – | – |
| Order statuses | IMPLEMENTED in repo (not live) | `status` + `payment_status` as before, plus one `orders.stage` kept in sync by the database (`26_order_stage.sql`, Phase 2): awaiting_payment, open, applied (reserved), assigned, in_progress, proof_review, changes_requested, awaiting_customer, completed, paid_out, disputed, cancelled, refunded. Market orders keep NULL. `StageBadge` on track page, My orders and the staff dashboard (filter by stage) | Live after the owner runs 26. No REFUND_PENDING (refund flow T-16) | P1 |
| Status transition validation | IMPLEMENTED | `orders_guard`, `orders_perm_guard`, `orders_zzz_lockdown` (18), `orders_zzzz_pay_first` (19), `orders_zzzzz_finish_guard` (20), `orders_zzzzzz_admin_guard` (25). Phase 2 (26, in repo): `assert_stage(order, stages)` helper with a plain-English error (not wired into any existing function: same rules as before), and `order_view` / `order_views` / `order_view_code` return `actions`, the buttons the caller can already use; the dashboard and track page draw buttons from it | No transition table; `assert_stage` to be used by Phase 3+ functions | P1 |
| Order events | IMPLEMENTED | `order_events` via triggers, Discord posts. Phase 2 (26, in repo): `order_events.actor_id` filled from `auth.uid()` on every new event (NULL for the database/Discord bot and for old rows) | Not shown in the UI yet | P2 |
| Cancellation | PARTIALLY IMPLEMENTED | Staff set `cancelled`; run seats released | No customer-initiated cancel request; no automatic refund link | P2 |
| Completion | IMPLEMENTED | `20_closeout.sql`: booster `submit_job_proof` → admin `review_order_proof` (Checked) → `record_payout` (Paid + screenshot) → Completed; `Closeout.tsx`; `complete_job` now only says "use Send proof" | – | P0 |
| Buyer confirmation and protection period | IMPLEMENTED (29 live; admin confirm in 39, not live) | 29: confirm or auto-confirm; 39: `admin_confirm_for_buyer` | Days: owner decision open (3 in code, 4 decided in Phase 14) | P1 |
| Attachments | PARTIALLY IMPLEMENTED | Private bucket `order-proofs` + `order_proofs` table (20) for proof and payout screenshots | Customer/dispute attachments still missing | P2 |
| Disputes | IMPLEMENTED | `disputes`, `open_dispute`, `resolve_dispute`, `/trust/disputes` (`16_trust.sql`) | Refund is recorded only (see K) | P2 |
| Order deletion protection | IMPLEMENTED (LIVE 2026-12-12) | `23_archive_only.sql`: restrictive delete policy + `orders_no_delete` trigger; `admin_archive`/`admin_unarchive` (Orders permission, order event); dashboard Archive/Unarchive. A team with orders or payouts can't be deleted | Browser test of the new dashboard flow still to be run | P0 |
| Admin order actions through functions | IMPLEMENTED (LIVE 2026-12-12) | `25_admin_order_rpcs.sql`: `admin_assign`, `admin_mark_paid` (note required), `admin_cancel`, `admin_reopen`; trigger `orders_zzzzzz_admin_guard`; typed wrappers in `rpc/orders.ts`; dashboard uses them (direct write only for `staff_notes`) | Discord paid/unpaid buttons still bypass (service role) | P1 |
| Customer claims guest order | IMPLEMENTED | `claim_order` fixed in `18_lockdown.sql` (was broken before) | Live NEEDS VERIFICATION (18 run?) | – |

## G. Booster management

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Booster application | IMPLEMENTED | `ApplyDialog.tsx` → `apply_as_booster`; `booster_applications` | – | – |
| Booster profile | IMPLEMENTED | `booster_profiles`, `/me/profile`, public `/booster/[slug]` | – | – |
| Application review | IMPLEMENTED | `RolesPage.tsx:266` → `review_booster_application` | – | – |
| Approval / rejection | IMPLEMENTED | Same; approval adds team membership | No UNDER_REVIEW state | P3 |
| Documents | NOT IMPLEMENTED | No document upload or private bucket | Private `booster-docs` bucket + table | P2 |
| Game specialization | IMPLEMENTED (live) | `booster_profiles.games` decides which jobs a booster sees | – | – |
| Availability | NOT IMPLEMENTED | No availability column/table | Add to `booster_profiles` | P2 |
| Booster dashboard | IMPLEMENTED | `/dashboard` (scoped by 18), `/hub` | – | – |
| Assigned jobs | IMPLEMENTED | "orders booster scope" policy, `OrderList.tsx` | – | – |
| Job accept / reject | IMPLEMENTED (live) | 27: apply, accept, decline, release requests; `/jobs/` | – | – |
| Order progress | PARTIALLY IMPLEMENTED | Status + order chat + staff notes | No progress % / milestones | P3 |
| Completion evidence | IMPLEMENTED | "Send proof" screenshot upload (`Closeout.tsx`, `submit_job_proof`) | – | – |
| Boosters cannot create services or set prices | PARTIALLY IMPLEMENTED | Plain boosters: no write policy on `items`, `discount_codes`, `runs` | **Team owners/admins can** insert/update `items` (`items admin insert/update` = `is_team_admin`), manage `discount_codes`, and `save_run` prices (D1) | P0 |

## H. Assignment

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Automatic assignment | NOT IMPLEMENTED | – | Later; manual first | P3 |
| Manual assignment | IMPLEMENTED | Dashboard assign, `bulk_assign`, `route_order` (between teams), Discord "claim" button (`discord` Edge Function) | – | – |
| Game qualification matching | IMPLEMENTED (live) | 27 `job_game_ok` | A booster with no games sees no jobs (by design) | – |
| Availability matching | NOT IMPLEMENTED | – | Needs availability (G) | P2 |
| Workload limits | IMPLEMENTED (live) | 27 `max_active_jobs` | – | – |
| Assignment history | IMPLEMENTED (live) | `order_applications`, `order_release_requests`, `order_events.actor_id` | – | – |
| Reassignment | IMPLEMENTED | Staff reassign; `release_job` | – | – |
| Concurrency protection | IMPLEMENTED | `start_job` uses `select … for update` (18) | No automated concurrency test | P2 |
| Duplicate assignment prevention | PARTIALLY IMPLEMENTED | Single `orders.assigned_to`; `order_shares` allows several boosters per order (by design for runs) | – | P3 |

## I. Payments and finance

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Payment provider integration | PARTIALLY IMPLEMENTED | `supabase/functions/payments/core.js` (PayPal + NOWPayments), `17_payments.sql` | Built and tested against sandbox logic only. **Not production-verified.** Live keys/mode NEEDS VERIFICATION | P0 |
| Payment initiation | IMPLEMENTED | `payment_start` (one-time ticket) → Edge Function creates PayPal order / NOWPayments invoice | – | – |
| Server-side verification | IMPLEMENTED | PayPal capture checked server side; "paid" only if full USD amount (`17_payments.sql:163`) | – | – |
| Webhook processing | IMPLEMENTED | `?hook=paypal` (verify-webhook-signature API), `?hook=crypto` (HMAC-SHA512 `x-nowpayments-sig`) | – | – |
| Webhook idempotency | PARTIALLY IMPLEMENTED | unique `(provider, provider_ref)`; duplicate payment flagged; `payment_events` keeps `event_id` | No unique constraint on event id | P2 |
| Refunds | IMPLEMENTED (33 live; 39 not live) | Refunds tab; refunds from problem reports; partial refunds by hand | BUG-18; PayPal sending needs the `payments` function re-deployed after T-06 | P1 |
| Commission calculation | PARTIALLY IMPLEMENTED | `calc_shares()`, `teams.house_percent` (**default 0**), `orders.house_percent`, `set_team_house` | Platform default commission not set (D6) | P1 |
| Booster earnings | PARTIALLY IMPLEMENTED | `order_shares`, `team_balances`, `team_ledger` (computed) | Not tied to paid + admin-completed | P1 |
| Financial ledger | IMPLEMENTED (live), record only | 32: append-only `ledger_entries`; 39 adds kind 'refund' | Payout requests (T-17) | P2 |
| Payout requests | NOT IMPLEMENTED | – | Booster requests payout | P2 |
| Payout approval | IMPLEMENTED (live) | `record_payout` after the check, the confirmation or protection period, and no open dispute or waiting refund | One rule for Pay booster and the Team hub from 39 | P1 |
| Financial history | PARTIALLY IMPLEMENTED | `payments`, `payment_events`, `team_ledger`, `audit_log` | Unified history view | P2 |
| Pay before service | IMPLEMENTED | `19_pay_first.sql`: new orders forced `upfront`; start/complete blocked while unpaid; booster job list hides unpaid jobs; checkout has no "pay after" choice | – | P0 |

## J. Communication

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Conversations | IMPLEMENTED | `chat_threads` (support), `order_messages` (per order) | – | – |
| Participants | PARTIALLY IMPLEMENTED | Roles per message (`client`/`team`/`admin`/`ai`/`system`/`internal_note`); no participants table | Booster ↔ customer is "team" side | P3 |
| Messages | IMPLEMENTED | `chat_post`, `chat_staff_post`, `post_order_message(_checked)` | – | – |
| Order-specific chat | IMPLEMENTED | `order_chat`, `order_messages`; rate limit 10/min for clients | Restrict reads to assigned booster + staff (now team staff) | P2 |
| Attachments | NOT IMPLEMENTED | – | – | P3 |
| Read receipts | PARTIALLY IMPLEMENTED | `unread_staff` / `unread_client` counters on support chat only | – | P3 |
| Realtime updates | IMPLEMENTED | Publication `supabase_realtime` adds `chat_threads`, `chat_messages` (`14`), `runs` (`13`) | Live publication NEEDS VERIFICATION | – |
| Notifications | IMPLEMENTED in-app (live) | 31, 38: bell; Discord posts as before | No order e-mails | P2 |
| Email notifications | NOT IMPLEMENTED | Only Supabase Auth emails | Order emails | P2 |
| Private conversation authorization | IMPLEMENTED | RLS "chat messages own or staff read"; guest key stored as sha256; internal notes hidden from clients | – | – |

## K. Reviews and disputes

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Reviews | IMPLEMENTED | `reviews`, `submit_review`, public `reviews_public` | – | – |
| Eligibility validation | IMPLEMENTED | `submit_review`: owner only, order `completed`, within `review_days` (`16_trust.sql:342-345`) | – | – |
| Review moderation | IMPLEMENTED | `review_moderate`, `review_reply`, `review_feature`, `/trust/reviews` | – | – |
| Dispute creation | IMPLEMENTED | `open_dispute` | – | – |
| Dispute evidence | NOT IMPLEMENTED | Text + linked chat thread only | Uploads (private bucket) | P2 |
| Admin dispute handling | IMPLEMENTED | `disputes_admin`, `resolve_dispute`, `/trust/disputes` | – | – |
| Refund / adjustment workflow | IMPLEMENTED (33 live; 39 not live) | See Refunds | One recorded refund per order | P2 |

## L. Admin dashboard

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Dashboard metrics | IMPLEMENTED | `platform_overview`, `/admin` | – | – |
| User management | IMPLEMENTED | `admin_users`, `set_suspended`, `account_status`, `/roles` | – | – |
| Booster management | IMPLEMENTED | `/roles` applications, `/hub` members, `booster_save`/`booster_delete` | – | – |
| Catalog management | IMPLEMENTED | See C | – | – |
| Order management | IMPLEMENTED | `/dashboard` (list/detail, assign, status, archive, notes) | – | – |
| Assignment management | PARTIALLY IMPLEMENTED | Assign / bulk assign / route | No queue or eligibility view | P1 |
| Payments | IMPLEMENTED | `payments_admin`, `/trust/payments`, `payment_settings_save` | – | – |
| Refunds | IMPLEMENTED (live; 39 not live) | `/trust/refunds/` | – | – |
| Commissions | PARTIALLY IMPLEMENTED | `set_team_house` per team | Platform default | P1 |
| Earnings | PARTIALLY IMPLEMENTED | `team_ledger`, `team_balances` in `/hub` | – | P1 |
| Payouts | PARTIALLY IMPLEMENTED | Payout batches in `/hub`; per-order "Pay booster" with screenshot (20) | Payout requests (T-17) | P1 |
| Coupons | IMPLEMENTED | Discount editor (per team) | Platform-wide coupons | P2 |
| Disputes | IMPLEMENTED | `/trust/disputes` | – | – |
| Reports | PARTIALLY IMPLEMENTED | `team_ledger`, `chat_usage_report`, `chat_export` | Sales/finance reports | P3 |
| Settings | IMPLEMENTED | Site item editor, `trust_settings_save`, `payment_settings_save`, `chat_settings_save`, Turnstile, Discord | – | – |
| Staff UI accessibility | IMPLEMENTED | `tests/a11y/staff.spec.ts` passes (fixed 2026-12-11 in `src/components/ui/Button.tsx`, BUG-0) | – | – |
| Audit logs | IMPLEMENTED | `audit_log` (owner read), shown in `RolesPage.tsx` | – | – |

## M. Security

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| RLS policies | PARTIALLY IMPLEMENTED | 79 policies on 01–18 (+ Phase 1: restrictive `orders never deleted`, `items need permission …`, `discounts need permission …`, `runs only open teams`; none dropped) | Team-admin write policies still exist, now narrowed by the restrictive ones (live since 2026-12-12) | P1 |
| Server-side authorization | IMPLEMENTED | 218 `security definer` functions, **all** with a fixed `search_path`; checks via `has_perm`, `is_team_admin`, `is_platform_admin` | – | – |
| Role validation | IMPLEMENTED | `test_roles.sql` | – | – |
| Sensitive data protection | PARTIALLY IMPLEMENTED | Game logins in Vault; boosters and Discord posts no longer see customer contacts (27, 34, 35) | Turnstile rotation (SEC-7) | P1 |
| Storage security | PARTIALLY IMPLEMENTED | Public bucket `site` (team admin or catalog/content/teams perm); private `order-proofs` (20) with signed reads | Booster docs bucket (T-19) | P2 |
| IDOR protection | IMPLEMENTED | Orders by owner or by random code; RLS on all reads | Order code is a bearer secret (8 hex chars); acceptable for MVP | P3 |
| Price manipulation prevention | IMPLEMENTED (LIVE 2026-12-12) | Server pricing + freeze triggers; Phase 1: only Catalog/Discounts permission write items, codes and run prices; customers order from the host team only; solo-team runs refused | – | – |
| Webhook security | IMPLEMENTED | Signature checks (PayPal API, HMAC-SHA512); `payment_record` is service-role only | – | – |
| Rate limiting | IMPLEMENTED (live) | 36: per customer 5 a minute, 30 an hour; team cap; Turnstile | – | – |
| Secret management | PARTIALLY IMPLEMENTED | Only `NEXT_PUBLIC_*` in frontend; `scripts/check-build.mjs` scans the build; secrets in Supabase function secrets / Vault / `platform_secrets` | Turnstile secret was exposed in chat and must be rotated (owner action, NEEDS VERIFICATION) | P0 |

## N. Testing

| Feature | Status | Evidence | Missing work | Priority |
|---|---|---|---|---|
| Unit tests | IMPLEMENTED | `tests/unit/*` (Vitest): **214/214 passed** on 2026-12-11 with `GH_TEST_DB` (132 pass + 82 skip without it). New test files since (`market-admin.test.tsx`, `sell-page.test.tsx`, and `marketplace-buy.test.tsx` on the seller branch) were not part of that count | – | – |
| Integration tests | PARTIALLY IMPLEMENTED | SQL tests run on a throwaway Postgres or, since 2026-12-12, on PGlite without a server (`npm run test:sql:lite`); Edge Function core tests in `tests/unit/functions` | No test against a real Supabase project | P2 |
| Authentication tests | MOCKED | e2e uses `tests/e2e/support/mock-supabase.ts` (fake auth, RPCs run via psql) | Real auth flow untested | P2 |
| Authorization tests | IMPLEMENTED | `supabase/tests/test_roles.sql`, `test_lockdown.sql` | – | – |
| RLS tests | IMPLEMENTED | `test_lockdown.sql` (booster scope), `test_chat.sql`, `test_trust.sql` | – | – |
| Pricing tests | IMPLEMENTED | `options-parity.test.ts` (SQL vs JS), `price-import.test.ts`, `test_catalog.sql` | – | – |
| Order workflow tests | IMPLEMENTED | `tests/e2e/commerce.spec.ts`, `dashboard.spec.ts`, `test_runs.sql`, `test_pay_first.sql`, `test_closeout.sql` | – | – |
| Payment tests | PARTIALLY IMPLEMENTED | `test_payments.sql`, unit tests of `payments/core.js` | No sandbox end-to-end run | P1 |
| Assignment concurrency tests | NOT IMPLEMENTED | Lock exists, no parallel test | – | P2 |
| End-to-end tests | IMPLEMENTED | Playwright `tests/e2e/*.spec.ts` + axe `tests/a11y`, desktop + mobile: 2026-12-11: full run 177 passed / 4 failed; after the BUG-0 fix, a11y + shell + pages + commerce + dashboard 137/137 passed (3 skipped); `editors.spec.ts:74` is flaky with 2 workers and passes alone | – | – |

## Counts (rows above)

See the summary line in `CLAUDE_HANDOFF.md` §1. Counts are by row of this file, so they are an engineering estimate, not a
precise measure of work.

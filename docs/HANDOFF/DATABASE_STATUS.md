# Database status

> **2026-12-31: PayPal test (T-06) started: 55 LIVE** (`supabase/55_test_payments_admins_only.sql` run by the owner, checked from outside, merged on 2026-12-31; the test payment itself is still open). Found: PayPal was ON in test mode on live, and any visitor could pay an order with a free PayPal test account. 55 makes test mode visible and usable only for the owner and Payments admins. Steps for the owner: `docs/PAYPAL_TEST.md` (replaces `T06_SANDBOX_CHECKLIST.md`; no crypto). The `payments` function on live is still the old one (no refund door). Never switch to Live without the owner's written OK.

> **2026-12-31: partial refunds of marketplace sales: LIVE** (`supabase/54_market_partial_refunds.sql` run by the owner and merged on 2026-12-31; it has nothing that can be probed from outside). The seller's share and the commission are worked out from what the buyer really paid. Boosting orders unchanged. Rules: `docs/SELLER_RANKS.md`.

> **2026-12-31: seller ranks and withdrawal fee: LIVE** (`supabase/53_seller_ranks.sql` run by the owner and merged on 2026-12-31). Bronze to Diamond by completed sales of 60 days, commission 8.99% to 4.99%, every seller payout costs 2% + $1 (Ruby, Diamond 1.5% + $1); replaces the flat 10%. All rules: `docs/SELLER_RANKS.md`. The marketplace switch stays off.

> **2026-12-31: identity check and Legendary first access: LIVE** (`supabase/52_identity_check_first_access.sql` run by the owner and merged on 2026-12-31). New boosters and sellers send an ID and a selfie on `/me/verify/`; the owner and Members admins decide on Members → Verification; the photos are deleted after the decision; everybody from before is exempt. Legendary boosters see a new paid job 10 minutes earlier. All rules: `docs/IDENTITY_CHECK.md`. Tests switch the check off (`identity_settings.required`) except `test_identity.sql` and `identity.spec.ts`. Next: seller ranks.

> **2026-12-31: jobs start by themselves, pause, proof links, payment list, LIVE** (owner ran `supabase/51_auto_start_pause_paylist.sql`, checked from outside; live = 01–51). A paid order with a booster goes to `in_progress` at once (last guard-side trigger `orders_zzzzzz_c_autostart`; changes by hand in the SQL Editor start nothing; orders already waiting keep Start). The booster can say Paused or Not started yet with a reason (`set_job_hold`, `orders.work_hold`, bell `job_hold`, Discord title). Proof = screenshots, links to a fixed list of image sites, or both (`send_job_proof`). Boosters are paid in bulk on `/trust/payouts/` (`payout_list`, `pay_booster`, `booster_payments`); orders with a split stay in the Team hub. Open: how many minutes Legendary sees jobs before Elite; ID + selfie verification; seller ranks.

> **2026-12-31: one Discord post per order, and jobs by rank, LIVE** (owner ran `supabase/50_discord_one_post_and_ranks.sql`, checked from outside; merged as 6b8258d; live = 01–50). The Discord bot itself still has to be switched on by the owner (`docs/DISCORD.md`). Owner's decisions: an order is in Discord only once it is paid; one post, edited by the bot (webhook mode: one post when paid, a second only for cancelled, refunded, marked unpaid or another team); no total or prices; an unpaid order rings the bell of the owner and Orders admins (`order_unpaid`); a client's chat message rings the bell (`client_message`) instead of a post. Pro applies, Elite and Legendary take a paid job at once (`job_mode_for`). A team leader starts only their own jobs (`order_starts_any`). Checkout no longer asks the client to copy a message into Discord. The Edge Function `discord` did not change; setup: `docs/DISCORD.md`. Tests: `test_discord_one_post.sql`, `discord-bot.test.ts`. **Not built from the owner's rank tables:** ID + selfie verification, "first access" for Legendary, seller ranks (commission and withdrawal fee by 60-day sales).

> **2026-12-31: roles and routing, phase 5 of 5, is LIVE** (owner ran `supabase/49_order_fields.sql`; merged as 1d7b53d; live = 01–49). **No website change.** The rules are written down in `docs/ROLES_AND_ROUTING.md`: **read it before touching roles, menus or order access.** `test_role_matrix.sql` now walks one order through all 13 stages for 13 people (section 8) and calls every other line of "what must never happen" directly (section 9), with a marketplace sale from start to end. It found two gaps, both closed by 49: an admin with only Orders or Payments could write the house share, booster share, split, dates and team of an order straight into the table (SEC-18; new first trigger `orders_00_direct_fields`, which looks at `current_user`, so writes by our own functions pass), and a booster or leader who once ordered here could read the whole row of that order (SEC-19). `routing.spec.ts` now also covers a visitor, a Catalog admin, a full admin and the owner. Open decisions of the owner: section 9 of the new document.

> **2026-12-31: roles and routing, phase 4 of 5, is LIVE.** The owner ran `48_team_desk_and_pay_place.sql` (probe: `team_orders` exists); merged and deployed (38a1b9f). **Switcher:** `WorkspaceSwitch.tsx` (Client / Booster / Seller / Staff) shows only when there is a choice; `menuOf` and `toolsOf` in `src/lib/access.ts` give the links of the account menu, the phone menu and the staff bar. It changes what is shown, never permissions; opening a private page switches to its workspace. The staff bar and the editing pencils show only in the Staff workspace; "Editing mode" needs Catalog or Content. **Orders desk:** lists by permission (`queuesOf`: To check and To assign = Orders, Not paid yet = Payments, Ready to pay out = Payouts); support reads only; money tiles need Payments, Payouts or Reports. **Team leaders** get `TeamDesk.tsx` from the new `team_orders()` (job reference, no client, no prices). 48 takes the order rows, chat, history, payments, proof files and login hints away from them, blanks client, notes and prices in `team_ledger`, and stops the booster-application bell for them. **One place to pay:** an order with a split (`order_shares`) is paid in the Team hub; `order_payout_problem` refuses "Pay booster" for it, and the hub does not offer an order without a split. **Not changed:** `review_booster_application` still allows leaders in the database, Discord posts still show totals, support can still write in the order chat. Tests: `test_role_matrix.sql` section 7, `tests/e2e/workspaces.spec.ts`.

> **2026-12-31: roles and routing, phase 2 of 5, is LIVE.** Website merged and deployed (4e3d152), `47_buyer_key_and_booster_privacy.sql` applied. Still open: the owner runs `read_only/47_open_guest_orders.sql` and the live test list. **Buyer key:** a guest order has a random key made by the browser (`src/lib/order-keys.ts`, header `x-order-key` added in `lib/supabase/rpc.ts`); the database keeps only its sha256 in `order_keys`. `order_client_ok(o)` is the ONE check for "may act as the buyer": the account, or the key. The code alone gives `order_card(o, false)`: game, stage, dates (`limited: true`). Private link: `/track/?code=…#k=…`. Lost link: sign in with the confirmed e-mail of the order (keep "Confirm email" ON in Supabase Auth) or `admin_attach_order` (Orders permission, Orders desk → order details). **Boosters:** `my_jobs()` returns a fixed list of fields (no contacts, code, total); chat, game login and history are in `/jobs/` (`job_chat`, `job_chat_post`, `job_history`); boosters read no `orders`, message or event rows; `/dashboard/` and `/hub/` send plain boosters to `/jobs/`; hub functions refuse them. **Discord** posts show the J-reference (Edge Function unchanged). It also closes an older hole: any signed-in account could call the inner helper `admin_order_lock` and read a whole order by its id. Tests: `supabase/tests/test_role_matrix.sql` section 6, `tests/unit/order-keys.test.tsx`, `tests/e2e/roles-privacy.spec.ts`. Next: phase 3 (routing), only when the owner says "start phase 3".

> **2026-12-31: roles and routing, phase 1 of 5, is LIVE.** Migration `46_roles_money_and_permissions.sql` was run by the owner (probe: the new functions exist). Splits, finalizing, payout batches, fees and the history import need the Payouts permission (team leaders only read them); Discord paid/unpaid needs Payments. Nobody assigns, checks, sends back, confirms or pays a job they are part of: other admins are refused, the owner must write a reason (order event `own_job` + audit `order.own_job`). Boosters can't place orders (trigger `orders_no_booster_buyer`; screens use `canBuy` in `src/lib/access.ts`). A marketplace refund now creates a waiting `refunds` row and the seller can't be paid meanwhile. A Payouts-only admin can use the Orders desk and the Team hub. It also fixes a bug from 43: a SIGNED-IN client could not accept a booster's custom link. Tests: `supabase/tests/test_role_matrix.sql`, `tests/e2e/roles-money.spec.ts`. Phases 2 to 5 (privacy, routing, workspaces, docs) are not started.

> **2026-12-28: batch 5 of Phase 14 (spending points at checkout) is LIVE.** Migration `45_points_at_checkout.sql` was run by the owner (probe: the new functions exist). A client can pay part of an UNPAID BOOSTING order with boosting points (1000 points = $1.00, at most 50% of the order, steps of 100), on the order page and on the order-sent screen; they can take the points back until it is paid. Owner decisions: the HOUSE pays the points (the booster is paid on the price before points, the house commission is reduced by the points), boosting points only. The owner approved it. The total on the order is what the client pays (PayPal, refunds read it); `orders.points_value` is the part points paid. A cancelled unpaid order and a full refund give the points back. NOT built: spending marketplace points (a seller would carry the cost, needs the owner OK), admin screen for the cap (setting `points_settings.max_percent_boosting`), perks beyond points.
>
> **2026-12-28: batch 4 of Phase 14 (client ranks and points) is LIVE.** Migration `44_client_points.sql` was run by the owner (probe: `my_client_status` exists). One client rank for boosting and marketplace together from lifetime spend (Bronze 0, Silver 100, Gold 300, Platinum 2000, Diamond 10000), points per $1 10/20/30/40/50 by the rank held BEFORE the order, earned when an order is confirmed (client, admin, or auto), separate boosting and market balances, taken back on full refund (all left) and partial refund (same share). Shown on My orders. NOT built yet: spending points at checkout (1000 points = $1 boosting / $0.50 market; touches create_order and the market order function, needs the owner OK first), perks beyond points (promotions, priority support, VIP offers), admin screen to adjust points or tiers.

> **2026-12-27: batch 3 of Phase 14 (ranks and custom links) is LIVE (owner ran 43, merged).** Migration `43_ranks_and_custom_links.sql` (not run on live). Ranks: Pro/Elite/Legendary, every booster starts Pro, admin (Payouts or Teams) sets it in Members → Jobs; Legendary share is a setting (default 65); an own share beats the rank. Custom links: a booster makes a link with their own price (Jobs → Custom links); the client opens /offer/?t=TOKEN, an order is made for that booster and paid first; fixed 70/30 (setting custom_link_share_percent). A link works once, for 7 days. Not built yet: client points/ranks, seller ranks, ID/selfie checks, public rank badge on booster profiles.

> **2026-12-24: batch 2 of Phase 14 finished on branch `phase-14-batch-2` (LIVE: owner ran 41 and 42, merged).** Migration is `42_team_applications_and_roles.sql` (not run on live). Also: orders table restyle, team application form with games drop-down, Members "Make booster/seller", phone fix for the sign-up and apply choices. 41 was fixed to ignore Windows line endings when it looks for the old draft text; owner should run 41 again (safe).

> **2026-12-24: branch B `polish-legal-ui` (LIVE: owner ran 41, merged as 9d6a8c3, deploy green).** Adds `41_legal_pages.sql` (Terms of Service, Refund Policy, Privacy Policy as hidden draft pages, never overwrites edits), the footer no longer says "coming soon", the checkout says "By paying you agree to the Terms and Refund Policy" once those pages are shown, and BUG-20 (`/trust/` layout on phones) is fixed (wrapper class renamed to `trust-admin`, 44 px targets). **State of the project:** live = 01–40 (after 41: 01–41). Done: Phases 1–13, fix 39, Phase 14 money (40). **Open:** T-06 sandbox payments (owner); paste the new `payments` function only with T-06; fill the legal placeholders (`[COMPANY LEGAL NAME]`, `[CONTACT EMAIL]`, `[COUNTRY]`, `[REFUND TIMING…]`, `[CRYPTO REFUND DETAILS…]`, `[LIABILITY, GAME PUBLISHER RULES AND GOVERNING LAW…]`, `[RETENTION PERIODS…]`), read the three pages and press Show in Admin → Pages; unmerged `phase-14-batch-2` (its file `42_team_applications_and_roles.sql` must be renumbered to 42+ and its table restyle and phone fix are not live). **Next migration: 42.**

> **2026-12-19: Phase 14 money (`40_booster_share_and_money.sql`). LIVE (the owner ran 40; merged as `0908e0c`; the Pages deploy was green; live = 01–40). The new `payments` function is NOT pasted (waits for T-06).** Booster share default 60% of the amount paid (own share per booster: Members → Jobs; only orders first paid after 40); protection 4 days; PayPal partial refunds stay partial (BUG-18, needs the new `payments` function, paste only with T-06); dashboard "Confirm for buyers" (one Discord message). 39 is live. Read-only checks that went with 40: `supabase/read_only/40_*.sql`. Next migration: **41** (the unmerged `phase-14-batch-2` branch also has a file numbered 40: renumber it). The older lines below about open share/protection decisions are superseded.

Inspected 2026-12-11. Source of truth: the SQL files in `supabase/` of repo `wickyanalytics/Gamer-shouse-Platform` @ `d2f9d51`.
**Refreshed 2026-12-12** against the repo at `3e72792` (migrations 01–22): §1 and §7 are updated, §2 keeps the 01–18 counts and adds the tables of 20 and 22 below the main table. The 01–18 catalog counts were not re-measured.
All 18 migrations were loaded into a **throwaway local PostgreSQL** with a Supabase stub (`supabase/tests/supabase_stub.sql`)
and the catalog below was read from `pg_catalog` / `information_schema`. The **live** Supabase database
(project ref `lheplpdetvmlyhgcxkaq`) could not be reached from the inspection sandbox, so what has actually been run live is
**NEEDS VERIFICATION** (see "How to verify the live database" at the end).

**Current (2026-12-19):** live = 01–36 and 38 (read-only check). then run `39_refund_disputes_admin_confirm.sql` (it contains the missing 37); after that live = 01–39. Next free number: **40**. Older "not live" notes below about 26–33 are history: they are live.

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

## 1. Migrations

There is no Supabase CLI migration history. The owner pastes each file into **Supabase → SQL Editor** by hand, in number
order. Every file from 08 on is written to be **re-runnable** (`if not exists`, `create or replace`, `drop policy if exists`),
and `supabase/tests/run.sh` checks that by running 08+ twice.

| File | Lines | Purpose |
|---|---|---|
| `01_schema.sql` | 382 | Base: teams, team_members, items, orders, order_events, discount_codes, profiles, public bucket `site`, `create_order` v1, code generation |
| `02_first_team.sql` | 14 | Optional, superseded by 03 (harmless) |
| `03_marketplace.sql` | 367 | Host team, requested/fulfil team routing, staff read/update policies |
| `04_accounts.sql` | 256 | Customer accounts (`client_id`), `my_orders`, `claim_order`, `confirm_order` |
| `05_storefront.sql` | 218 | Storefront content, order messages (customer chat), rate limits |
| `06_payouts.sql` | 455 | Boosters list, `order_shares`, `calc_shares`, `house_percent`, payout batches/lines, `join_order`, `import_ledger` |
| `07_codes_discord.sql` | 329 | Team codes, Discord webhooks/bot, `order_events` → Discord |
| `08_turnstile.sql` | 171 | Cloudflare Turnstile (`captcha_passes`, `create_order_checked`) |
| `09_option_parity.sql` | 69 | `opt_price` reads options exactly like the JS |
| `10_roles.sql` | 818 | `platform_roles`, `has_perm`, MFA rule, `audit_log`, `booster_applications`, invites, suspend |
| `11_catalog.sql` | 309 | `item_private` (reference prices), range options, `import_catalog`, `save_catalog_rows` |
| `12_catalog_data.sql` | 4271 | Catalog data: 58 games, 533 categories, 109 services (merge import) |
| `13_runs_checkout.sql` | 582 | `runs`, `run_bookings`, add-on options, `create_order` with runs/qty, login vault (`order_logins` → Vault) |
| `14_support_chat.sql` | 1055 | Support chat tables, guest keys, staff inbox, AI RPCs (service role only), Realtime publication |
| `15_chat_menu_bot.sql` | 530 | Free SQL menu bot (default), KB, canned replies |
| `16_trust.sql` | 640 | Reviews, disputes, booster public profiles, trust settings |
| `17_payments.sql` | 268 | `payments`, `payment_events`, `payment_settings`, `payment_start`, `payment_record` (service role only) |
| `18_lockdown.sql` | 156 | Booster scope policy, `orders_zzz_lockdown`, `start_job`/`complete_job`/`release_job`, `order_is_lead`, `claim_order` fix |

**Added to the repo on 2026-12-11** (were delivered earlier as fix-3 and fix-4 zips). The owner ran both on live Supabase on 2026-12-11 (confirmed by query):

| File | Purpose | Status |
|---|---|---|
| `19_pay_first.sql` | Payment before service: new orders forced to `payment_plan='upfront'` (unless imported); trigger `orders_zzzz_pay_first` blocks start/complete while unpaid; booster policy hides unpaid open jobs (`order_visible_to_booster_v2`); one-time switch of old unpaid not-started "after" orders (`pay_first_switch_old_orders()`) | In repo; live since 2026-12-11 |
| `20_closeout.sql` | Admin-only completion: tables `order_closeout`, `order_proofs`; **private** bucket `order-proofs`; RPCs `submit_job_proof`, `review_order_proof`, `send_back_proof`, `record_payout`, `order_closeout_get`, `closeout_states`; trigger `orders_zzzzz_finish_guard`; `complete_job` now only says "use Send proof"; `orders_keep_proof` blocks deleting orders with proofs | In repo; live since 2026-12-11 |
| `21_no_zero_orders.sql` | Trigger `orders_need_prices` (before insert): refuses customer order lines without a price (imported orders skipped); fills a staff price set through `chat_quote_order(thread, items, price, …)` (needs `can_quote_orders()` = admin with Orders or Catalog perm), logs order event `quote` | In repo 2026-12-11; **owner to run in SQL Editor** (not confirmed live 2026-12-12) |
| `22_seller_market.sql` | Seller marketplace (owner's decisions 2026-12-11): `orders.kind` ('boost'/'market'); tables `market_settings` (commission %, protection days, unpaid hours), `market_games`, `market_categories` (admin, Catalog perm), `seller_applications`, `sellers` (private payout details), `market_listings` (seller sets price/stock), `market_deals` (seller, qty, commission, delivery state), `seller_payouts`. RPCs: `apply_as_seller`, `review_seller_application`, `my_seller`, `seller_save_listing`, `seller_orders`, `seller_message`, `seller_deliver`, `market_offers` (public), `market_buy` (signed-in, pay first, stock held), `market_cancel_unpaid`, `market_confirm`, `market_order`, `market_hide_listing`, `market_sellers_admin`, `market_record_payout`, `market_admin_complete`, `market_tick` (expire unpaid, auto-complete after protection unless a dispute is open). `orders_guard`/`orders_perm_guard` re-created with an `app.market` pass; `job_check` refuses market orders; boosters can't read market orders. Test: `tests/test_seller_market.sql` | In repo; **owner to run in SQL Editor** after 21 |

**Added in Phase 1 (2026-12-12; PR #6 merged as `109a691`; the owner ran 22, 23, 24, 25 on live the same day, all succeeded: LIVE now has 01–25):**

| File | Purpose |
|---|---|
| `23_archive_only.sql` | `admin_archive`/`admin_unarchive` (Orders permission, order event); RESTRICTIVE policy `"orders never deleted"`; trigger `orders_no_delete` (invoker; blocks anon/authenticated/service_role); trigger `teams_keep_history` (refuses deleting a team with orders or payout batches). Needs 22 |
| `24_booster_model.sql` | `review_booster_application` always adds the booster to the host team (no solo teams); RESTRICTIVE policies `items need permission to insert/update/delete`, `discounts need permission to insert/update/delete`, `runs only open teams` (+ helper `run_team_is_open`); `save_run` price rules; triggers `orders_main_shop_only`, `run_bookings_main_shop_only` (look at the JWT role anon/authenticated, so they fire inside `create_order`); `check_discount` answers only for the host team. Needs 23 |
| `25_admin_order_rpcs.sql` | `admin_assign`, `admin_mark_paid`, `admin_cancel`, `admin_reopen` (+ helpers); trigger `orders_zzzzzz_admin_guard`. Needs 24 |

New read-only helper for the SQL Editor: `supabase/read_only/solo_teams_check.sql` (SELECT only; the owner ran it on live on 2026-12-12: 0 solo teams). All three migrations are additive and re-runnable (run twice in the test runner). Nothing was dropped except re-creating Phase 1's own triggers/policies by name.
After Phase 1, `npm run test:sql:lite` runs 01–25 (08+ twice) and 14 test files, all passing locally (new: `test_solo_booster.sql`, `test_admin_orders.sql`).

**Added in Phase 2 (2026-12-15; branch `phase-2-stage`): IN REPO, NOT LIVE** until the owner runs it in the SQL Editor (then live = 01–26):

| File | Purpose |
|---|---|
| `26_order_stage.sql` | One order stage (decision D4). Column `orders.stage` (check `orders_stage_known`: 13 values below; index `orders_stage`; check `orders_stage_set`: every non-market order has a stage) and `order_events.actor_id uuid` (filled from `auth.uid()` by trigger `order_events_actor`; old rows NULL). Functions: `order_stage_of(order)`, `order_stage_label(stage)`, `order_stage_sync(order or null)` (quiet refresh; also the back-fill), `assert_stage(order, stages[])` (not used by existing functions), `order_staff_visible`, `order_staff_actions`, `order_buyer_actions`, and for the app: `order_view(id)` / `order_views(ids[])` (signed-in staff and boosters: what they can already read + `stage` + `actions`) and `order_view_code(code)` (anon + signed in: exactly `track_order` + `stage` + `actions`). Triggers: `orders_zzzzzzz_stage` (before insert/update on orders, fires last; refuses direct writes of `stage`), `order_closeout_stage` and `disputes_stage` (after insert/update/delete; refresh the stage unless they run inside an orders update). Nothing dropped or replaced. Needs 25. Test: `tests/test_order_stage.sql` |
| `27_job_board.sql` | **Phase 3 (2026-12-18), IN REPO, NOT LIVE.** Job board and applications (D8, T-05, T-10, SEC-5). New tables `job_settings` (one row: `assignment_mode` apply/first_come, `max_active_jobs` 1–50 default 3), `order_applications` (order, booster, note ≤500, status applied/accepted/declined/withdrawn/expired, decided by/at, decision note; unique partial index `order_applications_one_active`), `order_release_requests` (pending/approved/rejected/cancelled; one pending per order). New column `booster_profiles.max_active_jobs` (NULL = default). RLS: own rows + Orders permission read; no direct writes. RPCs: `job_board`, `my_job_applications`, `my_jobs`, `apply_for_job`, `withdraw_application`, `accept_application`, `decline_application`, `request_release`, `approve_release`, `reject_release`, `order_applicants`, `job_settings_get`/`job_settings_save` (Settings), `set_booster_max_jobs` (Settings or Teams), `job_boosters_admin`; helper `order_assign_to`. Trigger `orders_jobs_follow` (expires applications / closes release requests) and `order_applications_stage`. RESTRICTIVE policy "orders boosters see own jobs only" (SEC-5). Re-created with the same signature: `order_stage_of` (+applied), `order_staff_visible`, `order_staff_actions`, `order_views`, `admin_assign` (same behaviour), `start_job` (plain boosters can't start unassigned orders in apply mode), `release_job` (after start → request). Nothing dropped. Needs 26. Test: `tests/test_job_board.sql` |
| `28_discord_assignment_mode.sql` | **Run on live 2026-12-18; 35 undid it, 37 restores it.** Re-creates `discord_order_action`: 'start' on an unassigned order is refused in apply mode with a reply pointing to the Jobs page; in both modes an existing assignee is kept (BUG-13). No Edge Function change. Needs 27. Test: `test_job_board.sql` section J |
| `29_confirm_and_payout_gate.sql` | **Phase 4 (2026-12-18), IN REPO, NOT LIVE.** Decision D9. New columns `job_settings.protection_days` (1–30, default 3; constraint `job_settings_protection_days`) and `job_settings.gate_start` (set once, when 29 first runs). Functions `order_confirm_due`, `order_has_open_dispute`, `order_payout_problem`, `order_tick` (anon + authenticated may call it; it only confirms what is due), `order_timeline`, `job_protection_save` (Settings). Re-created with the same signature: `record_payout` (gate), `order_staff_actions` (record_payout only when the gate is open), `order_views` (+`confirm_due`, `payout_wait`), `order_view_code` (+`timeline`, `confirm_due` for the client), `job_settings_get` (+`protection_days`), `orders_audit` (an automatic confirmation is logged as "Confirmed automatically…" by System). Running it changes no order (one settings row). Needs 27. Test: `tests/test_payout_gate.sql` |
| `30_my_context.sql` | **Phase 5 (2026-12-19), LIVE.** One new function `my_context()` (anon + authenticated): `{signed_in, user_id, email, host_team_id, platform, team_role, access (= my_access()), memberships, profile, booster {games, has_profile, active_jobs, max_jobs}, seller {status, display_name, slug}}`; for a visitor `{signed_in: false, host_team_id}`. Nothing else is created or changed. Needs 22 and 27. Test: `tests/test_my_context.sql` |
| `31_notifications.sql` | **Phase 6 (2026-12-19), LIVE.** New table `notifications` (RLS: select own only; no direct insert/update/delete); new functions `notify`, `notify_admins` (internal, no grants), `my_notifications(limit)` and `notifications_read(ids)` (authenticated); new triggers `orders_notify` (an order's stage changed) and `applications_notify` (accepted/declined). Both triggers swallow every error, so a notification can never block an order action. Needs 26, 27, 29. Test: `tests/test_notifications.sql` |
| `32_ledger.sql` | **Phase 7 (2026-12-19), LIVE.** New table `ledger_entries` (append-only: triggers refuse update/delete/truncate; RLS: a booster reads only their own rows, staff with Payments/Payouts or a full admin read all; no direct writes); new column `job_settings.commission_percent` (default 0, 0–100); new functions `ledger_percent`, `ledger_payee`, `ledger_net`, `ledger_book`, `ledger_reverse` (internal), `my_earnings(limit)`, `ledger_admin(user, limit)`, `commission_save(percent)` (Settings), `ledger_sync_order(order)` (Payments/Payouts), `ledger_backfill()` (full admin, never automatic); new triggers `orders_ledger` (status / payment change) and `closeout_ledger` (payout recorded). Re-creates ONE existing function: `job_earnings` (27), same answer at 0%. Needs 20, 27, 29. Test: `tests/test_ledger.sql` |
| `33_refunds.sql` | **Phase 8 (2026-12-19), LIVE.** New table `refunds` (RLS: Payments permission reads; one pending and one done per order; no direct writes); functions `refund_request(order, reason, dispute)`, `refund_request_by_code`, `refund_cancel`, `refund_complete` (Payments permission), `refund_prepare` (Payments permission, checked as the caller, for the Edge Function), `refund_finish` / `refund_failed` (service role only), `refunds_admin(status)`, internal `refund_finish_core`; trigger `payments_refund_follow` (a provider-reported refund finishes a waiting request). Re-creates ONE existing function: `order_payout_problem` (29) with one extra reason: a pending refund. Needs 17, 31, 32. Test: `tests/test_refunds.sql` |
| `34_privacy.sql` | **Phase 9 (2026-12-19), LIVE.** No table or data change. New functions `ledger_narrow`, `order_mine`, `share_visible`; new RESTRICTIVE policy "shares boosters see own only" on `order_shares`; re-creates `team_ledger` (own orders and shares for plain boosters) and `join_order` (only own orders for plain boosters). Needs 06, 10, 18, 27. Test: `tests/test_privacy.sql` |
| `35_discord_privacy.sql` | **Phase 10 (2026-12-19), LIVE.** No table or data change. Re-creates `order_lead`, `order_embed`, `post_order_message`, `discord_order_action`. Needs 07, 19. Test: `tests/test_discord_privacy.sql`, `test_job_board.sql` section J |
| `36_spam_limits.sql` | **Phase 11 (2026-12-19), LIVE.** New tables `order_rate`, `discount_holds` (no API access); triggers `orders_rate_limit`, `orders_discount_follow`; functions `order_rate_key`, `discount_release_due`; re-creates `create_order` and `check_discount` with one added line each. Needs 05, 10, 13, 24. Test: `tests/test_spam_limits.sql` |
| `37_discord_start_mode.sql` | **Phase 12. NOT on live on 2026-12-19** (the owner was told to run it again). Re-creates `discord_order_action` identical to 28's. Needs 27, 35. Test: `tests/test_job_board.sql` section J |
| `38_application_notify.sql` | **LIVE.** Trigger on `booster_applications`: bell message to reviewers. Needs 31. Test: `tests/test_application_notify.sql` |
| `39_refund_disputes_admin_confirm.sql` | **IN REPO, NOT LIVE.** Column `refunds.partial`; ledger kind `refund` (check constraint widened); new `refund_complete_partial`, `admin_confirm_for_buyer`; re-creates `resolve_dispute`, `disputes_admin`, `refund_request`, `refund_complete`, `refund_finish_core`, `payments_refund_follow`, `refunds_admin`, `order_payout_problem`, `order_staff_actions`, `order_views`, `orders_audit`, `job_is_open`, `team_balances`, `make_payout_batch`; `order_tick`, `lock_split`, `team_ledger` (adds `hold`), `discord_order_action` (includes 37); new `order_full_refund`, `order_refund_hold`, `order_payout_rule`, `order_hub_problem`, triggers `orders_zzzzz_refund_no_start`, `refunds_close_job`; expires applications on orders already being refunded. Do not run 06, 27, 29, 33, 34, 35 or 37 after it. Test: `tests/test_refund_disputes.sql` |

**Stage precedence** (`order_stage_of`; first match wins):

| # | Stage | When |
|---|---|---|
| – | NULL | `kind = 'market'` (marketplace orders have their own states in `market_deals`) |
| 1 | refunded | `payment_status = 'refunded'` |
| 2 | cancelled | `status = 'cancelled'` |
| 3 | disputed | an open dispute (`disputes.status = 'open'`) |
| 4 | paid_out | `status = 'completed'` and `order_closeout.payout_sent` |
| 5 | completed | `status = 'completed'` and `client_confirmed_at` set |
| 6 | awaiting_customer | `status = 'completed'`, not confirmed |
| 7 | changes_requested | `status = 'in_progress'` and closeout `work_state = 'sent_back'` |
| 8 | proof_review | `status = 'in_progress'` and `work_state` in (submitted, checked) |
| 9 | in_progress | `status = 'in_progress'` |
| 10 | awaiting_payment | `status = 'pending'` and `order_awaits_payment` (upfront, unpaid) |
| 11 | assigned | `status = 'pending'`, `assigned_to` set |
| 12 | applied | `status = 'pending'`, nobody assigned, at least one `order_applications` row with status applied (27) |
| 13 | open | `status = 'pending'`, nobody assigned, no active application |

paid_out needs `status = 'completed'` because `admin_reopen` can reopen an order after its payout (`payout_sent` stays true). **Quiet refresh:** `order_stage_sync` clears the JWT claims for one UPDATE (as `discord_order_action` does) so the guards see the database itself, and the last trigger copies every other column back from the old row: `updated_at` does not change, and no `order_events`, Discord post or money-audit row is written (proved in `test_order_stage.sql` sections B–D). The back-fill at the end of 26 is the same call, so it is quiet and safe to run twice (the second run updates 0 rows).

After Phase 3 (2026-12-18), `npm run test:sql:lite` runs 01–28 (08+ twice, 27 and 28 included) and 18 test files, all passing (new: `test_job_board.sql`). **Live = 01–26** (owner ran 26 on 2026-12-15); 27 and 28 are in the repo only. **The next free number is 29.**

After Phase 2, `npm run test:sql:lite` runs 01–26 (08+ twice) and 16 test files, all passing locally on 2026-12-15 (new: `test_order_stage.sql`).

On 2026-12-11, 01–18 + 19 + 20 were loaded together on a throwaway database and **all 11 SQL test files passed**
(`test_closeout.sql` and `test_pay_first.sql` included). So 19 and 20 apply cleanly on top of the current repo.
Since then `test_no_zero_orders.sql` (21) and `test_seller_market.sql` (22) were added, and the tests can also run on PGlite without a
server (`npm run test:sql:lite`, `supabase/tests/run-pglite.mjs`). Their results were not re-run for the 2026-12-12 refresh
(PGlite was not installed in the refresh environment: run `npm ci` first).

## 2. Tables (49, all in schema `public`, RLS enabled on every one)

Columns = column count. FK to = tables referenced by foreign keys (`users` = `auth.users`).
"(none: RPC only)" = RLS on with no policy, so the table is reachable only through `security definer` functions.

| Table | Columns | FK to | Policies [command] |
|---|---|---|---|
| `account_status` | 4 | users | status read[SELECT] |
| `audit_log` | 10 | - | audit owner read[SELECT] |
| `booster_applications` | 15 | teams,users | applications read[SELECT] |
| `booster_private` | 4 | boosters | booster private read[SELECT]; booster private perm read[SELECT] |
| `booster_profiles` | 15 | users | booster profiles public read[SELECT]; booster profiles own or staff read[SELECT] |
| `boosters` | 6 | teams,users | boosters staff read[SELECT]; boosters perm read[SELECT] |
| `captcha_passes` | 5 | - | (none: RPC only) |
| `chat_canned` | 5 | - | chat canned staff read[SELECT]; chat canned staff insert[INSERT]; chat canned staff update[UPDATE]; chat canned staff delete[DELETE] |
| `chat_events` | 7 | chat_threads | chat events staff read[SELECT] |
| `chat_hits` | 2 | - | (none: RPC only) |
| `chat_kb` | 6 | - | chat kb agent insert[INSERT]; chat kb agent update[UPDATE]; chat kb staff read[SELECT]; chat kb agent delete[DELETE] |
| `chat_messages` | 8 | chat_threads | chat messages own or staff read[SELECT] |
| `chat_settings` | 27 | - | chat settings staff read[SELECT] |
| `chat_staff_prefs` | 3 | users | chat prefs own[SELECT] |
| `chat_threads` | 33 | orders,users | chat threads own or staff read[SELECT] |
| `chat_usage` | 10 | chat_threads | chat usage staff read[SELECT] |
| `discount_codes` | 11 | teams | discount admin all[ALL]; discount perm all[ALL] |
| `disputes` | 15 | chat_threads,orders,users | disputes own read[SELECT]; disputes staff read[SELECT] |
| `item_private` | 5 | items | item_private catalog read[SELECT]; item_private catalog insert[INSERT]; item_private catalog update[UPDATE]; item_private catalog delete[DELETE] |
| `items` | 8 | teams | items public read[SELECT]; items admin insert[INSERT]; items admin update[UPDATE]; items admin delete[DELETE]; items perm delete[DELETE]; items perm read[SELECT]; items perm insert[INSERT]; items perm update[UPDATE] |
| `order_events` | 7 | orders,teams | events staff read[SELECT]; events perm read[SELECT]; events booster scope[SELECT] |
| `order_login_views` | 5 | orders | login views staff read[SELECT] |
| `order_logins` | 6 | orders | (none: RPC only) |
| `order_messages` | 7 | orders,teams | msg staff read[SELECT]; msg staff write[INSERT] |
| `order_shares` | 8 | boosters,orders,payout_batches | shares read[SELECT]; shares perm read[SELECT] |
| `orders` | 45 | teams,users | orders admin delete[DELETE]; orders staff read[SELECT]; orders staff update[UPDATE]; orders perm read[SELECT]; orders perm update[UPDATE]; orders booster scope[SELECT] |
| `payment_events` | 6 | payments | payment events staff read[SELECT] |
| `payment_settings` | 12 | - | payment settings staff read[SELECT] |
| `payments` | 17 | orders | payments own read[SELECT]; payments staff read[SELECT] |
| `payout_batches` | 7 | teams | batches read[SELECT]; batches perm read[SELECT] |
| `payout_lines` | 7 | boosters,payout_batches | lines read[SELECT]; lines perm read[SELECT] |
| `platform_admins` | 1 | - | (none: RPC only) |
| `platform_roles` | 6 | users | roles read[SELECT] |
| `platform_secrets` | 2 | - | (none: RPC only) |
| `profile_hits` | 4 | - | (none: RPC only) |
| `profiles` | 6 | users | profile own write[INSERT]; profile own update[UPDATE]; profile own read[SELECT] |
| `reviews` | 24 | chat_threads,orders,teams,users | reviews public read[SELECT]; reviews own read[SELECT]; reviews staff read[SELECT] |
| `role_invites` | 6 | users | role invites read[SELECT] |
| `run_bookings` | 6 | orders,runs | run bookings staff read[SELECT] |
| `runs` | 22 | items,teams | runs public read[SELECT]; runs staff read[SELECT] |
| `team_codes` | 3 | teams | codes staff read[SELECT] |
| `team_invites` | 6 | teams,users | team invites read[SELECT] |
| `team_members` | 5 | teams,users | members read[SELECT]; members perm read[SELECT] |
| `team_secrets` | 3 | teams | (none: RPC only) |
| `teams` | 18 | - | teams public read[SELECT]; teams perm read[SELECT] |
| `trust_settings` | 6 | - | trust settings read[SELECT] |

Totals: 49 tables, 0 views, 79 RLS policies on 39 tables, 60 foreign keys, 89 indexes, 249 functions
(218 `security definer`, **all** with a fixed `search_path`), no Postgres enums (allowed values are `check` constraints).

### Tables added after the 01–18 inspection (not in the table above)

All have RLS enabled. "RPC only" = no policy, reached through `security definer` functions.

| Table | From | Purpose | Policies |
|---|---|---|---|
| `order_closeout` | 20 | Per-order closeout state: proof checked, payout paid | `closeout read` |
| `order_proofs` | 20 | Proof and payout screenshots (files in private bucket `order-proofs`) | `proofs read` (+ storage policies `order proofs insert/read`) |
| `market_settings` | 22 | One row: commission %, protection days, unpaid hours | RPC only (`market_settings_get/save`) |
| `market_games`, `market_categories` | 22 | Marketplace games and categories run by admins (Catalog perm) | `market games read`, `market categories read` (active rows public, all for Catalog perm) |
| `seller_applications` | 22 | Applications to sell | RPC only |
| `sellers` | 22 | Approved sellers, private payout details, status | RPC only |
| `market_listings` | 22 | Seller offers: the seller sets price and stock | RPC only (`market_offers` is the public read) |
| `market_deals` | 22 | Seller side of a market order: seller, quantity, commission, delivery state | RPC only |
| `seller_payouts` | 22 | Payouts to sellers | RPC only |

About 59 tables in total if 19 and 21 add none (verified: they create no tables); not re-counted against a live catalog. Also in 22:
new column `orders.kind` ('boost' or 'market', default 'boost'), the value `seller` allowed in `order_messages.sender`, restrictive
SELECT policy `orders market not for boosters`, trigger `orders_market_sync` (after update of `payment_status`, `status` on `orders`),
and `orders_guard`, `orders_perm_guard`, `job_check` re-created with the marketplace pass. 21 adds trigger `orders_need_prices`
(before insert on `orders`).

### Key columns

- `orders` (45 columns): `id, code, team_id, game, game_name, customer_name, discord, email, items (jsonb snapshot), total,
  notes, payment_plan, status, payment_status, assigned_to, assigned_name, staff_notes, archived, created_at, updated_at,
  completed_at, paid_at, category, requested_team, fulfil_team, client_id, client_confirmed_at, subtotal, discount_code,
  discount_percent, runs, seats, split_mode, leftover_mode, house_percent, split_locked_at, run_type, source, currency,
  orig_price, fx_rate, imported, import_key, discord_channel_id, discord_message_id`.
- `items` (8 columns): `id, team_id, kind, data (jsonb), sort_order, visible, …`. The **whole catalog** (site settings,
  games, categories, services, pages, FAQ) lives here as JSON by `kind`.
- `booster_profiles`: `user_id, slug, display_name, avatar, banner, bio, games, roles, rank, region, gallery, visible, views,
  created_at, updated_at` (no availability).

### Allowed values (check constraints)

- `orders.kind` (22): boost, market · `orders.stage` (26): awaiting_payment, open, applied, assigned, in_progress, proof_review, changes_requested, awaiting_customer, completed, paid_out, disputed, cancelled, refunded (NULL only for market orders) · `orders.status`: pending, in_progress, completed, cancelled · `payment_status`: unpaid, paid, refunded ·
  `payment_plan`: upfront, after · `split_mode`: seats, units, manual · `leftover_mode`: finishers, pro_rata, house
- `payments.provider`: paypal, crypto · `payments.status`: created, pending, paid, partial, failed, expired, cancelled,
  refunded · `payments.mode`: sandbox, live · `payments.currency`: USD only
- `items.kind`: site, game, category, service, member, review, faq, page
- `team_members.role`: owner, admin, booster · `platform_roles.role`: owner, admin, support
- `booster_applications.status`: pending, approved, rejected, withdrawn
- `disputes.status`: open, resolved, rejected · `disputes.resolution`: full_refund, partial_refund, redo, reject
- `reviews.status`: pending, published, hidden, removed
- `chat_threads.status`: ai, waiting, assigned, resolved

### Triggers on `orders`

`audit_order_money, orders_audit_trg, orders_block_suspended, orders_captcha_guard, orders_chat_client,
orders_discord_trigger, orders_freeze, orders_guard_trg, orders_login_cleanup_trg, orders_run_seats_trg, orders_split_guard,
orders_zz_perm_guard, orders_zzz_lockdown` (order matters: Postgres fires them alphabetically; 19 adds `orders_zzzz_pay_first`,
20 adds `orders_zzzzz_finish_guard`, Phase 1 adds `orders_main_shop_only` (insert), `orders_no_delete` (delete) and `orders_zzzzzz_admin_guard` (update), and Phase 2 (26, in repo) adds `orders_zzzzzzz_stage` (insert/update, now fires last: sets `orders.stage`, refuses direct writes)). Also `audit_order_shares` on `order_shares`; 26 adds `order_closeout_stage` on `order_closeout`, `disputes_stage` on `disputes` and `order_events_actor` on `order_events`.

## 3. Storage

| Bucket | Public | Policies | Use |
|---|---|---|---|
| `site` | yes | insert/update/delete: team admin of the first folder (`01_schema.sql:380-382`) or `catalog`/`content`/`teams` perm (`10_roles.sql:245-248`) | Site images, game art, booster pictures |
| `order-proofs` | **no** (private) | `20_closeout.sql` (signed-URL reads; live after 20 runs) | Proof and payout screenshots |

## 4. Realtime

Publication `supabase_realtime` gets `chat_threads`, `chat_messages` (`14_support_chat.sql:213-217`) and `runs`
(`13_runs_checkout.sql:203-205`), only if the publication exists. Orders and order messages are polled, not pushed.

## 5. Edge Functions (`supabase/functions/`)

Each has `index.ts` (Deno entry), `core.js` (logic, unit-tested) and `paste-in-dashboard.ts` (single file the owner pastes
into the Supabase dashboard editor, **Verify JWT off**, generated by `tools/paste-functions.mjs`).

| Function | Purpose | Secrets it reads (names only) |
|---|---|---|
| `captcha` | Verifies Cloudflare Turnstile tokens, writes `captcha_passes` | `TURNSTILE_SECRET` (+ `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, provided by Supabase) |
| `discord` | Discord bot interactions (claim button) and webhooks | `DISCORD_BOT_TOKEN`, `DISCORD_PUBLIC_KEY`, `SYNC_SECRET` |
| `payments` | PayPal Orders v2 + NOWPayments: create, capture, webhooks | `PAYPAL_CLIENT_ID`, `PAYPAL_SECRET`, `PAYPAL_WEBHOOK_ID`, `NOWPAYMENTS_API_KEY`, `NOWPAYMENTS_IPN_SECRET` (+ Supabase service role, provided by the platform) |
| `support` | Optional Claude AI replies for support chat (off by default; the SQL menu bot is used) | `ANTHROPIC_API_KEY` |

Names were read from `env.*` uses in each `core.js` on 2026-12-11. Values are never stored in the repo.

## 6. Schema inconsistencies and gaps

| # | Issue | Severity |
|---|---|---|
| D-1 | `orders` hard delete allowed for team admins, cascading to `payments`, `payment_events`, `order_events`, `disputes` | CRITICAL |
| D-2 | Price control outside the platform: team admins write `items`, `discount_codes`, and `runs` prices (`save_run`) | CRITICAL (business rule) |
| D-3 | No append-only financial ledger; earnings computed on the fly (`calc_shares`); `teams.house_percent` defaults to 0 | HIGH |
| D-4 | Two booster tables (`boosters` = payout list per team, `booster_profiles` = public profile per user) not linked | MEDIUM |
| D-5 | Short status model (4 statuses + payment status). No WAITING_FOR_CUSTOMER / REFUND_PENDING / DISPUTED stage | MEDIUM |
| D-6 | `order_events` stores `actor_name` only, no `actor_id` | MEDIUM |
| D-7 | Catalog in JSON (`items.data`) with no relational service/option tables; validated only by RPCs | LOW (works; keep) |
| D-8 | No assignment history table; no availability / workload data | MEDIUM |
| D-9 | `payment_events` has no unique event id constraint | MEDIUM |
| D-10 | Coupon `uses` incremented at order creation, not payment | MEDIUM |
| D-11 | Team delete cascades to items, runs, discount codes, payout batches, boosters of that team | LOW |
| D-12 | Private bucket exists only for order proofs (20); none for booster documents or dispute evidence | MEDIUM |

## 7. Recommended safe migrations (in order)

All additive and re-runnable. Never drop, rename or delete data without written approval.

1. ~~Merge 19 and 20 into the repo~~ done 2026-12-11; the owner ran both live the same day. 21 (no $0 orders) and 22 (seller marketplace) are in the repo **and live: the owner ran 22 on 2026-12-12 ("Seller marketplace ready"; it needs 21), so live now has 01–22.** 23–25 (Phase 1) were run on live later the same day (live = 01–25). **Numbers below were shifted by one on 2026-12-12 because 22 was taken; the next free number is 23.**
2. DONE and LIVE (Phase 1): `23_archive_only.sql`. It drops nothing (restrictive policy instead). Original plan: drop only the policy "orders admin delete" and replace with an archive RPC
   (dropping a *policy* still needs the owner's OK: D5).
3. DONE and LIVE (Phase 1, as `24_booster_model.sql` + `25_admin_order_rpcs.sql`): limit `items`/`discount_codes` writes and `save_run` prices to platform staff with the
   `catalog`/`discounts` perms (decision D1).
4. DONE IN REPO (Phase 3, 2026-12-18, not live): `27_job_board.sql` (job board without contacts + SEC-5 policy).
5. DONE IN REPO (Phase 2, 2026-12-15, not live yet): `26_order_stage.sql`: `orders.stage` column kept in sync by trigger + `order_events.actor_id` + `order_view*`. **The next free number is 27**; the numbers in items 4 and 6–8 are the old plan's and shift when used.
6. DONE IN REPO (Phase 3, in `27_job_board.sql`): applications history, eligibility (booster games), apply/accept/decline RPCs. Optional `28_discord_assignment_mode.sql`. **Next free number: 29** (items 7–8 shift).
7. `28_ledger.sql`: `ledger_entries` append-only, platform default commission, earnings booked on admin closeout.
8. `29_refunds.sql`, `30_payout_requests.sql`, `31_notifications.sql`, `32_booster_docs.sql` (private bucket).

## 8. How to verify the live database (owner or a session with access)

Run these read-only queries in **Supabase → SQL Editor**:

```sql
-- which of our functions exist (18 = start_job, 19 = order_awaits_payment, 20 = submit_job_proof)
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('start_job','order_awaits_payment','submit_job_proof','record_payout');
-- tables from 20
select table_name from information_schema.tables where table_schema='public' and table_name in ('order_closeout','order_proofs');
-- 21 and 22 (21 = orders_need_prices, 22 = market_buy and the market_* tables)
select proname from pg_proc where pronamespace = 'public'::regnamespace and proname in ('orders_need_prices','chat_quote_order','market_buy','apply_as_seller');
select table_name from information_schema.tables where table_schema='public' and table_name in ('market_deals','market_listings','sellers','seller_applications','seller_payouts','market_settings','market_games','market_categories');
-- buckets
select id, public from storage.buckets;
-- realtime tables
select tablename from pg_publication_tables where pubname = 'supabase_realtime';
```

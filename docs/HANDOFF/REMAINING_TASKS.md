# Remaining tasks (ordered roadmap)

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

Written 2026-12-11 from the inspection of repo @ `d2f9d51`. **Refreshed 2026-12-12** against the repo at `3e72792`.
Work top to bottom: take the lowest ID whose dependencies are done.

## Current state (2026-12-19)

**Done:** T-00a to T-05, T-08, T-09, T-10, T-11 (record only), T-16 (full refunds; fix 39 adds partial refunds by hand), T-18 (in-app), T-20, T-22, T-23 (except PROJECT_AUDIT.md). Phases 1–6 of the core-flow plan are done.
**Open:** T-06 sandbox payments (owner) · T-07 owner settings · BUG-18 (ask first; before PayPal goes live) · T-31 phone layout of /trust/ (BUG-20) · T-12, T-13, T-14 (partly: 36), T-17, T-19, T-21, T-24, T-26 to T-29 · the rest of Phase 14.
The task descriptions below are the original plan; where they say "not live" or "not started", this section wins.

**Phase 1 DONE and LIVE (2026-12-12; PR #6 merged `109a691`; live has 01–25):** T-03, T-04 and the SEC-6 part of T-05 (migrations 23, 24, 25; see KNOWN_ISSUES). Everything else below is still not started.

**Phase 2 (T-09) is merged and LIVE (live = 01–26, owner ran 26 on 2026-12-15).** **Phase 3 (2026-12-18): IN REPO on branch `phase-3-jobs`, NOT LIVE** until the owner runs `27_job_board.sql` (and, with his OK, the optional `28_discord_assignment_mode.sql`) and merges the branch. It does T-05 and T-10.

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

**Migration numbers:** `22_seller_market.sql` took number 22 after this roadmap was written, so every new-migration name below is shifted by one (the roadmap first said `22_archive_only`, it is now `23_archive_only`, and so on). Always use the next free number.
Every database change is a **new, additive, re-runnable** file in `supabase/` with a test in `supabase/tests/`. Anything that
drops a policy/column, deletes data, or changes live payments needs george's explicit OK first.

Decisions still open with the owner:
- **D6** Platform commission: the code's default is 0%; Phase 14 decided booster shares 60/60/65% (not built).
- **Protection period:** 3 days in code (and 14 for problem reports); Phase 14 decided a 4-day warranty (not built).
Decided since: D1 (boosters are members of the platform team), D4 (one stage column), D5 (archive only), D8 (boosters apply).

Decided already: payment before service (2026-12-10); only the admin completes an order after checking a proof
screenshot, then records the payout with a screenshot (2026-12-10); boosters use job buttons only (18, 2026-12-09).

---

## Outside the roadmap: seller marketplace (added 2026-12-12)

Owner decisions of 2026-12-11 (see `CLAUDE_HANDOFF.md` §3a). These do not replace any task below; they run in parallel.

| ID | Task | State |
|---|---|---|
| M-1 | Phases 1–3: database (`22_seller_market.sql`), admin screens (Members → Marketplace), seller page `/sell/` | DONE; 22 live since 2026-12-12 |
| M-2 | Phase 4: buyers (offers on `/marketplace/`, `BuyDialog`, `MarketPanel`) | DONE in repo (`c3713c6`, merged into `main`) |
| M-3 | Owner runs `21_no_zero_orders.sql`, then `22_seller_market.sql`, in the SQL Editor | Open (owner) |
| M-4 | Turn `features.marketplace` on (`src/lib/features.ts`) once real offers exist | Open (owner decision) |
| M-5 | Check that T-11 (ledger), T-16 (refunds) and T-17 (payout requests) also cover marketplace money (`market_deals`, `seller_payouts`, 10% commission, protection period), not only boosting orders | Open: design check before starting those tasks |
| M-6 | Payments end to end for `MK-` orders in sandbox (extend T-06) | Open |

## P0: Critical (safe operation)

### T-00a Fix staff button contrast (quick win): DONE 2026-12-11
- **Priority:** P1, but do it first: it is one CSS fix · **Dependencies:** none
- **Description:** Gold primary buttons on staff screens show light text (1.22:1). Make `.primary` text `var(--ink)` inside `#admin-bar` and staff pages (find the rule that overrides `text-ink`).
- **Location:** `src/styles/brand.css`, `src/components/ui/Button.tsx`, `src/components/layout/AdminBottomBar.tsx`
- **Acceptance:** `npx playwright test tests/a11y/staff.spec.ts` passes on desktop and mobile.

### T-00 Confirm what is live: DONE 2026-12-11 (live has 18; not 19 or 20)
- **Priority:** P0 · **Dependencies:** none
- **Description:** Find out which migrations ran on live Supabase and whether the latest deploy is green.
- **Why:** The repo has 01–18; 19 and 20 were built and delivered as zips but are not in the repo. Building on the wrong base
  breaks things.
- **Reuse:** read-only queries in `DATABASE_STATUS.md` §8.
- **Expected changes:** none to code. Record the answer in `CLAUDE_HANDOFF.md` §1 and a new `supabase/APPLIED.md`.
- **Acceptance:** It is written down whether 18, 19, 20 exist live (functions `start_job`, `order_awaits_payment`,
  `submit_job_proof`), and whether the last GitHub Actions deploy passed.

### T-01 Merge pay-first (19) and admin closeout (20) into the repo: DONE in repo 2026-12-11; owner runs 19 then 20 in the SQL Editor
- **Priority:** P0 · **Dependencies:** T-00
- **Description:** Add `supabase/19_pay_first.sql`, `supabase/20_closeout.sql`, their tests, and the frontend files from
  fix-3 and fix-4 (Closeout dialogs, "Send proof", "Check proof", "Pay booster", `ProofBadge`). Upload order: fix-3, then
  fix-4 (fix-4's versions of `OrderList.tsx`, `OrderDetail.tsx`, `DashboardPage.tsx`, `rpc/orders.ts`, `types/database.ts`
  win). The redesign Stage 1–2 files do not overlap with these.
- **Why:** SEC-2, SEC-3 and owner decisions of 2026-12-10.
- **Location / files:** `supabase/`, `supabase/tests/test_pay_first.sql`, `test_closeout.sql`, `src/features/orders/dashboard/*`,
  `src/features/checkout/*`, `src/lib/supabase/{rpc/orders.ts,storage.ts}`, `tests/e2e/dashboard.spec.ts`.
- **Database:** 19 and 20 (already written). Owner pastes them in the SQL Editor if T-00 shows they are not live.
- **Acceptance:** `npm run test:sql` passes 11/11 files; unit and e2e pass; a booster cannot complete an order; an unpaid
  order cannot start; admin can Check proof → Pay booster (with screenshot) → order Completed.

### T-02 Decide how text-price ("from $X") services are ordered: DONE 2026-12-11 (owner chose "Ask for a price in chat"; `21_no_zero_orders.sql`)
- **Priority:** P0 · **Dependencies:** T-01
- **Description:** With pay-first, an order with a `null` line price (total 0) can't be paid. Either block checkout for text
  prices and send the customer to chat for a quote, or add a staff "set quote" step before payment.
- **Reuse:** `create_order`, pricing lib `src/features/pricing/lib`, chat `chat_create_order`.
- **Database:** small RPC change in a new migration (e.g. reject total 0 unless `source = 'chat'` quote).
- **Acceptance:** No paid-first order can be created with total 0 by a customer; quoted orders are priced by staff only.

### T-03 Archive only: stop hard deletes of orders
- **STATUS: DONE and LIVE (Phase 1, 2026-12-12; `23_archive_only.sql` run on live).** No policy was dropped: a RESTRICTIVE `orders never deleted` policy + trigger `orders_no_delete` + `admin_archive`/`admin_unarchive` + `teams_keep_history`. Dashboard: Archive/Unarchive, no Delete, `deleteOrder` removed from `table-writes.ts`.
- **Priority:** P0 · **Dependencies:** T-00, decision D5
- **Description:** Replace "Delete order" in the dashboard with "Archive" (column `archived` exists). Drop the policy
  "orders admin delete" (policy drop needs the owner's OK) and keep a platform-owner-only purge RPC if wanted.
- **Reuse:** `table-writes.ts` `deleteOrder`, dashboard buttons, `orders.archived`.
- **Database:** `23_archive_only.sql`.
- **Acceptance:** A team admin's `delete from orders` affects 0 rows; payments/events/disputes stay; UI shows Archive.

### T-04 Platform-owned pricing (managed marketplace)
- **STATUS: DONE and LIVE (Phase 1, 2026-12-12; `24_booster_model.sql` and `25_admin_order_rpcs.sql` run on live).** Files are `24_booster_model.sql` and `25_admin_order_rpcs.sql`, not `24_platform_pricing.sql`. Nothing was dropped (restrictive policies, triggers, replaced functions). Open: team-wide discount codes are still per host team; the Discord paid/unpaid buttons still let leaders flip payment (SEC-6 remaining path); `orders.stage`, `order_view`, the job board and the ledger are untouched (later phases).
- **Priority:** P0 · **Dependencies:** decision D1
- **Description:** Only platform staff with `catalog` perm write `items` (services/prices); only `discounts` perm writes
  `discount_codes` (make codes platform-wide); `save_run` price fields only for `catalog` perm. Team leaders keep organising
  boosters. Only `payments` perm (or the webhook) may set `payment_status`.
- **Reuse:** `has_perm`, `items perm *` policies, discount editor, run editor.
- **Database:** `24_platform_pricing.sql` (replace team-admin policies; additive helper functions).
- **Acceptance:** SQL test: team admin without perms cannot insert/update a service, change a run price, create a code, or
  mark paid; platform staff can.

### T-05 Job board without customer contacts: DONE and LIVE (Phase 3)
- **Done:** `27_job_board.sql`: `job_board()` (game, lines + options, qty/runs, created, ETA, applicant count, estimated
  earnings; no name/e-mail/Discord/notes/client id/order code) and the RESTRICTIVE policy "orders boosters see own jobs
  only" (SEC-5). Tests: `test_job_board.sql` A–B, `tests/e2e/jobs.spec.ts`. Still leaking elsewhere: SEC-15, SEC-16.
- **Priority:** P0 · **Dependencies:** T-01
- **Description:** Open jobs are shown to boosters through an RPC/view that returns game, service, options, price share and
  ETA but no name/email/Discord. The booster policy then only returns their assigned jobs.
- **Reuse:** `order_visible_to_booster(_v2)`, `OrderList.tsx`.
- **Database:** `25_job_board.sql`.
- **Acceptance:** SQL test: a plain booster sees no contact fields for jobs not assigned to them.

### T-06 Verify payments end to end in sandbox
- **Before switching PayPal on:** fix BUG-18 (`KNOWN_ISSUES.md`): a refund from PayPal’s own screen marks the whole order refunded.
- **Priority:** P0 · **Dependencies:** T-01
- **Description:** With the owner, run a PayPal sandbox and a NOWPayments sandbox payment on the live site; confirm webhooks
  mark the order paid and that pay-first unlocks Start. Document the result. Do not switch to live mode without the owner.
- **Reuse:** `supabase/functions/payments`, `/trust/payments`.
- **Acceptance:** Two sandbox payments recorded in `payments` with `status = paid`, events in `payment_events`.

### T-07 Owner configuration checklist
- **Priority:** P0 · **Dependencies:** none (owner actions)
- **Description:** Rotate the Turnstile secret into Supabase secrets; set Auth Site URL + redirect URLs to the Pages URL; add
  `.env.example` back to the repo.
- **Acceptance:** Sign-up confirmation email links open the live site; `.env.example` present.

## P1: Core MVP

### T-08 Password reset: LIVE (Phase 5, 2026-12-19); the owner must still confirm the redirect URL (T-07)
- **Done:** `requestPasswordReset` / `updatePassword` in `features/auth/actions.ts`, "Forgot your password?" in `AuthForm`, `/reset/` page (`ResetPage`). Tests: unit, e2e (mock), a11y.
- **Original plan (kept for reference):**
- **Dependencies:** T-07 · **Location:** `src/features/auth/actions.ts`, new `/reset` page under `src/app/(store)`
- **Description:** "Forgot password" link → `resetPasswordForEmail` (redirect to `/reset/`) → `updateUser({ password })`.
- **Database:** none. **Acceptance:** e2e test with the mock; works live with the redirect URL.

### T-09 Order stage (full status list): DONE and LIVE (Phase 2)
- **Done:** `26_order_stage.sql`: `orders.stage` with the lowercase names of `MVP_CORE_FLOW_PLAN.md` §5.2 (decision D4,
  2026-12-12 — they replace the uppercase list that was here): awaiting_payment, open, applied (reserved for Phase 3),
  assigned, in_progress, proof_review, changes_requested, awaiting_customer, completed, paid_out, disputed, cancelled,
  refunded. Kept in sync by trigger from existing columns + closeout + disputes (precedence table in
  `DATABASE_STATUS.md`); market orders keep NULL; `order_events.actor_id`; `assert_stage`; `order_view`,
  `order_views`, `order_view_code` (stage + `actions`). Dashboard filter by stage, `StageBadge`, buttons from `actions`.
- **Not done (later phases):** REFUND_PENDING (T-16), `applied` (Phase 3 job board), using `assert_stage` inside the
  order functions (only when a phase changes a rule).

### T-10 Assignment: eligibility, offer/accept, history: DONE and LIVE (Phase 3)
- **Done (decision D8, boosters apply, an admin accepts):** `order_applications` (instead of `order_assignments`),
  `order_release_requests`, `job_settings` (assignment mode apply/first_come, max active jobs), per-booster limit,
  eligibility by `booster_profiles.games`, RPCs `apply_for_job`, `withdraw_application`, `accept_application`,
  `decline_application`, `request_release`, `approve_release`, `reject_release`, stage `applied`, `/jobs/` page,
  applicants in the order details, Jobs settings tab. Discord claim: optional `28_discord_assignment_mode.sql` (owner OK).
  The two-session race is covered by the row lock + unique index + a sequential proof (PGlite has one connection).
- **Original plan (kept for reference):**
- **Dependencies:** T-05, T-09 · **Database:** `27_assignments.sql`: `order_assignments` (order, booster, status
  offered/accepted/declined/released/removed, by, at), unique partial index "one active assignee", RPCs
  `offer_job`, `accept_job`, `decline_job` with `for update`; eligibility = booster `booster_profiles.games` contains the
  order game.
- **Reuse:** `start_job`, `release_job`, `bulk_assign`, `route_order`, Discord claim. **Acceptance:** SQL tests incl. two
  sessions accepting at once (one wins); history visible in order detail.

> **Phase 4 (2026-12-18, in repo, not live):** the payout gate of T-11/T-16 is done in `29_confirm_and_payout_gate.sql` (payout only after the client confirms or 3 days with no dispute). The ledger, commission (D6), refunds and payout requests are still open.

### T-11 Financial ledger and commission: RECORD-ONLY PART DONE and LIVE (Phase 7, `32_ledger.sql`)
- **Done (2026-12-19):** append-only `ledger_entries`, commission default 0% (D6: owner to set the real number), earning / commission / payout / reversal booking by triggers, `my_earnings`, `ledger_admin`, `ledger_backfill`. **Still open:** refund flow (T-16), payout requests (T-17), `join_order` self-reporting lock, linking `/hub` team balances to the ledger.
- **Original plan (kept for reference):**
- **Dependencies:** T-01, decision D6 · **Database:** `28_ledger.sql`: `ledger_entries` (append-only: no update/delete
  policies, reversal rows instead), platform default commission setting, booster earning booked when the admin closes the
  order (fix-4 closeout), payout entries from `record_payout`; lock `join_order` self-reporting behind a lead approval.
- **Reuse:** `calc_shares`, `order_shares`, `team_ledger`, `team_balances`, `payout_batches`.
- **Acceptance:** sum of entries per booster = balance shown in `/hub`; refund creates reversal; SQL tests.

### T-12 Webhook idempotency
- **Dependencies:** none · **Database:** unique index on `payment_events (provider, event_id)` where not null (new
  migration; check existing duplicates first, read-only). **Acceptance:** replaying a webhook inserts nothing new.

### T-13 Server quote before checkout
- **Dependencies:** T-02 · **Database:** `quote_order(p_items jsonb, p_code text)` RPC reusing `create_order`'s pricing
  (refactor into a shared SQL function). **UI:** cart and checkout show the server breakdown. **Acceptance:** quote total =
  created order total in tests.

### T-14 Coupons counted on payment, platform-wide
- **Dependencies:** T-04, T-11 · **Database:** `coupon_usages` (code, order, client, at), count on paid; per-customer
  limit; fixed-amount option. **Acceptance:** unpaid orders don't use up a code.

### T-15 Booster desks UI (List/Table switch, proof/closeout screens styled) (not started; checked 2026-12-12)
- **Dependencies:** T-01 · **Location:** `src/features/orders/dashboard/*`, `src/features/hub/*`, `src/styles/brand.css`
- **Description:** Owner-approved concepts in project files `docs/stage0/concepts/view-booster3.*`, `view-admin-review.*`:
  boosters default List, admins default Table; seller hub gets All/Boosting/Marketplace switch (marketplace hidden while
  `features.marketplace` is false). Visual only. **Acceptance:** e2e + axe pass on desktop and mobile.

## P2: Operational MVP

| ID | Title | Dependencies | Summary | Database |
|---|---|---|---|---|
| T-16 | Refunds | T-09, T-11 | **FULL refunds LIVE (Phase 8, `33_refunds.sql`; PayPal sending needs the `payments` function re-deployed after T-06).** Still open: partial refunds, a REFUND_PENDING order stage, NOWPayments refunds by API | `33_refunds.sql` (`refunds` table) |
| T-17 | Booster payout requests | T-11 | Booster requests payout of eligible balance (hold period); admin approves into a payout batch | `30_payout_requests.sql` |
| T-18 | Notifications | T-09 | **In-app part DONE and LIVE (Phase 6, `31_notifications.sql`).** Still open: e-mail for order paid / proof checked / completed (Edge Function + provider, owner picks) | `31_notifications.sql` |
| T-19 | Booster documents and availability | none | Private `booster-docs` bucket, documents table, availability + max active jobs on `booster_profiles` | `32_booster_docs.sql` |
| T-20 | Rate limit per client (**LIVE, Phase 11, `36_spam_limits.sql`**) | none | Per-IP/per-client limit using `captcha_passes` / client id instead of a global team cap | small migration |
| T-21 | Dispute evidence uploads | T-19 (bucket pattern) | Upload screenshots to a private bucket from the dispute form | migration + UI |
| T-22 | Run SQL tests in CI (**done, Phase 12**) | none | Add a Postgres service to `deploy.yml` and run `npm run test:sql` | none |
| T-23 | Fix doc drift (**SETUP.md, next.config, APPLIED.md done in Phase 12; PROJECT_AUDIT.md left**) | none | Update `docs/SETUP.md`, `docs/PROJECT_AUDIT.md`, the `next.config.ts` comment; add `supabase/APPLIED.md`. 2026-12-12: this HANDOFF folder was refreshed, but `docs/SETUP.md` still says SQL 01–17 and mentions `legacy/`, and `supabase/APPLIED.md` does not exist | none |
| T-24 | Order chat scope | T-10 | Only assigned booster + staff read order messages | policy change (owner OK) |

## P3: Future enhancements

| ID | Title | Summary |
|---|---|---|
| T-25 | Redesign stages 3–8 | **DONE 2026-12-11**: stages 3 (home, Boosting, All games, Marketplace), 4 (game and service pages), 6 (sign-in, track, account, checkout, profiles, staff toggles), 7 (polish, dead CSS removed), 8 (owner feedback). No stage 5 commit exists. Left over: owner checks staff screens and the other pages, then the legacy CSS it replaces is deleted (`src/styles/legacy/*`, TD-6). Reference: `docs/DESIGN_SYSTEM.md` |
| T-26 | Automatic assignment | Score eligible boosters by games, availability, workload |
| T-27 | Reports | Sales, finance, booster performance exports |
| T-28 | Advanced chat | Attachments, read receipts for order chat, realtime for order messages |
| T-29 | More payment providers / live switch | Stripe or others; only with owner approval |
| T-30 | Bundle trim | **DONE 2026-12-11** per the Stage 7 commit (home 367.1 → 363.2 KB gzip by splitting home, Boosting and All games into their own modules). Not re-measured on 2026-12-12; later stages and the marketplace may have added weight, so re-check with `npm run build` |
| T-31 | Phone layout of `/trust/` pages | none | The wrapper class `trust` collides with the storefront badge style (BUG-20): rename it; then remove the keyboard-press workaround in `tests/e2e/refunds.spec.ts` | none |

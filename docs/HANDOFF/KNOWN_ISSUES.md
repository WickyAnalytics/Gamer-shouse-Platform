| BUG-5 | MEDIUM | Browser tests that fail **before and after** Phase 1 (checked on `51c33fd` and on Phase 1 with the same setup): `commerce.spec.ts` "track page…" and "guest creates an account…" (the sticky `.cart-bar` Order button is covered by the footer, so the click times out; looks like a layout bug from the redesign) and `tests/a11y/staff.spec.ts` (times out at 240 s, cause not investigated; it may only be slow on Windows because every mock request starts a `psql`). Not caused by Phase 1. | local Playwright run 2026-12-12 |
# Known issues

Inspected 2026-12-11, repo @ `d2f9d51`. **Refreshed 2026-12-12** at `3e72792`: SEC-1, SEC-4, SEC-5 and SEC-11 were re-checked in the SQL and are still open; the others were not re-checked; nothing was re-tested. Severity: CRITICAL · HIGH · MEDIUM · LOW.
"Live" means the production Supabase project, which could not be reached during the inspection.

**Phase 1 (2026-12-12): DONE and LIVE.** SEC-1, SEC-4, SEC-6, SEC-12 and the solo-owner finding (SEC-14) are fixed by migrations 23, 24 and 25. The owner ran 22, 23, 24 and 25 on live Supabase on 2026-12-12 (all succeeded; live now has 01–25), PR #6 (`phase-1-safety`) is merged into `main` as `109a691` and the GitHub Pages deploy is green. Phase 1 checks (run 2026-12-12 on a local Postgres 16 + Chrome): `npm run test:sql:lite` all 01–25 and 14 test files pass; `tests/e2e/dashboard.spec.ts` 8/8 pass on desktop and mobile (it covers Mark paid with a note, archive, and no Delete button). See BUG-5 for browser tests that fail with or without Phase 1.

## 1. Security concerns

| ID | Severity | Issue | Evidence | Fix (task) |
|---|---|---|---|---|
| SEC-1 | FIXED (LIVE 2026-12-12) | Team owners/admins could **hard-delete orders**. Now a RESTRICTIVE policy `"orders never deleted"` (`for delete using (false)`) plus trigger `orders_no_delete` (blocks `anon`/`authenticated`/`service_role`) stop every delete from the app and the API; the dashboard has Archive/Unarchive instead. The database owner (SQL Editor) can still repair data by hand. | `23_archive_only.sql`, `test_admin_orders.sql`, `test_solo_booster.sql` | T-03 done |
| SEC-2 | FIXED (live since 2026-12-11) | Boosters completed orders themselves. Now only the admin completes after checking a proof screenshot and recording the payout. | `20_closeout.sql`, `Closeout.tsx` | Live: owner ran 20 on 2026-12-11 |
| SEC-3 | FIXED (live since 2026-12-11) | Work could start before payment. Now every new order is pay-first and unpaid orders can't start. | `19_pay_first.sql` | Live: owner ran 19 on 2026-12-11 |
| SEC-4 | FIXED (LIVE 2026-12-12) | Price control outside the platform. Now RESTRICTIVE policies make `items` writes need the Catalog permission (`item_perm(kind)`) and `discount_codes` writes need the Discounts permission; `save_run` lets only Catalog change `price`/`sale_price` (a leader's new run takes the linked service's price); `check_discount` answers only for the host team. Team-admin policies were NOT dropped, only narrowed. | `24_booster_model.sql`, `test_solo_booster.sql`, `test_runs.sql` | T-04 done |
| SEC-5 | HIGH | Boosters see customer name, email and Discord on **open, unassigned** jobs of their team. | "orders booster scope" policy in `18_lockdown.sql` (documented as still open) | T-05 |
| SEC-6 | FIXED (LIVE 2026-12-12), one path left | `payment_status` could be set by team leaders. Now trigger `orders_zzzzzz_admin_guard` refuses any direct `payment_status` change from an API caller; "Mark paid" is `admin_mark_paid` (Payments permission, note required, order event); status/assignment/archive need the Orders permission or the job buttons. **Remaining path:** `discord_order_action` (Discord "paid/unpaid" buttons, service role via the Edge Function) still lets team leaders flip payment. Left unchanged on purpose (outside Phase 1). | `25_admin_order_rpcs.sql`, `test_admin_orders.sql`, `test_pay_first.sql` | T-04/T-05 partly done |
| SEC-7 | HIGH | Turnstile secret was pasted in a chat earlier; it must be rotated and saved as `TURNSTILE_SECRET` in Supabase. | Project notes | Owner action, NEEDS VERIFICATION |
| SEC-8 | MEDIUM | Boosters self-report work units (`join_order`), which sets their share until a lead locks the split. | `06_payouts.sql` `join_order` | T-11 |
| SEC-9 | MEDIUM | Coupon uses are counted at order **creation**: unpaid orders can burn a limited code. | `create_order` | T-14 |
| SEC-10 | MEDIUM | Order rate limit (30/min) is per team, not per client: a spammer could block real orders for a minute (Turnstile reduces this). | `01_schema.sql:229` and later `create_order` versions | T-20 |
| SEC-11 | MEDIUM | `payment_events` has no unique event id: a replayed webhook is detected only by payment state, not by event. | `17_payments.sql` | T-12 |
| SEC-12 | FIXED (LIVE 2026-12-12) | A team that has orders or payout batches can no longer be deleted (trigger `teams_keep_history`, foreign keys unchanged). | `23_archive_only.sql` | T-03 done |
| SEC-14 | FIXED (LIVE 2026-12-12); live data was clean | **A booster approved in "solo" mode became OWNER of a new `solo` team**, and `is_team_admin`/`order_is_lead` then gave them powers meant for leaders (proven in step A with `test_solo_booster.sql` on 01–22: mark paid, assign self, start an unpaid order, write items, 90% codes and run prices for the solo team id; sell through the host shop at $0.10 / a $1 run). Fixed: approval always adds the booster to the host team as `booster`, no solo team or team_secrets row is created, orders and run bookings from the site must be on the host team (squad `type='team'` runs still allowed, solo runs refused and hidden from the public). The owner checked live: 0 solo teams, platform staff = 1 owner + 2 admins, nothing abused, so no downgrade of live memberships was needed. | `24_booster_model.sql`, `test_solo_booster.sql` (kept as a regression test), `supabase/read_only/solo_teams_check.sql` | Done |
| SEC-13 | LOW | Order code (`PREFIX-` + 8 hex) is a bearer secret for `/track`; it shows order details and chat to anyone who has it. | `01_schema.sql:243`, `track_order` | Accept for MVP |

## 2. Bugs and broken behaviour

| ID | Severity | Issue | Evidence |
|---|---|---|---|
| BUG-0 | FIXED 2026-12-11 | Staff screens failed WCAG contrast: gold primary buttons showed light text `#edebf7` on gold (1.22:1). Cause: the `Button` base style had `text-text` and the primary style `text-ink`; both classes were on the element and `.text-text` comes later in the CSS, so it won. Fix: `text-text` moved from the base style to the `ghost` and `plain` styles. | `src/components/ui/Button.tsx`; `tests/a11y/staff.spec.ts` passes |
| BUG-1 | FIXED in repo 2026-12-11 | Services without a fixed price created $0 orders that could never be paid under pay-first. Now refused; customers use "Ask for a price" and staff create the order in chat with a price. | `21_no_zero_orders.sql`, `test_no_zero_orders.sql` |
| BUG-2 | RESOLVED 2026-12-12 | Live Supabase had 01–20 (owner query 2026-12-11), so the 22 screens (`/sell/`, Members → Marketplace) called RPCs that did not exist. The owner ran `22_seller_market.sql` on live on 2026-12-12 and it returned "Seller marketplace ready" (22 refuses to run without 21, so 21 is live too). Phase 1 then followed the rule (23, 24, 25 run on live before PR #6 was merged), so **live now has 01–25.** Keep doing that: run each new migration on live before its PR is merged. | owner report 2026-12-12 |
| BUG-3 | LOW | The "Chat ended" report: after a client ends a support chat and closes the panel, later staff replies show no unread dot until reload (polling stops). Not reproduced as a bug; kept as is. | `src/features/chat` |
$1

## 3. Incomplete features (see `IMPLEMENTATION_STATUS.md`)

Password reset; refunds initiated by admin; financial ledger; booster payout requests; booster documents and availability;
job eligibility matching and offer/accept flow; assignment history; in-app and email notifications; dispute evidence uploads;
server-side quote; 11-stage order status; platform-wide coupons; the desks List/Table switch. (Redesign stages 3–8 are done, 2026-12-11.)
Owner direction from 2026-12-11: sellers list their own offers and prices on the marketplace while admins manage games and
categories. **Built in part** (2026-12-12): database (22), admin screens and the seller page are in the repo; the buyer side
(phase 4) is merged too; nothing is live until the owner runs 22 and switches `features.marketplace` on.
Still not built: boosting categories unified across all games (catalog restructure; not found in the code on 2026-12-12).

## 4. Technical debt

| ID | Severity | Item |
|---|---|---|
| TD-1 | MEDIUM | Legacy direct table writes in `src/lib/supabase/table-writes.ts` (orders, items, order messages, discounts, chat KB). Allowed by an owner decision; move behind RPCs gradually. |
| TD-2 | MEDIUM | CI runs typecheck, lint, unit, build only. SQL tests and Playwright run only locally. |
| TD-3 | LOW | Two booster tables: `boosters` (per-team payout list) and `booster_profiles` (per user). Not linked. |
| TD-4 | LOW | Order status is split across `status`, `payment_status`, `payment_plan`, `assigned_to`, `archived`. |
| TD-5 | LOW (probably fixed) | Public JS was 366.1 KB gzip vs about 363 KB budget on 2026-12-11. The Stage 7 commit reports home at 363.2 KB after splitting modules. Not re-measured since the marketplace work; run `npm run build` to confirm. |
| TD-6 | LOW | (Stage 7 removed 133 unused selectors; line counts below are from 2026-12-11 and not recounted.) Large carried-over CSS (`src/styles/legacy/*.css`, 1,519 lines) next to Tailwind and `brand.css` (1,253 lines); 41 `!important`. Three card looks, four tab and chip styles, 25 radii. Being replaced stage by stage by Arcade House (`docs/DESIGN_SYSTEM.md` §2, clashes C-1…C-15). |
| TD-7 | LOW | Docs drift (still true 2026-12-12 for SETUP.md): `docs/SETUP.md` (says SQL 01–17, mentions `legacy/`), `docs/PROJECT_AUDIT.md` (mentions `ci.yml`), `next.config.ts` comment points to missing `docs/ARCHITECTURE.md`. |
| TD-8 | FIXED 2026-12-11 (redesign Stage 2) | Default brand colour `--site #a855ff` had white text at 3.88:1. `--on-site` now follows the runtime contrast pick (default ink, 5:1). |
| TD-10 | CHECKED 2026-12-11 | Redesign Stage 2 changed the shared Button, Tabs, Dialog and fields used by staff screens. Checked signed in on 15 staff screens at 3 widths: no serious axe problems. Old purple toggles and Team & roles tabs remain until Stage 6. |
| TD-9 | LOW | `scripts/check-build.mjs` and `tests/e2e/support/serve.mjs` built paths with `URL.pathname`, which breaks on Windows (`D:\D:\…`). Fixed 2026-12-11 with `fileURLToPath`. When running the test server from Git Bash, set `MSYS_NO_PATHCONV=1` or the base path argument is rewritten. |

## 5. Missing configuration

| Item | Where | Status |
|---|---|---|
| `.env.example` | repo root | Missing from the repo (GitHub web upload skipped the dotfile). Content: the 5 `NEXT_PUBLIC_*` names in `CLAUDE_HANDOFF.md` §9 |
| Supabase Auth Site URL and redirect URLs → Pages URL | Supabase → Authentication → URL Configuration | NEEDS VERIFICATION (owner to-do) |
| `TURNSTILE_SECRET` rotated | Supabase → Edge Functions → Secrets | NEEDS VERIFICATION |
| Payment provider keys and webhook ids, live vs sandbox | Supabase function secrets + admin Payments settings | NEEDS VERIFICATION |
| Platform default commission (`house_percent`, default 0) | `set_team_house` / future setting | Not decided (D6). The marketplace has its own 10% commission in `market_settings` (decided 2026-12-11) |
| Run `21_no_zero_orders.sql`, then `22_seller_market.sql` | Supabase → SQL Editor | Owner to-do; not confirmed live |
| Decide when to switch `features.marketplace` on (phase 4 is merged) | `src/lib/features.ts` | Open |

## 6. Unverified integrations

- **PayPal and NOWPayments**: code and webhook verification exist and are unit/SQL tested; no live or sandbox end-to-end run
  was observed. Treat payments as **not production-verified**.
- **Discord bot and webhooks**: code present; live config unknown.
- **Cloudflare Turnstile**: code present; whether it is switched on live is unknown.
- **Anthropic AI support replies**: optional; off by default (SQL menu bot in use).
- **Supabase Realtime** publication on the live project.
- **Live GitHub Pages deploy** of commit `d2f9d51`: the inspection sandbox could not reach the site or the Actions API.

## 7. Content to fix in admin (found in the design audit, 2026-12-11)

| ID | Issue | Fix |
|---|---|---|
| CNT-1 | Home "Why us" card (shown on Home again since Stage 8) "Safe and transparent" says "Pay before or after, your choice." on the live site. This breaks the pay-first rule. The text is homepage content in the database. | Admin → Homepage: change it, e.g. "Pay first, then chat with your booster inside the order and follow every step." |
| CNT-2 | Footer shows the old purple raster emblem (Site settings → footer emblem). | Remove it or upload the new house mark; Stage 2 draws the house mark when no emblem is set. |

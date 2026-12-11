# Gamers House: project handoff for Claude Code

> **The platform owns the catalog, pricing, customer relationships, orders, payments, and financial operations. Boosters
> only execute assigned platform orders. Boosters cannot create services, listings, or prices.**

## 1. Current project snapshot

| Item | Value |
|---|---|
| Report date | 2026-12-11 (Africa/Cairo) |
| Project | Gamers House (package name `gamers-house`, version `9.0.0`) |
| Repository | `github.com/wickyanalytics/Gamer-shouse-Platform`, branch `main`, inspected at commit `d2f9d51` (2026-12-11 00:09 +02:00), 11 commits, uploaded through the GitHub web UI |
| Live site | `https://wickyanalytics.github.io/Gamer-shouse-Platform/` (GitHub Pages, static export). Reachability of this commit: NEEDS VERIFICATION |
| Repository structure | `src/app` (routes), `src/features` (feature modules), `src/components`, `src/lib`, `src/styles`, `src/types`, `src/data/seed.json`, `supabase/` (SQL 01–18, `functions/`, `tests/`, `catalog/`), `tests/` (unit, e2e, a11y, fixtures), `tools/`, `scripts/`, `docs/`, `.github/workflows/deploy.yml` |
| Frontend | Next.js ^16.5.1 (App Router, `output: "export"`), React ^19.3.1, TypeScript ^6.0.3 strict, Tailwind CSS ^4.3.3, Radix UI, TanStack Query ^5.108.7, Zustand ^5.1.0, react-hook-form ^7.93.0, DOMPurify |
| Backend | Supabase: PostgreSQL (RLS + `security definer` RPCs), Edge Functions (Deno) `captcha`, `payments`, `discord`, `support`; supabase-js ^2.120.0. No Node server |
| Database | PostgreSQL on Supabase project ref `lheplpdetvmlyhgcxkaq`. 49 tables, 79 RLS policies, 249 functions (from migrations 01–18) |
| Authentication | Supabase Auth: email + password, optional TOTP MFA, optional Cloudflare Turnstile captcha |
| Storage | Supabase Storage: one public bucket `site` (private `order-proofs` only in un-merged migration 20) |
| Realtime | Supabase Realtime on `chat_threads`, `chat_messages`, `runs` |
| Payments | PayPal Orders v2 + NOWPayments (crypto) through the `payments` Edge Function; sandbox/live switch in admin. **Not production-verified** |
| Application status | Live storefront with catalog, cart, checkout, order tracking, support chat, staff dashboard, roles, reviews, disputes. Managed-marketplace hardening is half done: booster lockdown (18) is in the repo; pay-first (19) and admin-only closeout (20) are built and tested but **not in the repo** |
| Most recently verified (2026-12-11, local) | `npm run typecheck` ✔, `npm run lint` ✔, `npm test` 214/214 ✔ (with `GH_TEST_DB`), `npm run test:sql` 9/9 files ✔, 01–20 together 11/11 SQL files ✔, `npm run build` + `check-build` ✔, Playwright 177 passed / 4 failed (2 = a parallel-run flake that passes alone, 2 = one real contrast regression on staff screens, fixed the same day: staff a11y now passes) |
| Latest change | 2026-12-11: `21_no_zero_orders.sql` + "Ask for a price" (services without a fixed price are quoted in chat; no $0 customer orders). Earlier the same day: 19 + 20 merged and run live; gold button contrast fixed |
| Highest-priority blocker | None blocking. Live Supabase has 01–20 (confirmed 2026-12-11); 21 must be run before its PR is merged. Next code task: T-03 archive only (needs decision D5) |

**Feature matrix totals** (162 rows in `IMPLEMENTATION_STATUS.md`): IMPLEMENTED 96 · PARTIALLY IMPLEMENTED 47 ·
NOT IMPLEMENTED 15 · BROKEN 1 · UI ONLY 1 · MOCKED 1 · NEEDS VERIFICATION 1 (plus many rows that note a live check is needed).
Approximate engineering estimate of MVP completion: **about 68%** (pay-first and admin closeout in the repo since 2026-12-11; money ledger,
refunds, payouts and assignment rules remain; 19/20 still need to be run live).

## 2. Product

A multi-game **boosting and coaching** store, inspired by blazingboost.com. Customers buy services such as rank boosting,
win boosting, leveling, coaching, placement matches, raids/dungeon "runs" with seats, and other game-specific services. The
catalog holds 58 games, 533 categories and 109 services (`supabase/12_catalog_data.sql`). A separate item/account
**marketplace** is planned but hidden behind `src/lib/features.ts` → `marketplace: false`.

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
src/app/(store)/   /, account, booster/[slug], game/[slug], login, me/profile, page/[slug], pages, service/[id], signup,
                   team/[slug], track, two-factor
src/app/(staff)/   admin (+ catalog/import, catalog/bulk, homepage, spam), dashboard, design, hub, roles, support,
                   trust/[tab] (reviews, disputes, payments, profiles)
src/features/      account admin auth cart catalog chat checkout design game homepage hub orders pages payments pricing
                   product roles runs spam support trust
src/components/    ui, layout (Header, MobileSheetMenu, SideTabs, AdminBottomBar), brand (HouseMark, HotFlame), system
src/lib/           env, site, routes, features.ts, supabase/{client,build-client,rpc,rpc/*,table-reads,table-writes,edge,storage}
src/styles/        tokens.css, globals.css, brand.css, legacy/*.css
supabase/          01–18 SQL, functions/{captcha,discord,payments,support}, tests/*.sql + run.sh, catalog/catalog-import.json
tests/             unit (Vitest), e2e (Playwright, mock Supabase via psql), a11y (axe), fixtures
tools/             gen-db-types.mjs, paste-functions.mjs, prepare-catalog.mjs
scripts/           check-build.mjs
docs/              SETUP.md, MIGRATION_NOTES.md, MIGRATION_INVENTORY.md, PROJECT_AUDIT.md (+ this HANDOFF folder)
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
(sandbox-level); team payout batches; Discord notifications; redesign Stage 1–2 (brand, header, menu panel, home).

**Partial:** booster permissions (open jobs show contacts; team leaders still mark paid); status model; completion (booster
completes in repo); commission/earnings (computed, default 0%); payouts (team batches only); coupons; notifications
(Discord only); refunds (recorded, not executed); assignment (manual only, no eligibility).

**Missing:** password reset; financial ledger; payout requests; admin refunds; booster documents and availability;
assignment eligibility/offer/history; in-app and email notifications; dispute evidence uploads; server quote; full status
list; private storage (in repo).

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
2. SEC-2/SEC-3 Boosters complete orders and work can start unpaid: fixed in repo (19/20), live once the owner runs them.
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
`payment_events`, `payment_settings`, `order_shares`, `payout_batches`, `payout_lines`, `discount_codes`); support and trust
(`chat_*` ×9, `reviews`, `disputes`, `trust_settings`); platform (`platform_secrets`, `captcha_passes`). Details:
`DATABASE_STATUS.md`.

## 13. Next recommended tasks

(T-00, T-01, T-02 done) → T-03 text-price orders → T-03 archive only → T-04 platform-owned pricing →
T-05 job board without contacts → T-06 sandbox payment run → T-07 owner config → T-08 password reset → T-09 order stage →
T-10 assignment → T-11 ledger. Full list with acceptance criteria: `REMAINING_TASKS.md`.

## 13a. Design system: Arcade House (redesign, from 2026-12-11)

The site is being moved, stage by stage, to one design system called **Arcade House**: Boosting is Player 1 on the
left (violet), Marketplace is Player 2 on the right (blue), home is the house in the middle. Read
`docs/DESIGN_SYSTEM.md` before touching any styling.

- Every colour, font, radius, shadow and motion value lives in `src/styles/tokens.css` (Arcade House names such as
  `--p1`, `--p2`, `--cta`, `--neon-cyan`, `--sh-sticker`). Components are the `ah-` classes in
  `src/styles/arcade.css`. The live style board is `/design`.
- Gold (`--cta`) is for the one main button per screen. Neon cyan/magenta only for outlines and tiny labels. The pixel
  font (Silkscreen, `--pixel`) only for tiny labels such as P1, HOT, NEW.
- Stage plan: 1 audit + system (done 2026-12-11, `/design` only) → 2 shell (done 2026-12-11: shared components + `src/styles/shell.css`) → 3 home → 4 boosting → 5 marketplace
  → 6 other pages → 7 polish. One branch and pull request per stage; the owner approves screenshots at 390, 768 and
  1440 px before the next stage. Screenshots: `node tools/design-shots.mjs <url> <folder>`.
- Visual work only: never change prices, order logic, payments, roles, SQL or RPCs as part of the redesign.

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

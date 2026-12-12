# Architecture status

Inspected 2026-12-11, repo `wickyanalytics/Gamer-shouse-Platform` @ `d2f9d51`. **Refreshed 2026-12-12** at `3e72792` (see the changed rows in §2, §6, §9 and §10); the rest was re-read and still matches the code.

## 1. Big picture

```
Browser (static HTML/JS from GitHub Pages, basePath /Gamer-shouse-Platform)
  │  supabase-js (publishable/anon key, user JWT in localStorage "gh_session")
  ├──► Supabase PostgREST: table reads (RLS)  +  RPCs (security definer functions = the business logic)
  ├──► Supabase Auth (email + password, TOTP MFA, optional Turnstile captcha)
  ├──► Supabase Storage: public bucket "site"
  ├──► Supabase Realtime (WebSocket): chat_threads, chat_messages, runs
  └──► Supabase Edge Functions (fetch, apikey header, Verify JWT off): captcha, payments, discord, support
                                       │
                                       ├──► PayPal Orders v2 / NOWPayments (webhooks come back here, signature checked)
                                       ├──► Cloudflare Turnstile siteverify
                                       ├──► Discord API (bot + webhooks)
                                       └──► Anthropic API (optional AI support replies)
```

There is **no application server**. `next.config.ts` uses `output: "export"`, so Next.js Route Handlers and Server Actions
cannot be used. Every trusted operation is a Postgres function or an Edge Function. This is the confirmed architecture: keep
it. (A comment in `next.config.ts` describes a possible "target B" on Vercel with `@supabase/ssr`; it is not planned.)

## 2. Frontend

| Part | Actual implementation |
|---|---|
| Framework | Next.js `^16.5.1` App Router, React `^19.3.1`, TypeScript `^6.0.3` strict |
| Routing | `src/app/(store)/*` public pages, `src/app/(staff)/*` staff pages; dynamic pages pre-rendered by `generateStaticParams` from the catalog (seed fallback); `trailingSlash: true`; old `#/…` hash links forwarded by `src/components/system/HashRedirect.tsx` |
| Styling | Tailwind `^4.3.3` with the Arcade House design system: tokens in `src/styles/tokens.css`, components in `arcade.css` (`ah-` classes), then per-area layers `shell.css`, `pages.css`, `boosting.css`, `rest.css`, plus `brand.css` and the remaining carried-over CSS in `src/styles/legacy/10…95-*.css` (10 files, being retired). Read `docs/DESIGN_SYSTEM.md` before touching styles |
| Fonts | `next/font/google`: Fredoka, Lilita One, DM Sans, Silkscreen (pixel labels) (`src/app/layout.tsx`) |
| Components | `src/components/ui` (Button with `cva`, Icon, dialogs on Radix), `src/components/layout` (Header, MobileSheetMenu, SideTabs, AdminBottomBar), `src/components/brand` (HouseMark logo animation, HotFlame), `src/components/system` (Providers, SafeHtml with DOMPurify, SiteTheme, HashRedirect) |
| Features | `src/features/<area>`: account, admin, auth, cart, catalog, chat, checkout, design, game, homepage, hub, orders, pages, payments, pricing, product, roles, runs, sell, spam, support, trust. Routes added since the first inspection: `/boosting`, `/games`, `/marketplace`, `/sell` |
| State | Zustand stores (auth session/role `features/auth/store.ts`, cart `features/cart`), TanStack Query `^5.108.7` for server data, react-hook-form for forms |
| Feature flags | `src/lib/features.ts` → `{ marketplace: false }`: buyers see no marketplace offers until the owner switches it on (staff with Catalog or Users perm get a preview in phase 4). The seller page `/sell/` and the Members → Marketplace admin screens work with it off (`/sell/` only shows a "Soon" notice) |
| Data access rules | ESLint (`eslint.config.mjs`) forbids `.from(` outside `src/lib/supabase/table-reads.ts` and `table-writes.ts`; `table-writes.ts` may only be imported by allow-listed files. Everything else goes through typed RPC wrappers in `src/lib/supabase/rpc/*.ts` (`call<"fn_name">`) |
| Types | `src/types/database.ts`, generated from all 22 migrations by `tools/gen-db-types.mjs` on PGlite (`npm run gen:types`; not from the live DB) |
| Bundle | Public first-load JS measured 2026-12-11 before Stage 7: **366.1 KB gzip** (budget about 363 KB). Stage 7 split home, Boosting and All games into their own modules and reports home at 363.2 KB. Not re-measured after the marketplace work |

## 3. Authentication flow

1. `/signup` or checkout calls `supabase.auth.signUp` with `name`, `account_type`, `discord` metadata. A database trigger
   (`handle_new_user`) creates the `profiles` row.
2. If Supabase "Confirm email" is on, the user must click the email link first (redirect URLs must point to the Pages site:
   owner to-do, NEEDS VERIFICATION).
3. `/login` → `signInWithPassword` (+ Turnstile `captchaToken` if Supabase Auth captcha is on).
4. `AuthBootstrap.tsx` listens to `onAuthStateChange`; `useAuth.loadRole()` calls `my_access`, `team_role` and `is_platform_admin` to get
   team roles and platform permissions. The UI shows or hides staff areas from that.
5. When the two-factor rule is switched on (`set_mfa_required`), owners, admins and team leaders need a TOTP session
   (`mfa_ok()` checks the `aal2` claim, `10_roles.sql:102-105`). `/two-factor` enrolls.
6. Sign out: `supabase.auth.signOut()` + local store reset.
7. **Missing:** password reset ("forgot password") flow.

UI gating is cosmetic. Real enforcement is RLS + checks inside every RPC (`has_perm`, `is_team_admin`, `is_platform_admin`,
`order_is_lead`, `is_suspended`).

## 4. Roles

- Platform: `platform_roles` (`owner`, `admin`, `support`) with a permission list (catalog, content, orders, routing,
  payments, payouts, reports, chat, discounts, teams, settings …), `has_perm(perm)`.
- Team: `team_members.role` (`owner`, `admin`, `booster`). The "host" team is the platform's own team.
- Customer: any signed-in user (`profiles.account_type = client`) or a guest using an order code.
- After `18_lockdown.sql`, a *plain booster* (team member, not team leader, no Orders/Payments perm) can only use
  `start_job`, `complete_job`, `release_job` and edit staff notes on their own jobs.

## 5. Data fetching and API boundaries

| Boundary | Where | Notes |
|---|---|---|
| Table reads | `src/lib/supabase/table-reads.ts` | Catalog items, orders for staff; RLS decides rows |
| Table writes (legacy, fenced) | `src/lib/supabase/table-writes.ts` | `items`, `orders` (update/delete), `order_messages`, `discount_codes`, `item_private`, `chat_kb`, `chat_canned`. Owner decision 2026-12-08 to keep them; protected by RLS + triggers |
| RPCs | `src/lib/supabase/rpc/{auth,catalog,chat,hub,market,orders,payments,roles,runs,spam,teams,trust,vault}.ts` (`market.ts` added for 22) | All business actions |
| Edge Functions | `src/lib/supabase/edge.ts` | captcha pass, payment start/capture, support AI |
| Storage | `src/lib/supabase/storage.ts` | Uploads to bucket `site` |
| Build-time data | `src/lib/supabase/build-client.ts` | Reads the catalog during `next build`; falls back to `src/data/seed.json` when Supabase is unreachable (then pages refresh in the browser) |

## 6. Storage

One public bucket, `site`. `20_closeout.sql` (in repo since 2026-12-11, live once run) adds the private bucket
`order-proofs` with signed-URL reads for proof and payout screenshots.

## 7. Realtime

Supabase Realtime for support chat (`chat_threads`, `chat_messages`) and runs seat counts (`runs`). Order chat and the staff
dashboard poll. Realtime on the live project NEEDS VERIFICATION.

## 8. Security boundaries

- Browser holds only the publishable key. `scripts/check-build.mjs` fails the build if a secret or private history appears in
  `out/` or if a non-allow-listed `NEXT_PUBLIC_*` variable is used.
- Service-role-only functions: `payment_record` (payments webhook), AI support RPCs.
- Edge Functions run with Verify JWT off and check their own inputs (signatures, one-time tickets, Turnstile).
- Game account logins are stored in Supabase Vault and shown only to the assigned booster while the order is in progress.
- Audit: `audit_log` triggers on money columns, roles, teams, `item_private`.

## 9. CI / deploy

`.github/workflows/deploy.yml` (only workflow in the repo): `npm ci` → `npm run typecheck` → `npm run lint` → `npm test` →
`npm run build` (+ `check-build`) → upload `out/` to GitHub Pages. Repository **variables** (not secrets):
`NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `NEXT_PUBLIC_TURNSTILE_SITE_KEY`. `NEXT_PUBLIC_BASE_PATH` and
`NEXT_PUBLIC_SITE_URL` are derived from the repo name. SQL tests and Playwright do **not** run in CI.

## 10. Existing architectural problems

| # | Problem | Severity |
|---|---|---|
| A-1 | Database changes are pasted by hand; no record of what ran live; repo and live DB can drift (2026-12-11: repo 01–20, live 01–18, then the owner ran 19 and 20. 2026-12-12: repo 01–22, live 01–20, then the owner ran 21 and 22 the same day, so live 01–22; Phase 1 then added 23–25 on live the same day: live = 01–25) | HIGH |
| A-2 | Team concept gives team leaders price and coupon control, conflicting with the managed-marketplace rule | CRITICAL |
| A-3 | Legacy direct table writes (`table-writes.ts`) for orders/items bypass RPC-level business rules (rely on RLS + triggers) | MEDIUM |
| A-4 | Catalog is JSON in `items.data`; consistency is enforced only by app code and RPCs | LOW |
| A-5 | CI doesn't run SQL tests or e2e | MEDIUM |
| A-6 | Docs drift: `next.config.ts` points to `docs/ARCHITECTURE.md` (does not exist); `PROJECT_AUDIT.md` mentions `ci.yml` (not in repo); `SETUP.md` says SQL 01–17 and mentions `legacy/` (repo has 22, no `legacy/`; confirmed 2026-12-12 for SETUP.md); `.env.example` missing (confirmed 2026-12-12) | LOW |
| A-7 | Bundle 366 KB gzip, mostly react-dom + supabase-js | LOW |
| A-8 | Uploads through GitHub web UI drop new files and dotfiles easily (happened with Stage 2 and `.env.example`) | MEDIUM (process) |

## 11. Recommended incremental improvements

1. Bring the repo and the live DB in sync (T-00/T-01), then keep a `supabase/APPLIED.md` log of what ran live and when.
2. Move remaining legacy order writes behind RPCs as each area is touched (do not big-bang refactor).
3. Add `npm run test:sql` to CI (it only needs a Postgres service container).
4. Keep all new money/assignment logic in SQL RPCs with tests in `supabase/tests/test_*.sql`.
5. Fix the doc drift listed in A-6 when touching those files.

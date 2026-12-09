# Gamers House: Project Audit (Phase Zero)

Date: 2026-12-09 · Scope: Steps 1–4 of the "Preserve Everything" brief (inspect, audit, map, plan).
**Nothing was changed.** No file was deleted, no database was touched, nothing was pushed.

What was inspected:

- `gamers-house-nextjs-final.zip` (the Next.js site that is live on GitHub Pages)
- All 17 Supabase migrations in `supabase/01_schema.sql` … `17_payments.sql`
- The 4 Edge Functions (`captcha`, `discord`, `payments`, `support`)
- The tests, CI and deploy workflows, and the docs

How it was checked: I ran all 17 migrations and the 8 existing SQL test files on a **throwaway local Postgres** (not Supabase). All 8 SQL tests pass. I then ran one extra probe as a booster (see section 4).
Limit: I have no access to the live Supabase database. This audit assumes all of 01–17 have been run there. Please confirm that.

---

## 1. Plain-language summary (for george)

- **Most of the marketplace is already built.** You already have:
  - a catalog that only admins can edit, and prices worked out by the database (the browser can't change a price)
  - cart, checkout and order tracking
  - booster applications, roles and permissions, and an audit log
  - support chat, reviews, disputes, and booster profiles
  - PayPal and crypto payments with checked webhooks (test mode)
- **One serious security hole needs fixing first.** Any booster on the main team can mark **any** order of that team as *paid* and *completed*, and assign it to themselves. They can also see every customer's contact details. I proved this on a local copy (section 4). The dashboard even shows boosters a "Mark paid" button, and the database accepts it.
  **Update 2026-12-09:** george approved the fix (D2). It is built and tested as `supabase/18_lockdown.sql` and is waiting to be pasted into Supabase.
- **The biggest missing piece is money tracking.** There is no proper earnings ledger or refund flow yet, and boosters report their own "work done", which sets their own pay. This was already the planned "Phase 7".
- **One business-model conflict needs your decision.** The site has "teams": team leaders can set their own prices for scheduled runs, make their own discount codes, have public team pages, and customers can pick a team. The brief says boosters must not set prices or own customers. Nothing should be deleted; we just need to decide how teams fit (section 6, decision D1).
- The order status list is short (4 statuses). We can add the brief's longer list **without breaking anything** (decision D4).

---

## 2. What exists today (inventory)

### Stack (actual versions from `package.json`)

| Part | What it is |
|---|---|
| Frontend | Next.js 16.5 (App Router), React 19.3, TypeScript 6 (strict), Tailwind 4.3 |
| Libraries | Radix UI, TanStack Query 5, Zustand 5, react-hook-form, DOMPurify, supabase-js 2.120 |
| Hosting | GitHub Pages, **static export** (`out/`). There is no Next.js server, so **no API routes or server actions are possible**. All trusted logic lives in Postgres functions (RPCs) and Supabase Edge Functions. That fits the brief ("Supabase Edge Functions for secure operations"). |
| Backend | Supabase project `lheplpdetvmlyhgcxkaq`: Postgres + RLS, Auth, Storage, Realtime, Vault |
| Edge Functions | `captcha` (Turnstile), `discord` (bot and webhooks), `payments` (PayPal Orders v2 + NOWPayments), `support` (optional Claude AI chat) |
| CI | `ci.yml` and `deploy.yml`: typecheck → lint → unit tests → build → Pages |
| Tests | 214 unit (Vitest), 8 SQL test files (`supabase/tests/run.sh`), ~131 Playwright e2e + axe a11y |
| Env | `.env.example` holds only `NEXT_PUBLIC_*` values (the public publishable key). No service key is in the frontend. ✅ |

### Routes (`src/app`)

- **Store:** `/`, `/game/[slug]`, `/service/[id]`, `/track`, `/account`, `/login`, `/signup`, `/two-factor`, `/me/profile`, `/booster/[slug]`, `/team/[slug]`, `/page/[slug]`, `/pages`
- **Staff:** `/dashboard` (orders: boosters and admins), `/hub` (teams), `/admin`, `/admin/catalog/import`, `/admin/catalog/bulk`, `/admin/homepage`, `/admin/spam`, `/roles`, `/support`, `/trust/[tab]` (reviews, disputes, payments, profiles), `/design`

### Database (main tables by area)

| Area | Tables |
|---|---|
| Users / roles | `profiles`, `platform_roles` (owner/admin/support + perms), `platform_admins`, `account_status` (suspend), `role_invites`, `audit_log` |
| Teams / boosters | `teams`, `team_members` (owner/admin/booster), `team_invites`, `team_codes`, `team_secrets`, `boosters`, `booster_private`, `booster_applications`, `booster_profiles`, `profile_hits` |
| Catalog | `items` (kinds: site, game, category, service, page, faq, …; JSON `data`), `item_private` (reference prices), `runs`, `run_bookings` |
| Orders | `orders` (items snapshot JSON, total, subtotal, discount, status, payment_status, assigned_to), `order_events`, `order_messages`, `order_logins` (+ Vault), `order_login_views` |
| Money | `payments`, `payment_events`, `payment_settings`, `order_shares`, `payout_batches`, `payout_lines`, `discount_codes` |
| Support / trust | `chat_threads`, `chat_messages`, `chat_events`, `chat_kb`, `chat_canned`, `chat_settings`, `chat_staff_prefs`, `chat_usage`, `chat_hits`, `reviews`, `disputes`, `trust_settings` |
| Platform | `platform_secrets`, `captcha_passes` |

Storage: a single **public** bucket, `site` (images, booster pictures). There is no private bucket.

---

## 3. Mapping: current vs. target MVP

Action key: **Preserve** = keep as is · **Extend** = add next to it · **Refactor** = change in place, keeping behavior · **Fix** = bug or security fix.

| Area | Existing implementation | Required improvement | Action |
|---|---|---|---|
| Authentication | Supabase Auth (email), `handle_new_user` → `profiles`, MFA rule for admins (`mfa_ok`), Turnstile on forms | Nothing big. Set the Supabase redirect URLs for the new site (still pending) | **Preserve** |
| Roles / RBAC | `platform_roles` + `has_perm()` (catalog, content, orders, routing, payments, payouts, reports, chat, discounts, teams…), presets, invites, suspend, owner-transfer guard, `audit_log` | Users can't raise their own role (checked ✅). Close the booster write hole on `orders` (section 4) | **Preserve + Fix** |
| Catalog | `items` (game/category/service), options and ranges priced by `opt_price()` in SQL (with a JS copy for display and a parity test), import/bulk edit, writes need the `catalog` perm | Service media and pricing rules exist inside JSON. Add a "pricing rules" view only if needed | **Preserve** |
| Catalog: runs | `runs` (seats, price, sale price), `save_run()` lets the **team leader** set run prices | Conflicts with "boosters can't set prices". See D1 | **Refactor (after D1)** |
| Pricing engine | `create_order()` takes prices from the DB, never the browser; caps qty; locks run seats with `FOR UPDATE`; stores a snapshot in `orders.items` + `subtotal/discount/total`; `orders_freeze` / `orders_guard` stop later changes ✅ | Add a "quote" RPC so the cart shows the server's breakdown before checkout. Text prices like "from $X" give a `null` line price (order total can be 0, "quote" style) | **Extend** |
| Coupons | `discount_codes` (percent, max uses, min total, expiry), per team; `uses` counted when the order is **created** | Add per-customer limits and a `coupon_usages` table; count on **payment**, not creation; fixed-amount coupons | **Extend** |
| Orders: statuses | `status`: pending / in_progress / completed / cancelled; `payment_status`: unpaid / paid / refunded; `payment_plan`: upfront / after; `client_confirmed_at`; `archived` | Brief's 11 statuses. Missing: WAITING_FOR_CUSTOMER, REFUND_PENDING, DISPUTED as a state. No transition rules (any staff can jump to any status) | **Extend (D4)** |
| Orders: history | `order_events` written by trigger (status, payment, assignment, routing) + Discord posts ✅ | Keep. Add actor id (today only `actor_name`) | **Extend** |
| Orders: customer | `my_orders`, `track_order` (by code), `claim_order` (link a guest order), `confirm_order`, order chat, reviews, disputes | `claim_order` is **broken** (blocked by `orders_guard`, known since step 7). Fix in the next migration | **Fix** |
| Order deletion | Team admins can **hard-delete** orders (RLS `orders admin delete`); that cascades and also deletes `payments`, `order_events`, `disputes` | Financial history must not be deletable. Archive only | **Refactor (D5)** |
| Assignment | `assigned_to` (one booster), `route_order()` (pass/take between teams), Discord claim button, `bulk_assign`, `order_shares` (several boosters on one order) | No accept/reject step, no eligibility check (game/skill), no assignment history table, no lock against two boosters taking the same order | **Extend** |
| Booster applications | `booster_applications` (games, rank, experience, mode solo/join; status pending/approved/rejected/withdrawn), `review_booster_application()`, Apply dialog | Add UNDER_REVIEW and SUSPENDED (suspend already exists as `account_status`). Add documents (needs a **private** bucket) | **Extend** |
| Booster profile | `booster_profiles` (games, roles, rank, region, gallery, public page), `boosters` (payout list per team) | Add availability and specialization levels (for eligibility). Two booster tables (`boosters` vs `booster_profiles`) should be linked, not merged | **Extend** |
| Booster permissions | Boosters can update their team's orders **directly** (status, paid, assignment), read all team orders with customer contacts, and self-report work done (`join_order`) | Move booster actions to RPCs (`start_job`, `complete_job` + evidence). Restrict reads to their own jobs | **Fix (P0, D2)** |
| Payments | `payments` + `payment_events`; one-time ticket; webhooks verified (PayPal verify-webhook-signature, NOWPayments HMAC-SHA512); `payment_record` is service-role only; paid only if the full USD amount arrived; duplicate payment is flagged; unique `(provider, provider_ref)` ✅ | Still in **test mode**. Manual "Mark paid" (for pay-after orders) bypasses this. Add webhook event-id dedupe | **Preserve + Extend** |
| Refunds | `payment_record` can set `refunded` from a provider event; `disputes.resolution` full/partial refund is **recorded only** (`ledger_done` flag waiting for Phase 7) | Refund workflow: REFUND_PENDING → refund in provider → ledger reversal | **Extend** |
| Earnings / ledger | `calc_shares()` works out booster pay on the fly from `orders.total` × (1 − `house_percent`); `teams.house_percent` **defaults to 0**; `payout_batches` / `payout_lines` record payouts; `import_ledger` for old data | No append-only ledger, no reversal entries, earnings not tied to "paid + completed" | **Extend (Phase 7)** |
| Payouts | Payout batches per team (FX rate, fees) | Booster payout **requests**, eligibility (hold period), link to ledger | **Extend** |
| Chat / communication | Order chat (`order_messages`, guest by code), support chat with SQL menu bot and staff inbox, Realtime | Booster↔customer chat is through the team. Restrict message reads to assigned booster + staff | **Preserve + Extend** |
| Notifications | Discord webhooks/bot only | In-app `notifications` table + optional email | **Extend** |
| Reviews / disputes | `reviews` (moderation, replies, featured), `disputes` (reasons, resolution), admin screens | Dispute messages/evidence (re-use chat thread + private bucket) | **Preserve + Extend** |
| Admin | `/admin`, `/dashboard`, `/roles`, `/trust/*`, `/support`, catalog tools, `platform_overview`, `team_ledger`, `orders_stats` | Add finance screens (ledger, payout requests, refunds) and assignment queue. Reuse the current components | **Extend** |
| Audit logs | `audit_log` + triggers on money columns, roles, teams, catalog private table ✅ | Keep; add ledger/assignment events | **Preserve** |
| Settings | `site` item, `trust_settings`, `payment_settings`, `chat_settings`, `platform_secrets` | Add commission settings (global default) | **Extend** |
| Storage | One public bucket `site` | Private bucket for booster documents and completion evidence | **Extend** |
| Docs | `docs/SETUP.md`, `MIGRATION_NOTES.md`, `MIGRATION_INVENTORY.md` | The brief's 11 docs, written from the real code | **Extend** |
| Legacy | `legacy/` folder (old v8 site) in the repo | Delete only after you confirm the live site works (already pending) | **Ask (D7)** |

### Order status mapping (no rename needed)

| Brief status | How it is represented today |
|---|---|
| PENDING_PAYMENT | `status=pending`, `payment_status=unpaid`, `payment_plan=upfront` |
| PAID | `payment_status=paid` (status still pending) |
| WAITING_FOR_BOOSTER | `status=pending` and `assigned_to is null` |
| ASSIGNED | `status=pending` and `assigned_to` set |
| IN_PROGRESS | `status=in_progress` |
| WAITING_FOR_CUSTOMER | ❌ missing |
| COMPLETED | `status=completed` (+ `client_confirmed_at` when the customer confirms) |
| CANCELLED | `status=cancelled` |
| DISPUTED | an open row in `disputes` (not on the order itself) |
| REFUND_PENDING | ❌ missing |
| REFUNDED | `payment_status=refunded` |

Note: "pay after" orders (`payment_plan=after`) let work start **before** payment. That is an existing business choice (D3).

---

## 4. Security findings

| # | Severity | Finding | Evidence |
|---|---|---|---|
| S1 | **Critical** (fixed in 18) | Any `booster` member of a team can directly `UPDATE` that team's orders: set `payment_status='paid'`, `status='completed'`, `assigned_to` = themselves. The trigger `orders_perm_guard` skips all checks for team staff, and RLS policy `orders staff update` (03_marketplace.sql:78) still allows it. Paid status then feeds booster payouts. | **Reproduced locally**: as a plain booster, the update succeeded and `order_events` logged "Unpaid → Paid". Probe script in Appendix A. |
| S2 | High (fixed in 18, partly) | Boosters can read **all** orders of their team, with customer email and Discord (`orders staff read`). The brief says boosters see only their permitted jobs. | Same probe: the booster saw all 6 orders |
| S3 | High | Team admins can hard-delete orders; this cascades to `payments`, `payment_events`, `order_events`, `disputes`. Financial history can be erased. | `01_schema.sql:370`, `17_payments.sql` (`on delete cascade`) |
| S4 | Medium | Boosters self-report their `done` work units (`join_order`), which sets their own share until an admin locks the split. | `06_payouts.sql` `join_order` |
| S5 | Medium | Team leaders set run prices (`save_run` allows `is_team_admin`). Price control outside the platform. | `13_runs_checkout.sql` `save_run` |
| S6 | Medium | Coupon `uses` count up when an order is created, even if it is never paid. Anyone can burn a limited code. | `create_order` |
| S7 | Low | Deleting a team cascades to `items`, `runs`, `discount_codes`, `payout_batches`, `boosters` of that team (orders are kept: `delete_team` unlinks them). | `01`, `06`, `13` FKs |
| S8 | Info | Turnstile secret was pasted in chat earlier and must be rotated in Supabase (already on your to-do list). | memory |

Good things confirmed: no service key in the frontend; prices come from the server; the order snapshot can't be edited after it is created; payments are confirmed only by verified webhooks through a service-role-only function; admin rights need email confirmation + MFA; users can't give themselves a platform role; customers see only their own orders (or by order code).

---

## 5. Prioritized plan (smallest safe steps)

All database changes go in **new** files (`18_*.sql`, `19_*.sql` …). They only add things: no drops, no renames, no data changes. Each one gets local SQL tests and an e2e run before you paste it into the SQL Editor.

| Step | What | Why | Needs approval? |
|---|---|---|---|
| **1. Security fix** (`18_lockdown.sql`) | (a) Boosters change orders only through new RPCs: `start_job`, `complete_job` (with evidence note), `release_job`. (b) Only staff with `payments` perm (or the webhook) can change `payment_status`. (c) Boosters read only orders assigned to them, or open orders of their games without customer contacts. (d) Fix `claim_order`. (e) The dashboard buttons call the new RPCs; the screens stay the same. | Fixes S1, S2 and the known claim bug | **Yes (D2)**: it changes what boosters can do today |
| **2. No hard delete** | Replace "Delete order" with "Archive" (a column that already exists); stop RLS delete on orders | Fixes S3 | **Yes (D5)** |
| **3. Order lifecycle** (`19_lifecycle.sql`) | Add a `stage` column with the 11 brief statuses, kept in sync with today's `status`/`payment_status` (both keep working); one `set_order_stage()` RPC with an allowed-transitions table (who can move from what to what); `order_events` gets `actor_id` | Brief F, without breaking old references | **Yes (D4)**: choose the approach |
| **4. Assignment** | `order_assignments` history table; `offer/accept/reject` RPCs with a row lock (`FOR UPDATE`) + a unique "one active assignee" index; eligibility = booster's games ∩ order's game | Brief E | No (additive) |
| **5. Ledger + earnings (Phase 7)** | `ledger_entries` (append-only, reversals instead of edits); commission setting (global default + per-team override); booster earning booked when the order is **paid + completed**; disputes/refunds book reversals and set `ledger_done`; booster **payout requests** feed the existing `payout_batches` | Brief H, finishes Phase 7 | **Yes (D6)**: default commission % |
| **6. Refunds** | `refunds` table + REFUND_PENDING stage; admin refund screen in `/trust/payments`; provider refund through the `payments` Edge Function | Brief G | No |
| **7. Booster onboarding** | Application statuses UNDER_REVIEW/SUSPENDED; availability and specializations on `booster_profiles`; private `booster-docs` bucket for documents and completion evidence | Brief D | No |
| **8. Coupons + notifications** | `coupon_usages` (per-customer limit, counted on payment); in-app `notifications` table + bell icon (Discord stays) | Brief B, I | No |
| **9. Docs** | The 11 `docs/*.md` files with Mermaid diagrams, from the real code | Brief §11 | No |

Steps 1 and 2 are small and urgent. Steps 3–5 are the core of the MVP.

---

## 6. Decisions that need george

| # | Question | Options | My recommendation |
|---|---|---|---|
| **D1** | What are "teams" in a managed marketplace? | (a) Keep teams as **internal squads** run by the platform: team leaders organize boosters, but only admins with the `catalog` perm set run prices, coupons become platform-wide, and customers can still request a team by code; (b) keep teams as independent partner sellers (conflicts with the brief); (c) hide teams completely | **(a)**. Nothing is deleted, and price control moves to the platform |
| **D2** | Approve the booster security fix (step 1)? | Yes / not yet | ✅ Approved 2026-12-09. Built as `18_lockdown.sql` |
| **D3** | Keep "pay after" orders? | (a) Keep, but only finance staff can mark them paid, and the change is logged; (b) require payment before work starts | **(a)** for now. It's how your current customers order |
| **D4** | How to add the 11 statuses | (a) New `stage` column next to `status` (old code keeps working); (b) widen the `status` list itself | **(a)**. Zero breakage |
| **D5** | Stop hard-deleting orders (archive only)? | Yes / no | **Yes** |
| **D6** | Default platform commission | e.g. 20% platform / 80% booster, with a per-team override | Your number |
| **D7** | Delete `legacy/` from the repo | After you confirm the live site works | Wait for your OK (already pending) |

Also still pending from before: rotate the Turnstile secret, and set the Supabase Auth redirect URLs.

---

## Appendix A: S1 probe (local throwaway DB only)

```sql
-- after supabase/tests/run.sh has built a local copy (never run on Supabase)
insert into auth.users(id,email) values ('00000000-0000-0000-0000-0000000000b1','booster@test.local');
insert into public.team_members(team_id,user_id,role,display_name)
  select id,'00000000-0000-0000-0000-0000000000b1','booster','Bob' from public.teams where is_host;
-- an anonymous customer places an order with create_order(...), then:
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-0000000000b1"}', false);
set role authenticated;
update public.orders set payment_status='paid', status='completed', assigned_to=auth.uid(), assigned_name='Bob'
  where code = '<the order code>';   -- result: 1 row updated, events logged "Unpaid → Paid"
```

Result: the update succeeded. The booster could also `select` all 6 orders on the local copy, with contact details.

## Appendix B: what 18_lockdown.sql does (built 2026-12-09)

- A plain booster (a team member who is not a team leader and has no Orders/Payments permission) can no longer change orders directly. They use **Start work**, **Mark completed** (with an optional proof link that goes into the order history) and **Release job**. They can still edit the staff notes on their own job.
- A plain booster sees only: open, unassigned jobs of their team; jobs assigned to them; and jobs they have a payout share in. The order history follows the same rule.
- Two boosters pressing Start at the same moment: the row is locked, so only the first one gets the job.
- Team leaders, platform admins, permission holders, the Discord bot and the payment webhooks work exactly as before.
- `claim_order` now works: a customer who signs up after ordering as a guest gets the order in My orders.
- Still open: on **open** jobs a booster can still see the customer's name, email and Discord. Hiding those needs a job-board view (a later step). Team leaders can still mark orders paid (decision D3).

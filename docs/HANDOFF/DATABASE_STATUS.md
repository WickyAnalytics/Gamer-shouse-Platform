# Database status

Inspected 2026-12-11. Source of truth: the SQL files in `supabase/` of repo `wickyanalytics/Gamer-shouse-Platform` @ `d2f9d51`.
All 18 migrations were loaded into a **throwaway local PostgreSQL** with a Supabase stub (`supabase/tests/supabase_stub.sql`)
and the catalog below was read from `pg_catalog` / `information_schema`. The **live** Supabase database
(project ref `lheplpdetvmlyhgcxkaq`) could not be reached from the inspection sandbox, so what has actually been run live is
**NEEDS VERIFICATION** (see "How to verify the live database" at the end).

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

| `21_no_zero_orders.sql` | Trigger `orders_need_prices` (before insert): refuses customer order lines without a price (imported orders skipped); fills a staff price set through `chat_quote_order(thread, items, price, …)` (needs `can_quote_orders()` = admin with Orders or Catalog perm), logs order event `quote` | In repo 2026-12-11; owner to run in SQL Editor |
| `22_seller_market.sql` | Seller marketplace (owner's decisions 2026-12-11): `orders.kind` ('boost'/'market'); tables `market_settings` (commission %, protection days, unpaid hours), `market_games`, `market_categories` (admin, Catalog perm), `seller_applications`, `sellers` (private payout details), `market_listings` (seller sets price/stock), `market_deals` (seller, qty, commission, delivery state), `seller_payouts`. RPCs: `apply_as_seller`, `review_seller_application`, `my_seller`, `seller_save_listing`, `seller_orders`, `seller_message`, `seller_deliver`, `market_offers` (public), `market_buy` (signed-in, pay first, stock held), `market_cancel_unpaid`, `market_confirm`, `market_order`, `market_hide_listing`, `market_sellers_admin`, `market_record_payout`, `market_admin_complete`, `market_tick` (expire unpaid, auto-complete after protection unless a dispute is open). `orders_guard`/`orders_perm_guard` re-created with an `app.market` pass; `job_check` refuses market orders; boosters can't read market orders. Test: `tests/test_seller_market.sql` | In repo; **owner to run in SQL Editor** after 21 |

On 2026-12-11, 01–18 + 19 + 20 were loaded together on a throwaway database and **all 11 SQL test files passed**
(`test_closeout.sql` and `test_pay_first.sql` included). So 19 and 20 apply cleanly on top of the current repo.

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

- `orders.status`: pending, in_progress, completed, cancelled · `payment_status`: unpaid, paid, refunded ·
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
20 adds `orders_zzzzz_finish_guard`). Also `audit_order_shares` on `order_shares`.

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

1. ~~Merge 19 and 20 into the repo~~ done 2026-12-11; the owner still has to run them live.
2. `22_archive_only.sql`: drop only the policy "orders admin delete" and replace with an archive RPC
   (dropping a *policy* still needs the owner's OK: D5).
3. `23_platform_pricing.sql`: limit `items`/`discount_codes` writes and `save_run` prices to platform staff with the
   `catalog`/`discounts` perms (decision D1).
4. `24_job_board.sql`: a view/RPC for open jobs without customer contacts; booster policy then excludes open jobs.
5. `25_order_stage.sql`: `orders.stage` column kept in sync by trigger + `order_events.actor_id`.
6. `26_assignments.sql`: `order_assignments` history, eligibility (booster games), offer/accept/decline RPCs.
7. `27_ledger.sql`: `ledger_entries` append-only, platform default commission, earnings booked on admin closeout.
8. `28_refunds.sql`, `29_payout_requests.sql`, `30_notifications.sql`, `31_booster_docs.sql` (private bucket).

## 8. How to verify the live database (owner or a session with access)

Run these read-only queries in **Supabase → SQL Editor**:

```sql
-- which of our functions exist (18 = start_job, 19 = order_awaits_payment, 20 = submit_job_proof)
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('start_job','order_awaits_payment','submit_job_proof','record_payout');
-- tables from 20
select table_name from information_schema.tables where table_schema='public' and table_name in ('order_closeout','order_proofs');
-- buckets
select id, public from storage.buckets;
-- realtime tables
select tablename from pg_publication_tables where pubname = 'supabase_realtime';
```

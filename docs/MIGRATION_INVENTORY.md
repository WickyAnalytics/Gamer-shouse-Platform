# Migration inventory: Gamer's House Store v8 → Next.js + TypeScript + Tailwind

Source: `gamers-house-platform-v8-phase6b.zip`, now in `legacy/` (read-only reference, deleted after the new site is confirmed live).
Every item has a target. `[x]` = ported and checked; `[~]` = ported with a known difference (see `MIGRATION_NOTES.md`); `[ ]` = not yet.

Baseline measured on the old code (2026-12-08, local Postgres 16 with the Supabase stub):
- Vitest: **155 / 155** (73 pure + 82 option-parity tests that need the SQL database).
- SQL tests: **8 / 8** (`test_bot, test_catalog, test_chat, test_payments, test_roles, test_runs, test_trust, test_turnstile`).
- Playwright suites (Phase 4: 49, 5: 54, 5.1: 29, 6A: 60, 6B: 27) were run from a harness outside the zip (`/home/user/tools/e2e-*.mjs` in the earlier work session). **They are not in the zip**, so they are rebuilt in `tests/e2e/` against the new URLs (step 10), using the same idea: every RPC answered by the real SQL through a local proxy.
- Build: `deploy/index.html` + chunks; first load ≈ 335 KB before images (measured again in step 10).

## 1. JS modules (`legacy/source/assets/js/`)

| | Module | Size | What it does | Target |
|---|---|---|---|---|
| [x] | `config.js` | 0.4 KB | Public site config: Supabase URL, publishable key, team slug, Turnstile site key | `src/lib/env.ts` (Zod-validated `NEXT_PUBLIC_*`), `.env.example` |
| [x] | `data.js` | 33 KB | Whole data layer over plain `fetch`: session in `localStorage gh_session` with refresh, `api()`/`rpc()`, ~150 wrappers, uploads to Storage `site` (with image shrink), MFA (TOTP) calls, captcha/support/payments Edge calls | `src/lib/supabase/client.ts` (supabase-js), `rpc/*.ts`, `table-reads.ts`, `edge.ts`, `storage.ts`, `features/auth/*` |
| [x] | `app.js` | 84 KB | Router (`route()` on `location.hash`), global state (items, site, runs, cart, picks, track), `paint()`, every click/submit handler (one big delegated listener), cart + checkout, track page, account, staff dashboard glue, admin editing glue, Realtime start/stop, chat bootstrap | split over `src/app/**/page.tsx` + `features/*` hooks/components; global stores in `features/cart/store.ts`, `features/catalog/use-catalog.ts` |
| [x] | `render.js` | 81 KB | Pure state→HTML: escaping, `safeUrl`, media, icons, currencies, option parser + preview pricing, Markdown-lite, home sections, game page, deals, runs helpers, cart, checkout steps, vault form, pay buttons, footer, teams, not-found | pure logic → `features/pricing/lib`, `lib/format.ts`, `features/catalog/lib`; HTML builders → React components in each feature |
| [x] | `kit.js` | 4 KB | Design-system HTML helpers: badge, autoBadge, chip, stars, avatar, tooltip, skeleton, emptyState, progress, tabs, accordion, stepper, countdown | `src/components/ui/*` |
| [x] | `design.js` | 5 KB | `#/design` page: tokens + every component | `src/app/(staff)/design/page.tsx` + `features/design/DesignPage.tsx` |
| [x] | `shell.js` | 14 KB | Header: mega-menu (groups, HOT/NEW), global search, currency, cart total, account menu, phone bottom sheet; keyboard/pointer binding | `src/components/layout/{Header,MegaMenu,GlobalSearch,AccountLinks,MobileSheetMenu}.tsx` |
| [x] | `art.js` | 13 KB | Deterministic animated SVG key art for games/teams without images | `src/features/catalog/GameArt.tsx` (+ `lib/art.ts`) | (step 6)
| [x] | `ui.js` | 0.4 KB | `toast()` | `src/components/ui/Toast.tsx` (`useToast`) |
| [x] | `captcha.js` | 3 KB | Turnstile: load only when a protected form is sent and the check is on; `formPass`, `authToken` | `src/features/spam/{turnstile.ts,useTurnstile.ts}` |
| [x] | `orders.js` | 15 KB | Track page, order card, order chat, My orders / account page, status labels | `src/features/orders/*`, `src/app/(account)/track`, `account` |
| [x] | `product.js` | 25 KB | Service page + Build-your-order box, runs list + filters, Realtime seats (plain WebSocket + 30 s poll fallback), run editor, time-zone maths | `src/features/service/*`, `src/features/runs/*` |
| [x] | `chat.js` | 20 KB | Floating "Chat with us": start (Turnstile), thread polling, AI stream (support function), hand-off, leave message, close + rating, `gh_chat` key | `src/features/chat/widget/*` |
| [x] | `support.js` | 47 KB | Staff Support inbox (Realtime), take over/assign, notes, canned, quotes, order from chat, export/delete, Agent settings (menu bot + Claude), KB, usage | `src/features/chat/inbox/*`, `src/app/(staff)/support/**` |
| [x] | `trust.js` | 36 KB | Team & booster profile pages, My public profile, Reviews/Disputes/Payments admin, pages list, review-from-chat dialog | `src/features/{profiles,trust,payments}/*` |
| [x] | `roles.js` | 26 KB | Team & roles: people, roles/permissions/presets, invites, suspend, ownership transfer, booster applications, 2FA security tab, audit log; booster application form | `src/features/roles/*`, `src/features/boosters/*` |
| [x] | `admin.js` | 17 KB | Sign-in/sign-up/2FA dialog, schema-driven item editor (uploads), price import from Excel, Arrange homepage dialog | `src/features/auth/*`, `src/features/catalog/editor/*`, `src/features/homepage/ArrangeHomepage.tsx` |
| [x] | `schema.js` | 12 KB | Field schema for every editable kind (site, game, category, service, page, …) | `src/features/catalog/editor/schema.ts` (typed) |
| [x] | `catalog.js` | 12 KB | Import catalog (dry run report) and Bulk edit grid (paste from Excel, % change, competitor price helper) | `src/features/catalog/{import,bulk}/*` |
| [x] | `catalog-convert.js` | 21 KB | Raw catalog JSON → `import_catalog` format, our own descriptions | `src/features/catalog/lib/catalog-convert.ts` (+ `tools/prepare-catalog.mjs`) |
| [x] | `console.js` | 27 KB | Staff order dashboard: board/list, filters, KPIs, CSV, order detail (status, payment, vault view, assignment), team dialog (members, webhook, Discord, team code) | `src/features/orders/dashboard/*` |
| [x] | `panels.js` | 51 KB | Team hub (ledger, boosters, splits, payout batches, history import) and Admin page (platform overview, Discord bot, Turnstile) | `src/features/hub/*`, `src/features/spam/*` |

Tools: `source/tools/prepare-catalog.mjs` → `tools/prepare-catalog.mjs`; `source/tools/paste-functions.mjs` → `tools/paste-functions.mjs` (unchanged output, works on `supabase/functions`). `source/build.mjs` → replaced by `next build` + `scripts/check-build.mjs` (history-file refusal, secret grep, order-history grep). `assets/data/seed.json` (starter catalog shown when Supabase is off) → `src/data/seed.json`, also the build-time fallback when Supabase can't be reached.

## 2. Routes and screens

Old routing is `route()` in `app.js:45`. The prompt's table was checked against it: several real paths differ (`#/game/`, `#/track/`, `#/page/`, plus `#/dashboard`, `#/hub`, `#/admin`, `#/pages`, `#/account`, `#/me/profile` that the table did not list). New path = old hash path, as section 5 asks.

| | Old hash | Screen | New path (App Router) | Rendering (target A) |
|---|---|---|---|---|
| [x] | `#/` | Homepage, 17 sections (`HOME_SECTIONS`, not 15), hide/reorder from `site.data.home_sections` | `/` `(store)/page.tsx` | static shell from build data, refreshed client-side | (step 6)
| [x] | `#/game/<slug>` | Game page (deal tabs, quick start, sort, mode filter, list view, more games, SEO text, FAQ) | `/game/<slug>/` `(store)/game/[gameSlug]` | `generateStaticParams` (visible games) | (step 6)
| [x] | `#/service/<id>` | Service page + Build-your-order + runs | `/service/<id>/` `(store)/service/[serviceId]` | `generateStaticParams` (visible services) | (step 6; `(store)/service/[id]`)
| [x] | runs (section on home/game/service; no own hash) | Runs schedule | sections on home, game and service pages (no `/runs/` page: the old site had none, so none was added) | client + Realtime (step 6) |
| [~] | cart drawer + `pendingOrder` checkout (dialog, 3 steps) | Cart + checkout | drawer stays global; `/checkout/` `(store)/checkout` | client |
| [x] | `#/track`, `#/track/<CODE>`, `#/track/<CODE>/<paid\|pending\|cancelled\|failed>` | Order tracking: status, chat, pay buttons, vault form, review, problem report | `/track/?code=<CODE>&pay=<state>` `(account)/track` | client (codes are private) |
| [x] | `#/account` | Sign-in/up entry, My orders, applications | `/account/` | client |
| [x] | login dialog (`#admin`, `?admin`, "Sign in" buttons) | Sign in / sign up / 2FA code | dialog stays; also `/login/`, `/signup/`, `/two-factor/` `(store)` | client (step 4) |
| [x] | `#/me/profile` | My public (booster) profile | `/me/profile/` `(account)/me/profile` | client |
| [~] | apply dialog (roles.js `openApply`) | Booster application | dialog stays; also `/apply/` | client | (dialog only; no separate `/apply/` page was built: the old site had none)
| [x] | `#/team/<slug>` | Team page / profile | `/team/<slug>/` | `generateStaticParams` (listed teams) | (step 6; profile content loads live from `team_profile`)
| [x] | `#/booster/<slug>` | Booster profile | `/booster/<slug>/` | `generateStaticParams` (`boosters_public`) | (step 6; content loads live from `booster_profile`)
| [x] | `#/page/<slug>` (guarantee, terms, refund, privacy, cookies, code-of-conduct) | Legal / trust pages | `/page/<slug>/` | static, published (visible) pages only | (step 6; drafts get a shell that shows "Page not found" to visitors)
| [x] | `#/pages` | Pages list (editor entry) | `/pages/` `(store)/pages` (public, like the old page: visitors see published pages, admins also drafts) | static + client (step 6) |
| [x] | `#/design` | Design system | `/design/` `(staff)` | client |
| [x] | `#/roles`, `#/roles/<tab>` (people, invites, applications, security, audit) | Team & roles | `/roles/?tab=` `(staff)/roles` | client, guarded |
| [x] | `#/support`, `#/support/<tab>`, `#/support/inbox/<thread>` | Support inbox, Agent settings, KB, canned, transcripts | `/support/?tab=&thread=` `(staff)/support` | client, Realtime |
| [x] | `#/trust`, `#/trust/<reviews\|disputes\|payments\|pages>` | Trust admin | `/trust/<tab>/` `(staff)/trust/*` | client |
| [x] | `#/dashboard` | Staff order dashboard | `/dashboard/` `(staff)/dashboard` | client, guarded |
| [x] | `#/hub` | Team hub: ledger, boosters, payouts | `/hub/` `(staff)/hub` | client, guarded |
| [x] | `#/admin` | Platform admin overview, Discord bot, Turnstile | `/admin/` `(staff)/admin` | client, guarded |
| [x] | admin bottom bar: Import catalog, Bulk edit, Arrange homepage, Spam protection, Site & icons, Add game/category/service, Payments… | Staff tools | overlay `AdminBottomBar` + `/admin/catalog/import/`, `/admin/catalog/bulk/?game=`, `/admin/homepage/`, `/admin/spam/` | client |
| [x] | anything else | Not found | `not-found.tsx` + `public/404.html` SPA fallback | static |

`HashRedirect` maps every row above (and `#admin` → open sign-in). Covered by `tests/unit/routes.test.ts` (every row) and an e2e check.

## 3. Payment, Discord and support links that contain `#/`

These are built **outside** the browser code. Nothing here changes: every one is `<site address>/#/...`, which loads the site root, and `HashRedirect` sends it to the new path.

| | Where | URL built | After migration |
|---|---|---|---|
| [x] | `functions/payments/core.js:80` | PayPal return/cancel `<site_url>/#/track/<CODE>/paid\|cancelled` | works via HashRedirect (site address in Payments admin unchanged) |
| [x] | `functions/payments/core.js:96` | NOWPayments `success_url`/`cancel_url` `…/#/track/<CODE>/pending\|cancelled`; IPN `…/functions/v1/payments?hook=crypto` (server, unchanged) | works via HashRedirect |
| [x] | `functions/payments/core.js:108` | PayPal webhook redirect `…/#/track/<CODE>/<s>` | works via HashRedirect |
| [x] | `01_schema.sql:149`, `03_marketplace.sql:132` | Discord "open" link `<team site_url>/#/dashboard` | works via HashRedirect |
| [x] | `14_support_chat.sql:331` | Support Discord ping "Open: `<site_url>#/support`" | works via HashRedirect |
| [x] | `16_trust.sql:514` | Problem report page `#/track/<CODE>` (stored as chat page) | display only |

**Settings to check after deploy:** Payments admin "Your site address", Support settings "Site link", and Team settings "Site address" must be the site root **with** the GitHub Pages folder, e.g. `https://wickyanalytics.github.io/Gamer-shouse-Platform` (no trailing `#`). If the repository name (and so the folder) changes, update all three.

## 4. RPCs (120)

"Access" = the SQL `grant execute` measured on a database built from 01–17 (`anon+auth` = anyone, `signed-in` = any signed-in user, then the function checks inside). "Checks" = what the function body tests (`perm:x` = `has_perm('x')`, `via f` = `perform public.f()` guard such as `chat_need` or `audit`). Every RPC gets one typed wrapper in the target file; Zod schema for the arguments where a form sends them.

| | RPC | Old wrapper (`data.js`) | Access | Checks | Called from | Target |
|---|---|---|---|---|---|---|
| [x] | `confirm_order` | confirmOrder | anon+auth |  | app.js | `rpc/orders.ts` |
| [x] | `my_orders` | myOrders | signed-in |  | app.js | `rpc/orders.ts` |
| [~] | `claim_order` | claimOrder | signed-in | signed-in | app.js | `rpc/orders.ts` |
| [x] | `team_role` | loadRole | anon+auth | platform-admin | app.js,roles.js | `rpc/roles.ts` |
| [x] | `is_platform_admin` | loadRole | anon+auth |  | app.js,roles.js | `rpc/orders.ts` |
| [x] | `my_access` | loadRole | signed-in | platform-admin signed-in | app.js,roles.js | `rpc/roles.ts` |
| [x] | `save_team` | saveTeam | signed-in | perm:teams; team-admin | app.js | `rpc/teams.ts` |
| [x] | `delete_team` | deleteTeam | signed-in | perm:teams; team-admin | app.js | `rpc/teams.ts` |
| [x] | `route_order` | routeOrder | signed-in | perm:routing; team-admin team-staff | app.js | `rpc/orders.ts` |
| [x] | `create_order` | createOrder | anon+auth |  | app.js | `rpc/orders.ts` |
| [x] | `create_order_checked` | createOrder | anon+auth | via captcha_use | app.js | `rpc/orders.ts` |
| [x] | `check_discount` | checkDiscount | anon+auth |  | app.js | `rpc/orders.ts` |
| [x] | `order_chat` | orderChat | anon+auth |  | app.js | `rpc/orders.ts` |
| [x] | `post_order_message_checked` | postOrderMessage | anon+auth | via captcha_use post_order_message | app.js | `rpc/orders.ts` |
| [x] | `post_order_message` | postOrderMessage | anon+auth | via discord_post discord_sync | app.js | `rpc/orders.ts` |
| [x] | `turnstile_config` | turnstileConfig | anon+auth |  | captcha.js | `rpc/spam.ts` |
| [x] | `turnstile_status` | turnstileStatus | anon+auth | perm:settings | panels.js | `rpc/spam.ts` |
| [x] | `set_turnstile` | setTurnstile | anon+auth | perm:settings | panels.js | `rpc/spam.ts` |
| [x] | `track_order` | trackOrder | anon+auth |  | app.js | `rpc/orders.ts` |
| [x] | `webhook_status` | webhookStatus | signed-in | team-admin | app.js | `rpc/teams.ts` |
| [x] | `set_team_webhook` | setWebhook | signed-in | team-admin | app.js | `rpc/teams.ts` |
| [x] | `test_discord` | testDiscord | signed-in | team-admin; via discord_post | app.js | `rpc/teams.ts` |
| [x] | `update_team_settings` | updateTeam | signed-in | team-admin | app.js | `rpc/teams.ts` |
| [x] | `add_team_member` | addMember | signed-in | team-admin | app.js | `rpc/teams.ts` |
| [x] | `invite_team_member` | addMember | signed-in | perm:teams; team-admin | app.js | `rpc/roles.ts` |
| [x] | `remove_team_member` | removeMember | signed-in | perm:teams; team-admin | app.js | `rpc/teams.ts` |
| [x] | `import_catalog` | importCatalog | signed-in | perm:catalog; signed-in; via audit | catalog.js | `rpc/catalog.ts` |
| [x] | `save_catalog_rows` | saveCatalogRows | signed-in | perm:catalog; via audit | catalog.js | `rpc/catalog.ts` |
| [x] | `team_ledger` | ledger | signed-in | team-staff | panels.js | `rpc/hub.ts` |
| [x] | `team_balances` | balances | signed-in | team-admin team-staff | panels.js | `rpc/hub.ts` |
| [x] | `team_batches` | batches | signed-in | team-admin team-staff | panels.js | `rpc/hub.ts` |
| [x] | `booster_save` | saveBooster | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `booster_delete` | deleteBooster | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `set_order_split` | setSplit | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `save_shares` | saveShares | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `bulk_assign` | bulkAssign | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `join_order` | joinOrder | signed-in |  | panels.js | `rpc/hub.ts` |
| [x] | `lock_split` | lockSplit | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `make_payout_batch` | makeBatch | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `set_line_fee` | setLineFee | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `platform_overview` | overview | signed-in | perm:payouts,reports | panels.js | `rpc/hub.ts` |
| [x] | `import_ledger` | importLedger | signed-in | team-admin | panels.js | `rpc/hub.ts` |
| [x] | `set_team_house` | setTeamHouse | signed-in | perm:payouts | panels.js | `rpc/hub.ts` |
| [x] | `team_by_code` | teamByCode | anon+auth |  | app.js | `rpc/teams.ts` |
| [x] | `discord_status` | discordStatus | anon+auth | team-admin | app.js | `rpc/teams.ts` |
| [x] | `set_team_code` | setTeamCode | anon+auth | team-admin | app.js | `rpc/teams.ts` |
| [x] | `set_team_channel` | setTeamChannel | anon+auth | team-admin | app.js | `rpc/teams.ts` |
| [x] | `set_my_discord_id` | setMyDiscordId | anon+auth | signed-in | app.js | `rpc/teams.ts` |
| [x] | `set_discord_bot` | setDiscordBot | anon+auth | perm:settings | panels.js | `rpc/teams.ts` |
| [x] | `discord_bot_status` | discordBotStatus | anon+auth | perm:settings | panels.js | `rpc/teams.ts` |
| [x] | `my_access` | myAccess | signed-in | platform-admin signed-in | (unused) | `rpc/roles.ts` |
| [x] | `admin_users` | adminUsers | signed-in | perm:users | roles.js | `rpc/roles.ts` |
| [x] | `set_platform_role` | setPlatformRole | signed-in | perm:users | roles.js | `rpc/roles.ts` |
| [x] | `invite_platform_role` | invitePlatformRole | signed-in | perm:users; via set_platform_role | roles.js | `rpc/roles.ts` |
| [x] | `cancel_platform_invite` | cancelPlatformInvite | signed-in | perm:users | roles.js | `rpc/roles.ts` |
| [x] | `cancel_team_invite` | cancelTeamInvite | signed-in | perm:teams; team-admin | (unused) | `rpc/roles.ts` |
| [x] | `set_suspended` | setSuspended | signed-in | perm:users | roles.js | `rpc/roles.ts` |
| [x] | `transfer_ownership` | transferOwnership | signed-in | via audit | roles.js | `rpc/roles.ts` |
| [x] | `set_mfa_required` | setMfaRequired | signed-in |  | roles.js | `rpc/roles.ts` |
| [x] | `apply_as_booster` | applyAsBooster | signed-in | signed-in; via audit | roles.js | `rpc/roles.ts` |
| [x] | `withdraw_booster_application` | withdrawApplication | signed-in |  | app.js | `rpc/roles.ts` |
| [x] | `booster_applications_list` | applications | signed-in | perm:teams,users; team-admin signed-in | roles.js | `rpc/roles.ts` |
| [x] | `review_booster_application` | reviewApplication | signed-in | perm:teams; team-admin; via audit | roles.js | `rpc/trust.ts` |
| [x] | `save_run` | saveRun | signed-in | perm:catalog; team-admin; via run_discord | app.js | `rpc/runs.ts` |
| [x] | `delete_run` | deleteRun | signed-in | perm:catalog; team-admin | app.js | `rpc/runs.ts` |
| [x] | `set_order_login` | setOrderLogin | anon+auth | via audit | app.js | `rpc/vault.ts` |
| [x] | `delete_order_login` | deleteOrderLogin | anon+auth | via audit order_login_wipe | app.js | `rpc/vault.ts` |
| [x] | `order_login_state` | orderLoginState | anon+auth |  | app.js | `rpc/vault.ts` |
| [x] | `order_login_status` | orderLoginStatus | signed-in | perm:orders; team-admin | console.js | `rpc/vault.ts` |
| [x] | `view_order_login` | viewOrderLogin | signed-in | signed-in; via audit | console.js | `rpc/vault.ts` |
| [x] | `chat_config` | chatConfig | anon+auth |  | chat.js | `rpc/chat.ts` |
| [x] | `chat_start` | chatStart | anon+auth | via captcha_use | chat.js | `rpc/chat.ts` |
| [x] | `chat_thread` | chatThread | anon+auth |  | chat.js | `rpc/chat.ts` |
| [x] | `chat_post` | chatPost | anon+auth | via chat_bot chat_do_handoff | chat.js | `rpc/chat.ts` |
| [x] | `chat_handoff` | chatHandoff | anon+auth | via chat_do_handoff | chat.js | `rpc/chat.ts` |
| [x] | `chat_leave_message` | chatLeave | anon+auth |  | chat.js | `rpc/chat.ts` |
| [x] | `chat_close` | chatClose | anon+auth |  | chat.js | `rpc/chat.ts` |
| [x] | `my_chats` | myChats | signed-in |  | (unused) | `rpc/chat.ts` |
| [x] | `chat_inbox` | chatInbox | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_open` | chatOpen | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_staff_post` | chatStaffPost | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_take_over` | chatTakeOver | signed-in | via chat_event chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_staff_list` | chatStaffList | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_assign` | chatAssign | signed-in | via chat_event chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_set_status` | chatSetStatus | signed-in | via chat_event chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_create_order` | chatCreateOrder | signed-in | via captcha_use chat_event chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_set_prefs` | chatSetPrefs | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_export` | chatExport | signed-in | via chat_need | support.js | `rpc/chat.ts` |
| [x] | `chat_delete` | chatDelete | signed-in | perm:users; via audit | support.js | `rpc/chat.ts` |
| [x] | `chat_settings_get` | chatSettingsGet | signed-in | perm:ai_agent,chat | support.js | `rpc/chat.ts` |
| [x] | `chat_settings_save` | chatSettingsSave | signed-in | perm:ai_agent; via audit | support.js | `rpc/chat.ts` |
| [x] | `chat_bot_save` | chatBotSave | signed-in | perm:ai_agent; via audit | support.js | `rpc/chat.ts` |
| [x] | `chat_bot_defaults` | chatBotDefaults | signed-in |  | support.js | `rpc/chat.ts` |
| [x] | `set_support_webhook` | setSupportWebhook | signed-in | perm:ai_agent,settings; via audit | support.js | `rpc/chat.ts` |
| [x] | `chat_usage_report` | chatUsageReport | signed-in | perm:ai_agent,reports | support.js | `rpc/chat.ts` |
| [x] | `reviews_public` | reviewsPublic | anon+auth |  | app.js | `rpc/trust.ts` |
| [x] | `team_profile` | teamProfile | anon+auth | perm:teams; team-admin team-staff | trust.js | `rpc/trust.ts` |
| [x] | `booster_profile` | boosterProfile | anon+auth | perm:teams,users; signed-in | trust.js | `rpc/trust.ts` |
| [x] | `boosters_public` | boostersPublic | anon+auth |  | app.js,trust.js | `rpc/trust.ts` |
| [x] | `profile_view` | profileView | anon+auth |  | trust.js | `rpc/trust.ts` |
| [x] | `my_booster_profile` | myBoosterProfile | signed-in | signed-in | trust.js | `rpc/trust.ts` |
| [x] | `save_my_booster_profile` | saveMyBoosterProfile | signed-in | signed-in | trust.js | `rpc/trust.ts` |
| [x] | `set_booster_profile_visible` | setBoosterVisible | signed-in | perm:teams,users; team-admin; via audit | trust.js | `rpc/trust.ts` |
| [x] | `save_team_profile` | saveTeamProfile | signed-in | perm:teams; team-admin; via audit | trust.js | `rpc/trust.ts` |
| [x] | `submit_review` | submitReview | anon+auth |  | app.js | `rpc/trust.ts` |
| [x] | `review_from_chat` | reviewFromChat | signed-in | perm:chat,content; via audit | trust.js | `rpc/trust.ts` |
| [x] | `admin_review_save` | adminReviewSave | signed-in | perm:content; via audit | trust.js | `rpc/trust.ts` |
| [x] | `review_moderate` | reviewModerate | signed-in | perm:content; via audit | trust.js | `rpc/trust.ts` |
| [x] | `review_reply` | reviewReply | signed-in | perm:content; team-admin; via audit | trust.js | `rpc/trust.ts` |
| [x] | `review_feature` | reviewFeature | signed-in | perm:content; team-admin | trust.js | `rpc/trust.ts` |
| [x] | `reviews_admin` | reviewsAdmin | signed-in | perm:content; team-admin | trust.js | `rpc/trust.ts` |
| [x] | `trust_settings_save` | trustSettingsSave | signed-in | perm:content; via audit | trust.js | `rpc/trust.ts` |
| [x] | `open_dispute` | openDispute | anon+auth | via chat_ping | app.js | `rpc/trust.ts` |
| [x] | `disputes_admin` | disputesAdmin | signed-in | perm:chat,orders,payments | trust.js | `rpc/trust.ts` |
| [x] | `resolve_dispute` | resolveDispute | signed-in | perm:orders,payments; via audit | trust.js | `rpc/trust.ts` |
| [x] | `payment_config` | paymentConfig | anon+auth |  | app.js | `rpc/payments.ts` |
| [x] | `order_payments` | orderPayments | anon+auth |  | app.js | `rpc/payments.ts` |
| [x] | `payment_start` | paymentStart | anon+auth |  | app.js | `rpc/payments.ts` |
| [x] | `payment_settings_get` | paymentSettingsGet | signed-in | perm:payments | trust.js | `rpc/payments.ts` |
| [x] | `payment_settings_save` | paymentSettingsSave | signed-in | perm:payments; via audit | trust.js | `rpc/payments.ts` |
| [x] | `payments_admin` | paymentsAdmin | signed-in | perm:payments | trust.js | `rpc/payments.ts` |

## 5. Direct table access (`/rest/v1/<table>`, not RPC)

### Reads (allowed, copied exactly into `src/lib/supabase/table-reads.ts`, the only file the lint rule lets call `.from(`)

| | Table | Query (old) | Used for | Who can read (RLS) |
|---|---|---|---|---|
| [x] | `profiles` | own row: `display_name, discord, account_type, discord_id` | account | self |
| [x] | `teams` | by slug: `id, slug, name, site_url, code_prefix` (`loadTeam`) | site team | public |
| [x] | `teams` | listed teams with profile fields (`loadTeams`) | teams section, team pages | public |
| [x] | `teams` | `id, name, slug, type, is_host, listed` (`allTeams`) | roles | public |
| [x] | `team_members` | own memberships (`loadRole`), all (`loadMembers`) | role, team dialog | members/staff |
| [x] | `items` | all rows of the team, paged by 1000 (`loadAll`) | whole catalog + site settings + pages | public (visible), staff (hidden) |
| [x] | `orders` | all, paged by 1000 (`loadOrders`) | staff dashboard | staff (RLS) |
| [x] | `order_events` | by order | order detail timeline | staff |
| [x] | `order_messages` | by order | order detail chat | staff |
| [x] | `discount_codes` | all | discount editor | team admins |
| [x] | `item_private` | by item / list | competitor price helper | catalog admins |
| [x] | `role_invites`, `team_invites` | all / by team | roles | admins |
| [x] | `audit_log` | paged, search on action | audit tab | Owner |
| [x] | `runs` | upcoming (−3 h), by id | runs | public (visible) |
| [x] | `chat_staff_prefs` | own row | inbox sound/ping | self |
| [x] | `chat_kb`, `chat_canned` | all | Agent settings | chat staff |
| [x] | `trust_settings` | single row | trust admin | admins |

### Writes (conflict with hard rule 2 — decision asked, see `MIGRATION_NOTES.md`)

| | Table | Method | Old wrapper | Used for |
|---|---|---|---|---|
| [x] | `items` | POST / PATCH / DELETE / bulk POST / bulk DELETE | `createItem, updateItem, deleteItem, deleteItems, bulkInsert` | every storefront edit (site settings, games, categories, services, pages), price import |
| [x] | `orders` | PATCH / DELETE | `updateOrder, deleteOrder` | staff dashboard status, payment, notes, delete |
| [x] | `order_messages` | POST | `postStaffMessage` | staff reply in order chat |
| [x] | `discount_codes` | POST / PATCH / DELETE | `saveDiscount, updateDiscount, deleteDiscount` | discount editor |
| [x] | `item_private` | POST upsert | `saveRef` | competitor price |
| [x] | `chat_kb` | POST / PATCH / DELETE | `chatKbSave, chatKbDelete` | Agent settings FAQ |
| [x] | `chat_canned` | POST / PATCH / DELETE | `chatCannedSave, chatCannedDelete` | canned replies |

All are guarded today by RLS policies in 01–16; none sets prices, totals, payment status of online payments, or permissions beyond what RLS allows.

## 6. Auth, Storage, Edge Functions, Realtime

| | Kind | Call | Target |
|---|---|---|---|
| [x] | Auth | password sign-in (+ `gotrue_meta_security.captcha_token`), sign-up with `data {name, account_type, discord}`, refresh, logout, `GET /auth/v1/user` factors, TOTP enroll/unenroll, challenge+verify (`aal2`) | `features/auth/*` via `supabase.auth.*` (session storage key kept `gh_session`, see §7) |
| [x] | Storage | upload to bucket `site/<folder>/<time>-<name>` after shrinking images to 1800 px | `src/lib/supabase/storage.ts` |
| [x] | Edge `captcha` | `POST {token, action}` → pass | `lib/supabase/edge.ts captchaPass` |
| [x] | Edge `support` | `POST {thread, ticket}` streaming AI reply (SSE); `POST {action:"suggest", thread}` with bearer | `edge.ts supportStream, supportSuggest` |
| [x] | Edge `payments` | `POST {action:"checkout", payment, ticket}` → `{url}` redirect | `edge.ts paymentCheckout` |
| [x] | Edge `discord` | not called by the browser (DB → function) | none |
| [x] | Realtime `realtime:public:runs` | `postgres_changes *` on `runs` (seats), 30 s poll fallback | `features/runs/useRunsRealtime.ts` (supabase-js channel) |
| [x] | Realtime `realtime:support` | `*` on `chat_threads`, `INSERT` on `chat_messages`, slow poll fallback | `features/chat/inbox/useInboxRealtime.ts` |

## 7. Browser storage keys (all `localStorage`; no `sessionStorage` is used)

| | Key | Content | Target |
|---|---|---|---|
| [x] | `gh_session` | Supabase session (access/refresh token, user) | supabase-js `storageKey: "gh_session"`; one-time conversion of the old shape on load |
| [x] | `gh_cart` | `{ [gameSlug]: { [serviceId \| "run:<id>"]: qty } }` | Zustand `persist` name `gh_cart` (same shape) |
| [x] | `gh_picks` | option picks per service | Zustand `persist` `gh_picks` |
| [x] | `gh_orders` | last 20 order codes `{code, game, at}` | `features/orders/saved-orders.ts` |
| [x] | `gh_claim` | order code to claim after sign-up | `features/checkout/claim.ts` |
| [x] | `gh_cur` | display currency | Zustand `persist` `gh_cur` |
| [x] | `gh_fx` | hub EGP rate | hub store |
| [x] | `gh_layout` | `grid` / `list` on game page | `useLocalStorage("gh_layout")` |
| [x] | `gh_cookies` | cookie choice | cookie banner store |
| [x] | `gh_chat` | `{thread, token}` of this browser's chat | chat store |

Login vault: never stored (form fields only; view result kept in component state while shown).

## 8. Design tokens (`00-tokens.css`) → `src/styles/tokens.css` `@theme`

| | Old | New `@theme` variable | Utility |
|---|---|---|---|
| [x] | `--site` (runtime from Site settings), `--acc` | `--color-accent: var(--site)` | `bg-accent`, `text-accent` |
| [x] | `--accent2` (runtime), `--hot`, `--on-accent2`, `--on-site` | `--color-hot`, `--color-on-hot`, `--color-on-accent` | `bg-hot` … |
| [x] | `--danger`, `--s-pending/progress/done/cancel` | `--color-danger`, `--color-status-*` | |
| [x] | `--bg`, `--bg2`, `--panel`, `--panel2`, `--line`, `--text`, `--mute`, `--blue`, `--gold`, `--ok`, `--glass` | `--color-bg`, `--color-bg-2`, `--color-surface`, `--color-surface-2`, `--color-line`, `--color-text`, `--color-mute`, `--color-blue`, `--color-gold`, `--color-ok`, `--color-glass` | `bg-surface`, `border-line`, `text-mute` … |
| [x] | `--disp`, `--body` | `--font-display`, `--font-body` (next/font Rajdhani, DM Sans) | `font-display` |
| [x] | `--fs-xs … --fs-4xl` | `--text-xs … --text-4xl` (same values) | `text-sm` … |
| [x] | `--s1 … --s16` (4 px scale) | Tailwind spacing base `--spacing: 4px` (so `p-4` = 16 px = `--s4`) | |
| [x] | `--r-sm`, `--r`, `--r-lg`, `--r-pill` | `--radius-sm`, `--radius-card`, `--radius-lg`, `--radius-pill` | `rounded-card` |
| [x] | `--wrap` | `--container-wrap` | `max-w-wrap` |
| [x] | `--sh-1`, `--sh-2`, `--glow` | `--shadow-1`, `--shadow-2`, `--shadow-glow` | |
| [x] | `--dur-fast`, `--dur`, `--dur-slow`, `--ease` | `--duration-fast` …, `--ease-out-site` | `motion-safe:` |

Old variable names are also kept as aliases in `:root` during the port so unported CSS keeps working.

## 9. CSS partials

| | Partial | Contents | Target |
|---|---|---|---|
| [x] | `00-tokens.css` | tokens | `styles/tokens.css` |
| [x] | `05-reset.css` | box-sizing, smooth scroll, reduced motion off-switch | `styles/globals.css @layer base` |
| [~] | `10-base.css` | buttons, forms, modals, toasts, layout basics | `components/ui/*` |
| [x] | `15-kit.css` | `k-*` components | `components/ui/*` |
| [~] | `20-orders-accounts.css` | badges, tracking, dashboard, account | `features/orders/*` |
| [~] | `30-storefront.css` | v5 theme: body background, hero, cards, footer | `features/homepage/*`, `components/layout/*` |
| [~] | `40-hub-art.css` | Team hub, ledger, admin, game art | `features/hub/*`, `features/catalog/GameArt` |
| [~] | `50-media-talk.css` | ambient background, media, talk panel, marquee, steps, team code | `features/homepage/*`, `features/checkout/*` |
| [~] | `60-v8.css` | Turnstile box, roles, catalog tools | `features/spam`, `features/roles`, `features/catalog` |
| [~] | `70-redesign.css` | header, mega-menu, search, sheet, home sections, game page tools, footer, motion | `components/layout/*`, `features/homepage`, `features/catalog` |
| [~] | `80-product.css` | service page, build box, runs, cart drawer, checkout, vault | `features/{service,runs,cart,checkout,vault}` |
| [~] | `90-chat.css` | chat widget + inbox | `features/chat/*` |
| [~] | `95-trust.css` | reviews, profiles, legal pages, problem reports, cookie banner | `features/{trust,profiles}` |

## 10. Tests

| | Old | Count | Target |
|---|---|---|---|
| [x] | `helpers.test.js` | 20 | `tests/unit/helpers.test.ts` |
| [x] | `redesign.test.js` | 8 | `tests/unit/redesign.test.ts` |
| [~] | `phase4.test.js` | 12 | `tests/unit/phase4.test.ts` (7 pure ported; 5 HTML-escaping tests are `it.todo` until RunsList/Checkout/VaultForm/CartDrawer/ServicePage exist, steps 6–7) |
| [x] | `trust.test.js` | 3 | `tests/unit/trust.test.ts` + `step6-components.test.tsx` (LegalPage, ReviewCard) |
| [x] | `catalog-convert.test.js` | 5 | `tests/unit/catalog-convert.test.ts` |
| [x] | `captcha-function.test.js` | 6 | `tests/unit/functions/captcha.test.js` (tests the unchanged `supabase/functions/captcha/core.js`) |
| [x] | `payments-function.test.js` | 10 | `tests/unit/functions/payments.test.js` (unchanged `core.js`) |
| [x] | `support-function.test.js` | 9 | `tests/unit/functions/support.test.js` (unchanged `core.js`) |
| [x] | `options-parity.test.js` (+ `fixtures-options.js`) | 82 | `tests/unit/options-parity.test.ts` (TS port ↔ `public.opt_*` in SQL, needs `GH_TEST_DB`) |
| [x] | `supabase/tests/*.sql` | 8 | unchanged, `npm run test:sql` |
| [~] | Playwright 4 / 5 / 5.1 / 6A / 6B | 49 / 54 / 29 / 60 / 27 | `tests/e2e/phase*.spec.ts` (rebuilt, see top) | (the old suites were not in the zip; replaced by 131 new Playwright tests + axe, see MIGRATION_NOTES)

# MVP core flow: review and plan (buyer → booster → admin)

Written 2026-12-12 from reading the repo at `3e72792` (branch `fix/add-gitignore`, migrations 01–22). Nothing was run or
tested for this review. Facts marked **(verify)** come from reading SQL and should be confirmed with a SQL test before you
build on them.

**Who this is for:** an agent that will turn this plan into implementation prompts, one phase at a time. Read
`CLAUDE_START_HERE.md` first; its rules apply (additive migrations, no destructive change without george's written OK,
static export, logic in Postgres RPCs, beginner-friendly owner instructions).

---

## 1. The experience the owner wants

> A buyer comes in, orders a service and pays, like on any shop. The order then shows on the site to boosters. A booster
> applies for the order. Once a booster has it, the admin can follow it and update it, as the handoff describes. The whole
> experience, end to end, has to be right.

Written as one loop:

1. **Buyer** picks a service, configures it, checks out, and pays (pay-first is already decided).
2. The paid order appears on a **job board** that boosters can see. The board shows no customer contact details.
3. An eligible **booster applies** for the job.
4. The **admin** accepts one applicant, or the platform auto-accepts the first eligible one if the owner prefers. The
   booster is then assigned.
5. The booster works. Buyer, booster and admin can all see one clear **stage** and talk in the order chat.
6. The booster sends **proof**. The admin checks it, or sends it back.
7. The buyer **confirms**. If the buyer does nothing, the order auto-confirms after a protection period unless a dispute
   is open.
8. The admin **pays the booster** and records the payout. The order is closed and the buyer can leave a review.

Steps 1, 5 (partly), 6 and 8 exist today. Steps 2, 3, 4 and 7 are missing or work differently, as section 2 shows.

---

## 2. How each flow works today (with evidence)

### 2.1 Buyer

| Step | How it works now | Where |
|---|---|---|
| Browse and configure | Static pages from the catalog (`items` JSON); options parsed in JS and in SQL (parity-tested) | `src/features/game`, `src/features/product`, `src/features/pricing/lib` |
| Cart | Zustand store kept in localStorage | `src/features/cart/store.ts` |
| Checkout | `CheckoutDialog` in 3 steps (details, optional account, payment) → `create_order_checked` (Turnstile pass) or `create_order` | `src/features/checkout/CheckoutDialog.tsx`, `src/lib/supabase/rpc/orders.ts` |
| Pay first | The client still sends `p_plan: "after"` by default, but trigger `orders_pay_first_new` forces `upfront`; `orders_zzzz_pay_first` blocks start/complete while unpaid | `rpc/orders.ts:28`, `supabase/19_pay_first.sql` |
| No $0 orders | `orders_need_prices` refuses customer lines without a price; "Ask for a price" opens chat; staff quote with `chat_quote_order` | `supabase/21_no_zero_orders.sql` |
| Payment | `payment_start` → Edge Function `payments` (PayPal / NOWPayments) → webhook → `payment_record` sets `paid`. **Not verified end to end** (T-06) | `supabase/17_payments.sql`, `supabase/functions/payments` |
| Track | `/track?code=` → `track_order` RPC, polled every 20 s until completed/cancelled; guests use the code (bearer secret), signed-in users have My orders and can `claim_order` a guest order | `src/features/orders/TrackPage.tsx`, `OrderCard.tsx` |
| What the buyer sees | Only 4 states: `pending` (with an "unpaid, please pay" text), `in_progress` ("X is working on your order"), `completed`, `cancelled`. The buyer does **not** see "booster assigned", "proof sent", "under review" or "sent back" | `OrderCard.tsx:52-80`, `src/features/orders/types.ts:48` |
| Chat | Order chat polled every 8 s; Turnstile on client messages | `src/features/orders/OrderChat.tsx` |
| Confirm, review, dispute | After `completed`, the buyer may press confirm (`confirm_order`); review and dispute through `submit_review` / `open_dispute` | `OrderCard.tsx`, `supabase/16_trust.sql` |

### 2.2 Booster

| Step | How it works now | Where |
|---|---|---|
| Apply to become a booster | `ApplyDialog` → `apply_as_booster` | `src/features/account/ApplyDialog.tsx` |
| Approval | `review_booster_application` has **two modes**: **solo**, which creates a team of type `solo` and makes the booster its **`owner`**; and **join**, which adds the booster as a `booster` member of an existing `team` | `supabase/10_roles.sql:761-799` |
| Seeing jobs | No job board page. Boosters use the staff `/dashboard`. RLS shows a *plain booster* (a member who is not a leader) open, unassigned, **paid** jobs of their team, their own jobs, and jobs they have a share in | `supabase/19_pay_first.sql:51-62` (`order_visible_to_booster_v2`), `src/features/orders/dashboard/OrderList.tsx` |
| Taking a job | **First come, first served:** `start_job` locks the row, sets `in_progress` and assigns the caller in one step. There is no "apply", no admin choice, and no game eligibility check. A Discord "claim" button does the same from Discord | `supabase/18_lockdown.sql` (`start_job`), `src/features/orders/dashboard/DashboardPage.tsx:111-131` |
| Giving a job back | `release_job` works even while `in_progress`, and the order goes straight back to `pending` | `18_lockdown.sql` |
| Proof | "Send proof" uploads screenshots to the private bucket → `submit_job_proof` | `src/features/orders/dashboard/Closeout.tsx`, `supabase/20_closeout.sql` |
| Contacts | Boosters can read the `orders` row, so they see the customer's name, email and Discord on open jobs (SEC-5) | `orders` columns + booster scope policy |
| Earnings | `/hub` shows team ledger and balances computed by `calc_shares`; they are not tied to the 20 closeout | `src/features/hub/*`, `supabase/06_payouts.sql` |

**Important finding (verify):** a booster approved in **solo** mode becomes the `owner` of their solo team. That makes
`is_team_admin(solo team)` true for them. In practice:

- Orders passed to their team (`route_order 'pass'`) have `fulfil_team` set to their solo team. `orders_perm_guard`
  lets any `is_team_staff(fulfil_team)` through, so the booster can change `payment_status` and the status columns on
  those orders directly. `orders_finish_guard` still blocks `completed` (see `22_seller_market.sql:207-217`).
- As a team leader, the booster sees customer contacts and is not covered by the booster lockdown, because
  `order_is_lead` is true for them.
- They can write `items` and `discount_codes` rows for their solo team id (policies "items admin insert/update",
  "discount admin all"). Whether those rows reach the storefront depends on how the site reads catalog items per team.
  Check that before you decide how severe this is.

This is the main reason the booster flow feels inconsistent. The same "booster" person can be a locked-down member or a
team owner, depending on a choice made at approval time.

### 2.3 Admin

| Step | How it works now | Where |
|---|---|---|
| See orders | `/dashboard` reads `orders` directly (`loadOrders`, RLS decides rows), refetched every 45 s; closeout badges come from `closeout_states()` | `DashboardPage.tsx:42-53` |
| Assign | Order detail dialog. Changing the team calls `route_order` (take / pass / unassign); other edits, including `assigned_to`, go through `updateOrder`, a **direct table write** | `DashboardPage.tsx:157-178`, `src/features/admin/admin-writes.ts` |
| Start / mark paid / cancel / archive | For leaders and admins these are **direct table writes** (`patchOf` in `DashboardPage.tsx:181-195`). Plain boosters use RPCs. The two paths enforce rules differently: triggers on one side, RPC checks on the other | `DashboardPage.tsx` |
| Mark paid by hand | `payment_status: 'paid'` by direct write. Allowed for team staff of the order's teams and for the Payments permission (SEC-6) | `orders_perm_guard` |
| Delete | "Delete order" is a hard delete; policy "orders admin delete" = `is_team_admin(team_id)`; it cascades to payments and events (SEC-1) | `DashboardPage.tsx:173`, `01_schema.sql:370` |
| Close out | Check proof → `review_order_proof` (Checked = order `completed`) or `send_back_proof`; then `record_payout` with a screenshot (Payouts permission). **Payout does not wait for the buyer's confirmation** and is not blocked by an open dispute | `supabase/20_closeout.sql` |
| Follow the order | Order events (`order_events`), staff notes, order chat; no stage, no timeline view for the buyer | `OrderDetail.tsx` |

### 2.4 Where an order's "state" lives today

There is no single state. It is split across:

`orders.status` (pending / in_progress / completed / cancelled) · `orders.payment_status` (unpaid / paid / refunded) ·
`orders.payment_plan` · `orders.assigned_to` · `orders.archived` · `orders.client_confirmed_at` ·
`order_closeout.work_state` (none / submitted / sent_back / checked) · `order_closeout.checked` · `order_closeout.payout_sent` ·
`disputes.status` · and, for market orders, `market_deals`.

The UI rebuilds the meaning from those columns in several places: `OrderCard.tsx`, `orders/types.ts`,
`orders/dashboard/lib.ts`, `OrderList.tsx` (`isLead`, which buttons to show). The database applies the rules again in about 8
triggers. So the rules live in two places and can drift.

---

## 3. Problems, ranked

| # | Problem | Effect on the core loop | Related |
|---|---|---|---|
| P1 | Solo boosters are team **owners** (section 2.2) | A booster can act as staff on orders routed to them: mark paid, see contacts, skip the lockdown | SEC-4, SEC-6, D1 |
| P2 | Two write paths: leaders use direct table writes, boosters use RPCs | Rules are hard to reason about; each new rule has to be added in triggers *and* in UI logic | TD-1, A-3 |
| P3 | No job board and no "apply": `start_job` is first come, first served, with no eligibility | The owner's step 3 ("booster applies") and step 4 ("admin accepts") don't exist | T-05, T-10 |
| P4 | Boosters see customer contacts on open jobs | Breaks "the platform owns the customer relationship" | SEC-5, T-05 |
| P5 | No single order stage; the buyer sees only 4 states | The buyer can't follow the order ("proof under review", "sent back", "waiting for you" are invisible) | T-09, D4 |
| P6 | Payout is not tied to buyer confirmation or disputes | Money can leave before the buyer agrees the work is done | T-11, T-16 |
| P7 | Hard delete of orders | Financial history can be erased | SEC-1, T-03 |
| P8 | `release_job` from `in_progress` silently returns the order to `pending` | Work in progress can bounce without the admin noticing | T-10 |
| P9 | No notifications (only Discord) and polling everywhere (8 s / 20 s / 45 s) | Nobody learns about a new job, a proof or a reply unless the page is open | T-18 |
| P10 | Payments not verified end to end | The very first step of the loop is unproven live | T-06 |

---

## 4. Authentication and state management: review

### 4.1 What exists

- **Supabase Auth in the browser** (`src/lib/supabase/client.ts`): one supabase-js client, session in localStorage under
  `gh_session`, auto refresh, `detectSessionInUrl`. Email + password, optional TOTP MFA (`mfa_ok()` checks `aal2`) and
  optional Turnstile. This is the **correct choice for a static export**. Don't move to `@supabase/ssr` or a server while
  the site is on GitHub Pages.
- **Role state** (`src/features/auth/store.ts`, Zustand): after sign-in, `loadRole()` makes 5 calls in parallel
  (`is_platform_admin`, `my_access`, `team_role`, memberships, profile). `useCtx()` (`auth/use-ctx.ts`) then derives about 10
  UI flags (`admin`, `staff`, `booster`, `roles`, `support` …).
- **Gating:** `StaffGate` hides staff pages. Real enforcement is RLS and RPC checks. This is good, and it must stay that way.
- **Server data:** TanStack Query (staleTime 30 s, retry 1, no refetch on focus) for orders, track, chat, hub, roles.
  **Client data:** Zustand for cart, UI, chat widget, and auth.

### 4.2 Problems

| # | Issue | Evidence |
|---|---|---|
| A1 | `onAuthStateChange` handles only `SIGNED_OUT`, `TOKEN_REFRESHED` and `USER_UPDATED`. A `SIGNED_IN` from another tab, or a role change made by an admin, does not reload the role until the page is reloaded | `AuthBootstrap.tsx:39-45` |
| A2 | The role is spread over 5 sources and 10 derived flags; `StaffGate` needs a heuristic to avoid flashing "Staff only" | `store.ts:46-77`, `StaffGate.tsx:27-35` |
| A3 | Server data (role, team, profile) lives in Zustand, outside TanStack Query, so it has no cache key, no invalidation and no refetch | `store.ts` |
| A4 | No password reset | No `resetPasswordForEmail` in `src` |
| A5 | Mutations are ad-hoc `try/await/refetch` blocks with `toast`, not `useMutation`; query keys are strings built in each component (`["orders", uid]`, `["closeout", uid]`, `["track", code]`) | `DashboardPage.tsx:59-76` |
| A6 | Which action buttons to show is decided in the UI (`isLead`, `patchOf`) and again in SQL | `OrderList.tsx`, `DashboardPage.tsx` |
| A7 | `profiles.account_type` comes from sign-up metadata the client sends (`client` / `team`). It looks cosmetic; **verify** that nothing grants rights from it | `04_accounts.sql:23-25`, `auth/actions.ts:31` |
| A8 | Email confirmation and redirect URLs depend on dashboard settings that are not verified | T-07 |

### 4.3 Recommended approach (keep the stack, tighten it)

1. **One "who am I" RPC:** `my_context()` returns one typed JSON: user id, email confirmed, MFA level, platform role and
   permissions, booster status (approved / games / active job count), seller status, and team memberships. Load it with **one
   TanStack Query** keyed `["me", userId]`. Invalidate it on every auth event (`SIGNED_IN`, `SIGNED_OUT`, `USER_UPDATED`,
   `TOKEN_REFRESHED`, `MFA_CHALLENGE_VERIFIED`) and after role changes. Keep Zustand only for the session object and for
   pure client state (cart, UI). `useCtx()` becomes a thin selector over that one object. The old RPCs can stay for
   backwards compatibility.
2. **Server-decided actions:** an `order_view(p_order)` RPC, used by staff, booster and buyer variants, returns the order
   **plus `stage` and `actions: string[]`**, computed in SQL for the caller. The UI renders buttons from `actions` and
   stops re-implementing `isLead` / `patchOf`. One rule, one place.
3. **All order writes through RPCs:** replace the leader/admin direct writes (`patchOf`, `updateOrder` for status, payment,
   assignment, archive, cancel) with RPCs (`admin_assign`, `admin_mark_paid`, `admin_cancel`, `admin_archive`). Keep
   `updateOrder` only for `staff_notes`. Then remove `orders` from the `table-writes.ts` allow-list for those columns.
4. **Query and mutation layer:** add `src/features/orders/api.ts` with a query-key factory
   (`orderKeys.list(scope)`, `orderKeys.one(id)`, `orderKeys.track(code)`, `orderKeys.board()`) and one `useMutation`
   hook per action that invalidates the right keys. This removes the copy-pasted `guard` / `refresh` blocks.
5. **Live updates:** either add Supabase Realtime `postgres_changes` on `orders` and `order_events` (RLS applies, so each
   user only receives rows they can read; it needs the tables added to the publication), or keep polling through one shared
   hook with one interval policy. Realtime is better for the job board and the admin queue. Polling is fine for the track
   page.
6. **Password reset:** add a "Forgot password" link → `resetPasswordForEmail(email, { redirectTo: <site>/reset/ })` →
   `/reset/` page → `updateUser({ password })` (T-08). It needs the Auth redirect URL set by the owner (T-07).
7. **Optional, later:** a Supabase *custom access token hook* that puts `platform_role` and permissions into the JWT. That
   saves round trips, but role changes then only apply after a token refresh. Not needed for the MVP.

---

## 5. Target design for the core loop

### 5.1 One booster model (decision D1 + new D7)

Recommended: **every approved booster is a plain `booster` member of the platform (host) team.** No booster owns a team.
Team leaders are platform staff only.

- New approvals: change `review_booster_application` so that "approve" always adds the user to the host team as `booster`.
  Keep the `p_team` path only for platform-run squads.
- Existing solo teams: **do not delete them** (that needs george's written OK). Add a migration that downgrades solo team
  owners to `booster` role on their solo team, or stops routing orders to solo teams. Ask the owner first; this is a role
  change on live data.

### 5.2 Order stage (decision D4)

Add `orders.stage`, kept in sync by a trigger from the existing columns and `order_closeout`, so old code keeps working:

| Stage | Meaning | Derived from today's columns |
|---|---|---|
| `awaiting_payment` | Order created, not paid | `status = pending` and `payment_status = unpaid` |
| `open` | Paid, on the job board, no booster yet | `pending`, `paid`, `assigned_to is null` |
| `applied` | At least one booster applied, none accepted | new `order_applications` (section 5.3) |
| `assigned` | Booster accepted, not started | `pending`, `paid`, `assigned_to` set |
| `in_progress` | Work running | `status = in_progress`, closeout `none` |
| `proof_review` | Booster sent proof | closeout `submitted` |
| `changes_requested` | Admin sent the proof back | closeout `sent_back` |
| `awaiting_customer` | Admin checked; buyer has to confirm within N days | `completed`, `checked`, `client_confirmed_at is null` |
| `completed` | Buyer confirmed or the protection period passed | `client_confirmed_at` set or timer passed |
| `paid_out` | Booster payout recorded | `payout_sent` |
| `disputed` | Open dispute; payout blocked | `disputes.status = open` |
| `cancelled` / `refunded` | End states | `status = cancelled` / `payment_status = refunded` |

Transitions are allowed only through RPCs. Each RPC calls one shared `assert_stage(order, allowed_from[])` and writes an
`order_events` row with `actor_id` (new column).

### 5.3 Job board and applications (T-05 + T-10, merged)

- **`job_board()` RPC** for approved boosters returns open, paid orders for games the booster is approved for: code,
  game, service lines (names and options), booster share or price, ETA, created time, and how many applied. It returns
  **no** name, email or Discord. After that, the restrictive booster policy should no longer show un-assigned orders at
  all, so the contacts come only from the board RPC.
- **Table `order_applications`**: order, booster, note, status (applied / accepted / declined / withdrawn / expired),
  timestamps. A unique partial index allows one active application per booster per order.
- **RPCs:** `apply_for_job(order, note)` (eligible, paid, open, under the booster's max active jobs),
  `withdraw_application`, admin `accept_application(application)` (row lock; assigns; declines the others; one active
  assignee; event row), and admin `decline_application`.
- **Setting `assignment_mode`** (`apply` default, or `first_come`): in `first_come` mode `apply_for_job` auto-accepts, so
  today's "Start work" speed is kept as an option.
- **`release_job` change:** from `assigned` it goes back to `open`. From `in_progress` it becomes a *release request* the
  admin approves (P8).
- Keep `start_job` (assigned → in_progress, assignee only).

### 5.4 Admin follow-up and updates

- An admin **queue** view with tabs by stage: Awaiting payment · Open (with applicant count) · Applied · In progress ·
  Proof review · Awaiting customer · Disputed · Ready to pay out.
- Admin RPCs for everything: assign or reassign (with reason), mark paid (Payments perm only, required note; webhook
  remains the normal path), cancel, archive (no hard delete, T-03), send back proof, check proof, record payout.
- **Payout gate:** `record_payout` requires stage `completed` (buyer confirmed or protection period passed) and no open
  dispute. Reuse the marketplace pattern (`market_tick`, protection days in settings) for the auto-confirm timer.

### 5.5 Buyer view

- A stage **timeline** on `/track` built from `order_events`: Paid → Booster assigned (first name only) → In progress →
  Proof under review → Done, please confirm → Completed.
- A "Confirm it's done" button and a "Report a problem" button in `awaiting_customer`, with a countdown to auto-confirm.
- Chat stays per order. Booster ↔ buyer messages go through the platform chat only.

### 5.6 Notifications (smallest useful set)

An in-app `notifications` table + bell (T-18), with events: new open job (eligible boosters), application accepted or
declined, proof sent (admins), proof sent back (booster), awaiting your confirmation (buyer), payout recorded (booster).
Discord posts keep working as they do today. Email can come later through an Edge Function.

---

## 6. Phased plan for the executing agent

Each phase is one branch and one pull request. Each phase ships with SQL tests (`supabase/tests/test_*.sql`, run with
`npm run test:sql` or `npm run test:sql:lite`), unit tests, and Playwright where UI changes, plus owner instructions
(which SQL file to paste, which files to upload). Migration numbers start at **23**.

### Phase 0: Decisions to get from george first (ask once, with the recommendation)

| ID | Question | Recommendation |
|---|---|---|
| D1/D7 | Are boosters always members of the platform team, with no solo teams that own orders? What happens to existing solo teams? | Yes; downgrade solo owners to `booster` (no deletes) |
| D4 | Add a single `stage` column? | Yes, kept in sync by trigger |
| D5 | Archive only, no hard delete? | Yes |
| D8 | Boosters **apply** and an admin accepts, or first come, first served? | Apply by default, with a `first_come` switch |
| D9 | Booster payout only after the buyer confirms or N days with no dispute? What is N? | Yes; N = 3 (same as the marketplace) |
| D6 | Platform commission % for boosting | Owner's number (needed for the ledger later) |

### Phase 1: Safety foundations (P1, P4, P7, part of P2)

- `23_archive_only.sql`: archive RPC; the UI replaces Delete with Archive; drop the policy "orders admin delete" (owner's
  OK) (T-03).
- `24_booster_model.sql`: approvals put boosters in the host team as `booster`; plan for existing solo owners (D1/D7);
  limit `items` and `discount_codes` writes and `save_run` prices to platform permissions (T-04).
- `25_admin_order_rpcs.sql`: `admin_assign`, `admin_mark_paid`, `admin_cancel`, `admin_archive`, with permission checks and
  event rows; dashboard switched to them; direct writes kept only for `staff_notes`.
- **Acceptance:** SQL tests show that a solo or plain booster cannot mark paid, change price rows or delete orders, and that
  a team admin's `delete from orders` affects 0 rows. The dashboard still works for admins (e2e `dashboard.spec.ts`).

### Phase 2: One stage and server-decided actions (P5, A6)

- `26_order_stage.sql`: `orders.stage` + sync trigger + back-fill of existing orders; `order_events.actor_id`;
  `assert_stage()`; `order_view(p_order)` returning `stage` + `actions[]` for the caller (buyer via code, booster, admin).
- UI: one `StageBadge`, and the dashboard and track page render buttons from `actions`.
- **Acceptance:** every existing order gets the right stage (test with fixtures from each combination in section 5.2);
  buttons match `actions` for 4 personas (buyer, plain booster, admin with Orders, admin with Payouts).

### Phase 3: Job board and applications (P3, P8)

- `27_job_board.sql`: `job_board()`, `order_applications`, `apply_for_job`, `withdraw_application`,
  `accept_application`, `decline_application`, the `assignment_mode` setting, max active jobs on `booster_profiles`,
  eligibility = booster games ∩ order game, and the new `release_job` rules; the booster policy stops showing un-assigned
  orders.
- UI: a booster **Jobs** page (board + "My applications" + "My jobs"), and an admin applicant list in the order detail and
  in the queue.
- **Acceptance:** a booster sees no contact fields before being accepted; two admins accepting at once → one wins (test
  with two sessions); an ineligible booster can't apply; `first_come` mode behaves like today's Start.

### Phase 4: Buyer confirmation, protection period, payout gate (P6)

- `28_confirm_and_payout_gate.sql`: an `awaiting_customer` timer (reuse the `market_tick` pattern), auto-confirm after N
  days with no open dispute, `record_payout` requires `completed` and no open dispute, and an open dispute sets `disputed`.
- UI: timeline + confirm / report on `/track`; a "Ready to pay out" tab for admins.
- **Acceptance:** payout is refused while `awaiting_customer` or `disputed`; auto-confirm works in a test with a moved
  clock.

### Phase 5: Auth and state cleanup (A1–A5)

- `my_context()` RPC + `["me", uid]` query; handle all auth events; `useCtx` reads from it.
- Password reset (`/reset/`) (T-08).
- `src/features/orders/api.ts`: query-key factory + `useMutation` hooks; remove the `guard` / `refresh` duplicates.
- Realtime on `orders` and `order_events` for the board and the admin queue (add them to the publication in a migration),
  or one shared polling hook.
- **Acceptance:** signing in in another tab updates the menu without a reload; a role change applies after
  `USER_UPDATED` or a refetch; unit tests for the key factory and hooks.

### Phase 6: Notifications and full-journey tests

- `29_notifications.sql` + bell UI (section 5.6).
- One Playwright **journey test**: buyer orders and pays (mock webhook) → booster applies → admin accepts → booster starts
  → proof → admin checks → buyer confirms → admin records payout → review. Run it on desktop and mobile.
- With george: one PayPal sandbox and one NOWPayments sandbox payment on the live site (T-06).

**Why this order:** Phase 1 closes the holes that would make the new flow unsafe. Phase 2 gives every later phase one
state to build on. Phases 3 and 4 are the owner's loop. Phase 5 can start in parallel with Phase 3 if a second agent works
only on the frontend.

---

## 7. Things the executing agent must not do

- Don't replace Supabase, and don't add a Node or Next server, API routes or Server Actions (static export).
- Don't drop tables, columns or data, and don't delete solo teams, without george's written OK. Dropping a policy also
  needs his OK.
- Don't break the marketplace (`orders.kind = 'market'`, `job_check` refuses market orders): every new order RPC and stage
  rule must skip or handle `kind = 'market'`.
- Don't trust the browser for price, stage or permissions; each new rule goes in SQL with a test.
- Keep the owner's instructions browser-only: which SQL file to paste in which order, and which files to upload to which
  folder.
- Update the HANDOFF files after each phase (`IMPLEMENTATION_STATUS.md`, `REMAINING_TASKS.md`, `KNOWN_ISSUES.md`,
  `DATABASE_STATUS.md`, the snapshot in `CLAUDE_HANDOFF.md`).

## 8. Mapping to existing roadmap IDs

Phase 1 → T-03, T-04 (+ D1/D7, SEC-1/4/6) · Phase 2 → T-09 · Phase 3 → T-05, T-10 · Phase 4 → part of T-11 and T-16 ·
Phase 5 → T-08 + new auth/state work · Phase 6 → T-18, T-06. The ledger (T-11), refunds (T-16) and payout requests (T-17)
stay after this plan. They should build on the `stage` and payout gate from Phases 2 and 4.

# Roles and routing

Who may open what, who sees what at each stage of an order, and what must never happen. Built in five phases
(SQL files 46 to 50). Last checked against the code: 2026-12-31.

**Two layers.** The website is static, so its page guards only keep things tidy. The real protection is in the database:
row-level security, plus a check inside every function. A hidden button is never the protection.

| What | Where |
|---|---|
| Who may open a page, menus, landing, buying | `src/lib/access.ts` (the only place) |
| Page guard | `src/features/auth/RoleGate.tsx` |
| Workspace switcher | `src/components/layout/WorkspaceSwitch.tsx`, `src/lib/workspace.ts` |
| Buttons offered on an order | `order_staff_actions()` and `order_buyer_actions()` in the database |
| Proof that it holds | `supabase/tests/test_role_matrix.sql`, `tests/unit/access.test.ts`, `tests/e2e/{routing,workspaces,roles-money,roles-privacy}.spec.ts` |

## 1. Roles

| Role | How the code knows it |
|---|---|
| Guest | Not signed in |
| Client (buyer) | Signed in, and not an active booster |
| Booster | `team_members.role = 'booster'` |
| Team leader | `team_members.role` is `owner` or `admin`. A team rank, not a site admin |
| Seller | A row in `sellers` with status `active` |
| Support | `platform_roles.role = 'support'` (permission `chat` only) |
| Admin | `platform_roles.role = 'admin'` with a list of permissions |
| Owner | `platform_roles.role = 'owner'` |

- One person can hold several roles, so the code works out capabilities, never one single role.
- The 13 permissions: catalog, content, orders, routing, payments, payouts, reports, chat, discounts, teams, users, settings, ai_agent.
- Only `active_perms` counts (empty while suspended, or while the two-factor code is missing). `profiles.account_type` grants nothing.
- **Boosters don't buy.** No new order, no custom offer, no marketplace purchase. Orders from before they became a booster stay in
  "My orders". The owner and admins may still place test orders.

## 2. Boosting order, stage by stage

"Orders", "Payments" and "Payouts" mean an admin with that permission. The owner has all of them.

| Stage (`orders.stage`) | Client | Assigned booster | Other boosters | Team leader (own team) | Support | Admin |
|---|---|---|---|---|---|---|
| `awaiting_payment` | Items, price, ways to pay, chat, report a problem | Nothing | Nothing | Reference, service, stage | Read only | Orders: assign, cancel. Payments: mark paid with a note |
| `open`, `applied` | "Paid: finding a booster" | n/a | Job card: J-reference, game, service, own pay. Apply or withdraw | Same as left | Read only | Orders: applicants, accept, decline |
| `assigned` (since 51 only orders that waited with a booster before it, or during a refund) | "A booster is ready" | Client first name, notes, own pay, chat. Start, release | Nothing | Booster name, stage | Read only | Orders: change booster, cancel |
| `in_progress` | "A booster is on it", chat | Chat, game login (each view logged), send proof, ask to release, "Paused" or "Not started yet" with a reason | Nothing | Stage | Read only | Orders: reassign, answer a release request, cancel, see a pause and set it back |
| `proof_review`, `changes_requested` | "Proof under review" or "Final touches", never the screenshots | Own proof, the admin's note, add proof | Nothing | Stage | Read only | Orders: check, send back with a note |
| `awaiting_customer` | Confirm, review, report a problem, the date it confirms itself | "Waiting for the client" | Nothing | Stage | Read only | Orders: confirm for the buyer with a reason |
| `completed` | Review | Own earning | Nothing | Stage | Read only | Payouts: pay the booster on the Payment list |
| `paid_out` | Nothing about the payout | Amount, date, screenshot | Nothing | Stage | Read only | Orders: archive |
| `disputed` | Status of the report, support chat | On hold, no payout | Nothing | Stage | Answers the chat, cannot decide | Payments: refund. Orders: redo. Either: reject |
| `refunded`, `cancelled` | Clear message | Job closed | Nothing | Stage | Read only | History, archive |

Section 8 of the role matrix test walks one order through all 13 stages with the real functions, and compares what 13 people see
and may press at each one.

**Where a booster is paid (51):** orders without a split on the Payment list (`/trust/payouts/`), all orders of one booster at once; an order with a split in the Team hub. Never both.

**Start (51):** a paid order goes to `in_progress` as soon as it has a booster. A pause (`orders.work_hold`) is not a stage: the client doesn't see it, the owner and the Orders admins get a bell alert.

**The way of the data:** a client, booster or team leader never gets an `orders` row. They use functions with a fixed list of fields:
`my_orders` and `order_view_code` (client), `my_jobs` and `job_board` (booster), `team_orders` and `team_ledger` (leader).

**Guest orders** need the private key from the buyer's link (the part after `#`). The order code alone shows the game, the stage and the dates.

## 3. Marketplace order

The marketplace switch in `src/lib/features.ts` is off.

| Stage (`market_deals.state`) | Buyer | Seller | Admin |
|---|---|---|---|
| `awaiting_payment` | Pay or cancel | Nothing | Sees it |
| `paid` | Chat, confirm if it arrived | Buyer name, notes, commission, own amount. Mark delivered | Orders: complete |
| `delivered` | Confirm or report a problem | Waiting, can write | Payments: decide a refund |
| `completed` | Review | Amount owed or paid | Payouts: record the seller payout |

Boosters, other sellers and team leaders see no marketplace orders. A refund first waits in Refunds; the seller cannot be paid meanwhile.

## 4. What must never happen

Each line has a database rule, and a test that calls the database directly.

- **Guest, client:** mark an order paid; change its price, items or status; see screenshots, staff notes, booster pay or the house
  share; open or act on somebody else's order; open a staff page or see a staff link.
- **Booster:** buy; receive the client's e-mail, Discord, account, total, discount or points; act as the buyer; apply for, get or be paid
  for an order they placed; start a job nobody gave them; complete an order; see another booster's jobs or pay; get client data while
  suspended, or later than 30 days after the job.
- **Team leader:** mark paid; check proof; accept boosters; finalize a split; make a payout batch; set their own share; see client
  contacts, payments or other teams' orders.
- **Seller:** see unpaid sales, the buyer's e-mail or Discord, or other sellers' sales; buy their own offer; confirm their own sale; record their own payout.
- **Support:** change, assign, mark paid, refund or pay out; see totals, the ledger, payouts or game logins.
- **Admin:** anything outside their permissions, also by writing to the table directly; assign, check, confirm or pay a job where they are the
  booster or the client; make or remove admins; transfer ownership; read the audit log.
- **Owner:** may do those steps on their own job only with a written reason (order history and audit log). There is always an owner.

## 5. Pages

| Page | Who may open it |
|---|---|
| `/`, `/boosting/`, `/games/`, `/game/…`, `/service/…`, `/marketplace/`, `/team/…`, `/booster/…`, `/page/…`, `/pages/`, `/offer/`, `/track/`, `/login/`, `/signup/`, `/reset/` | Everyone (boosters see no buy buttons) |
| `/account/`, `/two-factor/`, `/me/verify/` | Signed in (verifying is for new boosters and sellers, [IDENTITY_CHECK.md](IDENTITY_CHECK.md)) |
| `/sell/` | Everyone sees how to apply. Offers, sales and payouts: active sellers |
| `/jobs/`, `/me/profile/` | Everybody in a team: boosters, and leaders who also play |
| `/dashboard/` | orders, routing, payments or payouts; chat (read only); team leaders (own team, reduced) |
| `/hub/` | payouts or reports; team leaders (own team, read only, no prices) |
| `/support/` | chat or ai_agent, by tab |
| `/trust/reviews/`, `/trust/settings/` | content |
| `/trust/disputes/` | orders, payments or chat |
| `/trust/payments/`, `/trust/refunds/` | payments |
| `/trust/payouts/` | payouts |
| `/trust/ledger/` | payments or payouts |
| `/roles/` | By tab: users, teams, catalog, payouts or settings. Sign-in rule and audit log: owner only |
| `/admin/` | Owner or full admin |
| `/admin/catalog/…` | catalog |
| `/admin/homepage/`, `/design/` | content |
| `/admin/spam/` | settings |

**Closed page:** signed out goes to `/login/?next=…`. The wrong role stays on the page and reads who it is for, with a button to their
own first page. A missing two-factor code and a suspended account each get their own sentence.

## 6. After signing in

The first rule that fits: (1) a safe `next` address the person may open; (2) the workspace used last on this device;
(3) owner or full admin: `/admin/`; (4) orders or routing: `/dashboard/`; (5) payments: `/trust/payments/`; payouts only: `/dashboard/`;
(6) chat: `/support/`; (7) other admins: the first page they may open; (8) team leader: `/dashboard/`; (9) booster: `/jobs/`;
(10) seller: `/sell/`; (11) everyone else: `/account/`.

Only the sign-in page redirects. The pop-up and the checkout stay on the page and keep the cart. `next` accepts only addresses inside this site.

## 7. Workspaces

| Workspace | Who has it | Links |
|---|---|---|
| Client | Everybody signed in | My orders |
| Booster | Everybody in a team | Jobs, My public profile |
| Seller | Active sellers | Sell |
| Staff | Any admin permission, support, team leaders | The staff pages they may open |

The switcher shows only when there is a choice. It changes the menu, never the permissions. Opening a private page switches to its workspace.
The staff bar and the editing pencils belong to the Staff workspace; "Editing mode" needs catalog or content.

## 8. How to change something

- **A new page:** add one rule to `RULES` in `access.ts` (or to `PUBLIC`). A page in neither list is closed to everybody. Add it to `PAGES` in `routing.spec.ts`.
- **A new permission check:** first in the database function, then in `access.ts`, then a line in the role matrix test.
- **A new field on `orders`** that only a function should set: add it to `orders_direct_fields()` in a new SQL file.
- **A changed SQL function:** always start from its copy in the highest-numbered file.

## 9. Decisions after phase 5

Decided by the owner on 2026-12-31 (50):

- Team size and who joins a team do not matter: one booster takes the job. Nothing changed for leaders approving joiners.
- Pro boosters apply and an admin picks; Elite and Legendary take a paid job at once. A leader starts only a job that is theirs.
- Discord posts show no total or prices, and an order is posted only once it is paid (`docs/DISCORD.md`).
- Support may write in the order chat.

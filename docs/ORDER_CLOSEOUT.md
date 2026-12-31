# Admin check and booster payout (20_closeout.sql)

Decided by george, 2026-12-10: only the admin ends an order. The admin is the one who talks to the client and the booster.

> **Changed by `51_auto_start_pause_paylist.sql`:** step 1 is gone (a paid order with a booster is *In progress* at once); proof can be
> screenshots, links to an image site (Imgur and similar, `order_proofs.url`), or both (`send_job_proof`); step 4 happens on the
> **Payment list** (`/trust/payouts/`), for all orders of a booster at once (`payout_list`, `pay_booster`, table `booster_payments`).
> The amounts come from the ledger. `record_payout` (one order) still exists, but the website no longer uses it.

## The flow

| Step | Who | What they press | What happens |
|---|---|---|---|
| 1 | Booster | **Start work** | Order goes to *In progress* (unchanged, 18_lockdown.sql) |
| 2 | Booster | **Send proof** (was "Mark completed") | Uploads 1 to 10 screenshots + an optional note. Order stays *In progress* with the badge "Proof sent · needs admin check". Discord gets a 📸 message. |
| 3a | Admin | **Check proof** → tick **Checked** | The order becomes *Completed*. This is the only way an order becomes Completed. |
| 3b | Admin | **Check proof** → **Send back** + note | The booster sees the note and sends new proof (back to step 2). |
| 4 | Admin | **Pay booster** → tick **Payment sent** | A screenshot of the payment is required. Amount, method and note are optional. The badge becomes "Booster paid". |

Every step is in the order's History (who, when, note). "Checked" and "Payment sent" also go into the owner's audit log
(`order.checked`, `money.payout_sent`). The closeout row keeps `checked_by`, `checked_at`, `payout_by`, `payout_at`.

## Who is "the admin"

- **Checked / Send back / Completed:** the owner, a full admin, or an admin with the **Orders** permission.
- **Payment sent:** the owner, a full admin, or an admin with the **Payouts** permission.
- Team leaders and boosters can't set *Completed* any more: not in Details, not with buttons, not with the Discord "Done" button.
- The SQL Editor (the database itself) can still change a status by hand, for repairs.

Unticking: an admin can untick **Checked** (the order goes back to *In progress*) until **Payment sent** is ticked.
After that both stay on. "Payment sent" can't be unticked from the website.

## Screenshots

Private Storage bucket `order-proofs` (images only, 8 MB each). Files are `<order id>/work/…` (booster proof) and
`<order id>/payout/…` (payment proof). There are no update or delete rules, so a screenshot can't be replaced or removed
from the website. Who can open them (10-minute signed links):

- work proof: admins with Orders or Payouts, the order's team leaders, the booster on the job
- payment proof: admins with Orders or Payouts, and the booster who was paid

Customers never see these screenshots.

An order with proof or payment screenshots can't be deleted any more ("Archive it instead"). Orders without any proof can be deleted as before.

## Database

- `order_closeout` (one row per order): `work_state` none / submitted / sent_back / checked, `checked*`, `payout_*`, and `payee_kind` (`booster` now, `seller` later).
- `order_proofs` (one row per screenshot): `kind` work / payout, `path`, `note`, `by_user`, `by_name`, `at`.
- Functions: `submit_job_proof`, `review_order_proof`, `send_back_proof`, `record_payout`, `order_closeout_get`, `closeout_states`, `can_close_orders`, `can_pay_out`.
- `complete_job` keeps its name and arguments but now only answers "Mark completed has changed: press Send proof…".
- Trigger `orders_zzzzz_finish_guard`: no *Completed* without the admin's Checked; only an admin reopens a checked order.
- Trigger `orders_keep_proof`: no hard delete of an order with screenshots.
- Needs 18_lockdown.sql (uses `order_is_lead`, `job_check`, `job_name`). Independent of 19 (payment before service).

## Marketplace sellers (designed, not wired)

When the marketplace is built, a seller's delivery uses the same three steps: the seller sends proof of delivery
(`submit_job_proof` with `payee_kind = 'seller'`, payee = the seller), the admin ticks Checked, then Payment sent with a screenshot.
Only the "who may send proof" check needs a seller rule then. The tables already allow it.

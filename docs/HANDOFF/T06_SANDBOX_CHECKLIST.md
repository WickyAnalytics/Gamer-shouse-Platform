# T-06: sandbox payment checklist (owner, browser only)

> **2026-12-29: the owner decided there will be NO crypto payments.** Skip Part B and every NOWPayments step. Leave "Offer crypto" unticked on `/trust/payments/` (it is off on live now). T-06 is PayPal only: one PayPal sandbox payment recorded as `paid`. The crypto code stays in the repo, switched off.


> **2026-12-24: branch B `polish-legal-ui` (LIVE: owner ran 41, merged as 9d6a8c3, deploy green).** Adds `41_legal_pages.sql` (Terms of Service, Refund Policy, Privacy Policy as hidden draft pages, never overwrites edits), the footer no longer says "coming soon", the checkout says "By paying you agree to the Terms and Refund Policy" once those pages are shown, and BUG-20 (`/trust/` layout on phones) is fixed (wrapper class renamed to `trust-admin`, 44 px targets). **State of the project:** live = 01–40 (after 41: 01–41). Done: Phases 1–13, fix 39, Phase 14 money (40). **Open:** T-06 sandbox payments (owner); paste the new `payments` function only with T-06; fill the legal placeholders (`[COMPANY LEGAL NAME]`, `[CONTACT EMAIL]`, `[COUNTRY]`, `[REFUND TIMING…]`, `[CRYPTO REFUND DETAILS…]`, `[LIABILITY, GAME PUBLISHER RULES AND GOVERNING LAW…]`, `[RETENTION PERIODS…]`), read the three pages and press Show in Admin → Pages; unmerged `phase-14-batch-2` (its file `42_team_applications_and_roles.sql` must be renumbered to 42+ and its table restyle and phone fix are not live). **Next migration: 42.**

> **2026-12-19: Phase 14 money (`40_booster_share_and_money.sql`). LIVE (the owner ran 40; merged as `0908e0c`; the Pages deploy was green; live = 01–40). The new `payments` function is NOT pasted (waits for T-06).** Booster share default 60% of the amount paid (own share per booster: Members → Jobs; only orders first paid after 40); protection 4 days; PayPal partial refunds stay partial (BUG-18, needs the new `payments` function, paste only with T-06); dashboard "Confirm for buyers" (one Discord message). 39 is live. Read-only checks that went with 40: `supabase/read_only/40_*.sql`. Next migration: **41** (the unmerged `phase-14-batch-2` branch also has a file numbered 40: renumber it). The older lines below about open share/protection decisions are superseded.

> **Before switching PayPal to Live:** BUG-18 in `KNOWN_ISSUES.md` must be fixed first (a refund sent from PayPal’s own screen, even a partial one, marks the whole order refunded). Sandbox testing below is fine.

Goal: one PayPal **test** payment and one NOWPayments **test** payment on the live site, both ending as `paid` in the
`payments` table (T-06 acceptance). Stay in **Test (sandbox)** mode the whole time: no real money moves. Never switch to Live
without telling the agent. Never paste a key or secret into chat; the agent only needs the NAMES of secrets and what the
screens say. The Edge Function `payments` is already deployed on live (it answers "Bad request" to an empty call).

## 0. Before you start (5 minutes)
1. Site → `/trust/payments/` (sign in as owner). "Where clients come back after paying" must read
   `https://wickyanalytics.github.io/Gamer-shouse-Platform` (https, no `#`, no trailing slash needed). Fix and Save if not.
2. Supabase → **Edge Functions → Secrets**. Look for these five NAMES (don't open the values): `PAYPAL_CLIENT_ID`,
   `PAYPAL_SECRET`, `PAYPAL_WEBHOOK_ID`, `NOWPAYMENTS_API_KEY`, `NOWPAYMENTS_IPN_SECRET`. Missing ones are created in Part A / B.
3. Supabase → **Edge Functions → payments**: JWT verification must be **OFF** (PayPal and NOWPayments call it without a login).
   Copy the function URL (ends in `/functions/v1/payments`); you need it twice below.

## A. PayPal sandbox
1. developer.paypal.com → log in → **Apps & Credentials** → switch to **Sandbox** → open your app (or **Create App**).
   Copy **Client ID** and **Secret** (Show) into Supabase → Edge Functions → Secrets as `PAYPAL_CLIENT_ID` / `PAYPAL_SECRET`.
2. Same app → **Webhooks → Add Webhook**. Webhook URL: `<function URL>?hook=paypal`. Tick these events:
   Checkout order approved, Payment capture completed, Payment capture pending, Payment capture denied,
   Payment capture refunded, Payment capture reversed. Save, then copy the **Webhook ID** into the secret `PAYPAL_WEBHOOK_ID`.
3. developer.paypal.com → **Testing tools → Sandbox accounts**: use the **Personal** (buyer) account. Click ⋮ → View account to
   get its test e-mail and password. This is the account you pay with. (The Business account is the seller; it must belong to the same app.)
4. Site → `/trust/payments/`: tick **Offer PayPal**, Mode **Test (sandbox, no real money)**, **Save payment settings**.
5. In a private window, open the live site, add a cheap item to the cart and check out as a guest. At the end click
   **Pay with PayPal or card**. You should see "Test mode: no real money is taken." Log in with the sandbox **buyer** account and approve.
6. You land back on the order's track page. Wait up to a minute (the webhook is asynchronous).

**Expected:** the track page shows the order as paid; `/trust/payments/` → Payment attempts shows PayPal + `test` + **paid**;
the order's history has "Paid online (PayPal, TEST) $…"; the order moves from "waiting for payment" to open (and a booster who plays
that game gets a "New job" bell message).

## B. NOWPayments sandbox
1. Make a separate **sandbox** account at the NOWPayments sandbox site (their docs: "Sandbox"). Real and sandbox accounts are separate.
2. There: **Store settings → API keys → create** a key → Supabase secret `NOWPAYMENTS_API_KEY`. **Store settings → IPN →
   generate/copy the IPN secret** → Supabase secret `NOWPAYMENTS_IPN_SECRET`. (The callback address is sent with every invoice by the site;
   if their form asks for one, use `<function URL>?hook=crypto`.)
3. Site → `/trust/payments/`: tick **Offer crypto**, Mode **Test (sandbox)**, Save.
4. New private-window order → **Pay with crypto**. NOWPayments opens an invoice page; pick a coin and follow its sandbox instructions
   to simulate the payment (their sandbox docs explain the test coins). If you are not sure what a screen wants, tell the agent what it says.
5. Return to the track page and wait for the status to change: waiting → confirming → finished.

**Expected:** Payment attempts shows Crypto + `test` + **paid** (NOWPayments status `finished`); the order is paid as in Part A.

## C. Pay-first still works
On each paid test order: sign in as a booster → the job appears on `/jobs/` (unpaid orders never do) → Apply → (admin) Accept → **Start work** is allowed.

## D. If something fails (do not retry ten times)
| What you see | Likely cause | What to do |
|---|---|---|
| "PayPal keys are missing" / "PayPal sign-in failed" | wrong Client ID/Secret, or live keys in sandbox | recreate under **Sandbox** and update the secrets |
| Paid in PayPal, order stays unpaid | webhook not set, wrong Webhook ID, or JWT verification is ON | check Part 0 step 3 and A2; Supabase → Edge Functions → payments → **Logs** |
| "Signature check failed" in Logs | Webhook ID / IPN secret does not match the app | copy it again |
| "Crypto payments are not set up yet" | `NOWPAYMENTS_API_KEY` missing | Part B2 |
| Buttons missing on checkout | method off, or "where clients come back" empty | Part 0.1 and A4 / B3 |

Send the agent: which part failed, the exact on-screen message, the Payment attempts row (status), and the last few lines of the
function Logs (no keys). Then the agent records the result here and in `REMAINING_TASKS.md` (T-06).

## E. Also test (added 2026-12-28, after batches 4 and 5)
1. **Points on a PayPal test order.** Sign in as a client who has boosting points (an earlier order confirmed after 44), place a boosting
   order, open its track page, press **Use … points**. The price drops; the pay button shows the new price. Pay it with PayPal sandbox.
   Expected: `payments.amount` = the lowered price, the order is paid, and (after the work is done) the booster is still paid on the full price.
2. **Read-only check after every test:** run `supabase/read_only/t06_payments_check.sql` in the SQL Editor and send me the rows
   (no secrets are in them).
3. **Order of work for the new function:** do Part A first with the function that is already on live. Only when it is paid, paste
   `supabase/functions/payments/paste-in-dashboard.ts` (it has the partial-refund fix, BUG-18) as the `payments` function, keep Verify JWT OFF,
   then run the "Partial refund" test below. Never switch to Live mode as part of this test.

## Result (fill in)
- PayPal sandbox: ☐ paid ☐ failed: ____
- NOWPayments sandbox: not needed (no crypto)

## Partial refund (BUG-18, after 40 and pasting the new `payments` function)

1. Pay a test order with PayPal sandbox.
2. In PayPal sandbox refund PART of it: the order stays paid, the Refunds tab shows one done partial refund with that amount.
3. Refund the rest: the order becomes refunded.

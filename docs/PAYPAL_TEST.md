# PayPal test (T-06)

One PayPal **test** payment on the live site, from the button to a paid order, then a partial and a full refund. No real money moves.
PayPal only: there will be no crypto. Never paste a key or a secret into a chat; only names and what the screen says.

**Before anything: run `supabase/55_test_payments_admins_only.sql`.** Without it every visitor can pay with test money in test mode.

## 1. The payments function (Supabase)
1. **Edge Functions → payments → Code**: replace everything with `supabase/functions/payments/paste-in-dashboard.ts`, press **Deploy**.
2. In the function's settings, **Verify JWT** stays **OFF**. Copy the function URL (it ends in `/functions/v1/payments`).
3. **Edge Functions → Secrets**: these three names must exist: `PAYPAL_CLIENT_ID`, `PAYPAL_SECRET`, `PAYPAL_WEBHOOK_ID`.

## 2. PayPal (developer.paypal.com, switched to Sandbox)
1. **Apps & Credentials → Sandbox** → your app. Its Client ID and Secret go into the first two secrets.
2. In the same app, **Webhooks → Add webhook**. Address: the function URL followed by `?hook=paypal`. Events: Checkout order approved;
   Payment capture completed, pending, denied, refunded, reversed. The **Webhook ID** goes into the third secret.
3. **Testing tools → Sandbox accounts**: open the **Personal** account and note its test e-mail and password. You pay with it.

## 3. Switch it on (site, `/trust/payments/`)
Site address `https://wickyanalytics.github.io/Gamer-shouse-Platform` · **Offer PayPal** ticked · Mode **Test** · crypto not ticked · Save.

## 4. Pay
1. Stay signed in as the owner. Order something cheap, then press **Pay with PayPal or card**. It must say "Test mode".
2. Sign in to PayPal with the **Personal** test account and approve.
3. Expected: you come back to the order, it is paid within a minute, and `/trust/payments/` shows PayPal · test · paid.
4. In a private window (not signed in) the PayPal button must **not** be there.

## 5. Refund
1. In sandbox.paypal.com, signed in with the **Business** test account, refund a **part** of that payment.
   Expected: the order stays paid; the Refunds tab shows one finished partial refund.
2. Refund the rest. Expected: the order is refunded.

## 6. Check
Run `supabase/read_only/t06_payments_check.sql` in the SQL Editor (it changes nothing) and send the rows to the agent.
Then untick **Offer PayPal** until the owner decides to go live. Do not switch to Live as part of this test.

## If something fails
| What you see | Likely cause |
|---|---|
| "PayPal keys are missing" or "Something went wrong" when you press Pay | the first two secrets are missing, or from Live instead of Sandbox |
| Paid at PayPal, the order stays unpaid | open the order page again; then look at Edge Functions → payments → Logs |
| "Signature check failed" in the Logs | `PAYPAL_WEBHOOK_ID` is not the ID of this webhook |
| No PayPal button for the owner | not ticked, site address empty, or the sign-in code (2FA) was not entered |

## Result
- Payment: ☑ (owner, 2026-12-31) · Partial refund: ☐ · Full refund: ☐ · No button for visitors: ☐

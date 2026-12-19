# Launch check: test the whole journey on the live site

Browser only, about 45–60 minutes. Site: https://wickyanalytics.github.io/Gamer-shouse-Platform/

No money needs to move: today the site only offers payment by hand (PayPal and crypto are switched off).

## Read this first

- **Test payouts stay in the money ledger for good.** Ledger entries cannot be deleted. Use the cheapest service you
  have, and write `TEST` wherever there is a note or "Paid with" field.
- Test orders post to your real Discord. Tell your team.
- Don't delete anything. At the end you **Cancel** and **Archive** the test orders.
- If a step doesn't do what "You should see" says, **stop that step**, write down its number and the exact message, take a
  screenshot, and go on with the steps that don't depend on it.

## Three people, three browser windows

| Who | Window | Account |
|---|---|---|
| **You (admin)** | your normal browser | your owner account |
| **Test booster** | a second browser (e.g. Edge) | a second e-mail of yours |
| **Test customer** | a private window | a third e-mail of yours, or no account |

## Part A: set up the test booster

1. Booster window: create an account. **My orders → Become a booster**, pick one game, send.
   - You should see: "Your booster application is being reviewed."
2. Admin: **Members → Booster applications** → **Approve**.
3. Booster window, press Ctrl+F5: account menu → **My public profile**. Under **Games** type the same game, save.
4. Booster opens `/jobs/`.
   - You should see: the **Job board** (no "for approved boosters" message).

## Part B: order and payment (customer)

5. Signed out, private window: pick the cheapest service of that game, press **Add**, then **Review order**, fill in the details, **Continue to payment**, **Send order**.
   - You should see: the anti-spam check, then an order code such as `GH-1A2B3C4D`. Write it down: **Order 1**.
6. Press **Track this order**.
   - You should see: the order waiting for payment, with the "pay by hand on Discord" text.
7. On the same page write a chat message.
   - You should see: it appears; in Discord it shows as from **Client**.
8. Look at the order's post in Discord.
   - You should see: items and total; **no** name, Discord, e-mail or notes.
9. Booster: reload `/jobs/`.
   - You should see: Order 1 is **not** there (it is unpaid).
10. Admin: **Dashboard** → Order 1 → **Mark paid**.
    - You should see: the order is paid; in Discord the post updates.

## Part C: job, proof, completion

11. Booster: `/jobs/` → Order 1 → **Apply**.
    - You should see: "You applied". The card shows **no** customer name, contact or order code.
12. Admin: Dashboard → Order 1 (it shows as applied) → **Details** → **Accept** followed by the booster's name.
    - You should see: the booster's bell says "You got the job".
13. Booster: **My jobs** → **Start work**.
14. Booster: **Send proof**, attach any screenshot.
15. Admin: Order 1 → **Check proof** → tick **Checked**, confirm.
    - You should see: the order is Completed.

## Part D: confirmation and payout

16. Customer: open the track page with Order 1's code → **Confirm the job is done**.
17. Admin: Order 1 → **Pay booster** → tick **Payment sent**, attach any screenshot, amount = the order total,
    Paid with = `TEST`, then **Save payment**.
    - You should see: the payment recorded; the booster's bell says so.
18. Booster: `/jobs/` → **My earnings**.
    - You should see: "Earned" and "Paid out" lines for this job, balance 0.
19. Admin: `/trust/ledger/`.
    - You should see: the same two lines.

## Part E: refund and protection (second order)

20. Customer: place another cheap order (**Order 2**). Admin: **Mark paid**.
21. Admin: **Reviews & problem reports → Refunds** (`/trust/refunds/`): type Order 2's code and `TEST` as the reason →
    **Ask for a refund**, then **Mark refunded** with reference `TEST`.
    - You should see: the refund is done and Order 2 shows as refunded.
    - (You are only recording it. No money was taken, so send none.)

## Part F: other things that have never been checked

22. Guest order limit: in Supabase → SQL Editor run
    `select left(key, 3) as kind, count(*) from order_rate group by 1;`
    - You should see: a row starting `ip:` (from step 5).
23. Discord **Start** on a paid order with no booster (make **Order 3**, mark it paid, press Start in Discord).
    - You should see: a reply telling you to accept a booster on the website. Nothing changes.
24. Coupon: if you use discount codes, make a code with 1 use, place an order with it and don't pay, then **Cancel** that
    order.
    - You should see: the code can be used again.
25. Forgot password: sign out → sign in page → forgot password, with the test booster's e-mail.
    - You should see: an e-mail whose link opens `/reset/` on your site.
26. Chat bubble (bottom corner), signed out: **Messages**, send "hello".
    - You should see: the bot answers with numbered choices.
27. A phone: open the home page, a game page, and press **Add** on a service.
    - You should see: the **Review order** bar is fully visible and can be pressed.

## Part G: tidy up

28. Admin: Dashboard → **Cancel** unfinished test orders, then **Archive** all test orders.
29. Keep the test booster for later, or set them inactive in **Team hub → Boosters**.

## Results

| Step | OK? | What I saw instead |
|---|---|---|
| | | |

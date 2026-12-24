-- 41_legal_pages.sql: real wording for the Terms of Service, Refund Policy and Privacy Policy.
-- Needs 16 (pages are rows of public.items, kind 'page'). Safe to run twice.
--
-- What it does, per page (slug terms, refund, privacy):
--   * the page is missing        -> it is added, HIDDEN (visitors see nothing until you press Show)
--   * the page still has the short draft text that 16 added, and is still hidden -> the text is replaced by the new draft
--   * anything else (you edited it, or you already published it)               -> NOT TOUCHED
-- Nothing is deleted. The pages stay hidden drafts: fill in the [PLACEHOLDERS], read them, then press Show in
-- Admin -> Pages. The footer and the checkout link them only after you press Show.
do $$ begin
  if to_regclass('public.items') is null then raise exception 'Run 16_trust.sql first'; end if;
end $$;

-- Terms of Service
update public.items set data = jsonb_set(data, '{body}', to_jsonb($body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

These terms explain how orders work on this site. The site is run by [COMPANY LEGAL NAME], [COUNTRY]. Contact: [CONTACT EMAIL].

## 1. Paying for an order

- **You pay first.** After you send the order you pay, and the work starts only when your payment is confirmed.
- You can pay online with PayPal or with cryptocurrency, or by hand when we arrange it with you on Discord.
- The price is calculated by our system when you order. Discount codes are taken off the price before you pay.

## 2. How boosting works

- Boosters work **through this site only**. Never pay a booster directly and never agree to anything outside the order chat. We cannot protect orders that are arranged outside the site.
- For piloted orders you give a game login. It is stored encrypted, only the booster assigned to your order can see it while the job is in progress, and it is deleted automatically when the order is completed or cancelled.
- Do not log in to your game account while a booster is playing, unless the booster agrees.
- Never write a password in the notes field of an order.

## 3. Finishing an order

1. The booster sends proof of the finished work and our team checks it.
2. You confirm that the job is done. If you do nothing, the order **confirms itself 4 days after we checked the proof**, as long as no problem report is open.
3. The booster is paid only after that.

## 4. Problems and refunds

You can report a problem from your order page (Track order, then Report a problem) **within 14 days after the order is completed**. A person from our team reads it and decides with you. See the Refund Policy for the possible outcomes.

## 5. Marketplace (player-to-player offers)

These rules apply only to offers from sellers on the marketplace, when it is open. They are separate from boosting.

- You pay the site first. The site keeps a **10% commission**. The seller receives the rest.
- The seller is paid after you confirm the delivery, or **3 days** after delivery if you have not reported a problem.
- Problem reports and refunds work the same way as for boosting orders.

## 6. Your account and your data

You are responsible for your account details. What we keep about you is described in the Privacy Policy.

## 7. Other terms

[LIABILITY, GAME PUBLISHER RULES AND GOVERNING LAW: to be written together with a lawyer for [COUNTRY].]

We may change these terms. The date at the bottom of this page shows the last change.
$body$::text))
 where kind = 'page' and data->>'slug' = 'terms' and not visible
   and data->>'body' = replace($old$## Draft: please review before publishing

These terms explain how orders work on this site.

## Orders

Prices are confirmed by our system when you order. Work starts after the order is accepted and, where required, paid.

## Your account

For piloted orders you give us temporary access to your game account. Do not log in while a booster is playing unless the booster agrees.

## Refunds

See the Refund Policy.$old$, E'\r', '');
insert into public.items(team_id, kind, data, visible, sort_order)
select (select id from public.teams where is_host limit 1), 'page',
       jsonb_build_object('slug', 'terms', 'title', 'Terms of Service', 'body', $body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

These terms explain how orders work on this site. The site is run by [COMPANY LEGAL NAME], [COUNTRY]. Contact: [CONTACT EMAIL].

## 1. Paying for an order

- **You pay first.** After you send the order you pay, and the work starts only when your payment is confirmed.
- You can pay online with PayPal or with cryptocurrency, or by hand when we arrange it with you on Discord.
- The price is calculated by our system when you order. Discount codes are taken off the price before you pay.

## 2. How boosting works

- Boosters work **through this site only**. Never pay a booster directly and never agree to anything outside the order chat. We cannot protect orders that are arranged outside the site.
- For piloted orders you give a game login. It is stored encrypted, only the booster assigned to your order can see it while the job is in progress, and it is deleted automatically when the order is completed or cancelled.
- Do not log in to your game account while a booster is playing, unless the booster agrees.
- Never write a password in the notes field of an order.

## 3. Finishing an order

1. The booster sends proof of the finished work and our team checks it.
2. You confirm that the job is done. If you do nothing, the order **confirms itself 4 days after we checked the proof**, as long as no problem report is open.
3. The booster is paid only after that.

## 4. Problems and refunds

You can report a problem from your order page (Track order, then Report a problem) **within 14 days after the order is completed**. A person from our team reads it and decides with you. See the Refund Policy for the possible outcomes.

## 5. Marketplace (player-to-player offers)

These rules apply only to offers from sellers on the marketplace, when it is open. They are separate from boosting.

- You pay the site first. The site keeps a **10% commission**. The seller receives the rest.
- The seller is paid after you confirm the delivery, or **3 days** after delivery if you have not reported a problem.
- Problem reports and refunds work the same way as for boosting orders.

## 6. Your account and your data

You are responsible for your account details. What we keep about you is described in the Privacy Policy.

## 7. Other terms

[LIABILITY, GAME PUBLISHER RULES AND GOVERNING LAW: to be written together with a lawyer for [COUNTRY].]

We may change these terms. The date at the bottom of this page shows the last change.
$body$::text, 'footer', true), false, 2
 where exists (select 1 from public.teams where is_host)
   and not exists (select 1 from public.items i where i.kind = 'page' and i.data->>'slug' = 'terms');

-- Refund Policy
update public.items set data = jsonb_set(data, '{body}', to_jsonb($body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

This policy explains when you can get your money back. Questions: [CONTACT EMAIL].

## When you can ask for a refund

- **Before work starts:** ask us in the order chat and we cancel the order.
- **After work started:** open the order page (Track order) and press **Report a problem** within **14 days after the order is completed**. Choose what went wrong and describe it.

## How we decide

A person from our team reads your report and decides. The outcome can be:

- a **full refund**,
- a **partial refund** (the part that was not delivered, or another amount we agree on),
- a **redo** of the work,
- or an explanation, if the work was done as ordered.

Nothing is refunded automatically. While a refund is waiting, the booster is not paid for that order.

## How the money is sent back

- **PayPal payments** are refunded to the same PayPal account.
- **Cryptocurrency and by-hand payments** are sent back by hand, in a way we agree with you in the order chat. [CRYPTO REFUND DETAILS: fees and exchange rate, to be confirmed by the owner.]
- We send the refund within [REFUND TIMING, for example 5 working days] after it is decided. Your bank or PayPal may need more time to show it.
- A full refund marks the order as refunded. A partial refund keeps the order and shows the refunded amount on it.

## Marketplace offers

Refunds for marketplace purchases follow the same steps. The marketplace commission is described in the Terms of Service, section 5.
$body$::text))
 where kind = 'page' and data->>'slug' = 'refund' and not visible
   and data->>'body' = replace($old$## Draft: please review before publishing

- Before work starts: full refund.
- Work started but not finished: refund of the part not delivered.
- Finished work: no refund, unless the result is not what was ordered.

Report a problem from your order page within the time shown there.$old$, E'\r', '');
insert into public.items(team_id, kind, data, visible, sort_order)
select (select id from public.teams where is_host limit 1), 'page',
       jsonb_build_object('slug', 'refund', 'title', 'Refund Policy', 'body', $body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

This policy explains when you can get your money back. Questions: [CONTACT EMAIL].

## When you can ask for a refund

- **Before work starts:** ask us in the order chat and we cancel the order.
- **After work started:** open the order page (Track order) and press **Report a problem** within **14 days after the order is completed**. Choose what went wrong and describe it.

## How we decide

A person from our team reads your report and decides. The outcome can be:

- a **full refund**,
- a **partial refund** (the part that was not delivered, or another amount we agree on),
- a **redo** of the work,
- or an explanation, if the work was done as ordered.

Nothing is refunded automatically. While a refund is waiting, the booster is not paid for that order.

## How the money is sent back

- **PayPal payments** are refunded to the same PayPal account.
- **Cryptocurrency and by-hand payments** are sent back by hand, in a way we agree with you in the order chat. [CRYPTO REFUND DETAILS: fees and exchange rate, to be confirmed by the owner.]
- We send the refund within [REFUND TIMING, for example 5 working days] after it is decided. Your bank or PayPal may need more time to show it.
- A full refund marks the order as refunded. A partial refund keeps the order and shows the refunded amount on it.

## Marketplace offers

Refunds for marketplace purchases follow the same steps. The marketplace commission is described in the Terms of Service, section 5.
$body$::text, 'footer', true), false, 3
 where exists (select 1 from public.teams where is_host)
   and not exists (select 1 from public.items i where i.kind = 'page' and i.data->>'slug' = 'refund');

-- Privacy Policy
update public.items set data = jsonb_set(data, '{body}', to_jsonb($body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

This page explains what personal data this site keeps. The data controller is [COMPANY LEGAL NAME], [COUNTRY]. Contact: [CONTACT EMAIL].

## What we keep

- **Your account:** your e-mail address, your name or display name, and your sign-in details. Passwords are handled by our sign-in provider and are never visible to us.
- **Your orders:** what you bought, the price, your Discord name, the game character details you type, your messages in the order chat and your payment status.
- **Payments:** PayPal or the crypto payment service handle your payment details. We keep only the status, the amount and the reference of the payment.
- **Your game login (piloted orders only):** stored encrypted. Only the booster assigned to your order can see it while the job is in progress. It is **deleted automatically** when the order is completed or cancelled.
- **Support chats** and problem reports you send us.

## Who sees it

Our staff see what they need to run your order. The booster assigned to your order sees the details needed for the job (for example your Discord name and character details) and your game login while they work. We do not sell your data.

## Cookies

See the Cookie Policy.

## Your rights

You can ask us to show, correct or delete your data. Write to [CONTACT EMAIL] from the e-mail address of your account. We delete what we are not required to keep, for example records of payments and refunds that we must keep for accounting. [RETENTION PERIODS: to be filled in by the owner.]
$body$::text))
 where kind = 'page' and data->>'slug' = 'privacy' and not visible
   and data->>'body' = replace($old$## Draft: please review before publishing

We keep your name, e-mail, Discord name and order details to deliver your order and answer you. Piloted logins are encrypted and deleted when the order ends. Chats can be deleted on request. We do not sell your data.$old$, E'\r', '');
insert into public.items(team_id, kind, data, visible, sort_order)
select (select id from public.teams where is_host limit 1), 'page',
       jsonb_build_object('slug', 'privacy', 'title', 'Privacy Policy', 'body', $body$**DRAFT: the owner must review this page before it is published. It is not legal advice.**

This page explains what personal data this site keeps. The data controller is [COMPANY LEGAL NAME], [COUNTRY]. Contact: [CONTACT EMAIL].

## What we keep

- **Your account:** your e-mail address, your name or display name, and your sign-in details. Passwords are handled by our sign-in provider and are never visible to us.
- **Your orders:** what you bought, the price, your Discord name, the game character details you type, your messages in the order chat and your payment status.
- **Payments:** PayPal or the crypto payment service handle your payment details. We keep only the status, the amount and the reference of the payment.
- **Your game login (piloted orders only):** stored encrypted. Only the booster assigned to your order can see it while the job is in progress. It is **deleted automatically** when the order is completed or cancelled.
- **Support chats** and problem reports you send us.

## Who sees it

Our staff see what they need to run your order. The booster assigned to your order sees the details needed for the job (for example your Discord name and character details) and your game login while they work. We do not sell your data.

## Cookies

See the Cookie Policy.

## Your rights

You can ask us to show, correct or delete your data. Write to [CONTACT EMAIL] from the e-mail address of your account. We delete what we are not required to keep, for example records of payments and refunds that we must keep for accounting. [RETENTION PERIODS: to be filled in by the owner.]
$body$::text, 'footer', true), false, 4
 where exists (select 1 from public.teams where is_host)
   and not exists (select 1 from public.items i where i.kind = 'page' and i.data->>'slug' = 'privacy');

select 'legal pages ready: ' || count(*) || ' of 3 exist (hidden until you press Show)' as result
  from public.items where kind = 'page' and data->>'slug' in ('terms', 'refund', 'privacy');

# Identity check (ID + selfie) and Legendary first access

File `supabase/52_identity_check_first_access.sql`. Owner's decisions of 2026-12-31.

## Who must verify

| Person | Rule |
|---|---|
| Was a booster, seller or admin when 52 first ran | Exempt. A Members admin can press **Ask to verify** later |
| New booster | Before the first job and before a custom link |
| New seller | Before an offer goes live (paused offers can be prepared) |
| Client | Never |

The owner can switch the whole check off in Members → Verification.

## How it works

1. The new booster or seller gets a message in the bell and a notice on `/jobs/` or `/sell/`, and opens `/me/verify/`.
2. They send: full name, country, kind of document, a photo of the front (and back), a selfie with the document, and tick "18 or older".
3. The owner and admins with the Members (users) permission get a bell message (without the name) and open Members → Verification (`/roles/?tab=verify`).
4. **Open photos** (written to the audit log), then **Approve** or **Refuse** with a reason. Nobody decides about themselves.
5. The photos are deleted at once. We keep the name, country, kind of document, result, who decided and when.

Photos that were left behind (closed tab, lost connection, never sent) are deleted the next time somebody opens Members → Verification.

## Where the rule is checked

- `orders_identity_guard`: a trigger on every change of an order's booster, so also Assign, Accept and custom links.
- `job_apply_problem`, `custom_offer_create`, `seller_save_listing`, `market_listing_live`.
- A running job stays with its booster, and finished work is still paid.
- Private bucket `id-checks`: a person can only add files to their own folder and can't read them back.

## Legendary first access

A new paid job shows to Legendary boosters first, for `job_settings.first_access_minutes` (10; Members → Jobs; 0 = off), counted from
the payment. The others don't see the job and get the bell message when the time is over (a message dated in the future; it is removed
when the job is taken first). If no Legendary booster plays the game, is verified and has room, the job opens for everybody at once.
A job that comes back later (release) is open for everybody. An admin can assign anybody at any time.

## Text for the Privacy Policy

Add this to the page before the first person verifies (Pages → Privacy Policy):

> **Identity check (boosters and sellers only):** a photo of an identity document and a selfie, to check who works and sells here. Only
> the owner and the admins who check members can open them, and they are deleted after the decision. We keep your name, country, the
> kind of document and the result for as long as you have an account.

# Seller ranks and the withdrawal fee

File `supabase/53_seller_ranks.sql`. Owner's decisions of 2026-12-19.

| Rank | Completed sales in 60 days from | Commission | Withdrawal fee |
|---|---|---|---|
| Bronze | $0 | 8.99% | 2% + $1 |
| Silver | $1,000 | 7.99% | 2% + $1 |
| Gold | $3,000 | 6.99% | 2% + $1 |
| Ruby | $6,000 | 5.99% | 1.5% + $1 |
| Diamond | $15,000 | 4.99% | 1.5% + $1 |

- The rank is worked out each time it is needed (`seller_rank_of`), so it moves up and down by itself. Nothing is stored on the seller.
- Only completed sales count, at what the buyer paid minus recorded refunds.
- The commission is fixed when a buyer orders (`market_buy` writes it on the sale). A seller's own commission (Manage) wins over the rank.
- The withdrawal fee is taken from each payout, by the rank on that day. `seller_payouts` keeps `gross`, `fee`, `rank` and `amount` (what the
  seller got). Payouts from before 53 have no `gross` and a fee of 0.
- `market_pay_seller` gets the amount the admin saw. If it changed meanwhile, nothing is recorded. `market_record_payout` is the older name
  with the same fee and no such check; the website does not use it any more.
- The numbers: Members → Marketplace → Commission & protection (Settings permission, written to the audit log).
  `market_settings.commission_percent` (the old flat 10%) is not used any more.
- Partial refund (54, `54_market_partial_refunds.sql`): when it is recorded as sent, by hand or by PayPal, commission and seller share are
  worked out again from what is left ($100 sale, $40 back = a $60 sale). `gross` stays, `refunded` in `seller_orders` shows the rest. If the
  seller was already paid, recording by hand is refused; a PayPal report is kept and the admins get a bell message. Marketplace refunds are
  not written in `ledger_entries` any more. Boosters keep their full earning after a partial refund, as before.

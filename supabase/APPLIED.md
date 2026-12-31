# SQL files on the live database

Updated 2026-12-19. "Reported" means the owner said he ran it and it cannot be checked from outside.
Add a line when a file is run.

| Files | On live | How we know |
|---|---|---|
| 01–17 | yes | the site uses them; 01–17 were the live set before the rebuild |
| 18–26 | yes | earlier handoff notes |
| 27 | yes (2026-12-18) | checked from outside |
| 28 | yes (2026-12-18), later undone by 35 | reported |
| 29–34 | yes | owner ran them; checked from outside where possible |
| 35 | yes (2026-12-19) | reported |
| 36 | yes (2026-12-19) | checked from outside |
| 37 | **no** (2026-12-19): not needed any more, 39 contains it. Do not run it after 39 | read-only check: the Discord Start rule was missing |
| 38 | yes (2026-12-19) | read-only check |
| 39 | yes (owner, 2026-12-19) | check the result line "refund fix and confirm-for-buyer ready" |
| 40 | yes (owner, 2026-12-19; probe: new functions exist) | result line "money rules ready: booster share 60%, protection 4 days" |
| 41 | yes (owner, 2026-12-24) | result line "legal pages ready: 3 of 3 exist (hidden until you press Show)" |
| 42 | yes (owner, 2026-12-27; probe: new functions exist) | result line from the file; team applications + Make booster/seller buttons |
| 43 | yes (owner, 2026-12-27; probe: new functions exist) | result line "ranks and custom links ready: Legendary 65%, custom links 70% to the booster" |
| 44 | yes (owner, 2026-12-28; probe: my_client_status exists) | result line "client points ready: 5 ranks, 1000 points = $1.00 boosting / $0.50 market" |
| 45 | yes (owner, 2026-12-28; probe: the three new functions exist after a schema reload) | result line "points at checkout ready: boosting only, up to 50% of an order, the house pays" |
| 46 | yes (owner, 2026-12-31; probe: the new functions exist) | result line "roles phase 1 ready: money needs its permission, nobody decides on their own job, boosters can't buy" |
| 47 | yes, 2026-12-31 (checked: its new functions answer on live) | roles phase 2. Website was merged first (4e3d152). Result line "roles phase 2 ready: guest orders have a private key, boosters see only their job, Discord shows J-references". Then the read-only list `read_only/47_open_guest_orders.sql` |
| 48, 49 | yes (owner, 2026-12-31; 48 checked from outside, 49 reported) | roles phases 4 and 5 |
| 50 | yes (owner, 2026-12-31; checked from outside) | result line "50 ready: one Discord post per paid order, Elite and Legendary take jobs at once" |
| 51 | yes (owner, 2026-12-31; checked from outside) | Result line "51 ready: jobs start by themselves, pause with a reason, proof links, payment list" |
| 52 | 2026-12-31 | run by the owner; the new functions were checked from outside. Result line "52 ready: identity check for new boosters and sellers (… people exempt), Legendary first for 10 minutes" |
| 53 | yes (owner, 2026-12-31; checked from outside) | Result line "53 ready: seller ranks bronze 8.99%, silver 7.99%, gold 6.99%, ruby 5.99%, diamond 4.99%" |
| 54 | yes (owner, 2026-12-31; the trigger count query gave 1) | Result line "54 ready: a partial refund of a marketplace sale lowers the seller's share (0 older refunded sales left as they were)" |
| 55 | yes (owner, 2026-12-31; checked from outside) | Result line starts with "55 ready: test payments only for the owner and Payments admins" |

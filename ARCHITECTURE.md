# Architecture and roadmap

**Stack**: static site (GitHub Pages) → Supabase (Postgres + Auth + Storage). No server to maintain.

**Multi-team by design**: every catalog row, order and member belongs to a `team`. Roles live in `team_members` and are enforced by Postgres row-level security, not by the website. The site shows one team (`teamSlug` in `config.js`).
To add another team today: create its owner login, then run `select public.bootstrap_team('slug','Name','PFX','owner@email','Owner');` and deploy another copy of the site with that `teamSlug`.
**Marketplace v2 (built):** one website, many teams. The main team (`is_host`) owns the website and the catalog; other teams are public profiles clients can choose. Orders carry `category`, `requested_team` (client's choice) and `fulfil_team` (who does it). Only the `route_order()` function can change them (take / pass / accept / decline), each change is logged and posted to Discord. The platform owner is defined by e-mail in `platform_admins` and counts as owner of every team.

Still on the roadmap: teams posting their own price lists (today the catalog is the owner's), team ratings, customer accounts and saved order history, online payments (Stripe) with a payout split per team, email notifications, reviews tied to completed orders.

**Security model**
- Customers can only call `create_order` and `track_order`. They cannot read or write tables directly.
- `create_order` takes service ids and quantities and reads titles and prices from the catalog, so prices can't be tampered with.
- Order rows are immutable apart from status, payment, assignment, notes and archive. Boosters cannot change payment, cancel or archive (enforced by a database trigger).
- The Discord webhook is in `team_secrets`, which has no API access. Messages are sent from inside the database (`pg_net`) with mentions disabled, so customer text can't ping @everyone.
- Every status/payment/assignment change is written to `order_events` (history shown in order details).
- The public key in `config.js` is safe to publish; it can only do what the policies allow.

**Known limits**: payments are manual (customer pays through the channel you agree on; staff press *Mark paid*). The tracking code is the only secret for a customer's order page. There is a basic flood limit (30 orders/minute per team), no CAPTCHA. Free Supabase projects pause after a week without traffic.

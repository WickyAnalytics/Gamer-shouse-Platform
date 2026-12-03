# Gamer's House · game boosting platform

A storefront + order desk for boosting teams. Static website (GitHub Pages) + Supabase (database, login, storage).

```
deploy/        ← THE ONLY THING YOU UPLOAD TO GITHUB: index.html (whole site in one file) + .nojekyll
supabase/      01_schema.sql (run once)   03_marketplace.sql (run once, after 01)   02_first_team.sql (optional)
docs/          SETUP.md · OPERATIONS.md (how the team works orders) · ARCHITECTURE.md (security + multi-team roadmap)
source/        readable source code + build script (only needed if you change the code)
```

Start with **docs/SETUP.md**.

What it does
- Games, categories and services: add, rename, reorder, hide or delete from the live site. Paste a whole price list from Excel.
- Cart and orders. Prices are checked by the database, so customers can't change them.
- Every order gets a code (GH-3F9A27C1), starts as **Pending**, and goes Pending → In progress → Completed. Payment (Unpaid / Paid / Refunded) is tracked separately.
- New orders and every change are posted to your Discord channel through a private webhook.
- Customers track their order on the site. Staff get a dashboard with filters, an archive and CSV export.
- Roles per team: owner, admin, booster. Built so many teams can share one platform later.

**v2 (marketplace)**: teams with their own page, logo, Discord channel and members; clients choose a team (or none); the owner takes or passes each order; Discord says who requested what, under which category, from which game, from which team. Icons for the website, games, categories, services and teams are all editable. See *docs/SETUP.md → Upgrading*.

# Gamer's House: setup and upgrade (v3)

## If you already ran 01, 02 and 03 (upgrade, 5 minutes)
1. Supabase → **SQL Editor → New query**, paste all of `supabase/04_accounts.sql`, **Run**. It says *Accounts & workflow ready*.
2. Supabase → **Authentication → Sign In / Providers → Email**: switch **Allow new users to sign up ON** (clients need it).
   Optional: switch **Confirm email** OFF if you want clients to be signed in right after they register.
3. GitHub → replace `index.html` with `deploy/index.html` from this zip (keep `.nojekyll`). Wait one minute, then press Ctrl+F5.

## Fresh install
Run in this order in the SQL Editor: `01_schema.sql`, `02_first_team.sql`, `03_marketplace.sql`, `04_accounts.sql`. Then do the upgrade steps 2 and 3 above.
Before 02, create the owner user: Authentication → Users → Add user (`Mostafa_Hussien350@yahoo.com`, tick Auto-confirm).

## The three roles
| Role | How you become one | What you can do |
|---|---|---|
| **Admin** | The platform owner e-mail (set in 03/04) or an owner/admin member of a team | Edit everything on the site (Site & icons, games, categories, services, teams), route orders, cancel, archive, Discord settings, add members |
| **Team** (booster) | An admin adds you in **Discord & members** (by the e-mail you signed up with) | Accept/decline requested orders, start work, mark completed, **mark payment**, see the team's orders |
| **Client** | Anyone who presses **Sign in → Create account** | Order (pre-filled), **My orders**, **confirm the job is done**, track by code. Ordering without an account still works |

Boosters who register on the site choose "A booster or team"; they see a notice until an admin adds them to a team.

## The order life cycle
1. Client sends the order → **Pending** (Discord message if enabled).
2. Team accepts (or the owner takes / passes it) → **In progress** → **Completed**.
3. The client presses **Confirm the job is done** (My orders or the tracking page). The team sees *Client confirmed*.
4. The team presses **Mark paid** whenever the money arrives (before or after the work).
5. An admin archives it. Everything stays in the Archive with its history.

## Discord is optional
Nothing is sent until a team pastes a webhook (**Discord & members**). No webhook = the site works exactly the same and the Orders page is your inbox.

## Where do I edit things?
Sign in as admin: the bar at the bottom shows **Site & icons** (logo, website icon, texts, colours), **+ Game**, **Teams** and **Discord & members**. Every game, category, service, team, review and FAQ has its own ✎ edit button with an icon/image upload.
If you are signed in with the owner e-mail and do not see the bar, run `03_marketplace.sql` and `04_accounts.sql` again, sign out and in.

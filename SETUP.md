# Setup guide (about 30 minutes, all free)

## ⚡ Already set up and just upgrading? (marketplace update)
1. Supabase → **SQL Editor → New query** → paste all of `supabase/03_marketplace.sql` → **Run**. It ends with "Marketplace ready".
   This is the fix for **"I'm signed in with the owner email but I can't edit"**: it makes `Mostafa_Hussien350@yahoo.com` the platform owner (by e-mail, on every team) and creates/repairs the main team. The e-mail must exist under Authentication → Users (create it there, tick Auto Confirm, if not).
2. Replace `index.html` in your GitHub repo with the new `deploy/index.html`. Wait 1-2 minutes, press Ctrl+F5.
3. Footer → **Staff** → sign in. A purple bar appears at the bottom: **Orders · Site & icons · + Game · Teams · Discord & members**. If instead it says "this account has no access yet", step 1 was not run or the e-mail differs.
4. **Discord & members** → paste your webhook (main team channel). For each extra team: **Teams → Discord & members** and paste that team's own webhook.

(Fresh install? Follow steps 1-6 below, then run `03_marketplace.sql` as the last SQL step.)

---

You already have a GitHub repo and a Supabase project. This replaces the old files and adds orders + Discord.

## 1. Create the owner login
Supabase → **Authentication → Users → Add user → Create new user**. Use the email you will log in with, choose a password, tick **Auto Confirm User**.
(Authentication → Sign In / Providers → Email: switch **off** "Allow new users to sign up".)

## 2. Create the database
1. Supabase → **SQL Editor → New query**. Open `supabase/01_schema.sql`, copy everything, paste, **Run**. It should end with "Success".
   *If your project already has the old tables (`items`, `requests` from the first version), run this first, once, to clear them. The old catalog is re-imported in step 5:*
   `drop table if exists public.requests cascade; drop table if exists public.items cascade;`
2. New query. Open `supabase/02_first_team.sql`, **replace `CHANGE_ME@example.com` with the owner email from step 1**, paste, **Run**. You should see "Team gamers-house is ready."
3. Check **Database → Extensions** that **pg_net** is enabled (the script tries to enable it). It sends the Discord messages.

## 3. Publish the site
1. Open your GitHub repo (`Gamershouse`). **Delete everything in it** (open each old file/folder → … → Delete).
2. **Add file → Upload files**. Upload the two files from the `deploy` folder: `index.html` and `.nojekyll`. (If `.nojekyll` is hidden on your computer, skip it; the site works without it.) **Commit changes**.
3. Settings → Pages → Branch `main` / root. Wait 1–2 minutes, then press Ctrl+F5 on your site.

## 4. Connect Discord
1. In your Discord server: channel (for example `#orders`) → **Edit channel → Integrations → Webhooks → New Webhook → Copy Webhook URL**.
2. On your site: footer → **Staff** → sign in. In the bottom bar click **Discord & members**.
3. Paste the webhook URL → **Save webhook** → **Send test message**. The message must appear in the channel.
4. In the same dialog, fill **Website address** (your GitHub Pages address). Discord messages then link to your dashboard.
The webhook URL is stored privately in the database. It is never in the website code and can't be read from the browser.

## 5. Load the Aion 2 catalog
After signing in, the bar says "Your catalog is empty" → **Import starter content** (once). Games, categories and prices are now editable.

## 6. Add your team
Create each booster's login in Supabase (step 1), then **Team & Discord → Add member** with their email and role:
- **Booster**: sees orders, starts work, marks completed.
- **Admin**: also edits the catalog, confirms payments, cancels and archives orders, manages members.
- **Owner**: everything.

## Troubleshooting
| Problem | Fix |
|---|---|
| Blank page, only "Skip to content" | `index.html` isn't alone at the top of the repo, or the file is incomplete. Re-upload `deploy/index.html`. |
| "Team not found" message | Step 2.2 wasn't run, or its slug differs from `teamSlug` in `source/assets/js/config.js`. |
| Signed in but no Orders / editing | Run `supabase/03_marketplace.sql` (makes the owner e-mail the platform owner). For other people: the owner adds them under Teams → Discord & members. |
| "Permission" error when saving | Boosters can't edit the catalog or payments. Use an admin account. |
| Discord test message doesn't arrive | Webhook URL wrong or deleted, or pg_net is off (step 2.3). |
| Orders say "not connected" | The site couldn't read the database. Open the Supabase project and restore it if paused (free projects pause after a week of no use). |

# Setup and go-live guide (browser only, no command line)

You do everything below in a web browser. Nothing here changes your database or your Edge Functions: SQL files 01–17 and
`supabase/functions/*` are the same as the live site.

## A. Put the new site on GitHub

1. Open your repository on github.com (the one that serves https://wickyanalytics.github.io/Gamer-shouse-Platform/).
2. Click **Add file → Upload files** and drag the whole content of the new project zip (after unzipping it on your computer)
   into the page. The folder `.github/workflows` must be included. If your browser hides folders that start with a dot, use
   **Add file → Create new file**, type `.github/workflows/deploy.yml` as the name and paste the content of that file.
3. Scroll down and click **Commit changes**.
4. Keep a copy of the old files first (download the old repository as a zip: **Code → Download ZIP**). Do not delete `legacy/`
   from the new project until step F says the new site works.

## B. Tell GitHub to publish from Actions

1. Repository → **Settings** → **Pages** (left menu).
2. Under **Build and deployment → Source** choose **GitHub Actions**.

## C. Add the three public settings

1. Repository → **Settings** → **Secrets and variables** → **Actions** → tab **Variables** → **New repository variable**.
2. Add these three (name exactly as written):
   - `NEXT_PUBLIC_SUPABASE_URL` = `https://lheplpdetvmlyhgcxkaq.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY` = your **anon public** key (Supabase → Project Settings → API → `anon` `public`)
   - `NEXT_PUBLIC_TURNSTILE_SITE_KEY` = your Cloudflare Turnstile **site key** (the public one; leave empty if you do not use it)
3. Never put the service role key, the PayPal secret or any secret here. The build stops if it finds one.

## D. Run it

1. Repository → **Actions** → **Deploy to GitHub Pages** → **Run workflow** (or just commit something to `main`).
2. Wait for the green tick (about 3–4 minutes). A red cross means a check failed: open it and send me the red lines.
3. The address is shown at the end of the run, and is still https://wickyanalytics.github.io/Gamer-shouse-Platform/.

## E. What you must check in other websites

Your addresses did not change, so most things keep working. Old links such as `.../#/track/GH-ABC123` still work: the new site
forwards them to `/track/?code=GH-ABC123`. Please check these once:

**Supabase** (supabase.com → your project)
- Authentication → URL Configuration: **Site URL** = `https://wickyanalytics.github.io/Gamer-shouse-Platform/`
- Same page, **Redirect URLs**: add `https://wickyanalytics.github.io/Gamer-shouse-Platform/**`
- Authentication → Attack Protection: leave CAPTCHA as it is now (only turn it on if the Admin page tells you to).
- Nothing to run in the SQL Editor. Do not re-run old SQL files.

**PayPal** (developer.paypal.com → your app)
- Return and cancel addresses are built from "Your site address" in the site: open the site → `/trust/payments/` and make sure it says
  `https://wickyanalytics.github.io/Gamer-shouse-Platform` (no `#`). The webhook address (the Supabase `payments` function) does not change.

**NOWPayments** (nowpayments.io → Store settings)
- Success / cancel URLs come from the same "Your site address". The IPN callback address (Supabase function) does not change.

**Discord**
- Webhooks and the bot keep working. Links inside Discord messages that point to `#/dashboard` or `#/track/...` are forwarded by the new site.
- If you use the Discord bot, nothing to change in the Discord developer portal.

**Cloudflare Turnstile**
- Domain list must contain `wickyanalytics.github.io`.

## F. Check that the new site works, then tell me

Open the live site and try: home page, a game page, add to cart, checkout page, sign in, `/dashboard/`, `/hub/`, `/roles/`,
`/support/`, `/trust/reviews/`, the chat bubble. Then tell me "it works" and I will remove the `legacy/` folder.
If something is wrong, do not delete anything: the old site files are still in your downloaded zip.

## Known differences from the old site

See `docs/MIGRATION_NOTES.md` (section "Known differences").

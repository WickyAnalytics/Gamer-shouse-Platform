# Setup and maintenance guide (browser only)

Updated 2026-12-19. The site is live at https://wickyanalytics.github.io/Gamer-shouse-Platform/. It is a static site on
GitHub Pages; all data and rules are in Supabase.

## 1. How the site gets published

Every change to the `main` branch starts **Actions → Deploy to GitHub Pages**. It checks the types, the code style, the
unit tests and every SQL file (on a temporary in-memory database, never on Supabase), then builds the site.

- Green tick: the new site is online (a few minutes).
- Red cross: nothing changed online. The old site stays. Open the run and send the red lines to whoever maintains it.
- "could not read the shop from Supabase": the database could not be reached during the build. Press **Re-run all jobs**.
  The build stops on purpose so that sample services are never published as yours.

New services or games you add on the website show up at once. Their pre-built pages refresh at the next publish
(**Actions → Deploy to GitHub Pages → Run workflow**).

## 2. Public settings in GitHub

**Settings → Secrets and variables → Actions → Variables**:

- `NEXT_PUBLIC_SUPABASE_URL`: Supabase → Project Settings → API → Project URL
- `NEXT_PUBLIC_SUPABASE_ANON_KEY`: the **anon public** key on the same page
- `NEXT_PUBLIC_TURNSTILE_SITE_KEY`: the Cloudflare Turnstile **site** key (may be empty)

Never put the service role key, a PayPal secret or any other secret here.

## 3. Database (SQL) files

The files are in `supabase/`, numbered in order. `supabase/APPLIED.md` records which ones the live database has.
To run a new one: Supabase → **SQL Editor → New query**, paste the whole file, make sure no text is highlighted, click
**Run**, and check the message in the last line of the result. Red text means it did not run: copy it.
Do not run old files again unless you are told to: a later file may have changed what they create.

For a brand-new project, run `01` to the highest number in order. `02_first_team.sql` is not needed.

## 4. Edge Functions

`captcha`, `payments`, `discord` and `support`. To update one: Supabase → **Edge Functions** → the function → paste
`supabase/functions/<name>/paste-in-dashboard.ts` → deploy, with **Verify JWT OFF**. Their secrets are set under
**Edge Functions → Secrets** and never go into GitHub or a chat.

- `payments`: `PAYPAL_CLIENT_ID`, `PAYPAL_SECRET`, `PAYPAL_WEBHOOK_ID`, `NOWPAYMENTS_API_KEY`, `NOWPAYMENTS_IPN_SECRET`
- `discord`: `DISCORD_BOT_TOKEN`, `DISCORD_PUBLIC_KEY`, `SYNC_SECRET`
- `captcha`: `TURNSTILE_SECRET` (optional)
- `support`: `ANTHROPIC_API_KEY`

## 5. Other websites

- **Supabase** → Authentication → URL Configuration: Site URL `https://wickyanalytics.github.io/Gamer-shouse-Platform/`,
  Redirect URLs include `https://wickyanalytics.github.io/Gamer-shouse-Platform/**`.
- **PayPal / NOWPayments**: return addresses come from the site address shown on the site's `/trust/payments/` page.
  Sandbox test before real use: `docs/HANDOFF/T06_SANDBOX_CHECKLIST.md`.
- **Cloudflare Turnstile**: the domain list includes `wickyanalytics.github.io`.

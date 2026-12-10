# Claude Code: start here

> **Business rule (never break it):**
> **The platform owns the catalog, pricing, customer relationships, orders, payments, and financial operations. Boosters only execute assigned platform orders. Boosters cannot create services, listings, or prices.**

This is the Gamers House managed boosting and coaching marketplace (Next.js static export on GitHub Pages + Supabase).
The handoff was written on 2026-12-11 from an actual inspection of the GitHub repo `wickyanalytics/Gamer-shouse-Platform`
at commit `d2f9d51`.

## Read these, in this order

1. `docs/HANDOFF/CLAUDE_HANDOFF.md`: the product, business rules, stack, status and how to run everything.
2. `docs/HANDOFF/IMPLEMENTATION_STATUS.md`: feature-by-feature matrix with evidence.
3. `docs/HANDOFF/REMAINING_TASKS.md`: the ordered roadmap. This is your backlog.
4. `docs/HANDOFF/DATABASE_STATUS.md`: tables, policies, migrations, and safe next migrations.
5. `docs/HANDOFF/ARCHITECTURE_STATUS.md`: how the frontend, Supabase, auth, storage and realtime fit together.
6. `docs/HANDOFF/KNOWN_ISSUES.md`: bugs, security concerns and debt.

## Rules for every change

1. **Inspect the actual repository before changing anything.** Open the files you will touch. Do not trust this handoff
   over the code: if they disagree, the code wins, and you fix the handoff.
2. **Continue with the highest-priority unfinished task** in `REMAINING_TASKS.md` (lowest ID whose dependencies are done).
   Start with `T-00` (confirm what is live), because two built fixes (migrations 19 and 20) are not in the repo yet.
3. **Preserve all existing functionality.** Do not recreate features that already exist. Reuse the existing components,
   RPC wrappers (`src/lib/supabase/rpc/*`) and SQL functions.
4. **Never reset the database or delete existing work.** No `drop table`, `drop column`, `truncate`, renames, or data
   deletes without explicit written approval from the owner (george).
5. **Use safe, additive, idempotent migrations.** New file `supabase/NN_name.sql` with the next free number
   (`21_` if 19 and 20 are merged, see T-00). Use `create ... if not exists`, `create or replace`, `drop policy if exists`
   + `create policy`. Each new migration must survive running twice (`supabase/tests/run.sh` re-runs 08+).
6. **Keep the architecture.** Supabase stays (Postgres, Auth, Storage, Realtime, Edge Functions). Do not add Express,
   NestJS or another backend. The site is a **static export**: there are no Next.js API routes or Server Actions.
   Trusted logic goes into Postgres RPCs (`security definer`, `set search_path`) or Supabase Edge Functions.
7. **Never put secrets in the frontend.** Only `NEXT_PUBLIC_*` values may reach the browser; `scripts/check-build.mjs`
   fails the build if it finds a secret.
8. **Test before you hand over**: `npm run typecheck`, `npm run lint`, `npm test` (with `GH_TEST_DB`),
   `npm run test:sql`, `npm run build`, and the Playwright suite for the areas you touched.
9. **Update the handoff after each phase**: `IMPLEMENTATION_STATUS.md`, `REMAINING_TASKS.md`, `KNOWN_ISSUES.md`,
   `DATABASE_STATUS.md`, and the snapshot at the top of `CLAUDE_HANDOFF.md`. The handoff is a living record.

## How the owner works

- george is a beginner with GitHub and Supabase. He deploys by uploading files in the GitHub web UI and pastes SQL into the
  Supabase SQL Editor. Give plain, browser-only, step-by-step instructions, and say which files to upload to which folder.
- Never ask him to paste secrets (keys, passwords, tokens) into a chat. Secrets go into Supabase or GitHub settings directly.
- Ask before any destructive or irreversible step (production data, deleting files, live payments).

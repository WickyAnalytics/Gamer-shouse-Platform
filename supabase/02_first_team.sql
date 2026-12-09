-- NOTE: 03_marketplace.sql now does all of this for you. Run 02 only if you want, it is harmless.
-- ════════════════════════════════════════════════════════════════════
--  Create your team and its owner (run ONCE, after 01_schema.sql).
--  BEFORE running: Supabase → Authentication → Users → Add user → Create new user
--  with the owner's email + password, and tick "Auto Confirm User".
--  Then replace the email and name below (keep the quotes) and click Run.
-- ════════════════════════════════════════════════════════════════════
select public.bootstrap_team(
  'gamers-house',            -- team slug (must match teamSlug in assets/js/config.js)
  'Gamer''s House',          -- team name
  'GH',                      -- order code prefix: orders look like GH-3F9A27C1
  'Mostafa_Hussien350@yahoo.com',   -- OWNER EMAIL
  'Mostafa'                   -- owner display name
);

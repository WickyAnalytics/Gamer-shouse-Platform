-- 41_legal_pages.sql: draft Terms, Refund and Privacy pages. Hidden; an edited or published page is never overwritten.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create or replace function pg_temp.body(s text) returns text language sql as $$ select data->>'body' from public.items where kind = 'page' and data->>'slug' = s $$;
create or replace function pg_temp.vis(s text) returns boolean language sql as $$ select visible from public.items where kind = 'page' and data->>'slug' = s $$;
create or replace function pg_temp.ok(c boolean, w text) returns void language plpgsql as $$ begin if c is not true then raise exception 'check failed: %', w; end if; end $$;

-- after the migrations: all three exist, are hidden drafts, with the new wording and the placeholders
select pg_temp.ok((select count(*) from public.items where kind = 'page' and data->>'slug' in ('terms', 'refund', 'privacy')) = 3, 'three pages');
select pg_temp.ok(not pg_temp.vis('terms') and not pg_temp.vis('refund') and not pg_temp.vis('privacy'), 'hidden');
select pg_temp.ok(pg_temp.body('terms') like '%DRAFT%' and pg_temp.body('terms') like '%confirms itself 4 days%' and pg_temp.body('terms') like '%14 days%'
  and pg_temp.body('terms') like '%10% commission%' and pg_temp.body('terms') like '%[COMPANY LEGAL NAME]%', 'terms text');
select pg_temp.ok(pg_temp.body('refund') like '%full refund%' and pg_temp.body('refund') like '%partial refund%' and pg_temp.body('refund') like '%[REFUND TIMING%', 'refund text');
select pg_temp.ok(pg_temp.body('privacy') like '%deleted automatically%' and pg_temp.body('privacy') like '%[CONTACT EMAIL]%', 'privacy text');

-- an edited page is not touched when the file runs again; a published one neither
update public.items set data = jsonb_set(data, '{body}', '"my own words"') where kind = 'page' and data->>'slug' = 'terms';
update public.items set visible = true where kind = 'page' and data->>'slug' = 'privacy';
\ir ../41_legal_pages.sql
select pg_temp.ok(pg_temp.body('terms') = 'my own words', 'edited page kept');
select pg_temp.ok(pg_temp.vis('privacy') and pg_temp.body('privacy') like '%DRAFT%', 'published page kept as it was');

-- the short text that 16 added is replaced; a deleted page comes back (hidden)
delete from public.items where kind = 'page' and data->>'slug' = 'refund';
\ir ../41_legal_pages.sql
select pg_temp.ok(pg_temp.body('refund') like '%full refund%' and not pg_temp.vis('refund'), 'deleted page comes back hidden');
select pg_temp.ok((select count(*) from public.items where kind = 'page' and data->>'slug' = 'refund') = 1, 'no duplicate');
rollback;

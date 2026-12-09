-- Catalog import, private competitor prices, range options and bulk save (11_catalog.sql).
-- Local test database only (see run.sh). Each check raises on failure.
\set ON_ERROR_STOP 1
begin;  -- everything below is rolled back at the end, so the other test files start clean
create schema if not exists tc; grant usage on schema tc to anon, authenticated, service_role;
create or replace function tc.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tc.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tc.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tc.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tc.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tc to anon, authenticated, service_role;
create table tc.box (k text primary key, v jsonb); grant all on tc.box to anon, authenticated, service_role;

-- 0. 12_catalog_data.sql ran twice (run.sh): everything is there once, hidden, with no competitor data in public rows
select tc.ok((select count(*) from public.items where kind = 'game') = 58, '58 games, no duplicates after two runs');
select tc.ok((select count(*) from public.items where kind = 'service') = 109, '109 services, no duplicates after two runs');
select tc.ok(not exists (select 1 from public.items where kind in ('game', 'category', 'service') and visible), 'imported catalog is hidden');
select tc.ok((select count(ref_price) from public.item_private) = 29, '29 competitor prices kept private');
select tc.ok((select count(*) from public.items where kind = 'game' and data->>'group' = 'World of Warcraft') = 7, 'WoW versions grouped');
select tc.ok(not exists (select 1 from public.items where data::text ~* 'blazing'), 'no competitor name in public rows');
-- start the rest from an empty catalog (all of this file is rolled back at the end)
delete from public.items where kind in ('game', 'category', 'service');

insert into auth.users(id, email) values (tc.u('d1'), 'cat-admin@x.test'), (tc.u('d2'), 'orders-admin@x.test'), (tc.u('d3'), 'client@x.test');
insert into public.platform_roles(user_id, role, perms) values (tc.u('d1'), 'admin', array['catalog']), (tc.u('d2'), 'admin', array['orders']);
-- an existing AION 2 setup (the live store): the game, one category and one priced service
insert into public.items(team_id, kind, data, visible) select id, 'game', '{"slug":"aion-2","name":"Aion 2","status":"Live"}', true from public.teams where slug = 'gamers-house';
insert into public.items(team_id, kind, data, visible) select id, 'category', '{"game":"aion-2","name":"Dungeons"}', true from public.teams where slug = 'gamers-house';
insert into public.items(team_id, kind, data, visible) select id, 'service', '{"game":"aion-2","category":"Dungeons","title":"Transcendence","price":"40","includes":["Mine"]}', true from public.teams where slug = 'gamers-house';

insert into tc.box values ('cat', $j${
  "games": [{"slug":"aion-2","name":"AION 2","badge":"HOT","run_types":["Full Clear","High Speed Run"]},
            {"slug":"wow-midnight","name":"WoW: Midnight","group":"World of Warcraft","badge":"NEW"},
            {"slug":"BAD SLUG","name":"x"}],
  "categories": [{"game":"aion-2","name":"dungeons","description":"Group content"}, {"game":"aion-2","name":"Kinah"}, {"game":"wow-midnight","name":"Raids"}],
  "services": [
    {"game":"aion-2","category":"DUNGEONS","title":"transcendence","summary":"Our words","includes":["Theirs"],"ref_price":55,"ref_note":"competitor note"},
    {"game":"aion-2","category":"Kinah","title":"Buy Kinah","summary":"Gold","ref_price":0.5},
    {"game":"aion-2","category":"Kinah","title":"Buy Kinah","summary":"duplicate in the file"},
    {"game":"wow-midnight","category":"Raids","title":"Heroic raid","options":["Levels: range 1-10 @ 2"],"tags":["Full Clear"]}
  ]}$j$);

-- 1. who may import: catalog permission or the SQL editor; not the public, not other admins
select tc.as_anon();
select tc.expect_error($q$select public.import_catalog((select v from tc.box where k = 'cat'), true)$q$, 'permission denied');
reset role; select tc.as_user(tc.u('d3'));
select tc.expect_error($q$select public.import_catalog((select v from tc.box where k = 'cat'), true)$q$, 'Catalog permission');
reset role; select tc.as_user(tc.u('d2'));
select tc.expect_error($q$select public.import_catalog((select v from tc.box where k = 'cat'), true)$q$, 'Catalog permission');
select tc.expect_error($q$select public.save_catalog_rows('[]')$q$, 'Catalog permission');
reset role;

-- 2. dry run changes nothing and reports
select tc.as_user(tc.u('d1'));
insert into tc.box values ('dry', public.import_catalog((select v from tc.box where k = 'cat'), true));
reset role;
select tc.ok((select count(*) from public.items where data->>'game' = 'wow-midnight' or data->>'slug' = 'wow-midnight') = 0, 'dry run adds nothing');
select tc.ok((select v->'games'->'added' from tc.box where k = 'dry') = '["WoW: Midnight"]', 'dry run lists the new game');
select tc.ok((select v->'invalid' from tc.box where k = 'dry') = '["game BAD SLUG"]', 'invalid game reported');

-- 3. real import: new rows hidden, existing rows win, only empty fields filled, prices untouched
select tc.as_user(tc.u('d1'));
insert into tc.box values ('rep', public.import_catalog((select v from tc.box where k = 'cat'), false));
reset role;
select tc.ok((select v->'services'->'added' from tc.box where k = 'rep') = '["aion-2 › Kinah › Buy Kinah", "wow-midnight › Raids › Heroic raid"]', 'services added (duplicate in the file once)');
select tc.ok((select v->'services'->'merged' from tc.box where k = 'rep') = '["aion-2 › DUNGEONS › transcendence"]', 'existing service merged, case ignored');
select tc.ok((select v->'categories'->'merged' from tc.box where k = 'rep') = '["aion-2 › dungeons"]', 'existing category merged');
select tc.ok((select v->'games'->'merged'->>0 from tc.box where k = 'rep') like 'AION 2 (%badge%', 'game merged with badge filled');
select tc.ok((select (v->>'competitor_prices')::int from tc.box where k = 'rep') = 2, 'two competitor prices');
select tc.ok((select data->>'name' from public.items where kind = 'game' and data->>'slug' = 'aion-2') = 'Aion 2', 'existing game name wins');
select tc.ok((select data->>'status' from public.items where kind = 'game' and data->>'slug' = 'aion-2') = 'Live', 'existing status wins');
select tc.ok((select data->'run_types' from public.items where kind = 'game' and data->>'slug' = 'aion-2') = '["Full Clear", "High Speed Run"]', 'run types filled');
select tc.ok((select data->>'price' = '40' and data->'includes' = '["Mine"]' and data->>'summary' = 'Our words' and data->>'title' = 'Transcendence'
              from public.items where kind = 'service' and data->>'title' ilike 'transcendence'), 'existing service keeps price, list and title; empty summary filled');
select tc.ok((select count(*) from public.items where kind = 'service' and data->>'title' ilike 'transcendence') = 1, 'no duplicate service');
select tc.ok((select bool_and(not visible) from public.items where data->>'game' = 'wow-midnight' or data->>'slug' = 'wow-midnight' or data->>'name' = 'Kinah'), 'new rows are hidden');
select tc.ok((select data->>'status' from public.items where kind = 'game' and data->>'slug' = 'wow-midnight') = 'Coming soon', 'new game is Coming soon');
select tc.ok(not exists (select 1 from public.items where data ? 'ref_price' or data ? 'ref_note'), 'competitor data never in public items');
select tc.ok((select ref_price from public.item_private p join public.items i on i.id = p.item_id where i.data->>'title' = 'Buy Kinah') = 0.5, 'competitor price stored privately');
select tc.ok(exists (select 1 from public.audit_log where action = 'catalog.import'), 'import audited');

-- 4. running the import again adds nothing
select tc.as_user(tc.u('d1'));
insert into tc.box values ('again', public.import_catalog((select v from tc.box where k = 'cat'), false));
reset role;
select tc.ok((select v->'services'->'added' = '[]' and v->'games'->'added' = '[]' and v->'categories'->'added' = '[]' from tc.box where k = 'again'), 'second import adds nothing');

-- 5. private table: catalog admins only
select tc.as_anon();
select tc.expect_error($q$select * from public.item_private$q$, 'permission denied');
reset role; select tc.as_user(tc.u('d3'));
select tc.ok((select count(*) from public.item_private) = 0, 'client sees no competitor prices');
reset role; select tc.as_user(tc.u('d2'));
select tc.ok((select count(*) from public.item_private) = 0, 'orders admin sees no competitor prices');
reset role; select tc.as_user(tc.u('d1'));
select tc.ok((select count(*) from public.item_private) = 2, 'catalog admin sees competitor prices');
reset role;

-- 6. bulk save: only allowed keys, catalog rows only, competitor price updated
select tc.as_user(tc.u('d1'));
select tc.ok(public.save_catalog_rows(jsonb_build_array(
  jsonb_build_object('id', (select id from public.items where data->>'title' = 'Buy Kinah'), 'data', '{"price":"12","eta":"1 h","team_id":"x","options":["hack"]}'::jsonb, 'visible', true, 'ref_price', 14),
  jsonb_build_object('id', (select id from public.items where kind = 'site' limit 1), 'data', '{"brand":"pwned"}'::jsonb))) = 1, 'one catalog row saved, site row ignored');
select tc.expect_error($q$select public.save_catalog_rows(jsonb_build_array(jsonb_build_object('id', (select id from public.items where data->>'title' = 'Buy Kinah'), 'data', '{"title":"  "}'::jsonb)))$q$, 'needs a title');
reset role;
select tc.ok((select data->>'price' = '12' and data->>'eta' = '1 h' and not data ? 'options' and visible from public.items where data->>'title' = 'Buy Kinah'), 'bulk save changed only allowed keys');
select tc.ok((select ref_price from public.item_private p join public.items i on i.id = p.item_id where i.data->>'title' = 'Buy Kinah') = 14, 'bulk save updates competitor price');

-- 7. range options in the database
select tc.ok(public.opt_price(10, '["Levels: range 1-60 step 1 @ 2"]', '["1-11"]') = 30, 'range price');
select tc.ok(public.opt_price(10, '["Levels: range 1-60 step 1 @ 2"]', '[]') = 12, 'default range = one step');
select tc.ok(public.opt_price(0, '["Rating: range 0-2400 step 100 @ 10 | 1800-2100 @ 20 | 2100-2400 @ 35"]', '["1500-2400"]') = 195, 'brackets');
select tc.ok(public.opt_labels('["Mode: Piloted | Selfplay", "Levels: range 1-45"]', '["Selfplay", "5-20"]') = 'Mode: Selfplay · Levels: 5 → 20', 'range labels');
select tc.expect_error($q$select public.opt_price(10, '["Levels: range 1-60 @ 2"]', '["20-10"]')$q$, 'no longer available');
select tc.expect_error($q$select public.opt_price(10, '["Levels: range 0-2400 step 100 @ 2"]', '["50-150"]')$q$, 'no longer available');
select tc.expect_error($q$select public.opt_price(10, '["Levels: range 1-60 @ 2"]', '["1-99999999999"]')$q$, 'no longer available');

-- 8. an order with a range option is charged by the database
insert into public.items(team_id, kind, data, visible) select id, 'service', '{"game":"aion-2","category":"Dungeons","title":"Levels","price":"5","options":["Levels: range 1-45 @ 1"]}', true from public.teams where slug = 'gamers-house';
select tc.as_user(tc.u('d3'));
insert into tc.box values ('ord', to_jsonb(public.create_order('gamers-house', null, 'Client', 'c#1', null,
  jsonb_build_array(jsonb_build_object('id', (select id from public.items where data->>'title' = 'Levels'), 'qty', 2, 'opts', '["1-11"]'::jsonb)), null, 'after')));
reset role;
select tc.ok((select total from public.orders where code = (select v #>> '{}' from tc.box where k = 'ord')) = 30, 'order total uses the range price (2 × (5 + 10))');
rollback;

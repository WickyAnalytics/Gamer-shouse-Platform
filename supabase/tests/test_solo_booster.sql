-- Phase 1 regression test (MVP_CORE_FLOW_PLAN.md section 2.2): a booster who owns a legacy `solo` team can no longer do harm.
-- Step A proved (on 01-22) that the owner of a solo team could mark orders paid, start them without payment, write items,
-- discount codes and run prices, and sell through the host shop at $0.10. Migrations 23-25 close all of that. This file keeps
-- the legacy situation alive as a fixture (a solo team built BY HAND, because approval no longer creates one) and asserts that
-- every old hole is refused. `ok` = it works and changes at least one row, `ok0` = no error but no row changed,
-- anything else = a regex the error message must match. The last section ("must keep working") is about platform staff.
-- Local test database only (see run.sh). Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists sb; grant usage on schema sb to anon, authenticated, service_role;
create table sb.box (k text primary key, v text); grant all on sb.box to anon, authenticated, service_role;
create or replace function sb.v(k text) returns text language sql stable as $$ select v from sb.box where box.k = $1 $$;
create or replace function sb.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function sb.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function sb.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function sb.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
-- run q as the current role and compare with want (see the top of the file)
create or replace function sb.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare n bigint; msg text;
begin
  begin execute q; get diagnostics n = row_count;
  exception when others then
    msg := sqlerrm;
    if want in ('ok', 'ok0') then raise exception 'EXPECTED success but got an error [%]: %', lbl, msg; end if;
    if msg ~* want then return; end if;
    raise exception 'EXPECTED error /%/ but got [%]: %', want, lbl, msg;
  end;
  if want = 'ok' and n < 1 then raise exception 'EXPECTED a changed row but nothing changed [%]', lbl; end if;
  if want = 'ok0' and n <> 0 then raise exception 'EXPECTED no row to change but % did [%]', n, lbl; end if;
  if want not in ('ok', 'ok0') then raise exception 'EXPECTED error /%/ but it worked [%]', want, lbl; end if;
end $$;
grant execute on all functions in schema sb to anon, authenticated, service_role;


-- ── people ──
-- 0a = platform owner (made by run.sh), 1 = legacy solo owner (fixture), 2 = plain booster on the host team, 3 = client,
-- 4 = admin with Catalog + Content, 5 = admin with Discounts only, a56 = a new applicant (approved after Phase 1)
insert into auth.users(id, email, email_confirmed_at) values
  (sb.u('a51'), 'solo@x.test', now()), (sb.u('a52'), 'plain@x.test', now()), (sb.u('a53'), 'client@x.test', now()),
  (sb.u('a54'), 'catalogadmin@x.test', now()), (sb.u('a55'), 'discountadmin@x.test', now()), (sb.u('a56'), 'newbooster@x.test', now());
insert into sb.box values ('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values ((select id from public.teams where is_host), sb.u('a52'), 'booster', 'Plain Booster');
select sb.as_user(sb.u('0a'));
select public.set_platform_role(sb.u('a54'), 'admin', array['catalog', 'content'], null);
select public.set_platform_role(sb.u('a55'), 'admin', array['discounts'], null);
reset role;

-- ═══ approval no longer makes solo teams ═══
select sb.as_user(sb.u('a56')); select public.apply_as_booster(array['WoW'], null, null, 's#6', 'solo', null, null); reset role;
select sb.as_user(sb.u('0a'));
select public.review_booster_application((select id from public.booster_applications where user_id = sb.u('a56')), 'approve');
reset role;
select sb.ok(not exists (select 1 from public.teams where type = 'solo'), 'approval creates NO solo team');
select sb.ok((select role from public.team_members where user_id = sb.u('a56') and team_id = sb.v('host')::uuid) = 'booster', 'approval puts the person in the host team as a plain booster');
select sb.ok(not exists (select 1 from public.team_members m where m.user_id = sb.u('a56') and m.role in ('owner', 'admin')), 'the new booster is not an owner or admin of anything');

-- ═══ the LEGACY fixture: a solo team built by hand, as the database owner (live has none; this proves the old data is harmless) ═══
select set_config('request.jwt.claims', '', false);
insert into public.teams(slug, name, code_prefix, games, listed, type) values ('legacy-solo', 'Legacy Solo', 'ORD', array['WoW'], false, 'solo');
insert into sb.box select 'solo', id::text from public.teams where slug = 'legacy-solo';
insert into sb.box values ('solo_slug', 'legacy-solo');
insert into public.team_members(team_id, user_id, role, display_name) values (sb.v('solo')::uuid, sb.u('a51'), 'owner', 'Solo');
-- old data the solo owner could have written before Phase 1: a cheap service, a 90% code and a $1 run
insert into public.items(team_id, kind, data, visible) values (sb.v('solo')::uuid, 'service', '{"title":"Solo Cheap","price":"1","category":"x"}', true);
insert into sb.box select 'item', id::text from public.items where data->>'title' = 'Solo Cheap';
insert into public.discount_codes(team_id, code, percent) values (sb.v('solo')::uuid, 'SOLO90', 90);
insert into public.runs(team_id, game, title, price, seats_total) values (sb.v('solo')::uuid, 'wow', 'Solo Raid', 1, 5);
insert into sb.box select 'run', id::text from public.runs where title = 'Solo Raid';

-- a client orders on the host team; the owner passes the order to the solo team (as the old data could have been)
select sb.as_user(sb.u('a53'));
insert into sb.box values ('o1', public.create_order('gamers-house', null, 'Client', 'cl#1', 'client@x.test', '[]'::jsonb, 'order one please', 'upfront'));
reset role;
insert into sb.box select 'id1', id::text from public.orders where code = sb.v('o1');
select sb.as_user(sb.u('0a')); select public.route_order(sb.v('id1')::uuid, 'pass', sb.v('solo')::uuid); reset role;
select sb.ok((select fulfil_team = sb.v('solo')::uuid and payment_status = 'unpaid' and status = 'pending' from public.orders where id = sb.v('id1')::uuid), 'order is routed to the solo team, unpaid and pending');

-- ═══ (a) and (c): the legacy solo owner is still a team admin (that is data we did not touch), but it no longer buys anything ═══
select sb.as_user(sb.u('a51'));
select sb.ok(public.is_team_admin(sb.v('solo')::uuid), '(a) legacy: is_team_admin(solo team) is still true (we did not change live memberships)');
select sb.ok(not public.has_perm('orders') and not public.has_perm('payments') and not public.has_perm('catalog') and not public.has_perm('discounts'), '(a) the solo owner has no platform permission');
reset role;

-- ═══ (b): direct changes to the routed order are now refused ═══
select sb.as_user(sb.u('a51'));
select sb.expect('(b) mark paid directly', format($q$update public.orders set payment_status = 'paid' where id = %L$q$, sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) assign self directly', format($q$update public.orders set assigned_to = %L, assigned_name = 'x' where id = %L$q$, sb.u('a51'), sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) start directly', format($q$update public.orders set status = 'in_progress' where id = %L$q$, sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) admin_mark_paid needs the Payments permission', format($q$select public.admin_mark_paid(%L, 'trust me')$q$, sb.v('id1')), 'Payments permission');
select sb.expect('(b) admin_assign needs the Orders permission', format($q$select public.admin_assign(%L, %L, 'self')$q$, sb.v('id1'), sb.u('a51')), 'Orders permission');
select sb.expect('(b) complete is blocked', format($q$update public.orders set status = 'completed' where id = %L$q$, sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) archive is blocked', format($q$update public.orders set archived = true where id = %L$q$, sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) admin_archive is blocked', format($q$select public.admin_archive(%L, 'x')$q$, sb.v('id1')), 'Orders permission');
select sb.expect('(b) cancel is blocked', format($q$update public.orders set status = 'cancelled' where id = %L$q$, sb.v('id1')), 'ok0');   -- 48: the row is not readable for them, 0 rows
select sb.expect('(b) delete order changes nothing', format($q$delete from public.orders where id = %L$q$, sb.v('id1')), 'ok0');
reset role;
select sb.ok((select payment_status = 'unpaid' and status = 'pending' and assigned_to is null from public.orders where id = sb.v('id1')::uuid), '(b) the order did not change: still unpaid, pending and unassigned');

-- ═══ (d): catalog rows for the solo team id are refused ═══
select sb.as_user(sb.u('a51'));
select sb.expect('(d) solo cannot write a service', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"Solo Cheap 2","price":"1","category":"x"}', true)$q$, sb.v('solo')), 'row-level security');
select sb.expect('(d) solo cannot change its service price', format($q$update public.items set data = '{"title":"Solo Cheap","price":"0.01"}' where id = %L$q$, sb.v('item')), 'ok0');
select sb.expect('(d) solo cannot write a discount code', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'SOLO91', 91)$q$, sb.v('solo')), 'row-level security');
select sb.expect('(d) solo cannot schedule a run with a price', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Solo Raid 2","price":"1","seats_total":"5","visible":true}')$q$, sb.v('solo')), 'Catalog permission');
select sb.expect('(d) cannot write items on the HOST team', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"Hijack","price":"1"}', true)$q$, sb.v('host')), 'row-level security');
select sb.expect('(d) cannot write discounts on the HOST team', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'HOST90', 90)$q$, sb.v('host')), 'row-level security');
select sb.expect('(d) cannot schedule runs on the HOST team', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Host Raid","price":"1","seats_total":"5"}')$q$, sb.v('host')), 'Only admins and the team leader');
reset role;

-- ═══ (e): the $0.10 order and the $1 run booking must both FAIL ═══
select sb.as_anon();
select sb.ok(not exists (select 1 from public.runs where id = sb.v('run')::uuid), '(e) the public does not see a solo team''s run (the storefront lists runs of every team)');
select sb.expect('(e) the solo discount code is not valid on the solo slug', format($q$select public.check_discount(%L, 'SOLO90', null)$q$, sb.v('solo_slug')), 'not valid');
reset role;
select sb.as_user(sb.u('a53'));
select sb.expect('(e) the $0.10 order (solo slug + 90% code) is refused', format($q$select public.create_order(%L, null, 'Buyer', 'by#1', null, '[{"id":"%s","qty":1}]'::jsonb, 'x', 'upfront', null, 'SOLO90')$q$, sb.v('solo_slug'), sb.v('item')), 'main Gamers House shop');
select sb.expect('(e) any order through the solo slug is refused', format($q$select public.create_order(%L, null, 'Buyer', 'by#1', null, '[{"id":"%s","qty":1}]'::jsonb, 'x', 'upfront')$q$, sb.v('solo_slug'), sb.v('item')), 'main Gamers House shop');
select sb.expect('(e) the host slug refuses a solo item', format($q$select public.create_order('gamers-house', null, 'Buyer', 'by#1', null, '[{"id":"%s","qty":1}]'::jsonb, 'x', 'upfront')$q$, sb.v('item')), 'no longer available');
select sb.expect('(e) the host shop refuses to book a SOLO run ($1)', format($q$select public.create_order('gamers-house', null, 'Buyer', 'by#1', null, '[{"run":"%s","qty":2}]'::jsonb, 'x', 'upfront')$q$, sb.v('run')), 'no longer available');
reset role;
select sb.ok(not exists (select 1 from public.orders where customer_name = 'Buyer'), '(e) no order was created by any of the attempts');
select sb.ok(not exists (select 1 from public.run_bookings where run_id = sb.v('run')::uuid), '(e) no booking exists for the solo run');

select sb.as_user(sb.u('a51'));
select sb.ok(exists (select 1 from public.runs where id = sb.v('run')::uuid), '(e) the solo team''s own staff still see its run');
reset role;

-- ═══ a plain booster (member of the host team) can do none of this ═══
select sb.as_user(sb.u('a52'));
select sb.ok(not public.order_is_lead(sb.v('host')::uuid, sb.v('host')::uuid), 'plain booster is not a lead');
select sb.expect('plain: no item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"P","price":"1"}', true)$q$, sb.v('host')), 'row-level security');
select sb.expect('plain: no discount', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'PLAIN10', 10)$q$, sb.v('host')), 'row-level security');
select sb.expect('plain: no run', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"P Raid","price":"1","seats_total":"5"}')$q$, sb.v('host')), 'Only admins and the team leader');
reset role;

-- ═══ MUST KEEP WORKING after Phase 1: platform staff use platform permissions, not team-admin rights ═══
select sb.as_user(sb.u('a54'));
select sb.expect('catalog admin writes an item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"CatAdmin","price":"2"}', true)$q$, sb.v('host')), 'ok');
select sb.expect('catalog admin schedules a run with a price', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Cat Raid","price":"3","seats_total":"5"}')$q$, sb.v('host')), 'ok');
select sb.expect('catalog admin has no Discounts permission', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'CAT10', 10)$q$, sb.v('host')), 'row-level security');
reset role;
select sb.as_user(sb.u('a55'));
select sb.expect('discount admin writes a code', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'DISC10', 10)$q$, sb.v('host')), 'ok');
select sb.expect('discount admin cannot write items', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"D","price":"2"}', true)$q$, sb.v('host')), 'row-level security');
reset role;
select sb.as_user(sb.u('0a'));
select sb.expect('owner writes an item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"OwnerItem","price":"2"}', true)$q$, sb.v('host')), 'ok');
select sb.expect('owner writes a code', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'OWN10', 10)$q$, sb.v('host')), 'ok');
select sb.expect('owner can NOT hard-delete an order from the app (SEC-1)', format($q$delete from public.orders where id = %L$q$, sb.v('id1')), 'ok0');
reset role;
select sb.ok(exists (select 1 from public.orders where id = sb.v('id1')::uuid), 'the order still exists after the owner tried to delete it');
rollback;
select 'solo booster regression test: all old holes closed' as result;

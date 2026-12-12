-- Phase 1, step A (MVP_CORE_FLOW_PLAN.md section 2.2): what can a booster approved in "solo" mode really do?
-- review_booster_application makes such a booster the OWNER of a new `solo` team. This file records, with fixtures,
-- how that behaves. Every line says what must happen ("want"): `ok` = it works and changes at least one row,
-- `ok0` = no error but no row changed, anything else = a regex the error message must match.
--
-- Written against 01-22 BEFORE Phase 1, so the "want" values below describe TODAY, including the dangerous behaviour
-- (marked DANGER). Each Phase 1 migration flips the lines it fixes (look for PHASE1-FLIP) and this file becomes the
-- regression test. The "must keep working" section never changes: platform staff keep their powers.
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
-- 0a = platform owner (made by run.sh), 1 = solo booster, 2 = plain booster on the host team, 3 = client,
-- 4 = admin with Catalog + Content, 5 = admin with Discounts only
insert into auth.users(id, email, email_confirmed_at) values
  (sb.u('1'), 'solo@x.test', now()), (sb.u('2'), 'plain@x.test', now()), (sb.u('3'), 'client@x.test', now()),
  (sb.u('4'), 'catalogadmin@x.test', now()), (sb.u('5'), 'discountadmin@x.test', now());
insert into sb.box values ('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values ((select id from public.teams where is_host), sb.u('2'), 'booster', 'Plain Booster');
select sb.as_user(sb.u('0a'));
select public.set_platform_role(sb.u('4'), 'admin', array['catalog', 'content'], null);
select public.set_platform_role(sb.u('5'), 'admin', array['discounts'], null);
reset role;

-- the solo booster applies; the owner approves
select sb.as_user(sb.u('1')); select public.apply_as_booster(array['WoW'], null, null, 's#1', 'solo', null, null); reset role;
select sb.as_user(sb.u('0a'));
select public.review_booster_application((select id from public.booster_applications where user_id = sb.u('1')), 'approve');
reset role;
insert into sb.box select 'solo', t.id::text from public.teams t join public.team_members m on m.team_id = t.id where m.user_id = sb.u('1') and t.type = 'solo';
insert into sb.box select 'solo_slug', slug from public.teams where id = sb.v('solo')::uuid;
-- PHASE1-FLIP (24): new approvals no longer create a solo team; this fixture then builds the solo team by hand to test the old data
select sb.ok((select role from public.team_members where user_id = sb.u('1') and team_id = sb.v('solo')::uuid) = 'owner', 'DANGER today: a solo booster is OWNER of their solo team');

-- a client orders on the host team; the owner passes the order to the solo booster's team
select sb.as_user(sb.u('3'));
insert into sb.box values ('o1', public.create_order('gamers-house', null, 'Client', 'cl#1', 'client@x.test', '[]'::jsonb, 'order one please', 'upfront'));
reset role;
insert into sb.box select 'id1', id::text from public.orders where code = sb.v('o1');
select sb.as_user(sb.u('0a')); select public.route_order(sb.v('id1')::uuid, 'pass', sb.v('solo')::uuid); reset role;
select sb.ok((select fulfil_team = sb.v('solo')::uuid and payment_status = 'unpaid' and status = 'pending' from public.orders where id = sb.v('id1')::uuid), 'order is routed to the solo team, unpaid and pending');

-- ═══ (a) and (c): is the solo booster treated as a team leader? ═══
select sb.as_user(sb.u('1'));
select sb.ok(public.is_team_admin(sb.v('solo')::uuid), '(a) TRUE today: is_team_admin(solo team)');                              -- PHASE1-FLIP (24/downgrade)
select sb.ok(public.order_is_lead(sb.v('host')::uuid, sb.v('solo')::uuid), '(c) TRUE today: order_is_lead = the booster lockdown does not apply'); -- PHASE1-FLIP
select sb.ok((select email is not null and discord is not null from public.orders where id = sb.v('id1')::uuid), '(c) the solo owner reads the customer e-mail and Discord on a routed order');
reset role;

-- ═══ (b): direct changes to the routed order ═══
select sb.as_user(sb.u('1'));
select sb.expect('(b) DANGER mark paid', format($q$update public.orders set payment_status = 'paid' where id = %L$q$, sb.v('id1')), 'ok');       -- PHASE1-FLIP (24): want 'ok0|payment'
select sb.expect('(b) DANGER assign self', format($q$update public.orders set assigned_to = %L, assigned_name = 'x' where id = %L$q$, sb.u('1'), sb.v('id1')), 'ok'); -- PHASE1-FLIP
select sb.expect('(b) DANGER start (pay-first is skipped because they marked it paid)', format($q$update public.orders set status = 'in_progress' where id = %L$q$, sb.v('id1')), 'ok'); -- PHASE1-FLIP
select sb.expect('(b) complete is still blocked', format($q$update public.orders set status = 'completed' where id = %L$q$, sb.v('id1')), 'Only an admin can complete');
select sb.expect('(b) archive is blocked', format($q$update public.orders set archived = true where id = %L$q$, sb.v('id1')), 'Only an admin can cancel or archive');
select sb.expect('(b) cancel is blocked', format($q$update public.orders set status = 'cancelled' where id = %L$q$, sb.v('id1')), 'Only an admin can cancel or archive');
select sb.expect('(b) delete order changes nothing (not admin of the host team)', format($q$delete from public.orders where id = %L$q$, sb.v('id1')), 'ok0');
reset role;
select sb.ok((select payment_status = 'paid' and status = 'in_progress' and assigned_to = sb.u('1') from public.orders where id = sb.v('id1')::uuid), '(b) the order really changed: paid + in_progress without a payment');  -- PHASE1-FLIP

-- ═══ (d): catalog rows for the solo team id ═══
select sb.as_user(sb.u('1'));
select sb.expect('(d) DANGER solo writes a service', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"Solo Cheap","price":"1","category":"x"}', true)$q$, sb.v('solo')), 'ok');   -- PHASE1-FLIP (24)
select sb.expect('(d) DANGER solo writes a discount code (90%)', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'SOLO90', 90)$q$, sb.v('solo')), 'ok');                                      -- PHASE1-FLIP (24)
select sb.expect('(d) DANGER solo schedules a run at $1', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Solo Raid","price":"1","seats_total":"5","visible":true}')$q$, sb.v('solo')), 'ok');       -- PHASE1-FLIP (24)
select sb.expect('(d) cannot write items on the HOST team', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"Hijack","price":"1"}', true)$q$, sb.v('host')), 'row-level security');
select sb.expect('(d) cannot write discounts on the HOST team', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'HOST90', 90)$q$, sb.v('host')), 'row-level security');
select sb.expect('(d) cannot schedule runs on the HOST team', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Host Raid","price":"1","seats_total":"5"}')$q$, sb.v('host')), 'Only admins and the team leader');
reset role;
insert into sb.box select 'item', id::text from public.items where data->>'title' = 'Solo Cheap';
insert into sb.box select 'run', id::text from public.runs where title = 'Solo Raid';

-- ═══ (e): does it reach customers? ═══
-- The site always asks for the host team's catalog (src/lib/supabase/table-reads.ts loadItems(teamId) with the host id), so solo
-- items are not shown in the shop. But create_order(p_team => slug) works for ANY team slug, and runs are listed from every team.
select sb.as_anon();
select sb.ok((select count(*) from public.items where team_id = sb.v('solo')::uuid) = 1, '(e) visible solo items can be read by anyone (the shop does not ask for them)');
select sb.ok(public.check_discount(sb.v('solo_slug'), 'SOLO90', null) = 90, '(e) DANGER the solo discount code validates on the solo slug');   -- PHASE1-FLIP
reset role;
select sb.as_user(sb.u('3'));
select sb.expect('(e) DANGER order through the SOLO slug uses the solo price and code', format($q$select public.create_order(%L, null, 'Buyer', 'by#1', null, '[{"id":"%s","qty":1}]'::jsonb, 'x', 'upfront', null, 'SOLO90')$q$, sb.v('solo_slug'), sb.v('item')), 'ok');  -- PHASE1-FLIP
select sb.expect('(e) the host slug refuses a solo item', format($q$select public.create_order('gamers-house', null, 'Buyer', 'by#1', null, '[{"id":"%s","qty":1}]'::jsonb, 'x', 'upfront')$q$, sb.v('item')), 'no longer available');
select sb.expect('(e) DANGER the host shop books a SOLO run (runs are looked up by id)', format($q$select public.create_order('gamers-house', null, 'Buyer', 'by#1', null, '[{"run":"%s","qty":2}]'::jsonb, 'x', 'upfront')$q$, sb.v('run')), 'ok');  -- PHASE1-FLIP
reset role;
select sb.ok((select total = 0.10 and discount_percent = 90 from public.orders where customer_name = 'Buyer' and team_id = sb.v('solo')::uuid), '(e) the order through the solo slug cost 0.10 (1.00 minus 90%)');  -- PHASE1-FLIP

-- ═══ a plain booster (member of the host team) can do none of this ═══
select sb.as_user(sb.u('2'));
select sb.ok(not public.order_is_lead(sb.v('host')::uuid, sb.v('host')::uuid), 'plain booster is not a lead');
select sb.expect('plain: no item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"P","price":"1"}', true)$q$, sb.v('host')), 'row-level security');
select sb.expect('plain: no discount', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'PLAIN10', 10)$q$, sb.v('host')), 'row-level security');
select sb.expect('plain: no run', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"P Raid","price":"1","seats_total":"5"}')$q$, sb.v('host')), 'Only admins and the team leader');
reset role;

-- ═══ MUST KEEP WORKING after Phase 1: platform staff use platform permissions, not team-admin rights ═══
select sb.as_user(sb.u('4'));
select sb.expect('catalog admin writes an item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"CatAdmin","price":"2"}', true)$q$, sb.v('host')), 'ok');
select sb.expect('catalog admin schedules a run with a price', format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"Cat Raid","price":"3","seats_total":"5"}')$q$, sb.v('host')), 'ok');
select sb.expect('catalog admin has no Discounts permission', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'CAT10', 10)$q$, sb.v('host')), 'row-level security');
reset role;
select sb.as_user(sb.u('5'));
select sb.expect('discount admin writes a code', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'DISC10', 10)$q$, sb.v('host')), 'ok');
select sb.expect('discount admin cannot write items', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"D","price":"2"}', true)$q$, sb.v('host')), 'row-level security');
reset role;
select sb.as_user(sb.u('0a'));
select sb.expect('owner writes an item', format($q$insert into public.items(team_id, kind, data, visible) values (%L, 'service', '{"title":"OwnerItem","price":"2"}', true)$q$, sb.v('host')), 'ok');
select sb.expect('owner writes a code', format($q$insert into public.discount_codes(team_id, code, percent) values (%L, 'OWN10', 10)$q$, sb.v('host')), 'ok');
select sb.expect('DANGER owner can hard-delete an order from the app (SEC-1)', format($q$delete from public.orders where id = %L$q$, sb.v('id1')), 'ok');   -- PHASE1-FLIP (23): want 'cannot be deleted'
reset role;
rollback;
select 'solo booster test: current behaviour recorded' as result;

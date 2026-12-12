-- Roles, permissions, 2FA rule, suspension, applications, invites, audit log, privacy (10_roles.sql).
-- Local test database only (see run.sh). Each check raises on failure.
\set ON_ERROR_STOP 1
create schema if not exists tst; grant usage on schema tst to anon, authenticated, service_role;
create or replace function tst.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tst.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tst.as_user(uid uuid, aal text default 'aal1') returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', aal)::text, false); set role authenticated; end $$;
create or replace function tst.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tst.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tst to anon, authenticated, service_role;
create table tst.box (k text primary key, v text); grant all on tst.box to anon, authenticated, service_role;

-- people (the owner 0…0a was created by run.sh before the migrations)
insert into auth.users(id, email) values
  (tst.u('a1'), 'full@x.test'), (tst.u('a2'), 'orders@x.test'), (tst.u('a3'), 'finance@x.test'), (tst.u('a4'), 'users@x.test'), (tst.u('a5'), 'catalog@x.test'),
  (tst.u('5'), 'support@x.test'), (tst.u('c1'), 'client1@x.test'), (tst.u('c2'), 'client2@x.test'), (tst.u('c3'), 'client3@x.test'),
  (tst.u('b1'), 'booster@x.test'), (tst.u('11'), 'leader@x.test'), (tst.u('12'), 'otherleader@x.test');
insert into auth.users(id, email, email_confirmed_at) values (tst.u('99'), 'unconfirmed@x.test', null);
insert into public.teams(slug, name, code_prefix) values ('team-two', 'Team Two', 'TT'), ('team-three', 'Team Three', 'T3');
insert into public.team_members(team_id, user_id, role, display_name) values
  ((select id from public.teams where slug = 'gamers-house'), tst.u('b1'), 'booster', 'Bee'),
  ((select id from public.teams where slug = 'team-two'), tst.u('11'), 'owner', 'Lead'),
  ((select id from public.teams where slug = 'team-three'), tst.u('12'), 'owner', 'Other');
insert into tst.box values ('host', (select id::text from public.teams where slug = 'gamers-house')), ('t2', (select id::text from public.teams where slug = 'team-two')),
  ('t2code', (select code from public.team_codes where team_id = (select id from public.teams where slug = 'team-two')));
-- an order from client 1 (host team) and one from client 2, as older "pay after" orders (pay-first is tested in test_pay_first.sql)
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders disable trigger orders_pay_first_new; end if; end $$;
select tst.as_user(tst.u('c1'));
insert into tst.box values ('o1', public.create_order('gamers-house', null, 'Client One', 'c1#1', null, '[]'::jsonb, 'First order please', 'after'));
reset role;
-- client 2 orders from another team, so the host booster must not see client 2
-- Phase 1: customers can only order from the main shop (orders_main_shop_only), so this older order from another team is
-- placed with that one check switched off for these two statements
alter table public.orders disable trigger orders_main_shop_only;
select tst.as_user(tst.u('c2'));
insert into tst.box values ('o2', public.create_order('team-three', null, 'Client Two', 'c2#1', null, '[]'::jsonb, 'Second order please', 'after'));
reset role;
alter table public.orders enable trigger orders_main_shop_only;
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders enable trigger orders_pay_first_new; end if; end $$;

-- 1. seed: the v7 owner e-mail is Owner; the Discord list follows
select tst.ok((select role from public.platform_roles where user_id = tst.u('a')) = 'owner', 'seeded owner');
select tst.ok(exists (select 1 from public.platform_admins where email = 'mostafa_hussien350@yahoo.com'), 'platform_admins synced');
select tst.as_anon(); select tst.ok(not public.has_perm('orders') and not public.is_platform_admin(), 'anon has nothing'); reset role;

-- 2. only the Owner hands out Admin roles
select tst.as_user(tst.u('a'));
select public.set_platform_role(tst.u('a1'), 'admin', null, 'full');
select public.set_platform_role(tst.u('a2'), 'admin', null, 'orders');
select public.set_platform_role(tst.u('a3'), 'admin', null, 'finance');
select public.set_platform_role(tst.u('a4'), 'admin', array['users'], null);
select public.set_platform_role(tst.u('a5'), 'admin', array['catalog'], null);
select public.set_platform_role(tst.u('5'), 'support', null, null);
select tst.expect_error($q$select public.set_platform_role(tst.u('a'), 'admin', null, 'full')$q$, 'own role');
select tst.expect_error($q$select public.set_platform_role(tst.u('99'), 'support', null, null)$q$, 'not confirmed');
select tst.expect_error($q$select public.set_platform_role(tst.u('c1'), 'owner', null, null)$q$, 'Transfer ownership');
select tst.expect_error($q$select public.set_platform_role(tst.u('c1'), 'admin', array['nope'], null)$q$, 'Unknown permission|check constraint');
reset role;
select tst.ok((select perms from public.platform_roles where user_id = tst.u('a2')) = array['orders','routing','chat','discounts'], 'orders preset');
select tst.ok(exists (select 1 from public.platform_admins where email = 'full@x.test') and not exists (select 1 from public.platform_admins where email = 'orders@x.test'), 'Discord list = owner + full admins');

select tst.as_user(tst.u('a4'));   -- Users permission: may handle support agents and clients, never admins
select tst.ok(jsonb_array_length(public.admin_users('x.test')) >= 10, 'users search works with Users permission');
select tst.expect_error($q$select public.set_platform_role(tst.u('c1'), 'admin', null, 'full')$q$, 'Only the Owner');
select tst.expect_error($q$select public.set_platform_role(tst.u('a2'), 'client', null, null)$q$, 'Only the Owner');
select tst.expect_error($q$select public.invite_platform_role('someone@x.test', 'admin', null, 'full')$q$, 'Only the Owner');
select public.set_platform_role(tst.u('c3'), 'support', null, null);
select public.set_platform_role(tst.u('c3'), 'client', null, null);
select tst.expect_error($q$select public.set_suspended(tst.u('a2'), true, 'x')$q$, 'Only the Owner');
reset role;
select tst.as_user(tst.u('a2'));   -- no Users permission
select tst.expect_error($q$select public.admin_users('')$q$, 'Users permission');
select tst.expect_error($q$select public.set_platform_role(tst.u('c3'), 'support', null, null)$q$, 'Users permission');
select tst.ok((select count(*) from public.platform_roles) = 1, 'admins only see their own role row');
reset role;

-- 3. permissions do what they say
select tst.as_user(tst.u('a2'));   -- Order manager
select tst.ok((select count(*) from public.orders) = 2, 'order manager sees all orders');
update public.orders set status = 'in_progress' where code = (select v from tst.box where k = 'o1');
select tst.expect_error($q$update public.orders set payment_status = 'paid' where code = (select v from tst.box where k = 'o1')$q$, 'Payments permission');
select public.route_order((select id from public.orders where code = (select v from tst.box where k = 'o1')), 'take', null);
select tst.expect_error($q$insert into public.items(team_id, kind, data) values ((select v::uuid from tst.box where k = 'host'), 'service', '{"title":"x"}')$q$, 'row-level security');
select tst.expect_error($q$select public.set_discord_bot('', '')$q$, 'Settings permission');
select tst.expect_error($q$select public.platform_overview()$q$, 'Reports permission');
select tst.ok(not public.is_platform_admin(), 'partial admin is not a full admin');
reset role;
select tst.ok((select status from public.orders where code = (select v from tst.box where k = 'o1')) = 'in_progress', 'status changed by order manager');

select tst.as_user(tst.u('a3'));   -- Finance (25: marks paid through admin_mark_paid, with a note; a direct update is refused)
select tst.expect_error($q$update public.orders set payment_status = 'paid' where code = (select v from tst.box where k = 'o1')$q$, 'Mark paid');
select tst.expect_error($q$select public.admin_mark_paid((select id from public.orders where code = (select v from tst.box where k = 'o1')), '')$q$, 'note');
select public.admin_mark_paid((select id from public.orders where code = (select v from tst.box where k = 'o1')), 'paid by bank transfer');
select tst.expect_error($q$update public.orders set status = 'completed' where code = (select v from tst.box where k = 'o1')$q$, 'Orders permission');
select tst.ok(public.platform_overview() ? 'teams', 'finance sees the overview');
reset role;
select tst.ok((select payment_status from public.orders where code = (select v from tst.box where k = 'o1')) = 'paid', 'finance marked paid');

select tst.as_user(tst.u('5'));    -- Support agent: sees orders, changes nothing
select tst.ok((select count(*) from public.orders) = 2, 'support sees orders');
update public.orders set status = 'cancelled' where code = (select v from tst.box where k = 'o1');
select tst.expect_error($q$select public.route_order((select id from public.orders where code = (select v from tst.box where k = 'o1')), 'unassign', null)$q$, 'Only the owner');
reset role;
select tst.ok((select status from public.orders where code = (select v from tst.box where k = 'o1')) = 'in_progress', 'support could not change the order');

select tst.as_user(tst.u('a5'));   -- Catalog only
insert into public.items(team_id, kind, data) values ((select v::uuid from tst.box where k = 'host'), 'service', '{"title":"Catalog test","category":"Test","price":"5"}');
select tst.expect_error($q$insert into public.items(team_id, kind, data) values ((select v::uuid from tst.box where k = 'host'), 'site', '{"brand":"x"}')$q$, 'row-level security');
reset role;

-- 4. clients and boosters only see what is theirs (RLS)
select tst.as_user(tst.u('c1'));
select tst.ok((select count(*) from public.orders) = 0, 'client cannot read the orders table');
select tst.ok((select count(*) from public.profiles) = 1, 'client reads only their own profile');
select tst.ok((select count(*) from public.platform_roles) = 0 and (select count(*) from public.audit_log) = 0 and (select count(*) from public.booster_applications) = 0, 'client reads no roles, audit or applications');
select tst.expect_error($q$insert into public.platform_roles(user_id, role) values (tst.u('c1'), 'owner')$q$, 'permission denied|row-level');
select tst.expect_error($q$insert into public.account_status(user_id) values (tst.u('c2'))$q$, 'permission denied|row-level');
select tst.expect_error($q$select public.set_platform_role(tst.u('c2'), 'support', null, null)$q$, 'Users permission');
reset role;
select tst.as_user(tst.u('b1'));   -- host booster: sees client 1 (their team's order), not client 2 (v4 leak fixed)
select tst.ok(exists (select 1 from public.profiles where user_id = tst.u('c1')), 'booster sees their team''s client');
select tst.ok(not exists (select 1 from public.profiles where user_id = tst.u('c2')), 'booster cannot see other clients');
reset role;

-- 5. suspension
select tst.as_user(tst.u('a'));
select public.set_suspended(tst.u('c1'), true, 'chargeback');
select public.set_suspended(tst.u('a2'), true, 'left the team');
select tst.expect_error($q$select public.set_suspended(tst.u('a'), true, 'x')$q$, 'yourself');
reset role;
select tst.as_user(tst.u('c1'));
select tst.expect_error($q$select public.create_order('gamers-house', null, 'Client One', 'c1#1', null, '[]'::jsonb, 'Another order', 'after')$q$, 'suspended');
reset role;
select tst.as_user(tst.u('a2')); select tst.ok(not public.has_perm('orders') and (select count(*) from public.orders) = 0, 'suspended admin loses access'); reset role;
select tst.as_user(tst.u('b1')); select tst.ok(public.is_team_staff((select v::uuid from tst.box where k = 'host')), 'booster is staff'); reset role;
select tst.as_user(tst.u('a')); select public.set_suspended(tst.u('c1'), false); select public.set_suspended(tst.u('a2'), false); reset role;
select tst.expect_error($q$insert into public.account_status(user_id) values (tst.u('a'))$q$, 'Owner cannot be suspended');

-- 6. two-factor rule
select tst.as_user(tst.u('a'), 'aal1');
select tst.expect_error($q$select public.set_mfa_required(true)$q$, 'two-factor');
reset role;
select tst.as_user(tst.u('a'), 'aal2'); select public.set_mfa_required(true); reset role;
select tst.as_user(tst.u('a1'), 'aal1'); select tst.ok(not public.is_platform_admin() and not public.has_perm('orders'), 'admin without 2FA has no power'); reset role;
select tst.as_user(tst.u('a1'), 'aal2'); select tst.ok(public.is_platform_admin(), 'admin with 2FA is full admin'); reset role;
select tst.as_user(tst.u('11'), 'aal1');
select tst.ok(not public.is_team_admin((select v::uuid from tst.box where k = 't2')) and public.is_team_staff((select v::uuid from tst.box where k = 't2')), 'team leader without 2FA = booster level');
select tst.ok((public.my_access() ->> 'needs_mfa')::boolean and not (public.my_access() ->> 'mfa_ok')::boolean, 'my_access tells the site to ask for 2FA');
reset role;
select tst.as_user(tst.u('11'), 'aal2'); select tst.ok(public.is_team_admin((select v::uuid from tst.box where k = 't2')), 'team leader with 2FA'); reset role;
select tst.as_user(tst.u('a'), 'aal2'); select public.set_mfa_required(false); reset role;

-- 7. booster applications
select tst.as_user(tst.u('c2'));
select public.apply_as_booster(array['AION 2', 'WoW'], 'Top 100', '3 years', 'c2#1', 'solo', null, null);
select tst.expect_error($q$select public.apply_as_booster(array['AION 2'], null, null, 'c2#1', 'solo')$q$, 'already have');
select tst.ok((public.my_access() -> 'application' ->> 'status') = 'pending', 'applicant sees their status');
reset role;
select tst.as_user(tst.u('c3'));
select tst.expect_error($q$select public.apply_as_booster(array['AION 2'], null, null, 'c3#1', 'join', 'WRONG1')$q$, 'team code');
select public.apply_as_booster(array['AION 2'], null, null, 'c3#1', 'join', (select v from tst.box where k = 't2code'));
reset role;
insert into tst.box select 'app_' || (select email from auth.users where id = a.user_id), a.id::text from public.booster_applications a;
select tst.as_user(tst.u('a2'));   -- no Teams permission
select tst.ok(jsonb_array_length(public.booster_applications_list('pending')) = 0, 'order manager sees no applications');
select tst.expect_error($q$select public.review_booster_application((select v::uuid from tst.box where k = 'app_client2@x.test'), 'approve')$q$, 'Teams permission');
reset role;
select tst.as_user(tst.u('12'));   -- leader of ANOTHER team
select tst.ok(jsonb_array_length(public.booster_applications_list('pending')) = 0, 'other leaders see nothing');
reset role;
select tst.as_user(tst.u('11'));   -- leader of the team c3 asked to join
select tst.ok(jsonb_array_length(public.booster_applications_list('pending')) = 1, 'leader sees the application to their team');
select public.review_booster_application((select v::uuid from tst.box where k = 'app_client3@x.test'), 'approve');
select tst.expect_error($q$select public.review_booster_application((select v::uuid from tst.box where k = 'app_client2@x.test'), 'approve')$q$, 'Teams permission');
reset role;
select tst.ok(exists (select 1 from public.team_members where user_id = tst.u('c3') and team_id = (select v::uuid from tst.box where k = 't2') and role = 'booster'), 'joined the team as booster');
select tst.as_user(tst.u('a'));
select public.review_booster_application((select v::uuid from tst.box where k = 'app_client2@x.test'), 'approve');
reset role;
-- 24_booster_model.sql: "on my own" no longer creates a solo team: the person is a plain booster of the main team
select tst.ok(exists (select 1 from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = tst.u('c2') and t.is_host and m.role = 'booster'), 'solo applicant joins the main team as a plain booster');
select tst.ok(not exists (select 1 from public.teams where type = 'solo'), 'no solo team is created');
select tst.ok(not exists (select 1 from public.team_members m where m.user_id = tst.u('c2') and m.role in ('owner', 'admin')), 'an approved booster owns nothing');
select tst.ok(exists (select 1 from public.boosters b join public.teams t on t.id = b.team_id where b.user_id = tst.u('c2') and t.is_host), 'the booster gets a payouts booster row on the main team');
select tst.ok((select account_type from public.profiles where user_id = tst.u('c2')) = 'team', 'profile marked as booster');

-- 8. invites are applied when the e-mail is confirmed, never before
select tst.as_user(tst.u('a'));
select tst.ok(public.invite_platform_role('newfinance@x.test', 'admin', null, 'finance') = 'invited', 'admin invite stored');
reset role;
select tst.as_user(tst.u('11'));
select tst.ok(public.invite_team_member((select v::uuid from tst.box where k = 't2'), 'newbooster@x.test', 'booster', 'Newbie') = 'invited', 'team invite stored');
select tst.expect_error($q$select public.invite_team_member((select id from public.teams where slug = 'team-three'), 'x@x.test', 'booster')$q$, 'team leader');
reset role;
insert into auth.users(id, email, email_confirmed_at) values (tst.u('e1'), 'newfinance@x.test', null), (tst.u('e2'), 'newbooster@x.test', null);
select tst.ok(not exists (select 1 from public.platform_roles where user_id = tst.u('e1')), 'no role before confirmation');
update auth.users set email_confirmed_at = now() where id in (tst.u('e1'), tst.u('e2'));
select tst.ok((select perms from public.platform_roles where user_id = tst.u('e1')) = array['payments','payouts','reports'], 'admin invite applied');
select tst.ok(exists (select 1 from public.team_members where user_id = tst.u('e2') and role = 'booster'), 'team invite applied');
select tst.ok(not exists (select 1 from public.role_invites) and not exists (select 1 from public.team_invites), 'invites used up');

-- 9. ownership transfer and the one-owner rule
select tst.as_user(tst.u('a1'), 'aal1');
select tst.expect_error($q$select public.transfer_ownership(tst.u('a1'), 'full@x.test')$q$, 'Only the Owner');
reset role;
select tst.as_user(tst.u('a'));
select tst.expect_error($q$select public.transfer_ownership(tst.u('a1'), 'wrong@x.test')$q$, 'exactly');
select public.transfer_ownership(tst.u('a1'), 'FULL@x.test');
reset role;
select tst.ok((select role from public.platform_roles where user_id = tst.u('a1')) = 'owner' and (select role from public.platform_roles where user_id = tst.u('a')) = 'admin', 'ownership moved');
select tst.expect_error($q$delete from public.platform_roles where role = 'owner'$q$, 'at least one Owner');
select tst.as_user(tst.u('a1')); select public.transfer_ownership(tst.u('a'), 'mostafa_hussien350@yahoo.com'); reset role;

-- 10. audit log: who did what, readable by the Owner only
select tst.ok(exists (select 1 from public.audit_log where action = 'role.insert' and target_id = tst.u('a2')::text and actor = tst.u('a')), 'role grant logged with actor');
select tst.ok(exists (select 1 from public.audit_log where action = 'suspension.insert'), 'suspension logged');
select tst.ok(exists (select 1 from public.audit_log where action = 'money.order' and actor = tst.u('a3') and after ->> 'payment_status' = 'paid'), 'payment logged');
select tst.ok(exists (select 1 from public.audit_log where action = 'role.transfer_ownership'), 'transfer logged');
select tst.ok(not exists (select 1 from public.audit_log where after::text ~ 'secretkey|0x4AAAAAAAsecret'), 'no secrets in the audit log');
select tst.as_user(tst.u('a1'), 'aal1'); select tst.ok((select count(*) from public.audit_log) = 0, 'a full admin cannot read the audit log'); reset role;
select tst.as_user(tst.u('a')); select tst.ok((select count(*) from public.audit_log) > 10, 'the owner reads the audit log'); reset role;
select tst.as_user(tst.u('a3'));
select tst.expect_error($q$delete from public.audit_log$q$, 'permission denied');
select tst.expect_error($q$select public.audit('fake', 'x', 'y', null, null)$q$, 'permission denied');
reset role;

drop schema tst cascade;

-- Phase 5 (30_my_context.sql): my_context() gives the same answers as the five calls the site used to make.
-- Local test database only; everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists mc; grant usage on schema mc to anon, authenticated, service_role;
create or replace function mc.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function mc.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function mc.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function mc.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function mc.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
grant execute on all functions in schema mc to anon, authenticated, service_role;

-- 001 platform admin (Orders) · 002 booster with games and one job · 003 plain client · 004 seller · 005 leader of the host team
insert into auth.users(id, email, email_confirmed_at) values
  (mc.u('1'), 'mc1@x.test', now()), (mc.u('2'), 'mc2@x.test', now()), (mc.u('3'), 'mc3@x.test', now()),
  (mc.u('4'), 'mc4@x.test', now()), (mc.u('5'), 'mc5@x.test', null);
insert into public.platform_roles(user_id, role, perms, preset) values (mc.u('1'), 'admin', array['orders', 'payments'], null);
insert into public.team_members(team_id, user_id, role, display_name)
  select t.id, x.uid, x.role, x.name from public.teams t,
    (values (mc.u('2'), 'booster', 'Ctx Booster'), (mc.u('5'), 'admin', 'Ctx Leader')) x(uid, role, name) where t.is_host;
insert into public.booster_profiles(user_id, slug, display_name, games) values (mc.u('2'), 'ctx-booster', 'Ctx Booster', array['wow', 'aion-2']);
update public.booster_profiles set max_active_jobs = 5 where user_id = mc.u('2');
insert into public.sellers(user_id, display_name, slug) values (mc.u('4'), 'Ctx Seller', 'ctx-seller');
insert into public.orders(code, team_id, game, customer_name, items, total, payment_status, assigned_to, assigned_name, status)
  select 'MC-JOB00001', t.id, 'wow', 'Ctx Client', '[{"title":"Raid","qty":1,"price":20}]', 20, 'paid', mc.u('2'), 'Ctx Booster', 'in_progress' from public.teams t where t.is_host;

-- visitor
select mc.as_anon();
select mc.ok((public.my_context()->>'signed_in')::boolean = false and public.my_context()->>'host_team_id' = (select id::text from public.teams where is_host), 'visitor: not signed in, host team known');
select mc.ok(not (public.my_context() ? 'user_id') and not (public.my_context() ? 'access'), 'visitor: nothing else');
select mc.as_db();

-- admin: the same as the old calls
select mc.as_user(mc.u('1'));
select mc.ok((public.my_context()->>'platform')::boolean = public.is_platform_admin(), 'admin: platform flag = is_platform_admin()');
select mc.ok(public.my_context()->'access' = public.my_access(), 'admin: access = my_access()');
select mc.ok(public.my_context()->'access'->'active_perms' ? 'orders', 'admin: has the Orders permission');
select mc.ok(public.my_context()->>'email' = 'mc1@x.test' and public.my_context()->>'user_id' = mc.u('1')::text, 'admin: id and email');
select mc.ok(public.my_context()->'booster' = 'null'::jsonb, 'admin without a team or profile: no booster block');
select mc.ok(public.my_context()->'memberships' = '[]'::jsonb, 'admin: no memberships');
select mc.as_db();

-- booster
select mc.as_user(mc.u('2'));
select mc.ok(public.my_context()->>'team_role' = public.team_role((select id from public.teams where is_host)) and public.my_context()->>'team_role' = 'booster', 'booster: team role');
select mc.ok(public.my_context()->'memberships'->0->>'display_name' = 'Ctx Booster' and jsonb_array_length(public.my_context()->'memberships') = 1, 'booster: membership');
select mc.ok(public.my_context()->'booster'->'games' = '["wow", "aion-2"]'::jsonb and (public.my_context()->'booster'->>'has_profile')::boolean, 'booster: games');
select mc.ok((public.my_context()->'booster'->>'active_jobs')::int = 1 and (public.my_context()->'booster'->>'max_jobs')::int = 5, 'booster: one active job, own limit 5');
select mc.ok(public.my_context()->'seller' = 'null'::jsonb, 'booster is not a seller');
select mc.as_db();

-- client with no team, seller, leader
select mc.as_user(mc.u('3'));
select mc.ok(public.my_context()->'booster' = 'null'::jsonb and public.my_context()->'seller' = 'null'::jsonb and public.my_context()->>'team_role' is null, 'client: nothing');
select mc.ok(public.my_context()->'profile'->>'account_type' = 'client', 'client: profile (account_type client)');
select mc.as_db();
select mc.as_user(mc.u('4'));
select mc.ok(public.my_context()->'seller'->>'status' = 'active' and public.my_context()->'seller'->>'slug' = 'ctx-seller', 'seller block');
select mc.as_db();
select mc.as_user(mc.u('5'));
select mc.ok((public.my_context()->'access'->>'team_leader')::boolean and (public.my_context()->'access'->>'email_confirmed')::boolean = false, 'leader: team_leader, e-mail not confirmed');
select mc.as_db();

rollback;
select 'my_context tests passed' as result;

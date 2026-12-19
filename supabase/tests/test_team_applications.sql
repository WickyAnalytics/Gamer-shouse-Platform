-- 40_team_applications_and_roles.sql: team applications and roles given by an admin. Local test database only; rolled back.
\set ON_ERROR_STOP 1
begin;
create schema if not exists ta; grant usage on schema ta to anon, authenticated, service_role;
create or replace function ta.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function ta.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function ta.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function ta.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function ta.fails(q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception 'expected /%/ got: %', want, sqlerrm; end; raise exception 'expected /%/ but it worked: %', want, q; end $$;
grant execute on all functions in schema ta to anon, authenticated, service_role;

-- c01 applies for a team · c02 made booster by the admin · c03 made seller · c04 a client · a03 owner
insert into auth.users(id, email, email_confirmed_at) select ta.u(x), x || '@ta.test', now() from unnest(array['c01', 'c02', 'c03', 'c04', 'a03']) x;
insert into public.platform_roles(user_id, role, perms, preset) values (ta.u('a03'), 'owner', '{}', null);

select ta.as_user(ta.u('c01'));
select ta.fails($q$select public.apply_as_team(array['wow'], null, null, 'd#1', ' ', 'small')$q$, 'team.s name');
select ta.fails($q$select public.apply_as_team(array['wow'], null, null, 'd#1', 'Night Owls', 'huge')$q$, 'team size');
select public.apply_as_team(array['wow'], null, null, 'd#1', 'Night Owls', 'small');
select ta.fails($q$select public.admin_make_booster(ta.u('c02'))$q$, 'Teams permission');
select ta.fails($q$select public.admin_make_seller(ta.u('c03'))$q$, 'Users permission');
select ta.as_db();
select ta.ok((select count(*) from public.notifications where user_id = ta.u('a03') and kind = 'booster_application') = 1, 'the owner is told');

select ta.as_user(ta.u('a03'));
select ta.ok(public.booster_applications_list() @> '[{"new_team_name":"Night Owls","team_size":"small"}]', 'the list shows the team');
select public.review_booster_application((select (e->>'id')::uuid from jsonb_array_elements(public.booster_applications_list()) e where e->>'team_size' = 'small'), 'approve');
select public.admin_make_booster(ta.u('c02'));
select ta.fails($q$select public.admin_make_booster(ta.u('c02'))$q$, 'already in a team');
select public.admin_make_seller(ta.u('c03'));
select ta.fails($q$select public.admin_make_seller(ta.u('c03'))$q$, 'already a seller');
select ta.as_db();
select ta.ok((select t.is_host and m.role = 'booster' from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = ta.u('c01')), 'the team leader joins the main team as a booster, not as an owner');
select ta.ok((select t.is_host and m.role = 'booster' from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = ta.u('c02')), 'a hand-added booster joins the main team');
select ta.ok((select status = 'active' from public.sellers where user_id = ta.u('c03')), 'a hand-added seller is active');
select ta.ok((select count(*) from public.notifications where user_id = ta.u('a03') and kind = 'booster_application') = 1, 'adding someone by hand sends no application notice');
rollback;

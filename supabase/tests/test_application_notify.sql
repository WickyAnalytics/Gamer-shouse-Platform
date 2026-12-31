-- 38_application_notify.sql: who hears about a new booster application. Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists an; grant usage on schema an to anon, authenticated, service_role;
create or replace function an.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function an.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function an.n(who uuid) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.notifications where user_id = who and kind = 'booster_application' $$;

-- c01 applicant · a01 admin Teams · a02 admin Payments only · a03 owner · b01 leader of the host team · b02 plain booster there
insert into auth.users(id, email, email_confirmed_at)
  select an.u(x), x || '@an.test', now() from unnest(array['c01', 'c02', 'a01', 'a02', 'a03', 'b01', 'b02']) x;
insert into public.platform_roles(user_id, role, perms, preset) values
  (an.u('a01'), 'admin', array['teams'], null), (an.u('a02'), 'admin', array['payments'], null), (an.u('a03'), 'owner', '{}', null);
insert into public.team_members(team_id, user_id, role, display_name)
  select id, an.u('b01'), 'admin', 'Lead' from public.teams where is_host
  union all select id, an.u('b02'), 'booster', 'Plain' from public.teams where is_host;

insert into public.booster_applications(user_id, games, mode) values (an.u('c01'), array['wow'], 'solo');
select an.ok(an.n(an.u('a01')) = 1 and an.n(an.u('a03')) = 1, 'the owner and the Teams admin hear about it');
select an.ok(an.n(an.u('a02')) = 0 and an.n(an.u('b01')) = 0 and an.n(an.u('b02')) = 0 and an.n(an.u('c01')) = 0,
  'not the Payments admin, not a team for a solo application, not the applicant');

insert into public.booster_applications(user_id, games, mode, team_id)
  select an.u('c02'), array['wow'], 'join', id from public.teams where is_host;
select an.ok(an.n(an.u('b01')) = 0 and an.n(an.u('b02')) = 0, 'the team leader (48, changed on purpose: the page is closed for them) and a plain booster do not hear about it');
select an.ok((select link = '/roles/?tab=apps' from public.notifications where user_id = an.u('a01') limit 1), 'the message opens the applications tab');
rollback;

-- 30_my_context.sql: one "who am I" answer for the website (Phase 5 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, A1–A3).
-- Needs 27 (job_active_count / job_max_for) and 22 (sellers). Additive and safe to run twice: it creates ONE new function
-- and changes nothing else (no table, column, policy or trigger; no existing function is replaced).
--
-- Until now the browser made five separate calls after every sign-in (is_platform_admin, my_access, team_role, my team
-- memberships, my profile). my_context() returns all of them in one answer, plus the booster workload and the seller
-- status. The old functions stay (the site falls back to them while 30 is not run).
--
-- For a visitor who isn't signed in it answers {"signed_in": false, "host_team_id": ...}.
-- Nothing in it is new information: every field is something the caller could already read about themselves.
do $$ begin
  if to_regprocedure('public.job_active_count(uuid)') is null then raise exception 'Run 27_job_board.sql first'; end if;
  if to_regclass('public.sellers') is null then raise exception 'Run 22_seller_market.sql first'; end if;
end $$;

create or replace function public.my_context() returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare uid uuid := auth.uid(); host uuid;
begin
  select id into host from public.teams where is_host;
  if uid is null then return jsonb_build_object('signed_in', false, 'host_team_id', host); end if;
  return jsonb_build_object(
    'signed_in', true,
    'user_id', uid,
    'email', (select u.email from auth.users u where u.id = uid),
    'host_team_id', host,
    'platform', coalesce(public.is_platform_admin(), false),
    'team_role', public.team_role(host),                      -- my role in the main team (null = none)
    'access', public.my_access(),                             -- exactly what my_access() returns (10_roles.sql)
    'memberships', coalesce((select jsonb_agg(jsonb_build_object('team_id', m.team_id, 'role', m.role, 'display_name', m.display_name)
                                              order by m.created_at)
                               from public.team_members m where m.user_id = uid), '[]'::jsonb),
    'profile', (select jsonb_build_object('display_name', p.display_name, 'discord', p.discord, 'account_type', p.account_type, 'discord_id', p.discord_id)
                  from public.profiles p where p.user_id = uid),
    -- booster: only for people who are in a team or have a booster profile (the games drive the job board)
    'booster', case when exists (select 1 from public.team_members m where m.user_id = uid)
                      or exists (select 1 from public.booster_profiles b where b.user_id = uid)
                    then jsonb_build_object(
                      'games', coalesce((select to_jsonb(b.games) from public.booster_profiles b where b.user_id = uid), '[]'::jsonb),
                      'has_profile', exists (select 1 from public.booster_profiles b where b.user_id = uid),
                      'active_jobs', public.job_active_count(uid),
                      'max_jobs', public.job_max_for(uid)) end,
    'seller', (select jsonb_build_object('status', s.status, 'display_name', s.display_name, 'slug', s.slug)
                 from public.sellers s where s.user_id = uid));
end $$;

revoke all on function public.my_context() from public;
grant execute on function public.my_context() to anon, authenticated;

select 'my_context ready' as result;

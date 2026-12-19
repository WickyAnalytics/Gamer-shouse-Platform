-- 40_team_applications_and_roles.sql: "I have a team" applications, and admins giving the Booster or Seller role.
-- Needs 10, 22 and 38. Additive and safe to run twice. Two new columns and new functions. Two functions
-- are re-created with something added and nothing removed: booster_applications_list (also returns team_size and the new
-- team's name) and booster_application_notify (stays quiet when an admin adds the person).
do $$ begin
  if to_regprocedure('public.booster_application_notify()') is null then raise exception 'Run 38_application_notify.sql first'; end if;
  if to_regclass('public.sellers') is null then raise exception 'Run 22_seller_market.sql first'; end if;
end $$;

alter table public.booster_applications add column if not exists new_team_name text check (char_length(new_team_name) <= 60);
alter table public.booster_applications add column if not exists team_size text check (team_size in ('small', 'community'));

-- ═══ 1. "I have a team": the leader applies for the team ═══════════════════════════════════════════════════════════════
-- All the checks of apply_as_booster apply (it is called first), then the team's name and size are noted on the row.
create or replace function public.apply_as_team(p_games text[], p_rank text, p_experience text, p_discord text, p_team_name text, p_team_size text, p_note text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; nm text := left(trim(coalesce(p_team_name, '')), 60);
begin
  if char_length(nm) < 2 then raise exception 'Add your team''s name'; end if;
  if coalesce(p_team_size, '') not in ('small', 'community') then raise exception 'Choose your team size'; end if;
  v := public.apply_as_booster(p_games, p_rank, p_experience, p_discord, 'solo', null, p_note);
  update public.booster_applications set new_team_name = nm, team_size = p_team_size where id = v;
  return v;
end $$;
revoke all on function public.apply_as_team(text[], text, text, text, text, text, text) from public, anon;
grant execute on function public.apply_as_team(text[], text, text, text, text, text, text) to authenticated;

-- Approval is unchanged (24_booster_model.sql): the team leader joins the main team as a booster, and nobody becomes the
-- owner of a team just by being approved. The team name and size are information for the reviewer and for Members.

create or replace function public.booster_applications_list(p_status text default 'pending') returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'user_id', a.user_id, 'email', u.email, 'name', p.display_name, 'games', a.games, 'rank', a.rank,
      'experience', a.experience, 'discord', a.discord, 'mode', a.mode, 'team_id', a.team_id, 'team_name', t.name, 'note', a.note, 'status', a.status,
      'decision_note', a.decision_note, 'decided_at', a.decided_at, 'created_at', a.created_at,
      'new_team_name', a.new_team_name, 'team_size', a.team_size) order by a.created_at desc)
    from public.booster_applications a join auth.users u on u.id = a.user_id left join public.profiles p on p.user_id = a.user_id left join public.teams t on t.id = a.team_id
    where (p_status = 'all' or a.status = p_status)
      and (public.has_perm('teams') or public.has_perm('users') or (a.mode = 'join' and a.team_id is not null and public.is_team_admin(a.team_id)))), '[]'::jsonb);
end $$;

-- ═══ 2. an admin gives a role by hand ═════════════════════════════════════════════════════════════════════════
create or replace function public.booster_application_notify() returns trigger
language plpgsql security definer set search_path = public, auth as $$
declare r record;
begin
  if auth.uid() is not null and auth.uid() <> new.user_id then return null; end if;   -- an admin is adding them
  begin
    for r in
      select pr.user_id as id from public.platform_roles pr join auth.users u on u.id = pr.user_id
       where u.email_confirmed_at is not null and (pr.role = 'owner' or (pr.role = 'admin' and pr.perms && array['teams', 'users']))
      union
      select m.user_id from public.team_members m
       where new.mode = 'join' and m.team_id = new.team_id and m.role in ('owner', 'admin')
    loop
      perform public.notify(r.id, 'booster_application', 'New booster application',
        'Somebody applied to be a booster. Open it to approve or decline.', '/roles/?tab=apps', null);
    end loop;
  exception when others then
    null;   -- a notification must never block an application
  end;
  return null;
end $$;

-- Booster: the same result as approving a solo application (it goes through review_booster_application, so it is
-- checked and audited the same way).
create or replace function public.admin_make_booster(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v uuid;
begin
  if not public.has_perm('teams') then raise exception 'You need the Teams permission'; end if;
  if not exists (select 1 from auth.users where id = p_user and email_confirmed_at is not null) then raise exception 'They have to confirm their e-mail first'; end if;
  if exists (select 1 from public.team_members where user_id = p_user) then raise exception 'They are already in a team'; end if;
  select id into v from public.booster_applications where user_id = p_user and status = 'pending';
  if v is null then
    insert into public.booster_applications(user_id, mode, note) values (p_user, 'solo', 'Added by an admin') returning id into v;
  end if;
  return public.review_booster_application(v, 'approve');
end $$;

-- Seller: what review_seller_application does on approval.
create or replace function public.admin_make_seller(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare nm text; base text; s text; n int := 1;
begin
  if not public.has_perm('users') then raise exception 'You need the Users permission'; end if;
  if not exists (select 1 from auth.users where id = p_user and email_confirmed_at is not null) then raise exception 'They have to confirm their e-mail first'; end if;
  if public.is_suspended(p_user) then raise exception 'That account is suspended'; end if;
  if exists (select 1 from public.sellers where user_id = p_user) then raise exception 'They are already a seller (suspend or reactivate them in the Marketplace tab)'; end if;
  select left(coalesce(nullif(trim(p.display_name), ''), split_part(u.email, '@', 1)), 40) into nm
    from auth.users u left join public.profiles p on p.user_id = u.id where u.id = p_user;
  nm := rpad(coalesce(nm, 'Seller'), 2, '_');
  base := left(trim(both '-' from regexp_replace(lower(nm), '[^a-z0-9]+', '-', 'g')), 40); if char_length(base) < 2 then base := 'seller'; end if;
  s := base; while exists (select 1 from public.sellers where slug = s) loop n := n + 1; s := left(base, 44) || '-' || n; end loop;
  insert into public.sellers(user_id, display_name, slug, approved_by) values (p_user, nm, s, auth.uid());
  update public.seller_applications set status = 'approved', decided_by = auth.uid(), decided_at = now() where user_id = p_user and status = 'pending';
  perform public.audit('seller.add', 'sellers', p_user::text, null, jsonb_build_object('seller', p_user, 'slug', s));
  return jsonb_build_object('status', 'approved', 'slug', s);
end $$;
revoke all on function public.admin_make_booster(uuid), public.admin_make_seller(uuid) from public, anon;
grant execute on function public.admin_make_booster(uuid), public.admin_make_seller(uuid) to authenticated;

select 'team applications and roles ready' as result;

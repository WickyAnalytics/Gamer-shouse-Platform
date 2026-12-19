-- 38_application_notify.sql: the bell tells the reviewers when somebody applies to be a booster.
-- Needs 31. Additive and safe to run twice: ONE new function and ONE new trigger. Nothing existing is replaced or dropped.
-- WHO: the owner, admins with the Teams or Members (users) permission, and, when the person asked to join a team,
-- that team's leaders. The same people booster_applications_list shows the application to.
do $$ begin
  if to_regprocedure('public.notify(uuid, text, text, text, text, uuid)') is null then raise exception 'Run 31_notifications.sql first'; end if;
end $$;

create or replace function public.booster_application_notify() returns trigger
language plpgsql security definer set search_path = public, auth as $$
declare r record;
begin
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
revoke all on function public.booster_application_notify() from public, anon, authenticated;
drop trigger if exists booster_application_notify on public.booster_applications;   -- only ours, so the file can run twice
create trigger booster_application_notify after insert on public.booster_applications for each row
  when (new.status = 'pending') execute function public.booster_application_notify();

select 'application notifications ready' as result;

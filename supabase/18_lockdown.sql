-- 18_lockdown.sql: boosters work on orders only through the job buttons (approved by george, 2026-12-09).
-- Additive and safe to run twice: nothing is dropped, renamed or deleted, and no data is changed.
--
-- Before: any team member with the "booster" role could change their team's orders directly
--         (mark paid, mark completed, assign themselves) and could read every order of the team.
-- After:  a "plain booster" (team member who is not a team leader and has no Orders/Payments permission)
--   * changes orders only through start_job / complete_job / release_job, plus their own staff notes;
--   * reads only open unassigned jobs of their team, jobs assigned to them, and jobs they have a payout share in.
--   Team leaders, platform admins, permission holders, the Discord bot and payment webhooks keep working as before.
-- Also fixes claim_order (a signed-in client linking an earlier guest order), which orders_guard blocked.

-- ── who counts as more than a plain booster on an order ──
create or replace function public.order_is_lead(p_team uuid, p_fulfil uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is null or public.jwt_claim('role') = 'service_role' or public.is_platform_admin()
      or public.has_perm('orders') or public.has_perm('payments')
      or public.is_team_admin(p_team) or (p_fulfil is not null and public.is_team_admin(p_fulfil)) $$;

-- the caller is a team member of the order's teams but not a leader there
create or replace function public.order_plain_booster(p_team uuid, p_fulfil uuid, p_req uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and not public.order_is_lead(p_team, p_fulfil)
     and exists (select 1 from public.team_members m where m.user_id = auth.uid() and m.team_id in (p_team, p_fulfil, p_req)) $$;

-- ── reads: a restrictive policy narrows what plain boosters see; everyone else is unchanged ──
create or replace function public.order_visible_to_booster(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_status text, p_assigned uuid, p_archived boolean, p_client uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not public.order_plain_booster(p_team, p_fulfil, p_req)
      or p_assigned = auth.uid()
      or p_client = auth.uid()
      or (p_status = 'pending' and p_assigned is null and not p_archived)
      or exists (select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id where s.order_id = p_id and b.user_id = auth.uid()) $$;

drop policy if exists "orders booster scope" on public.orders;
create policy "orders booster scope" on public.orders as restrictive for select to authenticated
  using (public.order_visible_to_booster(id, team_id, fulfil_team, requested_team, status, assigned_to, archived, client_id));

-- order history follows the order: you see the events of orders you can see
drop policy if exists "events booster scope" on public.order_events;
create policy "events booster scope" on public.order_events as restrictive for select to authenticated
  using (exists (select 1 from public.orders o where o.id = order_events.order_id));

-- ── writes: plain boosters may not change orders directly (except their staff notes) ──
create or replace function public.orders_lockdown() returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- claim_order: a client links a guest order to their account (orders_guard keeps client_id, so set it here)
  if coalesce(current_setting('app.claim', true), '') = '1' and old.client_id is null and auth.uid() is not null then
    new.client_id := auth.uid();
  end if;
  if coalesce(current_setting('app.job', true), '') = '1' or coalesce(current_setting('app.routing', true), '') = '1'
     or coalesce(current_setting('app.confirm', true), '') = '1' then return new; end if;
  if not public.order_plain_booster(old.team_id, old.fulfil_team, old.requested_team) then return new; end if;
  if (to_jsonb(new) - 'staff_notes' - 'updated_at') = (to_jsonb(old) - 'staff_notes' - 'updated_at') and old.assigned_to = auth.uid() then
    return new;   -- a booster edits the notes of their own job
  end if;
  raise exception 'Boosters change orders with the Start work / Mark completed / Release buttons. Ask your team leader for anything else.';
end $$;
drop trigger if exists orders_zzz_lockdown on public.orders;
create trigger orders_zzz_lockdown before update on public.orders for each row execute function public.orders_lockdown();

-- ── job buttons ──
create or replace function public.job_name(o public.orders) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select m.display_name from public.team_members m where m.user_id = auth.uid() and m.team_id in (o.fulfil_team, o.team_id) order by (m.team_id = o.fulfil_team) desc limit 1),
    (select m.display_name from public.team_members m where m.user_id = auth.uid() limit 1),
    (select split_part(u.email, '@', 1) from auth.users u where u.id = auth.uid())) $$;

create or replace function public.job_check(o public.orders) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team))) then
    raise exception 'This order is not for your team'; end if;
  if o.archived then raise exception 'This order is archived'; end if;
end $$;

-- take the job and begin. Two boosters pressing at the same time: the row lock lets only the first one through.
create or replace function public.start_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; lead boolean;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  lead := public.order_is_lead(o.team_id, o.fulfil_team);
  if o.status <> 'pending' then raise exception 'This order is not waiting to start'; end if;
  if o.assigned_to is not null and o.assigned_to <> auth.uid() and not lead then
    raise exception 'Another booster already has this order'; end if;
  perform set_config('app.job', '1', true);
  update public.orders set status = 'in_progress',
    assigned_to = coalesce(o.assigned_to, auth.uid()),
    assigned_name = case when o.assigned_to is null then public.job_name(o) else o.assigned_name end
  where id = o.id;
  perform set_config('app.job', '', true);
end $$;

-- finish the job. The note (a link or a short text as proof) goes into the order history.
create or replace function public.complete_job(p_order uuid, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  if o.status <> 'in_progress' then raise exception 'Only orders in progress can be completed'; end if;
  if o.assigned_to is distinct from auth.uid() and not public.order_is_lead(o.team_id, o.fulfil_team) then
    raise exception 'Only the booster working on this order can complete it'; end if;
  perform set_config('app.job', '1', true);
  update public.orders set status = 'completed' where id = o.id;
  perform set_config('app.job', '', true);
  if n is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, public.job_name(o), 'proof', n);
  end if;
end $$;

-- give the job back (wrong job, no time): it goes back to the open list
create or replace function public.release_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  if o.status not in ('pending', 'in_progress') then raise exception 'This order can no longer be released'; end if;
  if o.assigned_to is distinct from auth.uid() then raise exception 'You can only release your own jobs'; end if;
  perform set_config('app.job', '1', true);
  update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id;
  perform set_config('app.job', '', true);
end $$;

-- ── claim_order fix: same rules as before, now it actually works ──
create or replace function public.claim_order(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where code = upper(trim(p_code)) and client_id is null for update;
  if not found then raise exception 'That order is not available to claim'; end if;
  perform set_config('app.confirm', '1', true);   -- a client action: skips the staff-only checks in orders_guard
  perform set_config('app.claim', '1', true);
  update public.orders set client_id = auth.uid() where id = o.id;
  perform set_config('app.claim', '', true);
  perform set_config('app.confirm', '', true);
end $$;

-- ── grants ──
revoke all on function public.order_is_lead(uuid, uuid), public.order_plain_booster(uuid, uuid, uuid),
  public.order_visible_to_booster(uuid, uuid, uuid, uuid, text, uuid, boolean, uuid), public.orders_lockdown(),
  public.job_name(public.orders), public.job_check(public.orders),
  public.start_job(uuid), public.complete_job(uuid, text), public.release_job(uuid), public.claim_order(text) from public, anon;
grant execute on function public.order_is_lead(uuid, uuid), public.order_plain_booster(uuid, uuid, uuid),
  public.order_visible_to_booster(uuid, uuid, uuid, uuid, text, uuid, boolean, uuid),
  public.start_job(uuid), public.complete_job(uuid, text), public.release_job(uuid), public.claim_order(text) to authenticated;

select 'Booster lockdown ready' as result;

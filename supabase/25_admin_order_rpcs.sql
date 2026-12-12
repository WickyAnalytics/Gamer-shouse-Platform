-- 25_admin_order_rpcs.sql: every admin change to an order goes through one checked function (TD-1, SEC-6, part of P2 in
-- MVP_CORE_FLOW_PLAN.md). Needs 01–24. Additive and safe to run twice: five new functions and one new trigger.
-- Nothing is dropped, renamed or deleted, and no existing data changes.
--
--   admin_assign(order, user, reason)   Orders permission     put an order on a booster of the order's team (or take it off)
--   admin_mark_paid(order, note)        Payments permission   mark an unpaid order paid by hand; the note is required
--   admin_cancel(order, reason)         Orders permission     cancel a pending or running order; the reason is required
--   admin_reopen(order, reason, status) Orders permission     reopen a completed or cancelled order, or send a running one back
--   (admin_archive / admin_unarchive are in 23)
--
-- Each one: SECURITY DEFINER with a fixed search_path, checks the permission, locks the order row, refuses marketplace
-- orders (kind = 'market': they have their own functions), says in plain words what is wrong, and writes an order event
-- with the person's name. Pay-first (19), the proof/closeout rules (20), no-$0-orders (21) and the marketplace (22) still apply:
-- those triggers fire on the same update.
--
-- The new trigger orders_zzzzzz_admin_guard closes the back door: a request that comes in through the API (the anon or
-- signed-in key) can no longer write payment_status directly, and can write status / assigned_to / assigned_name /
-- archived only with the Orders permission. Staff notes are still written directly. The payment provider webhook,
-- the Discord bot, the marketplace functions, the job buttons, dispute resolution and the SQL Editor are unchanged:
-- they run as SECURITY DEFINER functions, the service key or the database owner, which the trigger does not check.
do $$ begin
  if to_regprocedure('public.admin_archive(uuid, text)') is null then raise exception 'Run 23_archive_only.sql first'; end if;
  if to_regprocedure('public.orders_main_shop_only()') is null then raise exception 'Run 24_booster_model.sql first'; end if;
end $$;

-- ── the back door ──
create or replace function public.orders_admin_guard() returns trigger
language plpgsql set search_path = public as $$
begin
  -- current_user is the role that sent the request: anon / authenticated for the API. Inside a SECURITY DEFINER function, with
  -- the service key, or in the SQL Editor it is something else, and those are trusted code paths.
  if current_user not in ('anon', 'authenticated') then return new; end if;
  if new.payment_status is distinct from old.payment_status then
    raise exception 'Payment status changes only with "Mark paid" (Payments permission) or through the payment provider';
  end if;
  if (new.status is distinct from old.status or new.assigned_to is distinct from old.assigned_to
      or new.assigned_name is distinct from old.assigned_name or new.archived is distinct from old.archived)
     and not public.has_perm('orders') then
    raise exception 'Use the order buttons (Start work, Release, Send proof) or ask an admin with the Orders permission';
  end if;
  return new;
end $$;
-- the name sorts after orders_zzz_lockdown, orders_zzzz_pay_first and orders_zzzzz_finish_guard, so it runs last
drop trigger if exists orders_zzzzzz_admin_guard on public.orders;
create trigger orders_zzzzzz_admin_guard before update on public.orders for each row execute function public.orders_admin_guard();

-- ── shared checks ──
-- the order, locked; refuses market orders. Returns the row.
create or replace function public.admin_order_lock(p_order uuid) returns public.orders
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.kind = 'market' then raise exception 'Marketplace orders are handled in Members → Marketplace, not here'; end if;
  return o;
end $$;

create or replace function public.admin_order_event(p_order public.orders, p_kind text, p_detail text) returns void
language sql security definer set search_path = public as $$
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
  values (p_order.id, p_order.team_id, coalesce(public.chat_staff_name(), 'Admin'), p_kind, p_detail) $$;

create or replace function public.admin_reason(p_text text, p_what text) returns text
language plpgsql immutable set search_path = public as $$
declare r text := left(nullif(trim(coalesce(p_text, '')), ''), 500);
begin
  if r is null or char_length(r) < 3 then raise exception 'Please write % (at least 3 letters)', p_what; end if;
  return r;
end $$;

-- ── assign ──
create or replace function public.admin_assign(p_order uuid, p_user uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; nm text; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to assign orders'; end if;
  o := public.admin_order_lock(p_order);
  if o.archived then raise exception 'This order is archived'; end if;
  if o.status not in ('pending', 'in_progress') then raise exception 'Only pending or running orders can be assigned'; end if;
  if p_user is null then
    update public.orders set assigned_to = null, assigned_name = null, status = 'pending' where id = o.id;   -- back on the open list
    perform public.admin_order_event(o, 'assign', 'Unassigned' || case when o.status = 'in_progress' then ' (back to pending)' else '' end || coalesce(' · ' || r, ''));
    return;
  end if;
  if public.is_suspended(p_user) then raise exception 'That account is suspended'; end if;
  select m.display_name into nm from public.team_members m
   where m.user_id = p_user and m.team_id in (o.team_id, coalesce(o.fulfil_team, o.team_id)) order by (m.team_id = o.fulfil_team) desc limit 1;
  if not found then raise exception 'That person is not a member of the team doing this order'; end if;
  update public.orders set assigned_to = p_user, assigned_name = coalesce(nm, 'Booster') where id = o.id;
  perform public.admin_order_event(o, 'assign', 'Assigned to ' || coalesce(nm, 'a booster') || coalesce(' · ' || r, ''));
end $$;

-- ── mark paid by hand ──
create or replace function public.admin_mark_paid(p_order uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; n text;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission to mark an order paid'; end if;
  n := public.admin_reason(p_note, 'a note: how and when the client paid');
  o := public.admin_order_lock(p_order);
  if o.status = 'cancelled' then raise exception 'This order is cancelled'; end if;
  if o.payment_status <> 'unpaid' then raise exception 'This order is already %', o.payment_status; end if;
  update public.orders set payment_status = 'paid' where id = o.id;
  perform public.admin_order_event(o, 'payment', 'Marked paid by hand · ' || n);
end $$;

-- ── cancel ──
create or replace function public.admin_cancel(p_order uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to cancel orders'; end if;
  r := public.admin_reason(p_reason, 'the reason');
  o := public.admin_order_lock(p_order);
  if o.status not in ('pending', 'in_progress') then raise exception 'Only pending or running orders can be cancelled (this one is %)', o.status; end if;
  update public.orders set status = 'cancelled' where id = o.id;
  perform public.admin_order_event(o, 'cancel', 'Cancelled · ' || r || case when o.payment_status = 'paid' then ' · the client already paid: refund separately' else '' end);
end $$;

-- ── reopen / send back ──
-- completed or cancelled -> in_progress (when someone is assigned) or pending; in_progress -> pending ("back to the open list").
create or replace function public.admin_reopen(p_order uuid, p_reason text, p_status text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text; target text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to reopen orders'; end if;
  r := public.admin_reason(p_reason, 'the reason');
  o := public.admin_order_lock(p_order);
  if p_status is not null and p_status not in ('pending', 'in_progress') then raise exception 'An order can be reopened as pending or in progress'; end if;
  target := coalesce(p_status, case when o.assigned_to is not null then 'in_progress' else 'pending' end);
  if o.status = 'pending' then raise exception 'This order is already pending'; end if;
  if o.status = 'in_progress' and target <> 'pending' then raise exception 'This order is already in progress'; end if;
  update public.orders set status = target, archived = false,
    assigned_to = case when target = 'pending' then null else assigned_to end,
    assigned_name = case when target = 'pending' then null else assigned_name end
  where id = o.id;
  perform public.admin_order_event(o, 'reopen', 'Moved from ' || o.status || ' to ' || target || ' · ' || r);
end $$;

-- ── grants: the helpers are internal; the five admin functions are for signed-in staff (each checks its permission) ──
revoke all on function public.orders_admin_guard(), public.admin_order_lock(uuid), public.admin_order_event(public.orders, text, text), public.admin_reason(text, text),
  public.admin_assign(uuid, uuid, text), public.admin_mark_paid(uuid, text), public.admin_cancel(uuid, text), public.admin_reopen(uuid, text, text) from public, anon;
grant execute on function public.admin_assign(uuid, uuid, text), public.admin_mark_paid(uuid, text), public.admin_cancel(uuid, text), public.admin_reopen(uuid, text, text) to authenticated;

select 'Admin order functions: ready' as result;

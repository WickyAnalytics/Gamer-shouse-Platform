-- 23_archive_only.sql: orders are archived, never deleted (owner decision D5, 2026-12-12; fixes SEC-1 and SEC-12).
-- Needs 01–22. Additive and safe to run twice: new functions, one new RESTRICTIVE policy, two new triggers.
-- Nothing is dropped, renamed or deleted, no foreign key changes, and no existing data changes.
--
-- Before: a team admin (and the platform owner) could press "Delete order" in the dashboard. A delete cascades to
--         payments, payment events, order events and disputes, so the money history could be erased. Deleting a team
--         cascaded to all its orders, payouts, items and runs.
-- After:  * `admin_archive` / `admin_unarchive` (Orders permission) replace delete in the app;
--         * nobody working through the site (signed-in users, the anon key, Edge Functions with the service key) can
--           delete an order: a RESTRICTIVE policy hides every order from DELETE, and a trigger refuses it with a clear
--           message if something still gets through;
--         * a team that has orders or payout batches cannot be deleted at all (its history would be erased).
--         The SQL Editor (the database owner) can still delete a row by hand for repairs, as before: no purge function.
do $$ begin
  if to_regclass('public.market_deals') is null then raise exception 'Run 22_seller_market.sql first'; end if;
end $$;

-- ═══ 1. archive and restore ═══════════════════════════════════════════════════════════════════════════════════════
-- Only finished orders (completed or cancelled) can be archived: an active job must not disappear from the board.
create or replace function public.admin_archive(p_order uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to archive orders'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.archived then raise exception 'This order is already archived'; end if;
  if o.status not in ('completed', 'cancelled') then raise exception 'Only completed or cancelled orders can be archived'; end if;
  update public.orders set archived = true where id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.chat_staff_name(), 'Admin'), 'archive', 'Archived' || coalesce(' · ' || r, ''));
end $$;

create or replace function public.admin_unarchive(p_order uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to restore orders'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not o.archived then raise exception 'This order is not archived'; end if;
  update public.orders set archived = false where id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.chat_staff_name(), 'Admin'), 'archive', 'Restored from the archive' || coalesce(' · ' || r, ''));
end $$;

-- ═══ 2. no hard delete of orders ══════════════════════════════════════════════════════════════════════════════════
-- RESTRICTIVE: it narrows the existing "orders admin delete" policy (which stays, nothing is dropped) to nothing.
-- Signed-in users and the anon key then simply delete 0 rows.
drop policy if exists "orders never deleted" on public.orders;
create policy "orders never deleted" on public.orders as restrictive for delete using (false);

-- Second lock, for callers that skip row-level security (the service key). Deliberately NOT security definer: inside the
-- function current_user is the role that sent the request (anon / authenticated / service_role for the API), while the
-- database owner (SQL Editor, migrations, tests) is `postgres`, so the owner can still repair data by hand.
create or replace function public.orders_no_delete() returns trigger
language plpgsql set search_path = public as $$
begin
  if current_user in ('anon', 'authenticated', 'service_role') then
    raise exception 'Orders are never deleted. Archive order % instead.', old.code;
  end if;
  return old;
end $$;
drop trigger if exists orders_no_delete on public.orders;
create trigger orders_no_delete before delete on public.orders for each row execute function public.orders_no_delete();

-- ═══ 3. a team with history cannot be deleted (SEC-12) ════════════════════════════════════════════════════════════
-- Deleting a team cascades to its orders, items, runs, discount codes and payout batches. Refuse while it has orders or
-- payouts. (delete_team clears the "routed to this team" links first, so only orders PLACED on the team count.)
create or replace function public.teams_keep_history() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.orders where team_id = old.id) then
    raise exception 'Team "%" has orders, so it can''t be deleted. Its order history must be kept.', old.name; end if;
  if exists (select 1 from public.payout_batches where team_id = old.id) then
    raise exception 'Team "%" has payouts, so it can''t be deleted. Its payout history must be kept.', old.name; end if;
  return old;
end $$;
drop trigger if exists teams_keep_history on public.teams;
create trigger teams_keep_history before delete on public.teams for each row execute function public.teams_keep_history();

-- ═══ grants ═══════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.admin_archive(uuid, text), public.admin_unarchive(uuid, text), public.orders_no_delete(), public.teams_keep_history() from public, anon;
grant execute on function public.admin_archive(uuid, text), public.admin_unarchive(uuid, text) to authenticated;

select 'Archive only: ready' as result;

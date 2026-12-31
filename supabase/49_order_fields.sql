-- 49_order_fields.sql  (roles and routing, phase 5)
-- Two gaps the role tests found. Neither was used by the website.
-- 1. An admin with only Orders or Payments could write the money and date fields of an order straight into the table: the
--    house share, the booster's share, the split and its lock, and the completion date (which starts the payout clock).
--    A direct write now leaves them as they are. The site's buttons call functions, and those work as before.
-- 2. Somebody who is a booster or a team leader now, and once ordered here as a client, could read the whole row of that
--    order, with the staff notes and the house share. They keep the order in "My orders", like every other client.
-- Needs 48. Safe to run twice. No table, column, policy or row is removed.

do $$ begin
  if to_regprocedure('public.team_orders(int)') is null then
    raise exception 'Run 48_team_desk_and_pay_place.sql first'; end if;
end $$;

-- ═══ 1. fields only the functions set ══════════════════════════════════

-- Not "security definer" on purpose: current_user is then "authenticated" for a write from a browser, and the owner of the
-- function for a write made by one of our functions. The name sorts before every other trigger of the table, so the
-- values those triggers set themselves (completed_at when an order is finished) stay.
create or replace function public.orders_direct_fields() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated', 'anon') then return new; end if;
  new.house_percent := old.house_percent; new.share_percent := old.share_percent; new.share_base := old.share_base;
  new.runs := old.runs; new.seats := old.seats; new.split_mode := old.split_mode; new.leftover_mode := old.leftover_mode;
  new.split_locked_at := old.split_locked_at; new.run_type := old.run_type; new.source := old.source;
  new.currency := old.currency; new.orig_price := old.orig_price; new.fx_rate := old.fx_rate;
  new.imported := old.imported; new.import_key := old.import_key;
  new.completed_at := old.completed_at; new.paid_at := old.paid_at;
  new.requested_team := old.requested_team; new.fulfil_team := old.fulfil_team;                -- route_order (Routing)
  new.discord_channel_id := old.discord_channel_id; new.discord_message_id := old.discord_message_id;
  return new;
end $$;
drop trigger if exists orders_00_direct_fields on public.orders;
create trigger orders_00_direct_fields before update on public.orders for each row execute function public.orders_direct_fields();

-- ═══ 2. the order row is for people with an order permission ═══════════

-- 48 still let the client of the order in. Plain clients never got the row (my_orders and order_view_code give them their
-- order without the staff notes and the house share), so this only touched clients who are in a team now.
create or replace function public.order_booster_own_job(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_assigned uuid, p_client uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is null or public.can_view_orders() $$;

revoke all on function public.orders_direct_fields() from public, anon, authenticated;

notify pgrst, 'reload schema';

select 'roles phase 5 ready: order fields are set by the functions only' as result;

-- 21_no_zero_orders.sql: no more $0 orders for services without a fixed price (george, 2026-12-11).
-- Needs 19 (payment before service) and 20 (admin closeout). Additive and safe to run twice:
-- one new trigger on orders and one new function. Nothing is dropped, renamed or deleted, and no existing data is changed.
--
-- Why: some services have no fixed price ("from $X", or an empty price). Ordering one made a line with no price, so the
-- order total could be $0. Since 19 an unpaid order can't start, so such an order could never be paid or started.
--
-- What changes:
--   * A customer order (checkout, homepage form with services, the chat bot's cart) is refused when a service line has
--     no price. The website shows "Ask for a price" instead, which opens the support chat with the service named.
--   * Staff answer in the support inbox and create the order with a price they set: chat_quote_order(). Only the owner,
--     a full admin, or an admin with the Orders or Catalog permission can set a price. The price is written into the
--     order and into its history ("Price set in chat by …").
--   * Requests without any service (the homepage "describe what you need" form) are still accepted as before.
--   * Imported history orders are never touched.

-- ── who may set a price on a quoted order ──
create or replace function public.can_quote_orders() returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.can_close_orders() or public.has_perm('catalog')) $$;

-- ── every new order: fill a staff quote, or refuse lines without a price ──
create or replace function public.orders_need_prices() returns trigger
language plpgsql security definer set search_path = public as $$
declare q text := coalesce(current_setting('app.quote_price', true), ''); qp numeric; sub numeric;
begin
  if coalesce(new.imported, false) or jsonb_typeof(new.items) <> 'array' then return new; end if;

  -- a price set by staff in the support inbox (chat_quote_order); checked again here, never trusted from the session alone
  if q <> '' and public.can_quote_orders() then
    qp := q::numeric;
    select coalesce(jsonb_agg(case when l ? 'run' or l->>'price' is not null then l else l || jsonb_build_object('price', qp, 'quoted', true) end), '[]'::jsonb)
      into new.items from jsonb_array_elements(new.items) l;
    select coalesce(sum((l->>'price')::numeric * coalesce((l->>'qty')::int, 1)), 0) into sub from jsonb_array_elements(new.items) l where l->>'price' is not null;
    new.subtotal := sub;
    new.total := round(sub * (100 - coalesce(new.discount_percent, 0)) / 100.0, 2);
  end if;

  if exists (select 1 from jsonb_array_elements(new.items) l where not (l ? 'run') and l->>'price' is null) then
    raise exception 'This service has no fixed price yet. Press "Ask for a price" and we will send you a price in the chat';
  end if;
  return new;
end $$;
drop trigger if exists orders_need_prices on public.orders;
create trigger orders_need_prices before insert on public.orders for each row execute function public.orders_need_prices();

-- ── staff: create an order from a support chat with a price they set ──
-- p_items: the same lines as chat_create_order ({id, qty, opts, game}). p_price: price per unit in USD for every line that
-- has no fixed price. Lines that do have a catalog price keep it.
create or replace function public.chat_quote_order(p_thread uuid, p_items jsonb, p_price numeric, p_notes text default '', p_discount text default null, p_discord text default null)
returns text language plpgsql security definer set search_path = public as $$
declare oc text; o public.orders;
begin
  perform public.chat_need();
  if not public.can_quote_orders() then raise exception 'Only an admin with the Orders or Catalog permission can set a price'; end if;
  if p_price is null or p_price <= 0 or p_price > 100000 then raise exception 'Enter a price between 0.01 and 100000'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Pick the service first'; end if;
  perform set_config('app.quote_price', round(p_price, 2)::text, true);
  begin
    oc := public.chat_create_order(p_thread, p_items, p_notes, p_discount, p_discord);
  exception when others then
    perform set_config('app.quote_price', '', true);
    raise;
  end;
  perform set_config('app.quote_price', '', true);
  select * into o from public.orders where code = oc;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, public.chat_staff_name(), 'quote', 'Price set in chat by ' || public.chat_staff_name() || ': $' || to_char(round(p_price, 2), 'FM999999990.00') || ' per unit');
  return oc;
end $$;

-- ── grants ──
revoke all on function public.can_quote_orders(), public.orders_need_prices(), public.chat_quote_order(uuid, jsonb, numeric, text, text, text) from public, anon;
grant execute on function public.can_quote_orders(), public.chat_quote_order(uuid, jsonb, numeric, text, text, text) to authenticated;
revoke all on function public.orders_need_prices() from authenticated;

select 'No more $0 orders: services without a price are quoted in the chat' as result;

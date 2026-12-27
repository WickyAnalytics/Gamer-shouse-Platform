-- 45_points_at_checkout.sql: a client can pay part of an unpaid BOOSTING order with boosting points.
-- Needs 22, 32, 40 and 44. Safe to run twice. Nothing is dropped. It re-creates five functions, each as the same text plus the
-- points lines (orders_guard, calc_shares, ledger_book, job_earnings, and the two refund-points functions from 44).
--
-- Owner decisions (2026-12-28):
--   * who pays: THE HOUSE. The booster is still paid on the full price before points; the client pays less, the house keeps less.
--   * cap: points can pay for at most 50% of one order (setting points_settings.max_percent_boosting), so an order is never free.
--   * boosting points only. Marketplace points are NOT spendable yet (a seller would otherwise take the cut: needs the owner's OK).
-- How it works: orders.total is the amount the client pays (payments, refunds and PayPal already read it). orders.points_value is
-- the part points paid. "price before points" = total + points_value. The booster share, the ledger and the hub use that.
-- The client uses points on an order that is still unpaid and has no payment started at the provider. They can take them back
-- until it is paid. A cancelled unpaid order gives the points back. A full refund gives back the points too.

alter table public.orders add column if not exists points_used int not null default 0;
alter table public.orders add column if not exists points_value numeric(12,2) not null default 0;
alter table public.points_settings add column if not exists max_percent_boosting numeric not null default 50 check (max_percent_boosting between 0 and 100);

-- two more kinds of movement: spend (points used on an order) and return (points given back)
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid = 'public.client_points'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%earn%' loop
    execute format('alter table public.client_points drop constraint %I', c);
  end loop;
  alter table public.client_points add constraint client_points_kind_check check (kind in ('earn', 'reverse', 'spend', 'return'));
end $$;

-- ═══ the guard: same as 22's, plus "app.points" lets the two points functions change the total of an UNPAID order ═══
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
        market boolean := coalesce(current_setting('app.market', true), '') = '1';
        pts boolean := coalesce(current_setting('app.points', true), '') = '1';   -- 45: the points functions may change the total of an unpaid order
begin
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  if not pts then new.total := old.total; new.points_used := old.points_used; new.points_value := old.points_value; end if;
  new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at; new.client_id := old.client_id;
  new.kind := old.kind;
  if coalesce(current_setting('app.confirm', true), '') <> '1' then new.client_confirmed_at := old.client_confirmed_at; end if;
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and not market and not pts and coalesce(current_setting('app.confirm', true), '') <> '1' and not (public.is_team_admin(old.team_id) or public.has_perm('orders')) then
    if new.archived is distinct from old.archived or (new.status = 'cancelled' and old.status <> 'cancelled') then
      raise exception 'Only an admin can cancel or archive orders';
    end if;
    if not routing and not public.is_team_staff(old.team_id) and old.fulfil_team is null and not public.has_perm('payments') then
      raise exception 'Accept this order first';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;

-- 06's calc_shares (the hub): the pool is the price before points
create or replace function public.calc_shares(p_order uuid)
returns table(b_id uuid, b_done numeric, b_share numeric, b_full boolean)
language plpgsql stable set search_path = public as $$
declare o public.orders; hp numeric; pool numeric; n int; sd numeric; seats numeric; lft numeric; fin int;
begin
  select * into o from public.orders where id = p_order; if not found then return; end if;
  select count(*), coalesce(sum(case when o.split_mode = 'units' then s.done else least(s.done, o.runs) end), 0) into n, sd from public.order_shares s where s.order_id = p_order;
  if n = 0 then return; end if;
  hp := coalesce(o.house_percent, (select t.house_percent from public.teams t where t.id = coalesce(o.fulfil_team, o.team_id)), 0);
  pool := (o.total + coalesce(o.points_value, 0)) * (1 - hp / 100);   -- 45: price before points
  if o.split_mode = 'manual' then
    return query select s.booster_id, s.done, coalesce(s.manual_amount, 0), s.done >= o.runs from public.order_shares s where s.order_id = p_order; return;
  end if;
  if o.split_mode = 'units' then
    return query select s.booster_id, s.done, case when sd > 0 then pool * s.done / sd else 0 end, s.done >= o.runs from public.order_shares s where s.order_id = p_order; return;
  end if;
  seats := case when o.seats > 0 then o.seats else n end;
  lft := greatest(pool - sd * pool / (seats * o.runs), 0);
  select count(*) into fin from public.order_shares s where s.order_id = p_order and s.done >= o.runs;
  return query select s.booster_id, s.done,
    pool / seats * least(s.done, o.runs) / o.runs
      + case when o.leftover_mode = 'finishers' and fin > 0 and s.done >= o.runs then lft / fin
             when o.leftover_mode = 'pro_rata' and sd > 0 then lft * least(s.done, o.runs) / sd else 0 end,
    s.done >= o.runs
  from public.order_shares s where s.order_id = p_order;
end $$;

-- 32's ledger_book: the booster earns on the price before points; the house commission is what is left after paying out the points
create or replace function public.ledger_book(o public.orders, p_by uuid default null) returns boolean
language plpgsql security definer set search_path = public as $$
declare who uuid := public.ledger_payee(o); pct numeric := public.ledger_percent(o); earn numeric; com numeric; base numeric := o.total + coalesce(o.points_value, 0);
begin
  if who is null or o.status <> 'completed' or o.payment_status <> 'paid' or coalesce(o.total, 0) <= 0 then return false; end if;
  if public.ledger_net(o.id, 'booster') <> 0 then return false; end if;
  earn := round(base * (1 - pct / 100), 2);   -- 45: price before points, the house pays the points
  com := round(base - earn - coalesce(o.points_value, 0), 2);   -- the house keeps its cut minus the points it paid
  if earn > 0 then
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, percent, note, by_user)
      values (o.id, 'earning', 'booster', who, earn, pct, 'Order completed', p_by);
  end if;
  if com > 0 then
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, percent, note, by_user)
      values (o.id, 'commission', 'house', null, com, pct, 'Order completed', p_by);
  end if;
  return earn > 0 or com > 0;
end $$;

-- 40's job_earnings: the same
create or replace function public.job_earnings(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select round((o.total + coalesce(o.points_value, 0)) * case
    when o.share_percent is not null and o.assigned_to is null and o.house_percent = 100 - o.share_percent and auth.uid() is not null
      then public.booster_share_of(auth.uid(), o.share_base) / 100
    else 1 - public.ledger_percent(o) / 100 end, 2) $$;



-- ═══ the money side: the booster, the ledger and the hub work from the price BEFORE points (the house pays the points) ═══
-- price before points = total + points_value (points_value is 0 on every order that did not use points, so nothing changes for them)

-- ═══ 44's two refund functions: the same, but they only look at earn/reverse rows, and a full refund gives spent points back ═══
create or replace function public.orders_client_points_refund() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record; spent int;
begin
  for r in select user_id, pool, sum(delta) as left_over from public.client_points where order_id = new.id and kind in ('earn', 'reverse') group by user_id, pool having sum(delta) > 0 loop
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (r.user_id, r.pool, -r.left_over, 'reverse', new.id, 'full', 'Order refunded') on conflict (order_id, kind, ref) do nothing;
  end loop;
  -- points the client spent on this order come back (once)
  for r in select user_id, pool, -sum(delta) as used from public.client_points where order_id = new.id and kind in ('spend', 'return') group by user_id, pool having sum(delta) < 0 loop
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (r.user_id, r.pool, r.used, 'return', new.id, 'refund', 'Order refunded: your points are back') on conflict (order_id, kind, ref) do nothing;
  end loop;
  return new;
end $$;

create or replace function public.refunds_client_points() returns trigger
language plpgsql security definer set search_path = public as $$
declare o public.orders; earned int; held int; take int; pool_ text; uid uuid;
begin
  if not new.partial then return new; end if;
  select * into o from public.orders where id = new.order_id;
  if not found or coalesce(o.total, 0) <= 0 then return new; end if;
  select user_id, pool, sum(delta) filter (where kind = 'earn'), sum(delta) into uid, pool_, earned, held
    from public.client_points where order_id = o.id and kind in ('earn', 'reverse') group by user_id, pool limit 1;
  if uid is null or coalesce(held, 0) <= 0 then return new; end if;
  take := least(held, round(earned * new.amount / o.total)::int);
  if take > 0 then
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (uid, pool_, -take, 'reverse', o.id, new.id::text, 'Part of the order refunded') on conflict (order_id, kind, ref) do nothing;
  end if;
  return new;
end $$;

-- ═══ what a client can do on one of their orders ═══
create or replace function public.order_points_quote(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); o public.orders; st public.points_settings; bal int; rate numeric; cap numeric; maxp int; busy boolean;
begin
  if uid is null then return null; end if;
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and client_id = uid;
  if not found then return null; end if;
  select * into st from public.points_settings where id = 1;
  bal := coalesce((select sum(delta) from public.client_points where user_id = uid and pool = 'boosting'), 0);
  rate := st.boosting_per_1000 / 1000;
  busy := exists (select 1 from public.payments p where p.order_id = o.id and (p.provider_txn is not null or p.status in ('paid', 'partial')));
  cap := round((o.total + o.points_value) * st.max_percent_boosting / 100, 2) - o.points_value;   -- room left under the cap
  maxp := case when rate > 0 then (floor(least(greatest(cap, 0) / rate, bal) / 100) * 100)::int else 0 end;
  return jsonb_build_object(
    'can_use', o.kind = 'boost' and o.payment_status = 'unpaid' and o.status in ('pending', 'in_progress') and o.points_used = 0 and not busy and maxp >= 100,
    'can_release', o.points_used > 0 and o.payment_status = 'unpaid' and not busy,
    'balance', bal, 'per_1000', st.boosting_per_1000, 'max_percent', st.max_percent_boosting,
    'max_points', maxp, 'max_value', round(maxp * rate, 2),
    'used_points', o.points_used, 'used_value', o.points_value, 'total', o.total);
end $$;

-- use points on an unpaid order: the total drops by their value, the points are taken from the balance now
create or replace function public.order_use_points(p_code text, p_points int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); o public.orders; q jsonb; val numeric;
begin
  if uid is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and client_id = uid for update;
  if not found then raise exception 'This order is not in your account'; end if;
  if o.kind <> 'boost' then raise exception 'Points can only be used on boosting orders for now'; end if;
  q := public.order_points_quote(o.code);
  if not coalesce((q->>'can_use')::boolean, false) then
    raise exception 'Points cannot be used on this order (it must be unpaid, with no payment started, and you need at least 100 points)'; end if;
  if p_points is null or p_points < 100 or p_points % 100 <> 0 then raise exception 'Use points in steps of 100'; end if;
  if p_points > (q->>'max_points')::int then raise exception 'You can use at most % points on this order', q->>'max_points'; end if;
  val := round(p_points * (q->>'per_1000')::numeric / 1000, 2);
  insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
    values (uid, 'boosting', -p_points, 'spend', o.id, (select count(*) from public.client_points x where x.order_id = o.id and x.kind = 'spend')::text, p_points || ' points = $' || val || ' off');
  perform set_config('app.points', '1', true);
  update public.orders set total = total - val, points_used = p_points, points_value = val where id = o.id;
  perform set_config('app.points', '', true);
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, 'Client', 'points', 'Used ' || p_points || ' points ($' || val || ' off)');
  return public.order_points_quote(o.code);
end $$;

-- change your mind before paying: the price goes back up, the points come back
create or replace function public.order_points_release(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); o public.orders; q jsonb;
begin
  if uid is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and client_id = uid for update;
  if not found then raise exception 'This order is not in your account'; end if;
  q := public.order_points_quote(o.code);
  if not coalesce((q->>'can_release')::boolean, false) then raise exception 'There are no points to take back on this order'; end if;
  insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
    values (uid, 'boosting', o.points_used, 'return', o.id, 'undo' || (select count(*) from public.client_points x where x.order_id = o.id and x.kind = 'return')::text, 'You took your points back');
  perform set_config('app.points', '1', true);
  update public.orders set total = total + o.points_value, points_used = 0, points_value = 0 where id = o.id;
  perform set_config('app.points', '', true);
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, 'Client', 'points', 'Took back ' || o.points_used || ' points');
  return public.order_points_quote(o.code);
end $$;

-- a cancelled order that was never paid gives its points back
create or replace function public.orders_points_cancel() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select user_id, pool, -sum(delta) as used from public.client_points where order_id = new.id and kind in ('spend', 'return') group by user_id, pool having sum(delta) < 0 loop
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (r.user_id, r.pool, r.used, 'return', new.id, 'cancel', 'Order cancelled: your points are back') on conflict (order_id, kind, ref) do nothing;
  end loop;
  return new;
end $$;
drop trigger if exists orders_points_cancel on public.orders;
create trigger orders_points_cancel after update of status on public.orders
  for each row when (old.status is distinct from 'cancelled' and new.status = 'cancelled' and new.payment_status = 'unpaid' and new.points_used > 0)
  execute function public.orders_points_cancel();

revoke all on function public.orders_points_cancel(), public.orders_client_points_refund(), public.refunds_client_points() from public, anon, authenticated;
revoke all on function public.order_points_quote(text), public.order_use_points(text, int), public.order_points_release(text) from public, anon;
grant execute on function public.order_points_quote(text), public.order_use_points(text, int), public.order_points_release(text) to authenticated;

select 'points at checkout ready: boosting only, up to ' || s.max_percent_boosting || '% of an order, the house pays' as result from public.points_settings s where s.id = 1;

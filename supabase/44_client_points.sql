-- 44_client_points.sql: client ranks (Bronze to Diamond, by lifetime spend) and points earned on orders.
-- Needs 04, 22, 33 and 39. Additive and safe to run twice: new tables, new functions, two new triggers. Nothing is
-- dropped or replaced, and no order, price or payment changes.
--
-- Owner decisions:
--   * ONE rank for boosting and the marketplace together, from lifetime spend (what the client paid, minus refunds):
--       Bronze 0 · Silver 100 · Gold 300 · Platinum 2000 · Diamond 10000 (USD)
--   * points per $1 by rank: Bronze 10 · Silver 20 · Gold 30 · Platinum 40 · Diamond 50
--   * SEPARATE balances: boosting points and marketplace points
--   * worth: 1000 points = $1.00 on boosting, $0.50 on the marketplace (stored here; spending points at checkout is a later step)
-- Points are earned when an order is CONFIRMED (the client confirmed, an admin confirmed for them, or the protection time ran out;
-- marketplace orders when the buyer confirms). Only orders confirmed after this file runs earn points; old orders still count
-- toward the rank. A full refund takes the order's points back, a partial refund takes back the same share of them.
-- The rate is the rank the client had BEFORE this order.

create table if not exists public.client_rank_tiers (
  rank             text primary key,
  label            text not null,
  min_spend        numeric not null check (min_spend >= 0),
  points_per_dollar int not null check (points_per_dollar >= 0),
  sort             int not null
);
alter table public.client_rank_tiers enable row level security;   -- no policies: read through my_client_status()
insert into public.client_rank_tiers(rank, label, min_spend, points_per_dollar, sort) values
  ('bronze', 'Bronze', 0, 10, 1), ('silver', 'Silver', 100, 20, 2), ('gold', 'Gold', 300, 30, 3),
  ('platinum', 'Platinum', 2000, 40, 4), ('diamond', 'Diamond', 10000, 50, 5)
  on conflict (rank) do nothing;

create table if not exists public.points_settings (
  id                int primary key default 1 check (id = 1),
  boosting_per_1000 numeric not null default 1.00 check (boosting_per_1000 >= 0),
  market_per_1000   numeric not null default 0.50 check (market_per_1000 >= 0)
);
alter table public.points_settings enable row level security;
insert into public.points_settings(id) values (1) on conflict (id) do nothing;

create table if not exists public.client_points (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  pool       text not null check (pool in ('boosting', 'market')),
  delta      int not null check (delta <> 0),
  kind       text not null check (kind in ('earn', 'reverse')),
  order_id   uuid references public.orders(id) on delete set null,
  ref        text not null default '',
  note       text check (char_length(note) <= 200),
  created_at timestamptz not null default now(),
  unique (order_id, kind, ref)
);
create index if not exists client_points_user on public.client_points(user_id, created_at desc);
alter table public.client_points enable row level security;       -- no policies: read through my_client_status()

-- what the client has really paid: paid orders minus the part refunded by hand or by PayPal
create or replace function public.client_spend(p_user uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select greatest(0, coalesce((select sum(o.total) from public.orders o where o.client_id = p_user and o.payment_status = 'paid'), 0)
    - coalesce((select sum(r.amount) from public.refunds r join public.orders o on o.id = r.order_id
                 where o.client_id = p_user and o.payment_status = 'paid' and r.status = 'done'), 0)) $$;

create or replace function public.client_rank_for(p_spend numeric) returns public.client_rank_tiers
language sql stable security definer set search_path = public as $$
  select t from public.client_rank_tiers t where t.min_spend <= coalesce(p_spend, 0) order by t.min_spend desc limit 1 $$;

-- earn: an order is confirmed
create or replace function public.orders_client_points() returns trigger
language plpgsql security definer set search_path = public as $$
declare t public.client_rank_tiers; pts int; before numeric;
begin
  if new.client_id is null or new.payment_status <> 'paid' or coalesce(new.total, 0) <= 0 then return new; end if;
  before := greatest(0, public.client_spend(new.client_id) - new.total);   -- what they had paid before this order
  t := public.client_rank_for(before);
  pts := floor(new.total * t.points_per_dollar);
  if pts > 0 then
    insert into public.client_points(user_id, pool, delta, kind, order_id, note)
      values (new.client_id, case when new.kind = 'market' then 'market' else 'boosting' end, pts, 'earn', new.id, t.label || ' · ' || t.points_per_dollar || ' points per $1')
      on conflict (order_id, kind, ref) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists orders_client_points on public.orders;
create trigger orders_client_points after update of client_confirmed_at on public.orders
  for each row when (old.client_confirmed_at is null and new.client_confirmed_at is not null) execute function public.orders_client_points();

-- a full refund takes back everything this order still holds
create or replace function public.orders_client_points_refund() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select user_id, pool, sum(delta) as left_over from public.client_points where order_id = new.id group by user_id, pool having sum(delta) > 0 loop
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (r.user_id, r.pool, -r.left_over, 'reverse', new.id, 'full', 'Order refunded') on conflict (order_id, kind, ref) do nothing;
  end loop;
  return new;
end $$;
drop trigger if exists orders_client_points_refund on public.orders;
create trigger orders_client_points_refund after update of payment_status on public.orders
  for each row when (old.payment_status is distinct from 'refunded' and new.payment_status = 'refunded') execute function public.orders_client_points_refund();

-- a partial refund takes back the same share of the points
create or replace function public.refunds_client_points() returns trigger
language plpgsql security definer set search_path = public as $$
declare o public.orders; earned int; held int; take int; pool_ text; uid uuid;
begin
  if not new.partial then return new; end if;
  select * into o from public.orders where id = new.order_id;
  if not found or coalesce(o.total, 0) <= 0 then return new; end if;
  select user_id, pool, sum(delta) filter (where kind = 'earn'), sum(delta) into uid, pool_, earned, held
    from public.client_points where order_id = o.id group by user_id, pool limit 1;
  if uid is null or coalesce(held, 0) <= 0 then return new; end if;
  take := least(held, round(earned * new.amount / o.total)::int);
  if take > 0 then
    insert into public.client_points(user_id, pool, delta, kind, order_id, ref, note)
      values (uid, pool_, -take, 'reverse', o.id, new.id::text, 'Part of the order refunded') on conflict (order_id, kind, ref) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists refunds_client_points on public.refunds;
drop trigger if exists refunds_client_points_i on public.refunds;
create trigger refunds_client_points_i after insert on public.refunds
  for each row when (new.status = 'done') execute function public.refunds_client_points();
drop trigger if exists refunds_client_points_u on public.refunds;
create trigger refunds_client_points_u after update of status on public.refunds
  for each row when (old.status is distinct from 'done' and new.status = 'done') execute function public.refunds_client_points();

-- the signed-in client's rank, spend, points and last movements
create or replace function public.my_client_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); sp numeric; cur public.client_rank_tiers; nxt public.client_rank_tiers; st public.points_settings;
begin
  if uid is null then return null; end if;
  sp := public.client_spend(uid);
  cur := public.client_rank_for(sp);
  select * into nxt from public.client_rank_tiers where min_spend > sp order by min_spend limit 1;
  select * into st from public.points_settings where id = 1;
  return jsonb_build_object(
    'spend', round(sp, 2),
    'rank', cur.rank, 'label', cur.label, 'rate', cur.points_per_dollar,
    'next_label', nxt.label, 'next_at', nxt.min_spend,
    'boosting_points', coalesce((select sum(delta) from public.client_points where user_id = uid and pool = 'boosting'), 0),
    'market_points', coalesce((select sum(delta) from public.client_points where user_id = uid and pool = 'market'), 0),
    'boosting_per_1000', st.boosting_per_1000, 'market_per_1000', st.market_per_1000,
    'tiers', (select jsonb_agg(jsonb_build_object('rank', t.rank, 'label', t.label, 'min_spend', t.min_spend, 'rate', t.points_per_dollar) order by t.sort) from public.client_rank_tiers t),
    'history', coalesce((select jsonb_agg(jsonb_build_object('at', h.created_at, 'pool', h.pool, 'delta', h.delta, 'note', h.note, 'code', x.code) order by h.created_at desc)
        from (select * from public.client_points where user_id = uid order by created_at desc limit 20) h left join public.orders x on x.id = h.order_id), '[]'::jsonb));
end $$;

revoke all on function public.client_spend(uuid), public.client_rank_for(numeric), public.orders_client_points(), public.orders_client_points_refund(),
  public.refunds_client_points() from public, anon, authenticated;
revoke all on function public.my_client_status() from public, anon;
grant execute on function public.my_client_status() to authenticated;

select 'client points ready: ' || (select count(*) from public.client_rank_tiers) || ' ranks, 1000 points = $' || s.boosting_per_1000 || ' boosting / $' || s.market_per_1000 || ' market' as result
  from public.points_settings s where s.id = 1;

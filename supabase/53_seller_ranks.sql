-- 53_seller_ranks.sql  (owner's decisions of 2026-12-19)
-- 1. SELLER RANKS. A seller's rank comes from their completed sales of the last 60 days and moves by itself:
--      Bronze from $0 8.99% · Silver from $1000 7.99% · Gold from $3000 6.99% · Ruby from $6000 5.99% · Diamond from $15000 4.99%
--    The rank decides the commission of a NEW sale; a sale that exists keeps its own. A seller's "own commission" still wins.
-- 2. WITHDRAWAL FEE. Every payout to a seller costs 2% + $1 (Ruby and Diamond 1.5% + $1), by the rank on the day of the payout.
-- 3. A payout is recorded only for the exact amount the admin saw and sent (a sale that completed meanwhile is not lost).
-- The numbers can be changed on Members, Marketplace, "Commission & protection". Boosters and boosting orders are not touched.
-- Needs 52. Safe to run twice (changed numbers stay). No table, column, policy or row is removed.

do $$ begin
  if to_regprocedure('public.my_identity()') is null then raise exception 'Run 52_identity_check_first_access.sql first'; end if;
end $$;

create table if not exists public.seller_ranks (
  rank               text primary key check (rank in ('bronze', 'silver', 'gold', 'ruby', 'diamond')),
  sort               int not null unique,
  min_sales          numeric not null check (min_sales >= 0),
  commission_percent numeric not null check (commission_percent >= 0 and commission_percent < 100),
  fee_percent        numeric not null check (fee_percent >= 0 and fee_percent <= 50),
  fee_fixed          numeric not null check (fee_fixed >= 0 and fee_fixed <= 100),
  updated_at         timestamptz not null default now()
);
insert into public.seller_ranks(rank, sort, min_sales, commission_percent, fee_percent, fee_fixed) values
  ('bronze', 1, 0, 8.99, 2, 1), ('silver', 2, 1000, 7.99, 2, 1), ('gold', 3, 3000, 6.99, 2, 1), ('ruby', 4, 6000, 5.99, 1.5, 1), ('diamond', 5, 15000, 4.99, 1.5, 1)
on conflict (rank) do nothing;
alter table public.seller_ranks enable row level security;
revoke all on public.seller_ranks from anon, authenticated;   -- only through the functions below

-- "amount" stays what the seller really gets; these say where it came from (older payouts: empty = no fee)
alter table public.seller_payouts add column if not exists gross numeric;
alter table public.seller_payouts add column if not exists fee numeric not null default 0;
alter table public.seller_payouts add column if not exists rank text;

create or replace function public.seller_sales_60(p_user uuid) returns numeric
language sql stable security definer set search_path = public as $$
  -- money that went back to the buyer does not count
  select coalesce(sum(greatest(0, d.gross - coalesce((select sum(r.amount) from public.refunds r where r.order_id = d.order_id and r.status = 'done'), 0))), 0)
    from public.market_deals d where d.seller_id = p_user and d.state = 'completed' and d.completed_at > now() - interval '60 days' $$;
create or replace function public.seller_rank_of(p_user uuid) returns public.seller_ranks
language sql stable security definer set search_path = public as $$
  select r.* from public.seller_ranks r where r.min_sales <= public.seller_sales_60(p_user) order by r.sort desc limit 1 $$;
create or replace function public.seller_commission(p_user uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select commission_percent from public.sellers where user_id = p_user), (public.seller_rank_of(p_user)).commission_percent) $$;
create or replace function public.seller_available(p_user uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(d.seller_amount), 0) from public.market_deals d where d.seller_id = p_user and d.state = 'completed' and d.payout_id is null
     and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending') $$;
-- what a payout of this amount costs; never more than the amount
create or replace function public.seller_payout_fee(p_user uuid, p_amount numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select case when p_amount > 0 then least(p_amount, round(p_amount * r.fee_percent / 100 + r.fee_fixed, 2)) else 0 end from public.seller_rank_of(p_user) r $$;
create or replace function public.seller_rank_json(p_user uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('rank', r.rank, 'sales_60', public.seller_sales_60(p_user), 'commission_percent', r.commission_percent, 'fee_percent', r.fee_percent, 'fee_fixed', r.fee_fixed)
    from public.seller_rank_of(p_user) r $$;

create or replace function public.seller_ranks_get() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_agg(jsonb_build_object('rank', rank, 'min_sales', min_sales, 'commission_percent', commission_percent, 'fee_percent', fee_percent, 'fee_fixed', fee_fixed) order by sort)
    from public.seller_ranks $$;
-- all five ranks at once, so the steps always fit together
create or replace function public.seller_ranks_save(p_ranks jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb := public.seller_ranks_get();
begin
  if not (public.is_owner() or public.has_perm('settings')) then raise exception 'You need the Settings permission'; end if;
  if jsonb_typeof(p_ranks) is distinct from 'array' or jsonb_array_length(p_ranks) <> 5
     or (select count(distinct x.rank) from jsonb_to_recordset(p_ranks) x(rank text) join public.seller_ranks r on r.rank = x.rank) <> 5 then raise exception 'Send all five ranks'; end if;
  if exists (select 1 from jsonb_to_recordset(p_ranks) x(rank text, min_sales numeric, commission_percent numeric, fee_percent numeric, fee_fixed numeric)
      where x.min_sales is null or x.min_sales < 0 or x.min_sales = 'NaN' or x.commission_percent is null or x.commission_percent not between 0 and 99
         or x.fee_percent is null or x.fee_percent not between 0 and 50 or x.fee_fixed is null or x.fee_fixed not between 0 and 100) then
    raise exception 'Commission must be 0 to 99%%, the withdrawal fee 0 to 50%% and $0 to $100'; end if;
  if (select x.min_sales from jsonb_to_recordset(p_ranks) x(rank text, min_sales numeric) where x.rank = 'bronze') <> 0 then raise exception 'Bronze starts at $0'; end if;
  if exists (select 1 from (select x.min_sales, lag(x.min_sales) over (order by r.sort) as prev from jsonb_to_recordset(p_ranks) x(rank text, min_sales numeric)
      join public.seller_ranks r on r.rank = x.rank) z where z.prev is not null and z.min_sales <= z.prev) then raise exception 'Every rank must start above the rank before it'; end if;
  update public.seller_ranks r set min_sales = round(x.min_sales, 2), commission_percent = round(x.commission_percent, 2), fee_percent = round(x.fee_percent, 2), fee_fixed = round(x.fee_fixed, 2), updated_at = now()
    from jsonb_to_recordset(p_ranks) x(rank text, min_sales numeric, commission_percent numeric, fee_percent numeric, fee_fixed numeric) where r.rank = x.rank;
  perform public.audit('market.ranks.save', 'seller_ranks', 'all', before, public.seller_ranks_get());
  return public.seller_ranks_get();
end $$;

-- ═══ a new sale takes the commission of the seller's rank ═══════════════

create or replace function public.market_buy(p_captcha text, p_listing uuid, p_qty int, p_name text, p_discord text, p_notes text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare l public.market_listings; c public.market_categories; g public.market_games; s public.sellers; st public.market_settings; t public.teams;
        q int; gross numeric; pct numeric; sp jsonb; code text; oid uuid; n int := 0; em text;
begin
  if auth.uid() is null then raise exception 'Sign in to buy on the marketplace'; end if;
  select email into em from auth.users where id = auth.uid() and email_confirmed_at is not null;
  if em is null then raise exception 'Confirm your e-mail address first'; end if;
  perform public.market_tick();
  select * into t from public.teams where is_host limit 1;
  if public.captcha_applies(t.id) then perform public.captcha_use(p_captcha, 'order'); end if;
  if coalesce(trim(p_name), '') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if char_length(coalesce(p_discord, '')) > 120 or char_length(coalesce(p_notes, '')) > 3000 then raise exception 'Some text is too long'; end if;
  select * into l from public.market_listings where id = p_listing for update;
  if not found or not public.market_listing_live(l) then raise exception 'This offer is no longer available. Please refresh the page'; end if;
  if l.seller_id = auth.uid() then raise exception 'You cannot buy your own offer'; end if;
  q := coalesce(p_qty, l.min_qty);
  if q < l.min_qty then raise exception 'The minimum for this offer is %', l.min_qty; end if;
  if l.max_qty is not null and q > l.max_qty then raise exception 'The maximum for this offer is %', l.max_qty; end if;
  if q > l.stock then raise exception 'Only % left', l.stock; end if;
  if (select count(*) from public.market_deals where buyer_id = auth.uid() and state = 'awaiting_payment') >= 5 then
    raise exception 'You have 5 unpaid marketplace orders. Pay or cancel one first'; end if;
  select * into c from public.market_categories where id = l.category_id;
  select * into g from public.market_games where slug = c.game;
  select * into s from public.sellers where user_id = l.seller_id;
  select * into st from public.market_settings where id = 1;
  gross := round(l.price * q, 2);
  pct := public.seller_commission(l.seller_id);   -- 53: by rank
  sp := public.market_split(gross, pct);
  loop
    code := 'MK-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, game, game_name, category, customer_name, discord, email, items, total, subtotal, notes, payment_plan, kind)
      values (auth.uid(), code, t.id, g.slug, g.name, c.name, trim(p_name), nullif(trim(p_discord), ''), em,
              jsonb_build_array(jsonb_build_object('listing', l.id, 'title', l.title, 'category', c.name, 'qty', q, 'price', l.price, 'unit', c.unit, 'seller', s.display_name)),
              gross, gross, nullif(trim(p_notes), ''), 'upfront', 'market')
      returning id into oid;
      exit;
    exception when unique_violation then n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  insert into public.market_deals(order_id, listing_id, seller_id, buyer_id, qty, unit_price, gross, commission_percent, commission, seller_amount)
    values (oid, l.id, l.seller_id, auth.uid(), q, l.price, gross, pct, (sp->>'commission')::numeric, (sp->>'seller')::numeric);
  -- stock is held for this order until it is paid, cancelled, or not paid in time
  update public.market_listings set stock = stock - q where id = l.id;
  return code;
end $$;

-- ═══ payouts with the withdrawal fee ═══════════════════════════════════

-- p_expected: what the admin saw and sent to the seller (after the fee). If it changed meanwhile nothing is recorded.
create or replace function public.market_pay_seller(p_seller uuid, p_expected numeric, p_method text, p_reference text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g numeric; f numeric; rk text; pid uuid;
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission'; end if;
  if p_seller = auth.uid() and not (public.is_owner() and char_length(trim(coalesce(p_note, ''))) >= 5) then raise exception 'You cannot record your own payout. Another admin must do it (the owner can, with a written note)'; end if;
  perform 1 from public.sellers where user_id = p_seller for update;   -- one payout at a time
  perform 1 from public.market_deals where seller_id = p_seller and state = 'completed' and payout_id is null for update;
  g := public.seller_available(p_seller);
  if g <= 0 then raise exception 'Nothing to pay this seller yet'; end if;
  f := public.seller_payout_fee(p_seller, g); rk := (public.seller_rank_of(p_seller)).rank;
  if g - f <= 0 then raise exception 'The sales ($%) are not more than the withdrawal fee. Wait for more sales', g; end if;
  if p_expected is not null and p_expected <> g - f then raise exception 'The amount changed: it is $% now, not $%. Reload the page and check before you record', g - f, p_expected; end if;
  insert into public.seller_payouts(seller_id, amount, gross, fee, rank, method, reference, note, created_by)
    values (p_seller, g - f, g, f, rk, left(nullif(trim(p_method), ''), 40), left(nullif(trim(p_reference), ''), 200), left(nullif(trim(p_note), ''), 1000), auth.uid()) returning id into pid;
  update public.market_deals d set payout_id = pid, updated_at = now() where d.seller_id = p_seller and d.state = 'completed' and d.payout_id is null
     and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending');
  perform public.audit('market.payout', 'seller_payouts', pid::text, null, jsonb_build_object('seller', p_seller, 'amount', g - f, 'gross', g, 'fee', f, 'rank', rk, 'reference', p_reference), left(p_note, 200));
  return jsonb_build_object('id', pid, 'amount', g - f, 'gross', g, 'fee', f);
end $$;
-- the older name: same rules and the same fee
create or replace function public.market_record_payout(p_seller uuid, p_method text, p_reference text, p_note text default null) returns jsonb
language sql security definer set search_path = public as $$ select public.market_pay_seller(p_seller, null, p_method, p_reference, p_note) $$;

-- ═══ what sellers and admins see ═══════════════════════════════════════

create or replace function public.my_seller() returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.sellers; st public.market_settings;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  perform public.market_tick();
  select * into s from public.sellers where user_id = auth.uid();
  select * into st from public.market_settings where id = 1;
  return jsonb_build_object(
    'application', (select jsonb_build_object('id', id, 'status', status, 'decision_note', decision_note, 'created_at', created_at, 'decided_at', decided_at)
                    from public.seller_applications where user_id = auth.uid() order by created_at desc limit 1),
    'seller', case when s.user_id is null then null else jsonb_build_object('display_name', s.display_name, 'slug', s.slug, 'status', s.status,
      'status_reason', s.status_reason, 'payout_method', s.payout_method, 'payout_details', s.payout_details, 'created_at', s.created_at,
      'commission_percent', public.seller_commission(s.user_id), 'own_commission', s.commission_percent is not null, 'rank', public.seller_rank_json(s.user_id),
      'payout_fee', public.seller_payout_fee(s.user_id, public.seller_available(s.user_id))) end,   -- 53
    'ranks', public.seller_ranks_get(),
    'protection_days', st.protection_days,
    'listings', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'category_id', l.category_id, 'category', c.name, 'game', c.game, 'game_name', g.name,
        'unit', c.unit, 'title', l.title, 'description', l.description, 'price', l.price, 'stock', l.stock, 'min_qty', l.min_qty, 'max_qty', l.max_qty,
        'delivery_minutes', l.delivery_minutes, 'region', l.region, 'status', l.status, 'hidden_reason', l.hidden_reason, 'updated_at', l.updated_at)
        order by l.updated_at desc)
      from public.market_listings l join public.market_categories c on c.id = l.category_id join public.market_games g on g.slug = c.game
      where l.seller_id = auth.uid() and l.status <> 'removed'), '[]'::jsonb),
    'balance', jsonb_build_object(
      'pending', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state = 'completed' and payout_id is null
                   and not exists (select 1 from public.refunds r where r.order_id = market_deals.order_id and r.status = 'pending')), 0)   -- 46
     ,
      'paid_out', coalesce((select sum(amount) from public.seller_payouts where seller_id = auth.uid()), 0)));
end $$;

create or replace function public.market_sellers_admin() returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare pay boolean := public.has_perm('payouts');
begin
  if not (pay or public.has_perm('users')) then raise exception 'You need the Payouts or Users permission'; end if;
  perform public.market_tick();
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', s.user_id, 'name', s.display_name, 'slug', s.slug, 'email', u.email, 'status', s.status,
      'status_reason', s.status_reason, 'commission_percent', s.commission_percent, 'rank', public.seller_rank_json(s.user_id), 'payout_fee', public.seller_payout_fee(s.user_id, public.seller_available(s.user_id)),   -- 53
       'created_at', s.created_at,
      'payout_method', case when pay then s.payout_method end, 'payout_details', case when pay then s.payout_details end,
      'offers', (select count(*) from public.market_listings l where l.seller_id = s.user_id and l.status = 'active'),
      'sales', (select count(*) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed'),
      'pending', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed' and d.payout_id is null
                   and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending')), 0)   -- 46
     ,
      'paid_out', coalesce((select sum(amount) from public.seller_payouts p where p.seller_id = s.user_id), 0))
      order by s.display_name)
    from public.sellers s join auth.users u on u.id = s.user_id), '[]'::jsonb);
end $$;

revoke all on function public.seller_sales_60(uuid), public.seller_rank_of(uuid), public.seller_commission(uuid), public.seller_available(uuid),
  public.seller_payout_fee(uuid, numeric), public.seller_rank_json(uuid) from public, anon, authenticated;
revoke all on function public.seller_ranks_get(), public.seller_ranks_save(jsonb), public.market_pay_seller(uuid, numeric, text, text, text) from public, anon;
grant execute on function public.seller_ranks_get(), public.seller_ranks_save(jsonb), public.market_pay_seller(uuid, numeric, text, text, text) to authenticated;

notify pgrst, 'reload schema';

select '53 ready: seller ranks ' || (select string_agg(rank || ' ' || commission_percent || '%', ', ' order by sort) from public.seller_ranks) as result;

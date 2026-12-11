-- 22_seller_market.sql: the player-to-player marketplace with sellers (decided by george, 2026-12-11).
-- Needs 01–21. Additive and safe to run twice: new tables, new functions, one new column on orders, one extra value
-- allowed in order_messages.sender, and two existing guard functions get an extra "marketplace function" pass
-- (orders_guard as in 10_roles v4, orders_perm_guard: same bodies plus the app.market check), and job_check refuses market orders. Nothing is dropped or deleted and no existing data changes.
--
-- The rules (owner's decisions):
--   * Admins decide the marketplace games and categories. Sellers put their own offers and their own prices.
--   * A signed-in user applies to sell; an admin with the Users permission approves or rejects.
--   * Offers of approved sellers are live at once. Admins (Catalog permission) can hide any offer, and suspend a seller.
--   * The buyer pays Gamer's House first (19_pay_first). The site keeps a commission. The seller is paid only after the
--     buyer confirms delivery, or after the protection period ends with no open dispute.
--
-- How it fits the existing order system: a purchase is a normal row in public.orders with kind = 'market', so payments
-- (17), the track page, my orders, order messages and disputes (16) work as before. public.market_deals holds the
-- marketplace side (seller, quantity, commission, delivery). Boosters never see marketplace orders.
--
-- The website switch features.marketplace stays false until the owner turns it on; until then nobody sees offers.
do $$ begin
  if to_regprocedure('public.orders_need_prices()') is null then raise exception 'Run 21_no_zero_orders.sql first'; end if;
end $$;

-- ═══ 1. tables ════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists kind text not null default 'boost';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'orders_kind_check') then
    alter table public.orders add constraint orders_kind_check check (kind in ('boost', 'market')); end if; end $$;

-- one row: the marketplace's money settings
create table if not exists public.market_settings (
  id                 int primary key default 1 check (id = 1),
  commission_percent numeric not null default 10 check (commission_percent >= 0 and commission_percent < 100),
  protection_days    int not null default 3 check (protection_days between 1 and 30),
  unpaid_hours       int not null default 24 check (unpaid_hours between 1 and 168),
  updated_by         uuid references auth.users(id) on delete set null,
  updated_at         timestamptz not null default now()
);
insert into public.market_settings(id) values (1) on conflict do nothing;

create table if not exists public.market_games (
  slug       text primary key check (slug ~ '^[a-z0-9][a-z0-9-]{0,59}$'),
  name       text not null check (char_length(name) between 1 and 80),
  image      text check (image is null or char_length(image) <= 500),
  active     boolean not null default true,
  sort       int not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.market_categories (
  id         uuid primary key default gen_random_uuid(),
  game       text not null references public.market_games(slug) on update cascade on delete restrict,
  name       text not null check (char_length(name) between 1 and 60),
  kind       text not null default 'other' check (kind in ('currency', 'item', 'account', 'topup', 'other')),
  unit       text check (unit is null or char_length(unit) <= 40),   -- what one unit is, e.g. "1M Kinah"
  active     boolean not null default true,
  sort       int not null default 0,
  created_at timestamptz not null default now(),
  unique (game, name)
);

create table if not exists public.seller_applications (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id) on delete cascade,
  games         text[] not null default '{}',
  sells         text not null check (char_length(sells) between 1 and 1000),   -- what they want to sell
  experience    text check (char_length(experience) <= 2000),
  discord       text check (char_length(discord) <= 80),
  note          text check (char_length(note) <= 1000),
  status        text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  decided_by    uuid references auth.users(id) on delete set null,
  decided_at    timestamptz,
  decision_note text check (char_length(decision_note) <= 1000),
  created_at    timestamptz not null default now()
);
create unique index if not exists seller_app_one_pending on public.seller_applications(user_id) where status = 'pending';

create table if not exists public.sellers (
  user_id            uuid primary key references auth.users(id) on delete cascade,
  display_name       text not null check (char_length(display_name) between 2 and 40),
  slug               text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,47}$'),
  status             text not null default 'active' check (status in ('active', 'suspended')),
  status_reason      text check (char_length(status_reason) <= 500),
  commission_percent numeric check (commission_percent is null or (commission_percent >= 0 and commission_percent < 100)),  -- null = the site default
  payout_method      text check (char_length(payout_method) <= 40),
  payout_details     text check (char_length(payout_details) <= 500),   -- private: the seller and the Payouts permission only
  approved_by        uuid references auth.users(id) on delete set null,
  created_at         timestamptz not null default now()
);

create table if not exists public.market_listings (
  id               uuid primary key default gen_random_uuid(),
  seller_id        uuid not null references public.sellers(user_id) on delete cascade,
  category_id      uuid not null references public.market_categories(id) on delete restrict,
  title            text not null check (char_length(title) between 3 and 120),
  description      text check (char_length(description) <= 3000),
  price            numeric not null check (price > 0 and price <= 100000),   -- per unit, in USD
  stock            int not null default 1 check (stock between 0 and 1000000),
  min_qty          int not null default 1 check (min_qty >= 1),
  max_qty          int check (max_qty is null or max_qty >= 1),
  delivery_minutes int check (delivery_minutes is null or delivery_minutes between 1 and 43200),
  region           text check (region is null or char_length(region) <= 30),
  status           text not null default 'active' check (status in ('active', 'paused', 'hidden', 'removed')),
  hidden_reason    text check (char_length(hidden_reason) <= 500),
  hidden_by        uuid references auth.users(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  check (max_qty is null or max_qty >= min_qty)
);
create index if not exists market_listings_cat on public.market_listings(category_id, status, price);
create index if not exists market_listings_seller on public.market_listings(seller_id);

create table if not exists public.seller_payouts (
  id         uuid primary key default gen_random_uuid(),
  seller_id  uuid not null references public.sellers(user_id) on delete restrict,
  amount     numeric not null check (amount > 0),
  method     text check (char_length(method) <= 40),
  reference  text check (char_length(reference) <= 200),
  note       text check (char_length(note) <= 1000),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

-- the marketplace side of an order
create table if not exists public.market_deals (
  order_id           uuid primary key references public.orders(id) on delete cascade,
  listing_id         uuid references public.market_listings(id) on delete set null,
  seller_id          uuid not null references public.sellers(user_id) on delete restrict,
  buyer_id           uuid not null references auth.users(id) on delete restrict,
  qty                int not null check (qty >= 1),
  unit_price         numeric not null check (unit_price > 0),
  gross              numeric not null check (gross > 0),
  commission_percent numeric not null,
  commission         numeric not null,
  seller_amount      numeric not null,
  state              text not null default 'awaiting_payment'
                     check (state in ('awaiting_payment', 'paid', 'delivered', 'completed', 'refunded', 'cancelled')),
  delivered_at       timestamptz,
  delivery_note      text check (char_length(delivery_note) <= 1000),
  release_after      timestamptz,
  completed_at       timestamptz,
  completed_how      text check (completed_how in ('buyer', 'auto', 'admin')),
  payout_id          uuid references public.seller_payouts(id) on delete restrict,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index if not exists market_deals_seller on public.market_deals(seller_id, state);
create index if not exists market_deals_due on public.market_deals(state, release_after);

-- RLS on everything. Games and categories are public to read; the rest only through the functions below.
alter table public.market_settings enable row level security;
alter table public.market_games enable row level security;
alter table public.market_categories enable row level security;
alter table public.seller_applications enable row level security;
alter table public.sellers enable row level security;
alter table public.market_listings enable row level security;
alter table public.seller_payouts enable row level security;
alter table public.market_deals enable row level security;
drop policy if exists "market games read" on public.market_games;
create policy "market games read" on public.market_games for select using (active or public.has_perm('catalog'));
drop policy if exists "market categories read" on public.market_categories;
create policy "market categories read" on public.market_categories for select
  using ((active and exists (select 1 from public.market_games g where g.slug = market_categories.game and g.active)) or public.has_perm('catalog'));
revoke insert, update, delete on public.market_settings, public.market_games, public.market_categories, public.seller_applications,
  public.sellers, public.market_listings, public.seller_payouts, public.market_deals from anon, authenticated;
revoke select on public.market_settings, public.seller_applications, public.sellers, public.market_listings, public.seller_payouts, public.market_deals
  from anon, authenticated;
grant select on public.market_games, public.market_categories to anon, authenticated;

-- sellers can write to the buyer on the order page
do $$ begin
  if exists (select 1 from pg_constraint where conname = 'order_messages_sender_check'
             and pg_get_constraintdef(oid) not like '%seller%') then
    alter table public.order_messages drop constraint order_messages_sender_check;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'order_messages_sender_check') then
    alter table public.order_messages add constraint order_messages_sender_check check (sender in ('client', 'team', 'seller'));
  end if;
end $$;

-- ═══ 2. existing guards: let the marketplace functions through ════════════════════════════════════════════════
-- Only the functions in this file set app.market, inside their own transaction, after their own checks.
-- 10_roles.sql's v4 orders_guard, plus: kind never changes, and the marketplace functions pass (app.market)
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
        market boolean := coalesce(current_setting('app.market', true), '') = '1';
begin
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  new.total := old.total; new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at; new.client_id := old.client_id;
  new.kind := old.kind;
  if coalesce(current_setting('app.confirm', true), '') <> '1' then new.client_confirmed_at := old.client_confirmed_at; end if;
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and not market and coalesce(current_setting('app.confirm', true), '') <> '1' and not (public.is_team_admin(old.team_id) or public.has_perm('orders')) then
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

create or replace function public.orders_perm_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.jwt_claim('role') = 'service_role' or public.is_platform_admin()
     or public.is_team_staff(old.team_id) or (old.fulfil_team is not null and public.is_team_staff(old.fulfil_team))
     or coalesce(current_setting('app.market', true), '') = '1' then return new; end if;
  if new.payment_status is distinct from old.payment_status and not public.has_perm('payments') then raise exception 'You need the Payments permission to change payment'; end if;
  if (new.status is distinct from old.status or new.archived is distinct from old.archived or new.assigned_to is distinct from old.assigned_to
      or new.assigned_name is distinct from old.assigned_name or new.staff_notes is distinct from old.staff_notes) and not public.has_perm('orders') then
    raise exception 'You need the Orders permission to change this order'; end if;
  return new;
end $$;

-- boosters never see or take marketplace orders (the seller delivers them)
drop policy if exists "orders market not for boosters" on public.orders;
create policy "orders market not for boosters" on public.orders as restrictive for select to authenticated
  using (kind <> 'market' or client_id = auth.uid() or not public.order_plain_booster(team_id, fulfil_team, requested_team));

create or replace function public.job_check(o public.orders) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if o.kind = 'market' then raise exception 'Marketplace orders are delivered by their seller'; end if;
  if not (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team))) then
    raise exception 'This order is not for your team'; end if;
  if o.archived then raise exception 'This order is archived'; end if;
end $$;

-- ═══ 3. helpers ═══════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.market_host() returns uuid language sql stable security definer set search_path = public as $$
  select id from public.teams where is_host limit 1 $$;

-- the caller as an active seller (null when not a seller, suspended, or the account is suspended)
create or replace function public.my_seller_row() returns public.sellers language sql stable security definer set search_path = public as $$
  select s.* from public.sellers s where s.user_id = auth.uid() and s.status = 'active' and not public.is_suspended(s.user_id) $$;

-- a listing buyers may see and buy
create or replace function public.market_listing_live(l public.market_listings) returns boolean
language sql stable security definer set search_path = public as $$
  select l.status = 'active' and l.stock > 0
     and exists (select 1 from public.sellers s where s.user_id = l.seller_id and s.status = 'active' and not public.is_suspended(s.user_id))
     and exists (select 1 from public.market_categories c join public.market_games g on g.slug = c.game
                 where c.id = l.category_id and c.active and g.active) $$;

-- change a marketplace order's status from inside these functions (the guards above let app.market through)
create or replace function public.market_order_status(p_order uuid, p_status text, p_event text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  -- app.job: a seller or buyer who is also a booster is not stopped by 18's booster lockdown here
  perform set_config('app.market', '1', true);
  perform set_config('app.finish', '1', true);
  perform set_config('app.job', '1', true);
  update public.orders set status = p_status where id = p_order and kind = 'market' returning * into o;
  perform set_config('app.market', '', true);
  perform set_config('app.finish', '', true);
  perform set_config('app.job', '', true);
  if p_event is not null and o.id is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Marketplace', 'market', left(p_event, 500));
  end if;
end $$;

-- money for a deal (rounded to cents; the seller gets the rest)
create or replace function public.market_split(p_gross numeric, p_pct numeric) returns jsonb language sql immutable as $$
  select jsonb_build_object('commission', round(p_gross * p_pct / 100.0, 2), 'seller', p_gross - round(p_gross * p_pct / 100.0, 2)) $$;

-- Time-based steps, run at the start of the marketplace functions (and by a cron job if one is set up):
--   * unpaid orders older than unpaid_hours are cancelled and their stock goes back;
--   * delivered deals past release_after with no open dispute are completed automatically.
create or replace function public.market_tick() returns void language plpgsql security definer set search_path = public as $$
declare st public.market_settings; d record;
begin
  select * into st from public.market_settings where id = 1;
  for d in select md.order_id from public.market_deals md join public.orders o on o.id = md.order_id
           where md.state = 'awaiting_payment' and o.payment_status = 'unpaid' and md.created_at < now() - make_interval(hours => st.unpaid_hours)
           for update of md skip locked loop
    perform public.market_order_status(d.order_id, 'cancelled', 'Cancelled: not paid in time');
  end loop;
  for d in select md.order_id from public.market_deals md
           where md.state = 'delivered' and md.release_after <= now()
             and not exists (select 1 from public.disputes x where x.order_id = md.order_id and x.status = 'open')
           for update skip locked loop
    update public.market_deals set state = 'completed', completed_at = now(), completed_how = 'auto', updated_at = now() where order_id = d.order_id;
    perform public.market_order_status(d.order_id, 'completed', 'Completed: protection period ended with no dispute');
  end loop;
end $$;

-- keep the deal in step with the order's payment and status (payments webhook, admin buttons, cancellations)
create or replace function public.market_order_sync() returns trigger language plpgsql security definer set search_path = public as $$
declare d public.market_deals;
begin
  if new.kind <> 'market' then return new; end if;
  select * into d from public.market_deals where order_id = new.id for update;
  if not found then return new; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' and d.state = 'awaiting_payment' then
    update public.market_deals set state = 'paid', updated_at = now() where order_id = new.id;
  elsif new.payment_status = 'refunded' and old.payment_status <> 'refunded' and d.state not in ('refunded', 'cancelled') then
    if d.payout_id is not null then raise exception 'The seller was already paid for this order. Settle it with the seller before refunding'; end if;
    update public.market_deals set state = 'refunded', updated_at = now() where order_id = new.id;
  elsif new.status = 'cancelled' and old.status <> 'cancelled' and d.state in ('awaiting_payment', 'paid', 'delivered') then
    update public.market_deals set state = case when new.payment_status = 'paid' then 'refunded' else 'cancelled' end, updated_at = now() where order_id = new.id;
    -- stock goes back to the offer
    update public.market_listings set stock = least(stock + d.qty, 1000000), updated_at = now() where id = d.listing_id;
  end if;
  return new;
end $$;
drop trigger if exists orders_market_sync on public.orders;
create trigger orders_market_sync after update of payment_status, status on public.orders for each row execute function public.market_order_sync();

-- ═══ 4. admin: games, categories, settings ════════════════════════════════════════════════════════════════════
create or replace function public.market_save_game(p_slug text, p_name text, p_active boolean default true, p_sort int default 0, p_image text default null) returns void
language plpgsql security definer set search_path = public as $$
declare s text := lower(trim(coalesce(p_slug, '')));
begin
  if not public.has_perm('catalog') then raise exception 'You need the Catalog permission'; end if;
  if s !~ '^[a-z0-9][a-z0-9-]{0,59}$' then raise exception 'Use lowercase letters, numbers and dashes for the game id'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Give the game a name'; end if;
  insert into public.market_games(slug, name, active, sort, image) values (s, left(trim(p_name), 80), coalesce(p_active, true), coalesce(p_sort, 0), nullif(trim(p_image), ''))
    on conflict (slug) do update set name = excluded.name, active = excluded.active, sort = excluded.sort, image = excluded.image;
  perform public.audit('market.game.save', 'market_games', s, null, jsonb_build_object('name', p_name, 'active', p_active));
end $$;

create or replace function public.market_save_category(p_id uuid, p_game text, p_name text, p_kind text, p_unit text default null, p_active boolean default true, p_sort int default 0) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if not public.has_perm('catalog') then raise exception 'You need the Catalog permission'; end if;
  if not exists (select 1 from public.market_games where slug = p_game) then raise exception 'Add the game first'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Give the category a name'; end if;
  if p_kind not in ('currency', 'item', 'account', 'topup', 'other') then raise exception 'Pick a category type'; end if;
  if p_id is null then
    insert into public.market_categories(game, name, kind, unit, active, sort)
      values (p_game, left(trim(p_name), 60), p_kind, nullif(left(trim(p_unit), 40), ''), coalesce(p_active, true), coalesce(p_sort, 0)) returning id into v;
  else
    update public.market_categories set game = p_game, name = left(trim(p_name), 60), kind = p_kind, unit = nullif(left(trim(p_unit), 40), ''),
      active = coalesce(p_active, true), sort = coalesce(p_sort, 0) where id = p_id returning id into v;
    if v is null then raise exception 'Category not found'; end if;
  end if;
  perform public.audit('market.category.save', 'market_categories', v::text, null, jsonb_build_object('game', p_game, 'name', p_name, 'kind', p_kind, 'active', p_active));
  return v;
end $$;

create or replace function public.market_settings_get() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  return (select jsonb_build_object('commission_percent', commission_percent, 'protection_days', protection_days, 'unpaid_hours', unpaid_hours, 'updated_at', updated_at)
          from public.market_settings where id = 1);
end $$;

create or replace function public.market_settings_save(p_commission numeric, p_protection_days int, p_unpaid_hours int default 24) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb := public.market_settings_get();
begin
  if not (public.is_owner() or public.has_perm('settings')) then raise exception 'You need the Settings permission'; end if;
  if p_commission is null or p_commission < 0 or p_commission >= 100 then raise exception 'Commission must be between 0 and 99 percent'; end if;
  if p_protection_days is null or p_protection_days not between 1 and 30 then raise exception 'Protection period must be 1 to 30 days'; end if;
  if p_unpaid_hours is null or p_unpaid_hours not between 1 and 168 then raise exception 'Unpaid orders must be kept 1 to 168 hours'; end if;
  update public.market_settings set commission_percent = p_commission, protection_days = p_protection_days, unpaid_hours = p_unpaid_hours,
    updated_by = auth.uid(), updated_at = now() where id = 1;
  perform public.audit('market.settings.save', 'market_settings', '1', before, public.market_settings_get());
  return public.market_settings_get();
end $$;

-- ═══ 5. becoming a seller ═════════════════════════════════════════════════════════════════════════════════════
create or replace function public.apply_as_seller(p_games text[], p_sells text, p_experience text, p_discord text, p_note text default null) returns uuid
language plpgsql security definer set search_path = public, auth as $$
declare v uuid; g text[];
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not exists (select 1 from auth.users where id = auth.uid() and email_confirmed_at is not null) then raise exception 'Confirm your e-mail address first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if exists (select 1 from public.sellers where user_id = auth.uid()) then raise exception 'You are already a seller'; end if;
  if exists (select 1 from public.seller_applications where user_id = auth.uid() and status = 'pending') then raise exception 'You already have an application waiting. We will get back to you'; end if;
  if (select count(*) from public.seller_applications where user_id = auth.uid() and created_at > now() - interval '1 day') >= 3 then raise exception 'Too many applications today. Try again tomorrow'; end if;
  select coalesce(array_agg(left(trim(x), 60)) filter (where trim(x) <> ''), '{}') into g from unnest(coalesce(p_games, '{}')) x;
  if cardinality(g) = 0 or cardinality(g) > 20 then raise exception 'Pick the games you sell for (up to 20)'; end if;
  if coalesce(trim(p_sells), '') = '' then raise exception 'Tell us what you want to sell'; end if;
  if coalesce(trim(p_discord), '') = '' then raise exception 'Add your Discord username so we can talk'; end if;
  if char_length(p_sells) > 1000 or char_length(coalesce(p_experience, '')) > 2000 or char_length(coalesce(p_note, '')) > 1000 or char_length(p_discord) > 80 then raise exception 'Some text is too long'; end if;
  insert into public.seller_applications(user_id, games, sells, experience, discord, note)
    values (auth.uid(), g, trim(p_sells), nullif(trim(p_experience), ''), trim(p_discord), nullif(trim(p_note), '')) returning id into v;
  perform public.audit('seller_application.create', 'seller_applications', v::text, null, jsonb_build_object('games', g));
  return v;
end $$;

create or replace function public.withdraw_seller_application() returns void language plpgsql security definer set search_path = public as $$
begin update public.seller_applications set status = 'withdrawn', decided_at = now() where user_id = auth.uid() and status = 'pending'; end $$;

create or replace function public.seller_applications_list(p_status text default 'pending') returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.has_perm('users') then raise exception 'You need the Users permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'user_id', a.user_id, 'email', u.email, 'name', p.display_name, 'games', a.games,
      'sells', a.sells, 'experience', a.experience, 'discord', a.discord, 'note', a.note, 'status', a.status,
      'decision_note', a.decision_note, 'decided_at', a.decided_at, 'created_at', a.created_at) order by a.created_at desc)
    from public.seller_applications a join auth.users u on u.id = a.user_id left join public.profiles p on p.user_id = a.user_id
    where p_status = 'all' or a.status = p_status), '[]'::jsonb);
end $$;

create or replace function public.review_seller_application(p_id uuid, p_decision text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare a public.seller_applications; nm text; base text; s text; n int := 1;
begin
  if not public.has_perm('users') then raise exception 'You need the Users permission'; end if;
  select * into a from public.seller_applications where id = p_id for update;
  if not found then raise exception 'Application not found'; end if;
  if a.status <> 'pending' then raise exception 'This application was already %', a.status; end if;
  if p_decision not in ('approve', 'reject') then raise exception 'Approve or reject'; end if;
  if p_decision = 'reject' then
    update public.seller_applications set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000) where id = p_id;
    perform public.audit('seller_application.reject', 'seller_applications', p_id::text, null, jsonb_build_object('note', p_note));
    return jsonb_build_object('status', 'rejected');
  end if;
  if public.is_suspended(a.user_id) then raise exception 'That account is suspended'; end if;
  select left(coalesce(nullif(trim(p.display_name), ''), split_part(u.email, '@', 1)), 40) into nm
    from auth.users u left join public.profiles p on p.user_id = u.id where u.id = a.user_id;
  nm := rpad(coalesce(nm, 'Seller'), 2, '_');
  base := left(trim(both '-' from regexp_replace(lower(nm), '[^a-z0-9]+', '-', 'g')), 40); if char_length(base) < 2 then base := 'seller'; end if;
  s := base; while exists (select 1 from public.sellers where slug = s) loop n := n + 1; s := left(base, 44) || '-' || n; end loop;
  insert into public.sellers(user_id, display_name, slug, approved_by) values (a.user_id, nm, s, auth.uid())
    on conflict (user_id) do update set status = 'active', status_reason = null;
  update public.seller_applications set status = 'approved', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000) where id = p_id;
  perform public.audit('seller_application.approve', 'seller_applications', p_id::text, null, jsonb_build_object('seller', a.user_id, 'slug', s));
  return jsonb_build_object('status', 'approved', 'slug', s);
end $$;

-- admins: suspend or reactivate a seller, or give them their own commission
create or replace function public.market_set_seller(p_user uuid, p_status text, p_reason text default null, p_commission numeric default null) returns void
language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('users') then raise exception 'You need the Users permission'; end if;
  if p_status not in ('active', 'suspended') then raise exception 'Active or suspended'; end if;
  if p_commission is not null and (p_commission < 0 or p_commission >= 100) then raise exception 'Commission must be between 0 and 99 percent'; end if;
  select to_jsonb(s) - 'payout_details' into before from public.sellers s where user_id = p_user;
  if before is null then raise exception 'Seller not found'; end if;
  update public.sellers set status = p_status, status_reason = case when p_status = 'suspended' then left(nullif(trim(p_reason), ''), 500) end,
    commission_percent = p_commission where user_id = p_user;
  perform public.audit('market.seller.set', 'sellers', p_user::text, before, jsonb_build_object('status', p_status, 'commission_percent', p_commission, 'reason', p_reason));
end $$;

-- ═══ 6. the seller's own side ═════════════════════════════════════════════════════════════════════════════════
-- everything the seller page needs: status, application, profile, offers, balance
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
      'commission_percent', coalesce(s.commission_percent, st.commission_percent)) end,
    'protection_days', st.protection_days,
    'listings', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'category_id', l.category_id, 'category', c.name, 'game', c.game, 'game_name', g.name,
        'unit', c.unit, 'title', l.title, 'description', l.description, 'price', l.price, 'stock', l.stock, 'min_qty', l.min_qty, 'max_qty', l.max_qty,
        'delivery_minutes', l.delivery_minutes, 'region', l.region, 'status', l.status, 'hidden_reason', l.hidden_reason, 'updated_at', l.updated_at)
        order by l.updated_at desc)
      from public.market_listings l join public.market_categories c on c.id = l.category_id join public.market_games g on g.slug = c.game
      where l.seller_id = auth.uid() and l.status <> 'removed'), '[]'::jsonb),
    'balance', jsonb_build_object(
      'pending', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state = 'completed' and payout_id is null), 0),
      'paid_out', coalesce((select sum(amount) from public.seller_payouts where seller_id = auth.uid()), 0)));
end $$;

create or replace function public.seller_save_profile(p_display_name text, p_payout_method text, p_payout_details text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (public.my_seller_row()).user_id is null then raise exception 'Only active sellers can do this'; end if;
  if char_length(trim(coalesce(p_display_name, ''))) not between 2 and 40 then raise exception 'Your shop name needs 2 to 40 characters'; end if;
  if exists (select 1 from public.sellers where lower(display_name) = lower(trim(p_display_name)) and user_id <> auth.uid()) then raise exception 'Another seller already uses that name'; end if;
  if char_length(coalesce(p_payout_method, '')) > 40 or char_length(coalesce(p_payout_details, '')) > 500 then raise exception 'Some text is too long'; end if;
  update public.sellers set display_name = trim(p_display_name), payout_method = nullif(trim(p_payout_method), ''),
    payout_details = nullif(trim(p_payout_details), '') where user_id = auth.uid();
end $$;

-- create (p_id null) or change an offer. The seller sets the price; admins only choose the games and categories.
create or replace function public.seller_save_listing(p_id uuid, p_category uuid, p_title text, p_description text, p_price numeric, p_stock int,
  p_min_qty int default 1, p_max_qty int default null, p_delivery_minutes int default null, p_region text default null, p_status text default 'active') returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.market_listings; v uuid;
begin
  if (public.my_seller_row()).user_id is null then raise exception 'Only active sellers can list offers'; end if;
  if not exists (select 1 from public.market_categories c join public.market_games g on g.slug = c.game where c.id = p_category and c.active and g.active) then
    raise exception 'Pick a game and category'; end if;
  if char_length(trim(coalesce(p_title, ''))) not between 3 and 120 then raise exception 'The title needs 3 to 120 characters'; end if;
  if char_length(coalesce(p_description, '')) > 3000 then raise exception 'The description is too long'; end if;
  if p_price is null or p_price <= 0 or p_price > 100000 then raise exception 'Set a price above 0'; end if;
  if p_stock is null or p_stock < 0 or p_stock > 1000000 then raise exception 'Stock must be 0 or more'; end if;
  if coalesce(p_min_qty, 1) < 1 or (p_max_qty is not null and p_max_qty < coalesce(p_min_qty, 1)) then raise exception 'Check the minimum and maximum quantity'; end if;
  if p_delivery_minutes is not null and p_delivery_minutes not between 1 and 43200 then raise exception 'Delivery time must be between 1 minute and 30 days'; end if;
  if p_status not in ('active', 'paused') then raise exception 'An offer is active or paused'; end if;
  if (select count(*) from public.market_listings where seller_id = auth.uid() and status <> 'removed') >= 500 and p_id is null then raise exception 'You have too many offers. Remove some first'; end if;
  if p_id is null then
    insert into public.market_listings(seller_id, category_id, title, description, price, stock, min_qty, max_qty, delivery_minutes, region, status)
      values (auth.uid(), p_category, trim(p_title), nullif(trim(p_description), ''), round(p_price, 2), p_stock, coalesce(p_min_qty, 1), p_max_qty,
              p_delivery_minutes, nullif(left(trim(p_region), 30), ''), p_status) returning id into v;
  else
    select * into l from public.market_listings where id = p_id and seller_id = auth.uid() and status <> 'removed' for update;
    if not found then raise exception 'Offer not found'; end if;
    update public.market_listings set category_id = p_category, title = trim(p_title), description = nullif(trim(p_description), ''), price = round(p_price, 2),
      stock = p_stock, min_qty = coalesce(p_min_qty, 1), max_qty = p_max_qty, delivery_minutes = p_delivery_minutes, region = nullif(left(trim(p_region), 30), ''),
      -- an offer an admin hid stays hidden until an admin shows it again
      status = case when l.status = 'hidden' then 'hidden' else p_status end, updated_at = now()
    where id = p_id returning id into v;
  end if;
  return v;
end $$;

create or replace function public.seller_remove_listing(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  update public.market_listings set status = 'removed', updated_at = now() where id = p_id and seller_id = auth.uid() and status <> 'removed';
  if not found then raise exception 'Offer not found'; end if;
end $$;

-- the seller's sales. Buyer contact details are never shown: the seller writes to the buyer on the order page.
create or replace function public.seller_orders(p_state text default 'open') returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if (select user_id from public.sellers where user_id = auth.uid()) is null then raise exception 'Only sellers can do this'; end if;
  perform public.market_tick();
  return coalesce((select jsonb_agg(jsonb_build_object('order', o.id, 'code', o.code, 'game_name', o.game_name, 'items', o.items, 'notes', o.notes,
      'buyer', o.customer_name, 'state', d.state, 'qty', d.qty, 'unit_price', d.unit_price, 'gross', d.gross, 'commission', d.commission,
      'seller_amount', d.seller_amount, 'delivered_at', d.delivered_at, 'delivery_note', d.delivery_note, 'release_after', d.release_after,
      'completed_at', d.completed_at, 'paid_out', d.payout_id is not null, 'created_at', o.created_at,
      'dispute', exists (select 1 from public.disputes x where x.order_id = o.id and x.status = 'open'),
      'messages', coalesce((select jsonb_agg(jsonb_build_object('sender', m.sender, 'name', m.sender_name, 'body', m.body, 'at', m.created_at) order by m.id)
                            from public.order_messages m where m.order_id = o.id), '[]'::jsonb)) order by o.created_at desc)
    from public.market_deals d join public.orders o on o.id = d.order_id
    where d.seller_id = auth.uid() and d.state <> 'awaiting_payment'
      and (p_state = 'all' or (p_state = 'open' and d.state in ('paid', 'delivered')) or d.state = p_state)), '[]'::jsonb);
end $$;

create or replace function public.seller_message(p_order uuid, p_body text) returns void language plpgsql security definer set search_path = public as $$
declare d public.market_deals; o public.orders; s public.sellers; b text := left(trim(coalesce(p_body, '')), 1000);
begin
  if b = '' then raise exception 'Write a message first'; end if;
  select * into s from public.my_seller_row(); if s.user_id is null then raise exception 'Only active sellers can do this'; end if;
  select * into d from public.market_deals where order_id = p_order and seller_id = auth.uid();
  if not found or d.state in ('awaiting_payment', 'cancelled', 'refunded') then raise exception 'You can write on paid orders only'; end if;
  if (select count(*) from public.order_messages where order_id = p_order and sender = 'seller' and created_at > now() - interval '1 minute') >= 10 then raise exception 'Slow down a little. Try again in a minute'; end if;
  select * into o from public.orders where id = p_order;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'seller', s.display_name, b);
end $$;

-- "Delivered": the protection period starts. The buyer confirms, or it completes by itself when the period ends.
create or replace function public.seller_deliver(p_order uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare d public.market_deals; st public.market_settings;
begin
  if (public.my_seller_row()).user_id is null then raise exception 'Only active sellers can do this'; end if;
  select * into d from public.market_deals where order_id = p_order and seller_id = auth.uid() for update;
  if not found then raise exception 'Order not found'; end if;
  if d.state <> 'paid' then raise exception 'Only paid orders that are not delivered yet can be marked delivered'; end if;
  select * into st from public.market_settings where id = 1;
  update public.market_deals set state = 'delivered', delivered_at = now(), delivery_note = left(nullif(trim(p_note), ''), 1000),
    release_after = now() + make_interval(days => st.protection_days), updated_at = now() where order_id = p_order;
  perform public.market_order_status(p_order, 'in_progress', 'Seller marked it delivered' || coalesce(': ' || left(nullif(trim(p_note), ''), 300), ''));
end $$;

-- ═══ 7. buying ════════════════════════════════════════════════════════════════════════════════════════════════
-- public offer list for one game (or all games). Seller names and their completed sales, never contact details.
create or replace function public.market_offers(p_game text default null) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'game', c.game, 'game_name', g.name, 'category_id', c.id, 'category', c.name, 'kind', c.kind,
      'unit', c.unit, 'title', l.title, 'description', l.description, 'price', l.price, 'stock', l.stock, 'min_qty', l.min_qty,
      'max_qty', least(coalesce(l.max_qty, l.stock), l.stock), 'delivery_minutes', l.delivery_minutes, 'region', l.region,
      'seller', jsonb_build_object('name', s.display_name, 'slug', s.slug, 'since', s.created_at,
        'sales', (select count(*) from public.market_deals x where x.seller_id = s.user_id and x.state = 'completed')))
      order by c.sort, c.name, l.price), '[]'::jsonb)
  from public.market_listings l join public.market_categories c on c.id = l.category_id join public.market_games g on g.slug = c.game
  join public.sellers s on s.user_id = l.seller_id
  where (p_game is null or c.game = p_game) and public.market_listing_live(l) $$;

-- Buy an offer. Signed-in buyers only (so only the buyer can confirm delivery). Pay-first: the order waits for payment.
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
  pct := coalesce(s.commission_percent, st.commission_percent);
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

-- the buyer: cancel an order that is not paid yet (stock goes back)
create or replace function public.market_cancel_unpaid(p_code text) returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; d public.market_deals;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and kind = 'market';
  if not found or o.client_id is distinct from auth.uid() then raise exception 'Order not found'; end if;
  select * into d from public.market_deals where order_id = o.id for update;
  if d.state <> 'awaiting_payment' or o.payment_status <> 'unpaid' then raise exception 'Only unpaid orders can be cancelled here. Ask support about paid orders'; end if;
  perform public.market_order_status(o.id, 'cancelled', 'Cancelled by the buyer before paying');
end $$;

-- the buyer: "I got it" → the seller's money becomes available for payout
create or replace function public.market_confirm(p_code text) returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; d public.market_deals;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and kind = 'market';
  if not found or o.client_id is distinct from auth.uid() then raise exception 'Order not found'; end if;
  select * into d from public.market_deals where order_id = o.id for update;
  if d.state = 'completed' then return; end if;
  if d.state not in ('paid', 'delivered') then raise exception 'This order can''t be confirmed'; end if;
  update public.market_deals set state = 'completed', completed_at = now(), completed_how = 'buyer', delivered_at = coalesce(delivered_at, now()), updated_at = now()
   where order_id = o.id;
  perform public.market_order_status(o.id, 'completed', 'Buyer confirmed delivery');
  perform set_config('app.confirm', '1', true);
  update public.orders set client_confirmed_at = now() where id = o.id and client_confirmed_at is null;
  perform set_config('app.confirm', '', true);
end $$;

-- the buyer's view of the marketplace side of one of their orders (the track page adds it next to the order)
create or replace function public.market_order(p_code text) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders; d public.market_deals;
begin
  perform public.market_tick();
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) and kind = 'market';
  if not found or o.client_id is distinct from auth.uid() then return null; end if;
  select * into d from public.market_deals where order_id = o.id;
  return jsonb_build_object('state', d.state, 'qty', d.qty, 'unit_price', d.unit_price, 'gross', d.gross,
    'seller', (select display_name from public.sellers where user_id = d.seller_id),
    'delivered_at', d.delivered_at, 'delivery_note', d.delivery_note, 'release_after', d.release_after, 'completed_at', d.completed_at);
end $$;

-- ═══ 8. admin: offers, sales, payouts ═════════════════════════════════════════════════════════════════════════
create or replace function public.market_hide_listing(p_id uuid, p_hide boolean, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('catalog') then raise exception 'You need the Catalog permission'; end if;
  update public.market_listings set status = case when p_hide then 'hidden' else 'paused' end,
    hidden_reason = case when p_hide then left(nullif(trim(p_reason), ''), 500) end, hidden_by = case when p_hide then auth.uid() end, updated_at = now()
  where id = p_id and status <> 'removed' and (p_hide or status = 'hidden');
  if not found then raise exception 'Offer not found'; end if;
  perform public.audit(case when p_hide then 'market.listing.hide' else 'market.listing.show' end, 'market_listings', p_id::text, null, jsonb_build_object('reason', p_reason));
end $$;

-- every offer, with its seller (Catalog or Users permission)
create or replace function public.market_listings_admin(p_q text default '', p_status text default 'all') returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare q text := lower(trim(coalesce(p_q, '')));
begin
  if not (public.has_perm('catalog') or public.has_perm('users')) then raise exception 'You need the Catalog or Users permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'game', c.game, 'category', c.name, 'price', l.price, 'stock', l.stock,
      'status', l.status, 'hidden_reason', l.hidden_reason, 'seller', s.display_name, 'seller_id', s.user_id, 'seller_status', s.status, 'updated_at', l.updated_at)
      order by l.updated_at desc)
    from public.market_listings l join public.market_categories c on c.id = l.category_id join public.sellers s on s.user_id = l.seller_id
    where (p_status = 'all' and l.status <> 'removed' or l.status = p_status)
      and (q = '' or lower(l.title) like '%' || q || '%' or lower(s.display_name) like '%' || q || '%')), '[]'::jsonb);
end $$;

-- sellers with what they are owed (Payouts permission sees payout details; Users permission sees the rest)
create or replace function public.market_sellers_admin() returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare pay boolean := public.has_perm('payouts');
begin
  if not (pay or public.has_perm('users')) then raise exception 'You need the Payouts or Users permission'; end if;
  perform public.market_tick();
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', s.user_id, 'name', s.display_name, 'slug', s.slug, 'email', u.email, 'status', s.status,
      'status_reason', s.status_reason, 'commission_percent', s.commission_percent, 'created_at', s.created_at,
      'payout_method', case when pay then s.payout_method end, 'payout_details', case when pay then s.payout_details end,
      'offers', (select count(*) from public.market_listings l where l.seller_id = s.user_id and l.status = 'active'),
      'sales', (select count(*) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed'),
      'pending', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed' and d.payout_id is null), 0),
      'paid_out', coalesce((select sum(amount) from public.seller_payouts p where p.seller_id = s.user_id), 0))
      order by s.display_name)
    from public.sellers s join auth.users u on u.id = s.user_id), '[]'::jsonb);
end $$;

-- record that the seller was paid everything available now (completed, not yet paid out). Returns the payout.
create or replace function public.market_record_payout(p_seller uuid, p_method text, p_reference text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare amt numeric; pid uuid;
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission'; end if;
  perform 1 from public.market_deals where seller_id = p_seller and state = 'completed' and payout_id is null for update;
  select coalesce(sum(seller_amount), 0) into amt from public.market_deals where seller_id = p_seller and state = 'completed' and payout_id is null;
  if amt <= 0 then raise exception 'Nothing to pay this seller yet'; end if;
  insert into public.seller_payouts(seller_id, amount, method, reference, note, created_by)
    values (p_seller, amt, left(nullif(trim(p_method), ''), 40), left(nullif(trim(p_reference), ''), 200), left(nullif(trim(p_note), ''), 1000), auth.uid()) returning id into pid;
  update public.market_deals set payout_id = pid, updated_at = now() where seller_id = p_seller and state = 'completed' and payout_id is null;
  perform public.audit('market.payout', 'seller_payouts', pid::text, null, jsonb_build_object('seller', p_seller, 'amount', amt, 'reference', p_reference));
  return jsonb_build_object('id', pid, 'amount', amt);
end $$;

-- an admin finishes a deal by hand (e.g. after a dispute was settled for the seller)
create or replace function public.market_admin_complete(p_order uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare d public.market_deals;
begin
  if not public.can_close_orders() then raise exception 'Only an admin with the Orders permission can do this'; end if;
  select * into d from public.market_deals where order_id = p_order for update;
  if not found or d.state not in ('paid', 'delivered') then raise exception 'Only paid or delivered marketplace orders can be completed'; end if;
  update public.market_deals set state = 'completed', completed_at = now(), completed_how = 'admin', updated_at = now() where order_id = p_order;
  perform public.market_order_status(p_order, 'completed', 'Completed by an admin' || coalesce(': ' || left(nullif(trim(p_note), ''), 300), ''));
end $$;

-- ═══ 9. grants ════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.market_host(), public.my_seller_row(), public.market_listing_live(public.market_listings),
  public.market_order_status(uuid, text, text), public.market_split(numeric, numeric), public.market_order_sync() from public, anon, authenticated;
revoke all on function public.market_tick() from public, anon, authenticated;
grant execute on function public.market_tick() to service_role;
revoke all on function public.market_save_game(text, text, boolean, int, text), public.market_save_category(uuid, text, text, text, text, boolean, int),
  public.market_settings_save(numeric, int, int), public.apply_as_seller(text[], text, text, text, text), public.withdraw_seller_application(),
  public.seller_applications_list(text), public.review_seller_application(uuid, text, text), public.market_set_seller(uuid, text, text, numeric),
  public.my_seller(), public.seller_save_profile(text, text, text),
  public.seller_save_listing(uuid, uuid, text, text, numeric, int, int, int, int, text, text), public.seller_remove_listing(uuid),
  public.seller_orders(text), public.seller_message(uuid, text), public.seller_deliver(uuid, text), public.market_buy(text, uuid, int, text, text, text),
  public.market_cancel_unpaid(text), public.market_confirm(text), public.market_order(text), public.market_hide_listing(uuid, boolean, text),
  public.market_listings_admin(text, text), public.market_sellers_admin(), public.market_record_payout(uuid, text, text, text),
  public.market_admin_complete(uuid, text) from public, anon;
grant execute on function public.market_save_game(text, text, boolean, int, text), public.market_save_category(uuid, text, text, text, text, boolean, int),
  public.market_settings_save(numeric, int, int), public.apply_as_seller(text[], text, text, text, text), public.withdraw_seller_application(),
  public.seller_applications_list(text), public.review_seller_application(uuid, text, text), public.market_set_seller(uuid, text, text, numeric),
  public.my_seller(), public.seller_save_profile(text, text, text),
  public.seller_save_listing(uuid, uuid, text, text, numeric, int, int, int, int, text, text), public.seller_remove_listing(uuid),
  public.seller_orders(text), public.seller_message(uuid, text), public.seller_deliver(uuid, text), public.market_buy(text, uuid, int, text, text, text),
  public.market_cancel_unpaid(text), public.market_confirm(text), public.market_order(text), public.market_hide_listing(uuid, boolean, text),
  public.market_listings_admin(text, text), public.market_sellers_admin(), public.market_record_payout(uuid, text, text, text),
  public.market_admin_complete(uuid, text) to authenticated;
grant execute on function public.market_offers(text), public.market_settings_get() to anon, authenticated;

select 'Seller marketplace ready' as result;

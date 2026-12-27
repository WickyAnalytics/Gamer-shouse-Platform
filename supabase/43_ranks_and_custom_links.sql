-- 43_ranks_and_custom_links.sql: booster ranks (Pro, Elite, Legendary) and custom service links.
-- Needs 10, 27, 31 and 40. Additive and safe to run twice. New tables and functions; three existing functions are
-- re-created with something added and nothing removed (booster_share_of, orders_booster_share, booster_shares_admin).
--
-- Ranks (owner decision): every booster starts as Pro. Only an admin (Payouts or Teams permission) ranks a booster up.
--   Pro 60%, Elite 60%, Legendary 65% of what the customer paid. A booster's own share (40) still wins over the rank.
--   The Legendary percent is a setting (Settings permission), default 65.
-- Custom links (owner decision): a booster makes a custom service with their own price and sends the client a link.
--   The client opens the link, gives a name and a contact, and an order is made for that booster. The client pays first,
--   like any order. The split is fixed: site 30%, booster 70% for every rank (setting custom_link_share_percent, default 70).
--   A link works once, for 7 days, and the booster can cancel it while it is unused.

-- ═══ 1. ranks ═══
create table if not exists public.booster_ranks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  rank    text not null check (rank in ('pro', 'elite', 'legendary')),
  set_by  uuid references auth.users(id) on delete set null,
  set_at  timestamptz not null default now()
);
alter table public.booster_ranks enable row level security;   -- no policies: only the functions below read or write it

alter table public.job_settings add column if not exists legendary_share_percent numeric not null default 65 check (legendary_share_percent between 0 and 100);
alter table public.job_settings add column if not exists custom_link_share_percent numeric not null default 70 check (custom_link_share_percent between 0 and 100);

create or replace function public.booster_rank_of(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select rank from public.booster_ranks where user_id = p_user), 'pro') $$;

-- 40's booster_share_of, with the rank added in the middle: own share first, then the rank's share, then the default
create or replace function public.booster_share_of(p_user uuid, p_base numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select percent from public.booster_shares where user_id = p_user),
    case when public.booster_rank_of(p_user) = 'legendary' then (select legendary_share_percent from public.job_settings where id = 1) end,
    p_base) $$;

-- 40's trigger, with one line added: an order made from a custom link keeps its fixed 70/30 when it is assigned
create or replace function public.orders_booster_share() returns trigger
language plpgsql security definer set search_path = public as $$
declare auto boolean;
begin
  if new.kind = 'market' or coalesce(current_setting('app.import', true), '') = '1' then return new; end if;
  -- paid for the first time (an order paid before 40 has paid_at, so it keeps what it had)
  if new.payment_status = 'paid' and new.share_percent is null and new.house_percent is null
     and (tg_op = 'INSERT' or (old.payment_status <> 'paid' and old.paid_at is null)) then
    new.share_base := (select booster_share_percent from public.job_settings where id = 1);
    new.share_percent := public.booster_share_of(new.assigned_to, new.share_base);
    new.house_percent := 100 - new.share_percent;
  elsif tg_op = 'UPDATE' and old.share_percent is not null then
    -- the split editor sends an empty house % as "nothing": that must not mean "the booster gets everything"
    if new.house_percent is null then new.house_percent := old.house_percent; end if;
    auto := old.house_percent = 100 - old.share_percent and new.house_percent = old.house_percent;   -- nobody typed their own %
    if auto and new.assigned_to is distinct from old.assigned_to and new.assigned_to is not null
       and old.status <> 'completed' and new.split_locked_at is null
       and coalesce(new.source, '') <> 'Custom link' then                                            -- 43: custom links keep 70/30
      new.share_percent := public.booster_share_of(new.assigned_to, new.share_base);
      new.house_percent := 100 - new.share_percent;
    end if;
  end if;
  return new;
end $$;

-- 40's booster_shares_admin, now also with each booster's rank and the Legendary percent
create or replace function public.booster_shares_admin() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('settings') or public.has_perm('payouts') or public.has_perm('teams')) then
    raise exception 'You need the Settings, Payouts or Teams permission'; end if;
  return jsonb_build_object(
    'default_percent', (select booster_share_percent from public.job_settings where id = 1),
    'legendary_percent', (select legendary_share_percent from public.job_settings where id = 1),
    'can_edit_default', public.has_perm('settings'),
    'can_edit_boosters', public.has_perm('payouts') or public.has_perm('teams'),
    'boosters', coalesce((select jsonb_agg(jsonb_build_object('user_id', q.user_id, 'name', q.display_name, 'percent', s.percent,
                'rank', public.booster_rank_of(q.user_id)) order by q.display_name)
        from (select distinct on (m.user_id) m.user_id, m.display_name from public.team_members m where m.role = 'booster' order by m.user_id) q
        left join public.booster_shares s on s.user_id = q.user_id), '[]'::jsonb));
end $$;

create or replace function public.booster_legendary_share_save(p_percent numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_percent is null or p_percent < 0 or p_percent > 100 then raise exception 'The share must be between 0 and 100'; end if;
  update public.job_settings set legendary_share_percent = p_percent where id = 1;
  perform public.audit('money.legendary_share', 'job_settings', '1', null, jsonb_build_object('percent', round(p_percent, 2)));
  return public.booster_shares_admin();
end $$;

create or replace function public.booster_rank_set(p_user uuid, p_rank text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before text;
begin
  if not (public.has_perm('payouts') or public.has_perm('teams')) then raise exception 'You need the Payouts or Teams permission'; end if;
  if p_rank is null or p_rank not in ('pro', 'elite', 'legendary') then raise exception 'The rank must be Pro, Elite or Legendary'; end if;
  if not exists (select 1 from public.team_members where user_id = p_user and role = 'booster') then raise exception 'That person is not a booster'; end if;
  before := public.booster_rank_of(p_user);
  insert into public.booster_ranks(user_id, rank, set_by, set_at) values (p_user, p_rank, auth.uid(), now())
    on conflict (user_id) do update set rank = excluded.rank, set_by = excluded.set_by, set_at = excluded.set_at;
  perform public.audit('money.booster_rank', 'booster_ranks', p_user::text, jsonb_build_object('rank', before), jsonb_build_object('rank', p_rank));
  if before <> p_rank then
    perform public.notify(p_user, 'rank', 'Your booster rank is now ' || initcap(p_rank), 'An admin changed your booster rank.', null, null);
  end if;
  return public.booster_shares_admin();
end $$;

-- the signed-in booster's own rank and what they receive
create or replace function public.my_booster_rank() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rank', public.booster_rank_of(auth.uid()),
    'percent', public.booster_share_of(auth.uid(), (select booster_share_percent from public.job_settings where id = 1)),
    'custom_percent', (select custom_link_share_percent from public.job_settings where id = 1))
   where auth.uid() is not null $$;

-- ═══ 2. custom links ═══
create table if not exists public.custom_offers (
  id          uuid primary key default gen_random_uuid(),
  token       text not null unique default replace(gen_random_uuid()::text, '-', ''),
  booster_id  uuid not null references auth.users(id) on delete cascade,
  title       text not null check (char_length(title) between 3 and 120),
  description text check (char_length(description) <= 2000),
  game        text check (char_length(game) <= 120),
  price       numeric not null check (price >= 1 and price <= 5000),
  status      text not null default 'open' check (status in ('open', 'taken', 'cancelled')),
  expires_at  timestamptz not null default now() + interval '7 days',
  order_id    uuid references public.orders(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists custom_offers_booster on public.custom_offers(booster_id, created_at desc);
alter table public.custom_offers enable row level security;   -- no policies: only the functions below read or write it

create or replace function public.custom_offer_create(p_title text, p_description text, p_game text, p_price numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.custom_offers;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if not exists (select 1 from public.team_members where user_id = auth.uid() and role = 'booster') then raise exception 'Only boosters can make custom links'; end if;
  if char_length(trim(coalesce(p_title, ''))) < 3 or char_length(p_title) > 120 then raise exception 'Give the service a title (3 to 120 letters)'; end if;
  if char_length(coalesce(p_description, '')) > 2000 or char_length(coalesce(p_game, '')) > 120 then raise exception 'Some text is too long'; end if;
  if p_price is null or p_price < 1 or p_price > 5000 then raise exception 'The price must be between $1 and $5000'; end if;
  if (select count(*) from public.custom_offers where booster_id = auth.uid() and status = 'open' and expires_at > now()) >= 20 then
    raise exception 'You have 20 open links. Cancel one first'; end if;
  insert into public.custom_offers(booster_id, title, description, game, price)
    values (auth.uid(), trim(p_title), nullif(trim(p_description), ''), nullif(trim(p_game), ''), round(p_price, 2)) returning * into o;
  return jsonb_build_object('id', o.id, 'token', o.token, 'expires_at', o.expires_at);
end $$;

create or replace function public.custom_offers_mine() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'token', o.token, 'title', o.title, 'game', o.game, 'price', o.price,
           'status', case when o.status = 'open' and o.expires_at <= now() then 'expired' else o.status end,
           'expires_at', o.expires_at, 'created_at', o.created_at, 'order_code', x.code, 'order_status', x.status, 'payment_status', x.payment_status)
         order by o.created_at desc), '[]'::jsonb)
    from public.custom_offers o left join public.orders x on x.id = o.order_id
   where o.booster_id = auth.uid() and o.created_at > now() - interval '120 days' $$;

create or replace function public.custom_offer_cancel(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.custom_offers set status = 'cancelled' where id = p_id and booster_id = auth.uid() and status = 'open';
  if not found then raise exception 'That link can no longer be cancelled'; end if;
end $$;

-- what the client sees when they open the link (no ids, only what the page shows)
create or replace function public.custom_offer_public(p_token text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('title', o.title, 'description', o.description, 'game', o.game, 'price', o.price,
           'booster', coalesce((select m.display_name from public.team_members m where m.user_id = o.booster_id order by m.created_at limit 1), 'Booster'),
           'rank', public.booster_rank_of(o.booster_id),
           'state', case when o.status = 'taken' then 'taken' when o.status = 'cancelled' then 'cancelled' when o.expires_at <= now() then 'expired' else 'open' end)
    from public.custom_offers o where o.token = p_token and char_length(coalesce(p_token, '')) = 32 $$;

-- the client says yes: an order is made, assigned to the booster, with the fixed split
create or replace function public.custom_offer_accept(p_token text, p_name text, p_discord text, p_email text) returns text
language plpgsql security definer set search_path = public as $$
declare o public.custom_offers; t public.teams; ft uuid; ord public.orders; c text; n int := 0; share numeric; nm text;
begin
  if coalesce(trim(p_name), '') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if coalesce(trim(p_discord), '') = '' and coalesce(trim(p_email), '') = '' then raise exception 'Add a Discord username or an email so we can reach you'; end if;
  if char_length(coalesce(p_discord, '')) > 120 or char_length(coalesce(p_email, '')) > 160 then raise exception 'Some text is too long'; end if;
  if coalesce(p_email, '') <> '' and p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email address doesn''t look right'; end if;
  select * into o from public.custom_offers where token = p_token and char_length(coalesce(p_token, '')) = 32 for update;
  if not found then raise exception 'This link is not valid'; end if;
  if o.status = 'taken' then raise exception 'This link was already used'; end if;
  if o.status = 'cancelled' or o.expires_at <= now() then raise exception 'This link is no longer open. Ask your booster for a new one'; end if;
  if public.is_suspended(o.booster_id) then raise exception 'This booster is not available'; end if;
  select * into t from public.teams where is_host;
  if not found then raise exception 'The site is not ready for orders'; end if;
  -- the booster must be in the host team, or in a team that can fulfil the order
  if exists (select 1 from public.team_members where team_id = t.id and user_id = o.booster_id) then ft := null;
  else
    select team_id into ft from public.team_members where user_id = o.booster_id and role = 'booster' order by created_at limit 1;
    if ft is null then raise exception 'This booster is not available'; end if;
  end if;
  share := (select custom_link_share_percent from public.job_settings where id = 1);
  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, fulfil_team, game, game_name, category, customer_name, discord, email, items, total, subtotal,
                                notes, payment_plan, source, share_base, share_percent, house_percent)
      values (auth.uid(), c, t.id, ft, null, o.game, 'Custom service', trim(p_name), nullif(trim(p_discord), ''), nullif(trim(p_email), ''),
              jsonb_build_array(jsonb_build_object('title', o.title, 'category', 'Custom service', 'qty', 1, 'price', o.price, 'opts', coalesce(o.description, ''))),
              o.price, o.price, 'Custom link from the booster', 'upfront', 'Custom link', share, share, 100 - share)
      returning * into ord;
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  perform public.order_assign_to(ord, o.booster_id, 'Custom link');
  update public.custom_offers set status = 'taken', order_id = ord.id where id = o.id;
  perform public.notify(o.booster_id, 'custom_link', 'Your custom link was opened', coalesce(trim(p_name), 'A client') || ' ordered "' || o.title || '". The job starts when they have paid.', null, ord.id);
  return c;
end $$;

revoke all on function public.booster_rank_of(uuid), public.booster_share_of(uuid, numeric), public.orders_booster_share() from public, anon, authenticated;
revoke all on function public.booster_legendary_share_save(numeric), public.booster_rank_set(uuid, text), public.my_booster_rank(),
  public.custom_offer_create(text, text, text, numeric), public.custom_offers_mine(), public.custom_offer_cancel(uuid) from public, anon;
grant execute on function public.booster_legendary_share_save(numeric), public.booster_rank_set(uuid, text), public.my_booster_rank(),
  public.custom_offer_create(text, text, text, numeric), public.custom_offers_mine(), public.custom_offer_cancel(uuid) to authenticated;
revoke all on function public.booster_shares_admin() from public, anon;
grant execute on function public.booster_shares_admin() to authenticated;
revoke all on function public.custom_offer_public(text), public.custom_offer_accept(text, text, text, text) from public;
grant execute on function public.custom_offer_public(text), public.custom_offer_accept(text, text, text, text) to anon, authenticated;

select 'ranks and custom links ready: Legendary ' || s.legendary_share_percent || '%, custom links ' || s.custom_link_share_percent || '% to the booster' as result
  from public.job_settings s where s.id = 1;

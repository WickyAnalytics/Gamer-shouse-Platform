-- 36_spam_limits.sql: Phase 11, one person can't block ordering (SEC-10) and unpaid orders don't keep coupon uses (SEC-9).
-- Needs 05, 10, 13 and 24. Safe to run twice. Additive: two new tables, new triggers, two functions re-created with one
-- new line each. No existing row is changed or deleted.
--
--   Order limit: one customer (signed-in account, otherwise network address) may place 5 orders a minute and 30 an hour.
--   Staff with the Orders or Chat permission, team admins, imports and the SQL Editor are not limited.
--   Coupons (owner's choice 2026-12-19): an unpaid order holds its coupon use for 24 hours, a cancelled one gives it
--   back at once; if it is paid later it is counted again. Only orders placed after this file runs are tracked.
do $$ begin
  if to_regprocedure('public.check_discount(text,text,numeric)') is null then raise exception 'Run 24_booster_model.sql first'; end if;
end $$;

-- ═══ 1. the order limit ═══
create table if not exists public.order_rate (
  id bigint generated always as identity primary key,
  key text not null,
  at timestamptz not null default now()
);
create index if not exists order_rate_key on public.order_rate(key, at);
alter table public.order_rate enable row level security;   -- no policies: only the trigger below reads or writes it
revoke all on public.order_rate from anon, authenticated;

-- who is ordering: the account, otherwise a hash of the network address Cloudflare saw. null = not a web request.
create or replace function public.order_rate_key() returns text
language plpgsql stable security definer set search_path = public as $$
declare h json; ip text;
begin
  if auth.uid() is not null then return 'u:' || auth.uid(); end if;
  begin h := nullif(current_setting('request.headers', true), '')::json; exception when others then return null; end;
  ip := coalesce(nullif(h->>'cf-connecting-ip', ''), nullif(trim(split_part(h->>'x-forwarded-for', ',', 1)), ''));
  return case when ip is null then null else 'ip:' || md5(ip) end;
end $$;

create or replace function public.orders_rate_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text := public.order_rate_key();
begin
  if k is null or coalesce(new.imported, false) or coalesce(current_setting('app.import', true), '') = '1'
     or public.has_perm('orders') or public.has_perm('chat') or public.is_team_admin(new.team_id) then return new; end if;
  perform pg_advisory_xact_lock(hashtext(k));   -- two requests at once can't both slip under the limit
  if (select count(*) from public.order_rate where key = k and at > now() - interval '1 minute') >= 5
     or (select count(*) from public.order_rate where key = k and at > now() - interval '1 hour') >= 30 then
    raise exception 'You have placed several orders in a short time. Please wait a while and try again' using errcode = 'P0001';
  end if;
  insert into public.order_rate(key) values (k);
  return new;
end $$;
drop trigger if exists orders_rate_limit on public.orders;
create trigger orders_rate_limit before insert on public.orders for each row execute function public.orders_rate_limit();

-- ═══ 2. coupon uses ═══
create table if not exists public.discount_holds (
  order_id uuid primary key references public.orders(id) on delete cascade,
  discount_id uuid not null references public.discount_codes(id) on delete cascade,
  created_at timestamptz not null default now(),
  released_at timestamptz   -- set = the use was given back
);
create index if not exists discount_holds_open on public.discount_holds(discount_id) where released_at is null;
alter table public.discount_holds enable row level security;
revoke all on public.discount_holds from anon, authenticated;

-- give back the uses of orders that stayed unpaid for 24 hours (null = every team)
create or replace function public.discount_release_due(p_team uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  with freed as (
    update public.discount_holds h set released_at = now()
      from public.orders o
     where o.id = h.order_id and h.released_at is null and o.payment_status = 'unpaid'
       and h.created_at < now() - interval '24 hours' and (p_team is null or o.team_id = p_team)
    returning h.discount_id),
  n as (select discount_id, count(*) as c from freed group by discount_id)
  update public.discount_codes d set uses = greatest(d.uses - n.c, 0) from n where d.id = n.discount_id;
end $$;

create or replace function public.orders_discount_follow() returns trigger
language plpgsql security definer set search_path = public as $$
declare did uuid;
begin
  if tg_op = 'INSERT' then
    if new.discount_code is not null then
      insert into public.discount_holds(order_id, discount_id)
        select new.id, d.id from public.discount_codes d where d.team_id = new.team_id and d.code = new.discount_code limit 1
        on conflict (order_id) do nothing;
    end if;
  elsif new.payment_status = 'paid' and old.payment_status is distinct from 'paid' then
    -- paid after the use was given back: count it again
    update public.discount_holds set released_at = null where order_id = new.id and released_at is not null returning discount_id into did;
    if did is not null then update public.discount_codes set uses = uses + 1 where id = did; end if;
  elsif new.status = 'cancelled' and old.status is distinct from 'cancelled' and new.payment_status = 'unpaid' then
    update public.discount_holds set released_at = now() where order_id = new.id and released_at is null returning discount_id into did;
    if did is not null then update public.discount_codes set uses = greatest(uses - 1, 0) where id = did; end if;
  end if;
  return null;
end $$;
drop trigger if exists orders_discount_follow on public.orders;
create trigger orders_discount_follow after insert or update of status, payment_status on public.orders
  for each row execute function public.orders_discount_follow();

revoke all on function public.order_rate_key(), public.orders_rate_limit(), public.discount_release_due(uuid),
  public.orders_discount_follow() from public, anon, authenticated;

-- ═══ 3. 13's create_order and 24's check_discount, each with the one line marked "36:" ═══
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text, p_team_req text default null, p_discount text default null)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; dc public.discount_codes; pct int := 0; sub numeric; gname text; lines jsonb; tot numeric; c text; n int := 0; rt uuid; cats text;
        e jsonb; ru public.runs; q int; run_lines jsonb := '[]'; booked jsonb := '[]'; oid uuid; nsvc int;
begin
  select * into t from public.teams where slug = p_team;
  if not found then raise exception 'Unknown team'; end if;
  if coalesce(trim(p_name),'') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if coalesce(trim(p_discord),'') = '' and coalesce(trim(p_email),'') = '' then raise exception 'Add a Discord username or an email so we can reach you'; end if;
  if char_length(coalesce(p_discord,'')) > 120 or char_length(coalesce(p_email,'')) > 160 or char_length(coalesce(p_notes,'')) > 3000 then raise exception 'Some text is too long'; end if;
  if coalesce(p_email,'') <> '' and p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email address doesn''t look right'; end if;
  if p_plan is null or p_plan not in ('upfront','after') then p_plan := 'after'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 100 then raise exception 'Your order is empty'; end if;
  if jsonb_array_length(p_items) = 0 and char_length(coalesce(trim(p_notes),'')) < 5 then raise exception 'Please describe what you need'; end if;
  if (select count(*) from public.orders where team_id = t.id and created_at > now() - interval '1 minute') >= 30 then raise exception 'We are receiving a lot of orders right now. Please try again in a minute'; end if;
  if coalesce(p_team_req,'') <> '' then
    select team_id into rt from public.team_codes where code = upper(trim(p_team_req));
    if rt is null then raise exception 'That team code was not found. Check it, or leave it empty and we will pick a team'; end if;
  end if;

  -- prices and titles come from OUR catalog, never from the browser
  select count(*) into nsvc from jsonb_array_elements(p_items) x where not (x ? 'run');
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.data->>'title', 'category', s.data->>'category', 'qty', q.qty,
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then public.opt_price(regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric, s.data->'options', q.opts) end,
           'opts', public.opt_labels(s.data->'options', q.opts),
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty, coalesce(x->'opts', '[]'::jsonb) as opts from jsonb_array_elements(p_items) x where not (x ? 'run')) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and nsvc > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;

  -- seats on scheduled runs: lock each run so two clients can never take the last seat at the same time
  for e in select v from jsonb_array_elements(p_items) v where v ? 'run' order by v->>'run' loop
    if coalesce(e->>'run', '') !~ '^[0-9a-f-]{36}$' then raise exception 'That run is no longer available. Please refresh the page'; end if;
    select * into ru from public.runs where id = (e->>'run')::uuid for update;
    if not found or not ru.visible or ru.status not in ('scheduled', 'full') or (ru.starts_at is not null and ru.starts_at <= now()) then
      raise exception 'That run is no longer available. Please refresh the page'; end if;
    q := least(greatest(coalesce((e->>'qty')::int, 1), 1), 100);
    if ru.seats_total - ru.seats_taken < q then
      raise exception '% has only % seat(s) left', ru.title, greatest(ru.seats_total - ru.seats_taken, 0); end if;
    if exists (select 1 from jsonb_array_elements(booked) b where b->>'run' = ru.id::text) then raise exception 'The same run is in your cart twice'; end if;
    run_lines := run_lines || jsonb_build_array(jsonb_build_object('run', ru.id, 'id', ru.service_id, 'title', ru.title, 'category', 'Scheduled run', 'qty', q,
      'price', coalesce(ru.sale_price, ru.price), 'unit', 'seat',
      'opts', concat_ws(' · ', case when ru.starts_at is null then 'Flex start' else 'Start: ' || to_char(ru.starts_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI') || ' UTC' end,
                        ru.run_type, ru.difficulty, ru.region)));
    booked := booked || jsonb_build_array(jsonb_build_object('run', ru.id, 'qty', q));
    if rt is null and ru.team_id <> t.id then rt := ru.team_id; end if;
  end loop;
  lines := lines || run_lines;

  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  sub := tot;
  if coalesce(trim(p_discount),'') <> '' then
    perform public.discount_release_due(t.id);   -- 36: give back uses held by old unpaid orders first
    select * into dc from public.discount_codes where team_id = t.id and upper(code) = upper(trim(p_discount)) and active and (max_uses is null or uses < max_uses) and (expires_at is null or expires_at > now()) and (min_total is null or sub >= min_total);
    if not found then raise exception 'That discount code is not valid for this order'; end if;
    pct := dc.percent; tot := round(sub * (100 - pct) / 100.0, 2);
  end if;
  select string_agg(distinct nullif(l->>'category',''), ', ') into cats from jsonb_array_elements(lines) l;
  select data->>'name' into gname from public.items where team_id = t.id and kind = 'game' and data->>'slug' = p_game limit 1;

  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, game, game_name, category, requested_team, customer_name, discord, email, items, total, notes, payment_plan, subtotal, discount_code, discount_percent)
      values (auth.uid(), c, t.id, p_game, gname, left(cats, 300), rt, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan, sub, dc.code, pct)
      returning id into oid;
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  if dc.id is not null then update public.discount_codes set uses = uses + 1 where id = dc.id; end if;
  if jsonb_array_length(booked) > 0 then
    perform set_config('app.run_seats', '1', true);
    for e in select v from jsonb_array_elements(booked) v loop
      insert into public.run_bookings(run_id, order_id, seats) values ((e->>'run')::uuid, oid, (e->>'qty')::int);
      update public.runs set seats_taken = seats_taken + (e->>'qty')::int where id = (e->>'run')::uuid;
    end loop;
    perform set_config('app.run_seats', '', true);
  end if;
  return c;
end $$;

create or replace function public.check_discount(p_team text, p_code text, p_total numeric default null) returns int
language plpgsql security definer set search_path = public as $$
declare dc public.discount_codes;
begin
  perform public.discount_release_due(null);   -- 36
  select d.* into dc from public.discount_codes d join public.teams t on t.id = d.team_id
   where t.slug = p_team and t.is_host and upper(d.code) = upper(trim(p_code)) and d.active and (d.max_uses is null or d.uses < d.max_uses) and (d.expires_at is null or d.expires_at > now());
  if not found then raise exception 'That code is not valid'; end if;
  if dc.min_total is not null and coalesce(p_total, 0) < dc.min_total then raise exception 'This code needs an order of at least $%', dc.min_total; end if;
  return dc.percent;
end $$;

select 'spam limits ready' as result;

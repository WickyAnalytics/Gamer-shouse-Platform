-- ════════════════════════════════════════════════════════════════════
--  Gamer's House · STOREFRONT (run ONCE, after 01, 03 and 04; safe to re-run)
--   • Service options with a live price (Pilot / Selfplay, priority, ...), priced by the database
--   • Discount codes (percent, usage limit, expiry, minimum)
--   • Order chat between client and team
-- ════════════════════════════════════════════════════════════════════

-- ── options: each line of a service's "options" is  Group: Choice | Choice +15 | Choice +20% | Choice x1.5
create or replace function public.opt_parse(p_line text) returns table(grp text, idx int, label text, kind text, amt numeric)
language plpgsql immutable as $$
declare g text; parts text[]; p text; i int := 0; m text[];
begin
  if position(':' in coalesce(p_line,'')) = 0 then return; end if;
  g := trim(split_part(p_line, ':', 1)); parts := string_to_array(substr(p_line, position(':' in p_line) + 1), '|');
  foreach p in array parts loop
    p := trim(p); if p = '' then continue; end if;
    m := regexp_match(p, '^(.*?)\s*(?:\+\s*\$?(\d+(?:\.\d+)?)(%)?|[xX×]\s*(\d+(?:\.\d+)?))\s*$');
    grp := g; idx := i; i := i + 1;
    if m is null then label := p; kind := 'add'; amt := 0;
    elsif m[4] is not null then label := trim(m[1]); kind := 'mult'; amt := m[4]::numeric;
    elsif m[3] = '%' then label := trim(m[1]); kind := 'pct'; amt := m[2]::numeric;
    else label := trim(m[1]); kind := 'add'; amt := m[2]::numeric; end if;
    return next;
  end loop;
end $$;

-- p_picks = array of the chosen labels, in the same order as the option lines (missing = first choice)
create or replace function public.opt_price(p_base numeric, p_opts jsonb, p_picks jsonb) returns numeric
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; add_sum numeric := 0; mult numeric := 1; pct numeric := 0; found_pick boolean;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return p_base; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end; found_pick := false;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      if (pick is null and r.idx = 0) or r.label = pick then
        found_pick := true;
        if r.kind = 'add' then add_sum := add_sum + r.amt; elsif r.kind = 'pct' then pct := pct + r.amt; else mult := mult * r.amt; end if;
        exit;
      end if;
    end loop;
    if pick is not null and not found_pick then raise exception 'That option is no longer available. Please refresh the page'; end if;
    gi := gi + 1;
  end loop;
  return round((p_base * mult + add_sum) * (1 + pct / 100.0), 2);
end $$;

create or replace function public.opt_labels(p_opts jsonb, p_picks jsonb) returns text
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; o text[] := '{}';
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return null; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      if (pick is null and r.idx = 0) or r.label = pick then o := o || (r.grp || ': ' || r.label); exit; end if;
    end loop;
    gi := gi + 1;
  end loop;
  return nullif(array_to_string(o, ' · '), '');
end $$;

-- ── discount codes ──
create table if not exists public.discount_codes (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams(id) on delete cascade,
  code text not null check (char_length(code) between 3 and 30),
  percent int not null check (percent between 1 and 90),
  active boolean not null default true,
  max_uses int, uses int not null default 0,
  min_total numeric, expires_at timestamptz,
  note text, created_at timestamptz not null default now());
create unique index if not exists discount_code_unique on public.discount_codes(team_id, upper(code));
alter table public.discount_codes enable row level security;
drop policy if exists "discount admin all" on public.discount_codes;
create policy "discount admin all" on public.discount_codes for all using (public.is_team_admin(team_id)) with check (public.is_team_admin(team_id));
grant select, insert, update, delete on public.discount_codes to authenticated;

alter table public.orders add column if not exists subtotal numeric;
alter table public.orders add column if not exists discount_code text;
alter table public.orders add column if not exists discount_percent int not null default 0;

-- the cart asks "is this code good?" before the client sends the order
create or replace function public.check_discount(p_team text, p_code text, p_total numeric default null) returns int
language plpgsql stable security definer set search_path = public as $$
declare dc public.discount_codes;
begin
  select d.* into dc from public.discount_codes d join public.teams t on t.id = d.team_id
   where t.slug = p_team and upper(d.code) = upper(trim(p_code)) and d.active and (d.max_uses is null or d.uses < d.max_uses) and (d.expires_at is null or d.expires_at > now());
  if not found then raise exception 'That code is not valid'; end if;
  if dc.min_total is not null and coalesce(p_total, 0) < dc.min_total then raise exception 'This code needs an order of at least $%', dc.min_total; end if;
  return dc.percent;
end $$;

drop function if exists public.create_order(text,text,text,text,text,jsonb,text,text,text);
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text, p_team_req text default null, p_discount text default null)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; dc public.discount_codes; pct int := 0; sub numeric; gname text; lines jsonb; tot numeric; c text; n int := 0; rt uuid; cats text;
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
    select id into rt from public.teams where slug = p_team_req and listed;
    if rt is null then raise exception 'That team is not available. Pick another team, or leave it to us'; end if;
  end if;

  -- prices and titles come from OUR catalog, never from the browser
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.data->>'title', 'category', s.data->>'category', 'qty', q.qty,
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then public.opt_price(regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric, s.data->'options', q.opts) end,
           'opts', public.opt_labels(s.data->'options', q.opts),
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty, coalesce(x->'opts', '[]'::jsonb) as opts from jsonb_array_elements(p_items) x) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and jsonb_array_length(p_items) > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;
  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  sub := tot;
  if coalesce(trim(p_discount),'') <> '' then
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
      values (auth.uid(), c, t.id, p_game, gname, left(cats, 300), rt, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan, sub, dc.code, pct);
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  if dc.id is not null then update public.discount_codes set uses = uses + 1 where id = dc.id; end if;
  return c;
end $$;

create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'game', o.game_name, 'category', o.category,
    'team', coalesce(ft.name, rt.name, t.name), 'team_confirmed', (o.fulfil_team is not null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('title', i->>'title', 'qty', i->'qty', 'price', i->'price', 'opts', i->'opts')), '[]'::jsonb) from jsonb_array_elements(o.items) i),
    'total', o.total, 'subtotal', o.subtotal, 'discount_code', o.discount_code, 'discount_percent', o.discount_percent, 'status', o.status, 'payment_status', o.payment_status, 'payment_plan', o.payment_plan,
    'assigned_name', o.assigned_name, 'created_at', o.created_at, 'completed_at', o.completed_at, 'client_confirmed_at', o.client_confirmed_at, 'mine', (o.client_id is not null and o.client_id = auth.uid()))
  from public.orders o join public.teams t on t.id = o.team_id
  left join public.teams ft on ft.id = o.fulfil_team
  left join public.teams rt on rt.id = o.requested_team
  where o.code = upper(trim(p_code)) limit 1 $$;

-- ── order chat ──
create table if not exists public.order_messages (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  sender text not null check (sender in ('client','team')),
  sender_name text,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now());
create index if not exists order_messages_order on public.order_messages(order_id, id);
alter table public.order_messages enable row level security;
drop policy if exists "msg staff read" on public.order_messages;
drop policy if exists "msg staff write" on public.order_messages;
create policy "msg staff read" on public.order_messages for select using (exists (select 1 from public.orders o where o.id = order_messages.order_id));
create policy "msg staff write" on public.order_messages for insert with check (sender = 'team' and exists (select 1 from public.orders o where o.id = order_messages.order_id));
grant select, insert on public.order_messages to authenticated;

-- a client (signed in as the owner of the order, or holding the code of a guest order) reads the chat
create or replace function public.order_chat(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(p_code));
  if not found or (o.client_id is not null and o.client_id is distinct from auth.uid()) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'sender', m.sender, 'name', m.sender_name, 'body', m.body, 'at', m.created_at) order by m.id)
                   from public.order_messages m where m.order_id = o.id), '[]'::jsonb);
end $$;

create or replace function public.post_order_message(p_code text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; t public.teams; b text := left(trim(coalesce(p_body,'')), 1000);
begin
  if b = '' then raise exception 'Write a message first'; end if;
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  if o.client_id is not null and o.client_id is distinct from auth.uid() then raise exception 'Sign in with the account that placed this order'; end if;
  if (select count(*) from public.order_messages where order_id = o.id and sender = 'client' and created_at > now() - interval '1 minute') >= 10 then raise exception 'Slow down a little. Try again in a minute'; end if;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'client', o.customer_name, b);
  select * into t from public.teams where id = o.team_id;
  perform public.discord_post(coalesce(o.fulfil_team, o.team_id), public.order_embed(o, t, '💬 ' || o.code || ' · Client: ' || left(b, 180), 3900150, false));
end $$;

-- the new money columns never change after the order is created
create or replace function public.orders_freeze() returns trigger language plpgsql as $$
begin new.subtotal := old.subtotal; new.discount_code := old.discount_code; new.discount_percent := old.discount_percent; return new; end $$;
drop trigger if exists orders_freeze on public.orders;
create trigger orders_freeze before update on public.orders for each row execute function public.orders_freeze();

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.team_role(uuid), public.is_team_staff(uuid), public.is_team_admin(uuid), public.is_platform_admin() to anon, authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text,text,text), public.track_order(text), public.confirm_order(text),
  public.check_discount(text,text,numeric), public.order_chat(text), public.post_order_message(text,text) to anon, authenticated;
grant execute on function public.opt_parse(text), public.opt_price(numeric,jsonb,jsonb), public.opt_labels(jsonb,jsonb) to anon, authenticated;
grant execute on function public.my_orders(), public.claim_order(text) to authenticated;
grant execute on function public.set_team_webhook(uuid,text), public.webhook_status(uuid), public.test_discord(uuid), public.update_team_settings(uuid,text,text),
  public.add_team_member(uuid,text,text,text), public.remove_team_member(uuid,uuid),
  public.route_order(uuid,text,uuid), public.save_team(uuid,text,text,text,text,text[],text,boolean), public.delete_team(uuid) to authenticated;

select 'Storefront ready' as result;

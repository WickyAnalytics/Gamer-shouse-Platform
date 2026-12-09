-- ════════════════════════════════════════════════════════════════════
--  Gamer's House platform · database schema (run ONCE, no edits needed)
--  Supabase → SQL Editor → New query → paste everything → Run.
--  Safe to run again later: it only creates what's missing / replaces functions.
--
--  Multi-team ready: every row belongs to a team. Roles per team:
--    owner   everything, incl. members and Discord settings
--    admin   edit the catalog, payments, archive, members
--    booster see orders, take them, mark them completed
-- ════════════════════════════════════════════════════════════════════

do $$ begin create extension if not exists pg_net; exception when others then raise notice 'pg_net not enabled: %', sqlerrm; end $$;

-- ── teams ───────────────────────────────────────────────────────────
create table if not exists public.teams (
  id          uuid primary key default gen_random_uuid(),
  slug        text not null unique check (slug ~ '^[a-z0-9-]{2,40}$'),
  name        text not null check (char_length(name) between 1 and 80),
  code_prefix text not null default 'ORD' check (code_prefix ~ '^[A-Z0-9]{2,6}$'),
  site_url    text check (site_url is null or char_length(site_url) <= 300),
  created_at  timestamptz not null default now()
);
-- Secrets live in their own table that the public API can never read.
create table if not exists public.team_secrets (
  team_id         uuid primary key references public.teams(id) on delete cascade,
  discord_webhook text
);
create table if not exists public.team_members (
  team_id      uuid not null references public.teams(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role         text not null check (role in ('owner','admin','booster')),
  display_name text not null check (char_length(display_name) between 1 and 60),
  created_at   timestamptz not null default now(),
  primary key (team_id, user_id)
);

-- ── role helpers (security definer: they bypass RLS, so policies can use them safely) ──
create or replace function public.team_role(t uuid) returns text
language sql stable security definer set search_path = public as $$
  select role from public.team_members where team_id = t and user_id = auth.uid() $$;
create or replace function public.is_team_staff(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.team_members where team_id = t and user_id = auth.uid()) $$;
create or replace function public.is_team_admin(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.team_members where team_id = t and user_id = auth.uid() and role in ('owner','admin')) $$;

-- ── catalog content: site settings, games, categories, services, boosters, reviews, FAQ ──
create table if not exists public.items (
  id          uuid primary key default gen_random_uuid(),
  team_id     uuid not null references public.teams(id) on delete cascade,
  kind        text not null check (kind in ('site','game','category','service','member','review','faq')),
  data        jsonb not null default '{}'::jsonb,
  sort_order  int  not null default 0,
  visible     boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create unique index if not exists one_site_per_team on public.items(team_id) where kind = 'site';
create index if not exists items_team_kind on public.items(team_id, kind, sort_order);
create index if not exists items_game on public.items((data->>'game')) where kind in ('service','category');

create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists items_touch on public.items;
create trigger items_touch before update on public.items for each row execute function public.touch_updated_at();

-- ── orders ──────────────────────────────────────────────────────────
create table if not exists public.orders (
  id             uuid primary key default gen_random_uuid(),
  code           text not null unique,
  team_id        uuid not null references public.teams(id) on delete cascade,
  game           text,                      -- game slug
  game_name      text,
  customer_name  text not null,
  discord        text,
  email          text,
  items          jsonb not null default '[]'::jsonb,   -- snapshot: title, qty, price (taken from the catalog by the server)
  total          numeric not null default 0,
  notes          text,
  payment_plan   text not null default 'after' check (payment_plan in ('upfront','after')),
  status         text not null default 'pending' check (status in ('pending','in_progress','completed','cancelled')),
  payment_status text not null default 'unpaid'  check (payment_status in ('unpaid','paid','refunded')),
  assigned_to    uuid,
  assigned_name  text,
  staff_notes    text,
  archived       boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  completed_at   timestamptz,
  paid_at        timestamptz
);
create index if not exists orders_team_created on public.orders(team_id, created_at desc);

create table if not exists public.order_events (
  id         bigint generated always as identity primary key,
  order_id   uuid not null references public.orders(id) on delete cascade,
  team_id    uuid not null references public.teams(id) on delete cascade,
  at         timestamptz not null default now(),
  actor_name text,
  kind       text not null,
  detail     text
);
create index if not exists order_events_order on public.order_events(order_id, at);

-- ── Discord ─────────────────────────────────────────────────────────
-- Internal: posts a JSON payload to the team's webhook (asynchronously, never blocks or fails an order).
create or replace function public.discord_post(p_team uuid, p_payload jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare w text;
begin
  select discord_webhook into w from public.team_secrets where team_id = p_team;
  if coalesce(w,'') = '' then return; end if;
  begin
    perform net.http_post(url := w, body := p_payload, headers := '{"Content-Type":"application/json"}'::jsonb);
  exception when others then
    raise warning 'discord_post failed: %', sqlerrm;
  end;
end $$;

create or replace function public.order_items_text(p jsonb) returns text language sql immutable as $$
  select coalesce(string_agg('• ' || (i->>'title') || ' ×' || coalesce(i->>'qty','1') ||
    case when i->>'price' is not null
      then ' — $' || trim(trailing '.' from trim(trailing '0' from to_char((i->>'price')::numeric * coalesce((i->>'qty')::int,1), 'FM999999990.00')))
      else ' — quote' end, E'\n'), '')
  from jsonb_array_elements(p) i $$;

create or replace function public.order_embed(o public.orders, t public.teams, headline text, color int, p_full boolean) returns jsonb
language plpgsql stable set search_path = public as $$
declare f jsonb;
begin
  f := jsonb_build_array(
    jsonb_build_object('name','Game','value',coalesce(nullif(o.game_name,''),'—'),'inline',true),
    jsonb_build_object('name','Status','value',initcap(replace(o.status,'_',' ')),'inline',true),
    jsonb_build_object('name','Payment','value',initcap(o.payment_status) || case when o.payment_plan = 'upfront' then ' (wants to pay first)' else ' (pays after)' end,'inline',true));
  if p_full then
    f := f || jsonb_build_array(
      jsonb_build_object('name','Customer','value',left(o.customer_name || case when coalesce(o.discord,'')<>'' then ' · Discord: ' || o.discord else '' end || case when coalesce(o.email,'')<>'' then ' · ' || o.email else '' end, 1000),'inline',false),
      jsonb_build_object('name','Total','value','$' || trim(trailing '.' from trim(trailing '0' from to_char(o.total,'FM999999990.00'))),'inline',true));
    if coalesce(o.notes,'') <> '' then f := f || jsonb_build_array(jsonb_build_object('name','Notes','value',left(o.notes,1000),'inline',false)); end if;
  end if;
  return jsonb_build_object(
    'username', left(t.name || ' orders', 80),
    'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),   -- customer text can never ping @everyone
    'embeds', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'title', left(headline, 250),
      'description', nullif(left(public.order_items_text(o.items), 3500), ''),
      'color', color,
      'url', case when coalesce(t.site_url,'') ~ '^https?://' then rtrim(t.site_url,'/') || '/#/dashboard' end,
      'fields', f,
      'footer', jsonb_build_object('text', 'Order ' || o.code),
      'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))));
end $$;

-- Audit trail + Discord messages for every order change.
create or replace function public.orders_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); an text; t public.teams;
begin
  select * into t from public.teams where id = new.team_id;
  select display_name into an from public.team_members where team_id = new.team_id and user_id = actor;
  an := coalesce(an, case when actor is null then 'System' else 'Staff' end);
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'created', 'Order placed');
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🆕 New order ' || new.code || ' · Pending', 16096779, true));
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'status', initcap(replace(old.status,'_',' ')) || ' → ' || initcap(replace(new.status,'_',' ')));
    perform public.discord_post(new.team_id, public.order_embed(new, t,
      case new.status
        when 'in_progress' then '🛠️ ' || new.code || ' · In progress' || coalesce(' · ' || new.assigned_name, '')
        when 'completed'   then '✅ ' || new.code || ' · Work completed' || coalesce(' · by ' || new.assigned_name, '') || case when new.payment_status = 'unpaid' then ' · awaiting payment' else '' end
        when 'cancelled'   then '🚫 ' || new.code || ' · Cancelled by ' || an
        else '↩️ ' || new.code || ' · Back to Pending' end,
      case new.status when 'in_progress' then 3900150 when 'completed' then 2278750 when 'cancelled' then 7041664 else 16096779 end, false));
  end if;
  if new.payment_status is distinct from old.payment_status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'payment', initcap(old.payment_status) || ' → ' || initcap(new.payment_status));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '💰 ' || new.code || ' · Payment: ' || initcap(new.payment_status), 11032055, false));
  end if;
  if new.assigned_name is distinct from old.assigned_name then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'assigned', 'Assigned to ' || coalesce(new.assigned_name, 'nobody'));
  end if;
  if new.archived is distinct from old.archived then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'archive', case when new.archived then 'Archived' else 'Restored from archive' end);
  end if;
  return null;
end $$;
drop trigger if exists orders_audit_trg on public.orders;
create trigger orders_audit_trg after insert or update on public.orders for each row execute function public.orders_audit();

-- Guard: what each role may change, and automatic timestamps.
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- these never change after creation
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  new.total := old.total; new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at;
  -- boosters may work orders, but money and the archive belong to admins
  if auth.uid() is not null and not public.is_team_admin(old.team_id) then
    if new.payment_status is distinct from old.payment_status or new.archived is distinct from old.archived or new.status = 'cancelled' and old.status <> 'cancelled' then
      raise exception 'Only an admin can change payment, cancel or archive orders';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;
drop trigger if exists orders_guard_trg on public.orders;
create trigger orders_guard_trg before update on public.orders for each row execute function public.orders_guard();

-- ── public functions (the ONLY way a customer touches orders) ───────
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; gname text; lines jsonb; tot numeric; c text; n int := 0;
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

  -- prices and titles come from OUR catalog, never from the browser
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.data->>'title', 'category', s.data->>'category', 'qty', q.qty,
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric end,
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty from jsonb_array_elements(p_items) x) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and jsonb_array_length(p_items) > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;
  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  select data->>'name' into gname from public.items where team_id = t.id and kind = 'game' and data->>'slug' = p_game limit 1;

  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(code, team_id, game, game_name, customer_name, discord, email, items, total, notes, payment_plan)
      values (c, t.id, p_game, gname, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan);
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  return c;
end $$;

create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'game', o.game_name, 'team', t.name,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('title', i->>'title', 'qty', i->'qty', 'price', i->'price')), '[]'::jsonb) from jsonb_array_elements(o.items) i),
    'total', o.total, 'status', o.status, 'payment_status', o.payment_status, 'payment_plan', o.payment_plan,
    'assigned_name', o.assigned_name, 'created_at', o.created_at, 'completed_at', o.completed_at)
  from public.orders o join public.teams t on t.id = o.team_id
  where o.code = upper(trim(p_code)) limit 1 $$;

-- ── staff functions ─────────────────────────────────────────────────
create or replace function public.set_team_webhook(p_team uuid, p_url text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  if coalesce(p_url,'') <> '' and p_url !~ '^https://(discord|discordapp)\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then
    raise exception 'That does not look like a Discord webhook URL (https://discord.com/api/webhooks/…)'; end if;
  insert into public.team_secrets(team_id, discord_webhook) values (p_team, nullif(p_url,''))
  on conflict (team_id) do update set discord_webhook = excluded.discord_webhook;
end $$;
create or replace function public.webhook_status(p_team uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare w text;
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  select discord_webhook into w from public.team_secrets where team_id = p_team;
  return case when coalesce(w,'') = '' then null else '…' || right(w, 6) end;
end $$;
create or replace function public.test_discord(p_team uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t public.teams;
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  select * into t from public.teams where id = p_team;
  perform public.discord_post(p_team, jsonb_build_object('username', left(t.name || ' orders', 80), 'allowed_mentions', jsonb_build_object('parse','[]'::jsonb),
    'content', '✅ Discord notifications are connected. New orders and status changes will appear in this channel.'));
end $$;
create or replace function public.update_team_settings(p_team uuid, p_name text, p_site_url text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  update public.teams set name = coalesce(nullif(trim(p_name),''), name), site_url = nullif(trim(p_site_url),'') where id = p_team;
end $$;
create or replace function public.add_team_member(p_team uuid, p_email text, p_role text, p_name text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare u uuid;
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  if p_role not in ('owner','admin','booster') then raise exception 'Unknown role'; end if;
  if p_role = 'owner' and public.team_role(p_team) <> 'owner' then raise exception 'Only an owner can add owners'; end if;
  select id into u from auth.users where lower(email) = lower(trim(p_email));
  if u is null then raise exception 'No account with that email. Create the user first in Supabase → Authentication → Users'; end if;
  insert into public.team_members(team_id, user_id, role, display_name) values (p_team, u, p_role, coalesce(nullif(trim(p_name),''), split_part(p_email,'@',1)))
  on conflict (team_id, user_id) do update set role = excluded.role, display_name = excluded.display_name;
end $$;
create or replace function public.remove_team_member(p_team uuid, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r text;
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  select role into r from public.team_members where team_id = p_team and user_id = p_user;
  if r = 'owner' and (public.team_role(p_team) <> 'owner' or (select count(*) from public.team_members where team_id = p_team and role = 'owner') <= 1) then
    raise exception 'Owners can only be removed by another owner, and a team always keeps one owner'; end if;
  delete from public.team_members where team_id = p_team and user_id = p_user;
end $$;
-- Used from the SQL Editor only (02_first_team.sql).
create or replace function public.bootstrap_team(p_slug text, p_name text, p_prefix text, p_owner_email text, p_owner_name text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare t uuid; u uuid;
begin
  select id into u from auth.users where lower(email) = lower(trim(p_owner_email));
  if u is null then raise exception 'Create the user % first (Authentication → Users → Add user, tick Auto Confirm)', p_owner_email; end if;
  insert into public.teams(slug, name, code_prefix) values (p_slug, p_name, upper(p_prefix))
  on conflict (slug) do update set name = excluded.name, code_prefix = excluded.code_prefix returning id into t;
  insert into public.team_members(team_id, user_id, role, display_name) values (t, u, 'owner', p_owner_name)
  on conflict (team_id, user_id) do update set role = 'owner', display_name = excluded.display_name;
  insert into public.team_secrets(team_id) values (t) on conflict do nothing;
  return 'Team ' || p_slug || ' is ready. Owner: ' || p_owner_email;
end $$;

-- ── permissions on functions ────────────────────────────────────────
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.team_role(uuid), public.is_team_staff(uuid), public.is_team_admin(uuid) to anon, authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text), public.track_order(text) to anon, authenticated;
grant execute on function public.set_team_webhook(uuid,text), public.webhook_status(uuid), public.test_discord(uuid), public.update_team_settings(uuid,text,text),
  public.add_team_member(uuid,text,text,text), public.remove_team_member(uuid,uuid) to authenticated;

-- ── row level security ──────────────────────────────────────────────
alter table public.teams        enable row level security;
alter table public.team_secrets enable row level security;     -- no policies: unreachable from the API
revoke all on public.team_secrets from anon, authenticated;
alter table public.team_members enable row level security;
alter table public.items        enable row level security;
alter table public.orders       enable row level security;
alter table public.order_events enable row level security;

drop policy if exists "teams public read" on public.teams;
create policy "teams public read" on public.teams for select using (true);

drop policy if exists "members read" on public.team_members;
create policy "members read" on public.team_members for select using (user_id = auth.uid() or public.is_team_staff(team_id));

drop policy if exists "items public read" on public.items;
drop policy if exists "items admin insert" on public.items;
drop policy if exists "items admin update" on public.items;
drop policy if exists "items admin delete" on public.items;
create policy "items public read"  on public.items for select using (visible or public.is_team_staff(team_id));
create policy "items admin insert" on public.items for insert with check (public.is_team_admin(team_id));
create policy "items admin update" on public.items for update using (public.is_team_admin(team_id)) with check (public.is_team_admin(team_id));
create policy "items admin delete" on public.items for delete using (public.is_team_admin(team_id));

drop policy if exists "orders staff read" on public.orders;
drop policy if exists "orders staff update" on public.orders;
drop policy if exists "orders admin delete" on public.orders;
create policy "orders staff read"   on public.orders for select using (public.is_team_staff(team_id));
create policy "orders staff update" on public.orders for update using (public.is_team_staff(team_id)) with check (public.is_team_staff(team_id));
create policy "orders admin delete" on public.orders for delete using (public.is_team_admin(team_id));

drop policy if exists "events staff read" on public.order_events;
create policy "events staff read" on public.order_events for select using (public.is_team_staff(team_id));

-- ── image storage: public read, writes only by the team's admins into <team id>/… ──
insert into storage.buckets (id, name, public) values ('site','site', true) on conflict (id) do update set public = true;
drop policy if exists "site admin insert" on storage.objects;
drop policy if exists "site admin update" on storage.objects;
drop policy if exists "site admin delete" on storage.objects;
create policy "site admin insert" on storage.objects for insert with check (bucket_id = 'site' and public.is_team_admin(((storage.foldername(name))[1])::uuid));
create policy "site admin update" on storage.objects for update using (bucket_id = 'site' and public.is_team_admin(((storage.foldername(name))[1])::uuid));
create policy "site admin delete" on storage.objects for delete using (bucket_id = 'site' and public.is_team_admin(((storage.foldername(name))[1])::uuid));

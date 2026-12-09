-- ════════════════════════════════════════════════════════════════════
--  Gamer's House · MARKETPLACE upgrade  (run ONCE, after 01_schema.sql)
--  Supabase → SQL Editor → New query → paste everything → Run.
--  Safe to run again: it only adds what is missing and replaces functions.
--
--  What this does
--   1. PLATFORM OWNER: Mostafa_Hussien350@yahoo.com is the platform owner by e-mail.
--      He can edit everything on every team, even if 02_first_team.sql was never run
--      (or was run with a different e-mail). This fixes "I am the owner but I can't edit".
--   2. Makes sure the main team "gamers-house" exists and the owner is a member of it.
--   3. Teams become public profiles (logo, tagline, games, Discord invite) that clients can choose.
--   4. Orders remember the category and the team the client chose. The owner can take an
--      order or pass it to another team; a team can accept or decline what was requested from it.
--   5. Discord messages say: who requested which service, under which category, from which game,
--      from which team (or "no team chosen: the owner decides").
-- ════════════════════════════════════════════════════════════════════

-- ── 1. platform owner(s) ────────────────────────────────────────────
create table if not exists public.platform_admins (email text primary key check (email = lower(email)));
insert into public.platform_admins(email) values ('mostafa_hussien350@yahoo.com') on conflict do nothing;
alter table public.platform_admins enable row level security;     -- no policies: unreachable from the API
revoke all on public.platform_admins from anon, authenticated;

create or replace function public.is_platform_admin() returns boolean
language sql stable security definer set search_path = public, auth as $$
  select exists (select 1 from auth.users u join public.platform_admins p on lower(u.email) = p.email
                 where u.id = auth.uid() and u.email_confirmed_at is not null) $$;

-- A platform owner counts as owner of every team.
create or replace function public.team_role(t uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when public.is_platform_admin() then 'owner'
              else (select role from public.team_members where team_id = t and user_id = auth.uid()) end $$;
create or replace function public.is_team_staff(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_platform_admin() or exists (select 1 from public.team_members where team_id = t and user_id = auth.uid()) $$;
create or replace function public.is_team_admin(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_platform_admin() or exists (select 1 from public.team_members where team_id = t and user_id = auth.uid() and role in ('owner','admin')) $$;

-- ── 2. team profiles ────────────────────────────────────────────────
alter table public.teams add column if not exists tagline        text;
alter table public.teams add column if not exists description    text;
alter table public.teams add column if not exists logo           text;
alter table public.teams add column if not exists games          text[]  not null default '{}';
alter table public.teams add column if not exists discord_invite text;
alter table public.teams add column if not exists listed         boolean not null default true;
alter table public.teams add column if not exists is_host        boolean not null default false;

-- the main team (the one this website belongs to)
insert into public.teams(slug, name, code_prefix) values ('gamers-house', 'Gamer''s House', 'GH') on conflict (slug) do nothing;
update public.teams set is_host = true where slug = 'gamers-house';
create unique index if not exists one_host_team on public.teams(is_host) where is_host;
insert into public.team_secrets(team_id) select id from public.teams on conflict do nothing;

-- the owner becomes a visible member of the main team as soon as his account exists
insert into public.team_members(team_id, user_id, role, display_name)
select t.id, u.id, 'owner', 'Mostafa' from public.teams t, auth.users u
 where t.slug = 'gamers-house' and lower(u.email) = 'mostafa_hussien350@yahoo.com'
on conflict (team_id, user_id) do update set role = 'owner';

drop policy if exists "teams public read" on public.teams;
create policy "teams public read" on public.teams for select using (listed or public.is_team_staff(id));

-- ── 3. orders: category + team routing ──────────────────────────────
alter table public.orders add column if not exists category       text;
alter table public.orders add column if not exists requested_team uuid references public.teams(id) on delete set null;
alter table public.orders add column if not exists fulfil_team    uuid references public.teams(id) on delete set null;
create index if not exists orders_fulfil on public.orders(fulfil_team);
create index if not exists orders_requested on public.orders(requested_team);

drop policy if exists "orders staff read" on public.orders;
drop policy if exists "orders staff update" on public.orders;
create policy "orders staff read" on public.orders for select using (
  public.is_team_staff(team_id)
  or (fulfil_team is not null and public.is_team_staff(fulfil_team))
  or (fulfil_team is null and requested_team is not null and public.is_team_staff(requested_team)));
create policy "orders staff update" on public.orders for update using (
  public.is_team_staff(team_id)
  or (fulfil_team is not null and public.is_team_staff(fulfil_team)))
  with check (
  public.is_team_staff(team_id)
  or (fulfil_team is not null and public.is_team_staff(fulfil_team)));

drop policy if exists "events staff read" on public.order_events;
create policy "events staff read" on public.order_events for select using (
  public.is_team_staff(team_id) or exists (select 1 from public.orders o where o.id = order_events.order_id));

-- ── 4. Discord messages ─────────────────────────────────────────────
drop function if exists public.order_embed(public.orders, public.teams, text, int, boolean);

-- "Mostafa requested a service under the category X from the game Y. Team: Z"
create or replace function public.order_lead(o public.orders) returns text
language plpgsql stable set search_path = public as $$
declare rt text; ft text;
begin
  select name into rt from public.teams where id = o.requested_team;
  select name into ft from public.teams where id = o.fulfil_team;
  return '**' || replace(o.customer_name, '*', '') || '** requested '
      || case when coalesce(o.category, '') <> '' then 'a service under the category **' || o.category || '**' else 'a custom service' end
      || case when coalesce(o.game_name, '') <> '' then ' from the game **' || o.game_name || '**' else '' end || '.'
      || E'\n'
      || case when ft is not null then '**Team:** ' || ft || ' (assigned)'
              when rt is not null then '**Team:** ' || rt || ' (chosen by the client, waiting for the team to accept)'
              else '**Team:** none chosen. The owner decides: take it or pass it to a team.' end;
end $$;

create or replace function public.order_embed(o public.orders, t public.teams, headline text, color int, p_full boolean) returns jsonb
language plpgsql stable set search_path = public as $$
declare f jsonb; tn text;
begin
  select name into tn from public.teams where id = coalesce(o.fulfil_team, o.requested_team);
  f := jsonb_build_array(
    jsonb_build_object('name','Game','value',coalesce(nullif(o.game_name,''),'—'),'inline',true),
    jsonb_build_object('name','Category','value',coalesce(nullif(o.category,''),'—'),'inline',true),
    jsonb_build_object('name','Team','value',coalesce(tn || case when o.fulfil_team is null then ' (requested)' else '' end, 'No team chosen'),'inline',true),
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
      'description', nullif(left(case when p_full then public.order_lead(o) || E'\n\n' else '' end || public.order_items_text(o.items), 3800), ''),
      'color', color,
      'url', case when coalesce(t.site_url,'') ~ '^https?://' then rtrim(t.site_url,'/') || '/#/dashboard' end,
      'fields', f,
      'footer', jsonb_build_object('text', 'Order ' || o.code),
      'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))));
end $$;

create or replace function public.orders_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); an text; t public.teams; tn text; oldn text;
begin
  select * into t from public.teams where id = new.team_id;
  select display_name into an from public.team_members where user_id = actor order by (team_id = new.team_id) desc limit 1;
  an := coalesce(an, case when actor is null then 'System' when public.is_platform_admin() then 'Owner' else 'Staff' end);
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'created', 'Order placed');
    if new.requested_team is not null then
      select name into tn from public.teams where id = new.requested_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'team', 'Client chose team ' || coalesce(tn, '?'));
    end if;
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🆕 New order ' || new.code || ' · Pending', 16096779, true));
    if new.requested_team is not null and new.requested_team <> new.team_id then
      perform public.discord_post(new.requested_team, public.order_embed(new, t, '🆕 A client requested your team · ' || new.code, 16096779, true));
    end if;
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
  -- team routing: assigned / passed / taken / declined
  if new.fulfil_team is distinct from old.fulfil_team or new.requested_team is distinct from old.requested_team then
    if new.fulfil_team is not null then
      select name into tn from public.teams where id = new.fulfil_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team: ' || coalesce(tn, '?') || ' will do this order');
      perform public.discord_post(new.team_id, public.order_embed(new, t, '📨 ' || new.code || ' · Team ' || coalesce(tn, '?') || ' takes this order', 10181046, false));
      if new.fulfil_team <> new.team_id then
        perform public.discord_post(new.fulfil_team, public.order_embed(new, t, '📨 ' || new.code || ' · Assigned to your team', 10181046, true));
      end if;
    elsif old.fulfil_team is not null or old.requested_team is not null then
      select name into oldn from public.teams where id = coalesce(old.fulfil_team, old.requested_team);
      if new.requested_team is null then
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team ' || coalesce(oldn, '?') || ' passed on this order. The owner decides');
        perform public.discord_post(new.team_id, public.order_embed(new, t, '↩️ ' || new.code || ' · Team ' || coalesce(oldn, '?') || ' passed. Needs a team', 16096779, false));
      else
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team removed from this order');
      end if;
    end if;
  end if;
  return null;
end $$;

create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
begin
  -- these never change after creation
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  new.total := old.total; new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at;
  -- team routing only changes through route_order()
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and not public.is_team_admin(old.team_id) then
    -- money and the archive belong to the owner / admins of the main team
    if new.payment_status is distinct from old.payment_status or new.archived is distinct from old.archived or (new.status = 'cancelled' and old.status <> 'cancelled') then
      raise exception 'Only an admin can change payment, cancel or archive orders';
    end if;
    -- a team that was only asked must accept first
    if not routing and not public.is_team_staff(old.team_id) and old.fulfil_team is null then
      raise exception 'Accept this order first';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;

-- ── 5. public functions ─────────────────────────────────────────────
drop function if exists public.create_order(text,text,text,text,text,jsonb,text,text);
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text, p_team_req text default null)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; gname text; lines jsonb; tot numeric; c text; n int := 0; rt uuid; cats text;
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
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric end,
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty from jsonb_array_elements(p_items) x) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and jsonb_array_length(p_items) > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;
  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  select string_agg(distinct nullif(l->>'category',''), ', ') into cats from jsonb_array_elements(lines) l;
  select data->>'name' into gname from public.items where team_id = t.id and kind = 'game' and data->>'slug' = p_game limit 1;

  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(code, team_id, game, game_name, category, requested_team, customer_name, discord, email, items, total, notes, payment_plan)
      values (c, t.id, p_game, gname, left(cats, 300), rt, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan);
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  return c;
end $$;

create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'game', o.game_name, 'category', o.category,
    'team', coalesce(ft.name, rt.name, t.name), 'team_confirmed', (o.fulfil_team is not null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('title', i->>'title', 'qty', i->'qty', 'price', i->'price')), '[]'::jsonb) from jsonb_array_elements(o.items) i),
    'total', o.total, 'status', o.status, 'payment_status', o.payment_status, 'payment_plan', o.payment_plan,
    'assigned_name', o.assigned_name, 'created_at', o.created_at, 'completed_at', o.completed_at)
  from public.orders o join public.teams t on t.id = o.team_id
  left join public.teams ft on ft.id = o.fulfil_team
  left join public.teams rt on rt.id = o.requested_team
  where o.code = upper(trim(p_code)) limit 1 $$;

-- ── 6. team routing: the owner takes / passes, a team accepts / declines ──
create or replace function public.route_order(p_order uuid, p_action text, p_team uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  perform set_config('app.routing', '1', true);
  if p_action in ('take', 'pass', 'unassign') then
    if not public.is_team_admin(o.team_id) then raise exception 'Only the owner can take or pass orders'; end if;
    if p_action = 'take' then
      update public.orders set fulfil_team = o.team_id where id = o.id;
    elsif p_action = 'pass' then
      if p_team is null or not exists (select 1 from public.teams where id = p_team) then raise exception 'Choose a team'; end if;
      update public.orders set fulfil_team = p_team, requested_team = coalesce(requested_team, p_team) where id = o.id;
    else
      update public.orders set fulfil_team = null, assigned_to = null, assigned_name = null where id = o.id;
    end if;
  elsif p_action = 'accept' then
    if o.fulfil_team is not null then raise exception 'This order already has a team'; end if;
    if o.requested_team is null or not public.is_team_staff(o.requested_team) then raise exception 'This order was not requested from your team'; end if;
    update public.orders set fulfil_team = o.requested_team where id = o.id;
  elsif p_action = 'decline' then
    if not ((o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team))
         or (o.fulfil_team is not null and o.status = 'pending' and public.is_team_staff(o.fulfil_team))) then
      raise exception 'You can only decline orders that are waiting for your team'; end if;
    update public.orders set fulfil_team = null, requested_team = null, assigned_to = null, assigned_name = null where id = o.id;
  else
    raise exception 'Unknown action';
  end if;
end $$;

-- ── 7. team profiles: add / edit / delete ───────────────────────────
create or replace function public.save_team(p_id uuid, p_name text, p_tagline text, p_description text, p_logo text, p_games text[], p_invite text, p_listed boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare h uuid; host_admin boolean; base text; s text; n int := 1; v uuid; g text[];
begin
  select id into h from public.teams where is_host limit 1;
  host_admin := public.is_platform_admin() or (h is not null and public.is_team_admin(h));
  if p_id is null then
    if not host_admin then raise exception 'Only the owner can add teams'; end if;
  elsif not (host_admin or public.is_team_admin(p_id)) then
    raise exception 'Admins only';
  end if;
  if coalesce(trim(p_name),'') = '' or char_length(p_name) > 80 then raise exception 'Team name is required (max 80 characters)'; end if;
  if char_length(coalesce(p_tagline,'')) > 160 or char_length(coalesce(p_description,'')) > 2000 or char_length(coalesce(p_logo,'')) > 600 or char_length(coalesce(p_invite,'')) > 300 then
    raise exception 'Some text is too long'; end if;
  if coalesce(p_invite,'') <> '' and p_invite !~* '^https://' then raise exception 'The Discord invite must start with https://'; end if;
  select coalesce(array_agg(left(trim(x), 60)) filter (where trim(x) <> ''), '{}') into g from unnest(coalesce(p_games, '{}')) x;
  if p_id is null then
    base := left(trim(both '-' from regexp_replace(lower(p_name), '[^a-z0-9]+', '-', 'g')), 30);
    if char_length(base) < 2 then base := 'team'; end if;
    s := base;
    while exists (select 1 from public.teams where slug = s) loop n := n + 1; s := left(base, 26) || '-' || n; end loop;
    insert into public.teams(slug, name, code_prefix, tagline, description, logo, games, discord_invite, listed)
    values (s, trim(p_name), 'ORD', nullif(trim(p_tagline),''), nullif(trim(p_description),''), nullif(trim(p_logo),''), g, nullif(trim(p_invite),''), coalesce(p_listed, true))
    returning id into v;
    insert into public.team_secrets(team_id) values (v) on conflict do nothing;
    return v;
  end if;
  update public.teams set name = trim(p_name), tagline = nullif(trim(p_tagline),''), description = nullif(trim(p_description),''), logo = nullif(trim(p_logo),''),
    games = g, discord_invite = nullif(trim(p_invite),''), listed = case when host_admin then coalesce(p_listed, listed) else listed end
  where id = p_id;
  return p_id;
end $$;

create or replace function public.delete_team(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_platform_admin() or public.is_team_admin((select id from public.teams where is_host limit 1))) then raise exception 'Only the owner can delete teams'; end if;
  if exists (select 1 from public.teams where id = p_id and is_host) then raise exception 'The main team cannot be deleted'; end if;
  perform set_config('app.routing', '1', true);
  update public.orders set fulfil_team = null, requested_team = null where fulfil_team = p_id or requested_team = p_id;
  delete from public.teams where id = p_id;
end $$;

-- ── permissions ─────────────────────────────────────────────────────
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.team_role(uuid), public.is_team_staff(uuid), public.is_team_admin(uuid), public.is_platform_admin() to anon, authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text,text), public.track_order(text) to anon, authenticated;
grant execute on function public.set_team_webhook(uuid,text), public.webhook_status(uuid), public.test_discord(uuid), public.update_team_settings(uuid,text,text),
  public.add_team_member(uuid,text,text,text), public.remove_team_member(uuid,uuid),
  public.route_order(uuid,text,uuid), public.save_team(uuid,text,text,text,text,text[],text,boolean), public.delete_team(uuid) to authenticated;

select 'Marketplace ready. Platform owner: Mostafa_Hussien350@yahoo.com' as result;

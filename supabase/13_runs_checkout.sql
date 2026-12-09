-- ═════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 13_runs_checkout.sql  (v8 Phase 4: product page, scheduled runs, checkout, login vault)
-- Run AFTER 12_catalog_data.sql. Safe to run more than once. Changes nothing in 01–12; functions are replaced.
--
--   1. Add-on options: a group line that starts with "+" lets the client tick several choices.
--        "+Extras: Stream +10 | Priority +20% | VOD review +5"
--      The pick for that group is a list of the ticked labels (or nothing).
--   2. Scheduled runs (raid calendar): runs + run_bookings. Everyone can read visible runs. Only admins with the
--      Catalog permission and the leaders of the run's team can create or change them, through save_run().
--      Seats are taken only by create_order() and given back when an order is cancelled.
--   3. create_order() now also books seats on a run: items like {"run": "<run id>", "qty": 2}.
--   4. Login vault for piloted orders: the client's account login is stored ENCRYPTED in Supabase Vault.
--      Only the booster assigned to the order can open it, only while the order is in progress, every view is
--      logged, and it is deleted automatically when the order is completed or cancelled.
--      It is never sent to Discord or to the order chat.
-- ═════════════════════════════════════════════════════════════════════════════════════════════════════════════

do $$ begin
  if to_regprocedure('public.opt_range(text)') is null or to_regprocedure('public.has_perm(text)') is null then
    raise exception 'Run supabase/10_roles.sql and supabase/11_catalog.sql first';
  end if;
end $$;

-- Supabase Vault is switched on by default. If this fails: Dashboard → Database → Extensions → turn on "supabase_vault".
do $$ begin
  begin create extension if not exists supabase_vault cascade; exception when others then null; end;
  if to_regnamespace('vault') is null then
    raise exception 'Supabase Vault is off. Open Database → Extensions, turn on "supabase_vault", then run this file again';
  end if;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 1. Add-on option groups ("+Group: A +5 | B +10%"). Same parsing as before, the "+" only marks the group.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.opt_addon(p_line text) returns boolean language sql immutable as $$
  select position(':' in coalesce(p_line, '')) > 1 and left(trim(split_part(p_line, ':', 1)), 1) = '+' $$;

create or replace function public.opt_parse(p_line text) returns table(grp text, idx int, label text, kind text, amt numeric)
language plpgsql immutable as $$
declare g text; parts text[]; p text; i int := 0; m text[]; addon boolean;
begin
  if position(':' in coalesce(p_line,'')) <= 1 then return; end if;
  g := trim(split_part(p_line, ':', 1));
  addon := left(g, 1) = '+';
  if addon then g := trim(substr(g, 2)); if g = '' then return; end if; end if;
  if not addon and public.opt_range(p_line) is not null then grp := g; idx := 0; label := ''; kind := 'range'; amt := 0; return next; return; end if;
  parts := string_to_array(substr(p_line, position(':' in p_line) + 1), '|');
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

-- the labels the client ticked in an add-on group (a JSON list; anything else = nothing ticked)
create or replace function public.opt_ticks(p_pick jsonb) returns text[] language sql immutable as $$
  select case when jsonb_typeof(p_pick) = 'array' then coalesce((select array_agg(distinct x) from jsonb_array_elements_text(p_pick) x), '{}') else '{}'::text[] end $$;

create or replace function public.opt_price(p_base numeric, p_opts jsonb, p_picks jsonb) returns numeric
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; ticks text[]; r record; add_sum numeric := 0; mult numeric := 1; pct numeric := 0; found_pick boolean; is_group boolean; addon boolean; hit int;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return p_base; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    addon := public.opt_addon(ln #>> '{}');
    pick := case when jsonb_typeof(p_picks) = 'array' and not addon then p_picks->>gi end;
    ticks := case when jsonb_typeof(p_picks) = 'array' and addon then public.opt_ticks(p_picks->gi) else '{}' end;
    found_pick := false; is_group := false; hit := 0;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if addon then
        if r.label = any(ticks) then hit := hit + 1;
          if r.kind = 'add' then add_sum := add_sum + r.amt; elsif r.kind = 'pct' then pct := pct + r.amt; else mult := mult * r.amt; end if;
        end if;
        continue;
      end if;
      if r.kind = 'range' then add_sum := add_sum + public.opt_range_price(public.opt_range(ln #>> '{}'), pick); found_pick := true; exit; end if;
      if (pick is null and r.idx = 0) or r.label = pick then
        found_pick := true;
        if r.kind = 'add' then add_sum := add_sum + r.amt; elsif r.kind = 'pct' then pct := pct + r.amt; else mult := mult * r.amt; end if;
        exit;
      end if;
    end loop;
    if not is_group then continue; end if;
    if addon and hit < cardinality(ticks) then raise exception 'That option is no longer available. Please refresh the page'; end if;
    if not addon and pick is not null and not found_pick then raise exception 'That option is no longer available. Please refresh the page'; end if;
    gi := gi + 1;
  end loop;
  return round((p_base * mult + add_sum) * (1 + pct / 100.0), 2);
end $$;

create or replace function public.opt_labels(p_opts jsonb, p_picks jsonb) returns text
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; ticks text[]; r record; o text[] := '{}'; is_group boolean; pk text; addon boolean; got text[];
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return null; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    addon := public.opt_addon(ln #>> '{}');
    pick := case when jsonb_typeof(p_picks) = 'array' and not addon then p_picks->>gi end;
    ticks := case when jsonb_typeof(p_picks) = 'array' and addon then public.opt_ticks(p_picks->gi) else '{}' end;
    is_group := false; got := '{}';
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if addon then if r.label = any(ticks) then got := got || r.label; end if; continue; end if;
      if r.kind = 'range' then
        pk := public.opt_range_pick(public.opt_range(ln #>> '{}'), pick);
        if pk is not null then o := o || (r.grp || ': ' || replace(pk, '-', ' → ')); end if; exit;
      end if;
      if (pick is null and r.idx = 0) or r.label = pick then o := o || (r.grp || ': ' || r.label); exit; end if;
    end loop;
    if addon and cardinality(got) > 0 then o := o || ((select grp from public.opt_parse(ln #>> '{}') limit 1) || ': ' || array_to_string(got, ', ')); end if;
    if is_group then gi := gi + 1; end if;
  end loop;
  return nullif(array_to_string(o, ' · '), '');
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 2. Scheduled runs
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create table if not exists public.runs (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams(id) on delete cascade,
  game text not null check (game ~ '^[a-z0-9][a-z0-9-]{0,60}$'),
  service_id uuid references public.items(id) on delete set null,
  title text not null check (char_length(title) between 1 and 120),
  run_type text check (char_length(run_type) <= 60),
  difficulty text check (char_length(difficulty) <= 30),
  region text check (char_length(region) <= 20),
  starts_at timestamptz,                         -- null = "flex start"
  timezone text not null default 'UTC' check (char_length(timezone) <= 60),   -- the zone the team planned in (shown next to the client's time)
  flex_note text check (char_length(flex_note) <= 120),
  seats_total int not null default 20 check (seats_total between 1 and 100),
  seats_taken int not null default 0 check (seats_taken >= 0),
  price numeric(10,2) not null check (price >= 0),
  sale_price numeric(10,2) check (sale_price is null or sale_price >= 0),
  status text not null default 'scheduled' check (status in ('scheduled', 'full', 'started', 'done', 'cancelled')),
  visible boolean not null default true,
  series_id uuid,                                -- weekly repeats share one series id
  notes text check (char_length(notes) <= 500),  -- shown to clients
  discord_posted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint runs_seats_fit check (seats_taken <= seats_total),
  constraint runs_sale_lower check (sale_price is null or sale_price < price)
);
create index if not exists runs_game_start on public.runs(game, starts_at);
create index if not exists runs_team on public.runs(team_id);

create table if not exists public.run_bookings (
  id bigserial primary key,
  run_id uuid not null references public.runs(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  seats int not null check (seats between 1 and 100),
  created_at timestamptz not null default now(),
  released_at timestamptz,                       -- set when the order is cancelled (the seats go back)
  unique (run_id, order_id)
);
create index if not exists run_bookings_order on public.run_bookings(order_id);

alter table public.runs enable row level security;
alter table public.run_bookings enable row level security;

-- RLS. Runs: anyone may READ visible runs; staff of the run's team and Catalog admins also see hidden ones.
-- There are NO insert/update/delete policies: changes only go through save_run() / delete_run() below.
drop policy if exists "runs public read" on public.runs;
create policy "runs public read" on public.runs for select using (visible and status <> 'cancelled');
drop policy if exists "runs staff read" on public.runs;
create policy "runs staff read" on public.runs for select using (public.has_perm('catalog') or public.is_team_admin(team_id));
-- Bookings: only order staff and the run's team leaders. Clients see their own seats through track_order / my orders.
drop policy if exists "run bookings staff read" on public.run_bookings;
create policy "run bookings staff read" on public.run_bookings for select
  using (public.can_view_orders() or exists (select 1 from public.runs r where r.id = run_id and public.is_team_admin(r.team_id)));
revoke insert, update, delete, truncate on public.runs, public.run_bookings from anon, authenticated;
grant select on public.runs to anon, authenticated;
grant select on public.run_bookings to authenticated;
revoke all on public.run_bookings from anon;
revoke all on sequence public.run_bookings_id_seq from anon, authenticated;

-- seats change only through bookings; the status follows the seats
create or replace function public.runs_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.seats_taken is distinct from old.seats_taken and coalesce(current_setting('app.run_seats', true), '') <> '1' then
    raise exception 'Seats are booked through orders only';
  end if;
  if tg_op = 'INSERT' and coalesce(current_setting('app.run_seats', true), '') <> '1' then new.seats_taken := 0; end if;
  if new.status = 'scheduled' and new.seats_taken >= new.seats_total then new.status := 'full'; end if;
  if new.status = 'full' and new.seats_taken < new.seats_total then new.status := 'scheduled'; end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists runs_guard_trg on public.runs;
create trigger runs_guard_trg before insert or update on public.runs for each row execute function public.runs_guard();
drop trigger if exists runs_audit on public.runs;
create trigger runs_audit after insert or update or delete on public.runs for each row execute function public.audit_row('run', 'id');

-- live seats: the site listens for changes to runs (Supabase Realtime). Safe if Realtime is not set up.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'runs') then
    alter publication supabase_realtime add table public.runs;
  end if;
end $$;

-- the Discord message for a new run (or a new weekly series). Uses the team's webhook; never mentions anyone.
create or replace function public.run_discord(p_run public.runs, p_weeks int) returns void
language plpgsql security definer set search_path = public as $$
declare t public.teams; gname text; when_txt text; price_txt text;
begin
  select * into t from public.teams where id = p_run.team_id;
  select data->>'name' into gname from public.items where kind = 'game' and data->>'slug' = p_run.game order by created_at limit 1;
  when_txt := case when p_run.starts_at is null then 'Flex start' || coalesce(' · ' || p_run.flex_note, '')
    else '<t:' || extract(epoch from p_run.starts_at)::bigint || ':F> (<t:' || extract(epoch from p_run.starts_at)::bigint || ':R>)' end
    || case when p_weeks > 1 then ' · every week, ' || p_weeks || ' runs' else '' end;
  price_txt := case when p_run.sale_price is not null then '~~$' || p_run.price || '~~ **$' || p_run.sale_price || '**' else '$' || p_run.price end;
  perform set_config('app.discord_force', '1', true);
  perform public.discord_post(p_run.team_id, jsonb_build_object('username', left(coalesce(t.name, 'Store') || ' runs', 80),
    'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(jsonb_build_object('title', left('📅 New run: ' || p_run.title, 250), 'color', 11299327,
      'fields', jsonb_build_array(
        jsonb_build_object('name', 'Game', 'value', coalesce(gname, p_run.game), 'inline', true),
        jsonb_build_object('name', 'Start', 'value', when_txt, 'inline', false),
        jsonb_build_object('name', 'Type', 'value', coalesce(nullif(concat_ws(' · ', p_run.run_type, p_run.difficulty, p_run.region), ''), '—'), 'inline', true),
        jsonb_build_object('name', 'Seats', 'value', p_run.seats_total::text, 'inline', true),
        jsonb_build_object('name', 'Price per seat', 'value', price_txt, 'inline', true))))));
  perform set_config('app.discord_force', '', true);
end $$;

-- create or edit a run. p = {id?, team_id, game, service_id?, title, run_type?, difficulty?, region?, starts_at? (ISO, null = flex),
--   timezone?, flex_note?, seats_total, price, sale_price?, status?, visible?, notes?}. p_weeks > 1 (new runs only) adds a weekly series.
create or replace function public.save_run(p jsonb, p_weeks int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.runs; old public.runs; tid uuid; ids uuid[] := '{}'; i int; sid uuid; st timestamptz; svc uuid;
begin
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  if coalesce(p->>'id', '') <> '' then
    select * into old from public.runs where id = (p->>'id')::uuid;
    if not found then raise exception 'Run not found'; end if;
  end if;
  tid := coalesce(nullif(p->>'team_id', '')::uuid, old.team_id, (select id from public.teams where is_host order by created_at limit 1));
  if not (public.has_perm('catalog') or public.is_team_admin(tid)) or (old.id is not null and not (public.has_perm('catalog') or public.is_team_admin(old.team_id))) then
    raise exception 'Only admins and the team leader can manage runs';
  end if;
  if coalesce(trim(p->>'title'), '') = '' then raise exception 'Give the run a title'; end if;
  if coalesce(p->>'price', '') !~ '^\d+(\.\d{1,2})?$' then raise exception 'Enter the price per seat, for example 25 or 24.99'; end if;
  if coalesce(p->>'sale_price', '') <> '' and p->>'sale_price' !~ '^\d+(\.\d{1,2})?$' then raise exception 'The sale price must be a number'; end if;
  if coalesce(p->>'seats_total', '') !~ '^\d{1,3}$' or (p->>'seats_total')::int not between 1 and 100 then raise exception 'Seats must be between 1 and 100'; end if;
  if old.id is not null and (p->>'seats_total')::int < old.seats_taken then raise exception 'This run already has % booked seats', old.seats_taken; end if;
  st := nullif(p->>'starts_at', '')::timestamptz;
  if old.id is null and st is not null and st < now() - interval '1 hour' then raise exception 'The start time is in the past'; end if;
  svc := nullif(p->>'service_id', '')::uuid;
  if svc is not null and not exists (select 1 from public.items where id = svc and kind = 'service') then svc := null; end if;
  p_weeks := least(greatest(coalesce(p_weeks, 1), 1), 12);
  if p_weeks > 1 and st is null then raise exception 'A weekly run needs a start time'; end if;

  if old.id is not null then
    update public.runs set team_id = tid, game = lower(coalesce(p->>'game', game)), service_id = svc, title = trim(p->>'title'), run_type = nullif(trim(p->>'run_type'), ''),
      difficulty = nullif(trim(p->>'difficulty'), ''), region = nullif(trim(p->>'region'), ''), starts_at = st, timezone = coalesce(nullif(trim(p->>'timezone'), ''), 'UTC'),
      flex_note = nullif(trim(p->>'flex_note'), ''), seats_total = (p->>'seats_total')::int, price = (p->>'price')::numeric, sale_price = nullif(p->>'sale_price', '')::numeric,
      status = case when p->>'status' in ('scheduled', 'started', 'done', 'cancelled') then p->>'status' else status end,
      visible = coalesce((p->>'visible')::boolean, visible), notes = nullif(trim(p->>'notes'), '')
    where id = old.id returning * into r;
    return jsonb_build_object('ids', jsonb_build_array(r.id));
  end if;

  for i in 0 .. p_weeks - 1 loop
    insert into public.runs(team_id, game, service_id, title, run_type, difficulty, region, starts_at, timezone, flex_note, seats_total, price, sale_price, visible, notes, series_id)
    values (tid, lower(p->>'game'), svc, trim(p->>'title'), nullif(trim(p->>'run_type'), ''), nullif(trim(p->>'difficulty'), ''), nullif(trim(p->>'region'), ''),
      st + make_interval(days => 7 * i), coalesce(nullif(trim(p->>'timezone'), ''), 'UTC'), nullif(trim(p->>'flex_note'), ''), (p->>'seats_total')::int,
      (p->>'price')::numeric, nullif(p->>'sale_price', '')::numeric, coalesce((p->>'visible')::boolean, true), nullif(trim(p->>'notes'), ''), sid)
    returning * into r;
    if i = 0 then sid := case when p_weeks > 1 then r.id end; if sid is not null then update public.runs set series_id = sid where id = r.id; end if; end if;
    ids := ids || r.id;
  end loop;
  select * into r from public.runs where id = ids[1];
  if r.visible then perform public.run_discord(r, p_weeks); update public.runs set discord_posted_at = now() where id = any(ids); end if;
  return jsonb_build_object('ids', to_jsonb(ids));
end $$;

-- delete a run that nobody booked (a booked run is cancelled instead, so orders keep their history)
create or replace function public.delete_run(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r public.runs;
begin
  select * into r from public.runs where id = p_id; if not found then return; end if;
  if not (public.has_perm('catalog') or public.is_team_admin(r.team_id)) then raise exception 'Only admins and the team leader can manage runs'; end if;
  if exists (select 1 from public.run_bookings where run_id = p_id) then raise exception 'This run has bookings. Set it to Cancelled instead'; end if;
  delete from public.runs where id = p_id;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 3. create_order: same as 07, plus seats on runs ({"run": id, "qty": n}). Prices still come only from the database.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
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

-- a cancelled order gives its seats back; reopening it takes them again (if they are still free)
create or replace function public.orders_run_seats() returns trigger language plpgsql security definer set search_path = public as $$
declare b record; ru public.runs;
begin
  if new.status = 'cancelled' and old.status <> 'cancelled' then
    perform set_config('app.run_seats', '1', true);
    for b in select * from public.run_bookings where order_id = new.id and released_at is null loop
      update public.runs set seats_taken = greatest(seats_taken - b.seats, 0) where id = b.run_id;
      update public.run_bookings set released_at = now() where id = b.id;
    end loop;
    perform set_config('app.run_seats', '', true);
  elsif old.status = 'cancelled' and new.status <> 'cancelled' then
    perform set_config('app.run_seats', '1', true);
    for b in select * from public.run_bookings where order_id = new.id and released_at is not null loop
      select * into ru from public.runs where id = b.run_id for update;
      if ru.seats_total - ru.seats_taken < b.seats then raise exception 'The run "%" is full now, so this order cannot be reopened', ru.title; end if;
      update public.runs set seats_taken = seats_taken + b.seats where id = b.run_id;
      update public.run_bookings set released_at = null where id = b.id;
    end loop;
    perform set_config('app.run_seats', '', true);
  end if;
  return null;
end $$;
drop trigger if exists orders_run_seats_trg on public.orders;
create trigger orders_run_seats_trg after update of status on public.orders for each row execute function public.orders_run_seats();

-- the Turnstile wrapper (08) keeps its signature; it calls the new create_order above, so nothing to change there.

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 4. Login vault for piloted orders
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create table if not exists public.order_logins (
  order_id uuid primary key references public.orders(id) on delete cascade,
  secret_id uuid,                     -- the encrypted secret in vault.secrets (null once deleted)
  login_hint text,                    -- e.g. "ma•••@g•••" so the client can see which account they gave
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create table if not exists public.order_login_views (
  id bigserial primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  viewer uuid not null,
  viewer_name text,
  viewed_at timestamptz not null default now()
);
create index if not exists order_login_views_order on public.order_login_views(order_id);
alter table public.order_logins enable row level security;
alter table public.order_login_views enable row level security;
-- order_logins: RLS on and NO policies. Nobody reads it through the API; only the functions below.
revoke all on public.order_logins from anon, authenticated;
-- the view log: order staff and the leaders of the order's team may read it (never the secret itself)
drop policy if exists "login views staff read" on public.order_login_views;
create policy "login views staff read" on public.order_login_views for select using (exists (select 1 from public.orders o where o.id = order_id
  and (public.has_perm('orders') or public.is_team_admin(o.team_id) or public.is_team_admin(coalesce(o.fulfil_team, o.team_id)))));
revoke all on public.order_login_views from anon, authenticated;
grant select on public.order_login_views to authenticated;
revoke all on sequence public.order_login_views_id_seq from anon, authenticated;

create or replace function public.login_hint(p text) returns text language sql immutable as $$
  select case when position('@' in p) > 1 then left(p, 2) || '•••@' || left(split_part(p, '@', 2), 1) || '•••'
              else left(p, 2) || '•••' || case when char_length(p) > 6 then right(p, 1) else '' end end $$;

-- wipe the secret (the row stays as a record that details were given and removed)
create or replace function public.order_login_wipe(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare s uuid;
begin
  select secret_id into s from public.order_logins where order_id = p_order;
  if s is not null then delete from vault.secrets where id = s; end if;
  update public.order_logins set secret_id = null, deleted_at = coalesce(deleted_at, now()), updated_at = now() where order_id = p_order and secret_id is not null;
end $$;

-- who may hand over or remove the details: the signed-in client of the order, or (guest order) whoever has the order code
create or replace function public.order_for_client(p_code text) returns public.orders
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found then raise exception 'Order not found'; end if;
  if o.client_id is not null and o.client_id is distinct from auth.uid() then raise exception 'Sign in with the account that placed this order'; end if;
  return o;
end $$;

create or replace function public.set_order_login(p_code text, p_login text, p_password text, p_extra text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; cur public.order_logins; s uuid; payload text;
begin
  o := public.order_for_client(p_code);
  if o.status not in ('pending', 'in_progress') then raise exception 'You can only add login details to an open order'; end if;
  if o.client_id is null and o.status <> 'pending' then raise exception 'Sign in with the account that placed this order to change the login details'; end if;
  if coalesce(trim(p_login), '') = '' or coalesce(p_password, '') = '' then raise exception 'Enter the account login and password'; end if;
  if char_length(p_login) > 200 or char_length(p_password) > 200 or char_length(coalesce(p_extra, '')) > 500 then raise exception 'Some text is too long'; end if;
  select * into cur from public.order_logins where order_id = o.id;
  if cur.updated_at > now() - interval '5 seconds' then raise exception 'Slow down a little and try again'; end if;
  payload := jsonb_build_object('login', trim(p_login), 'password', p_password, 'extra', nullif(trim(coalesce(p_extra, '')), ''))::text;
  if cur.secret_id is not null then delete from vault.secrets where id = cur.secret_id; end if;
  s := vault.create_secret(payload, null, 'Order ' || o.code || ' account login');
  insert into public.order_logins(order_id, secret_id, login_hint) values (o.id, s, public.login_hint(trim(p_login)))
    on conflict (order_id) do update set secret_id = excluded.secret_id, login_hint = excluded.login_hint, updated_at = now(), deleted_at = null;
  perform public.audit('order_login.set', 'order', o.id::text, null, jsonb_build_object('code', o.code));
  return jsonb_build_object('ok', true, 'hint', public.login_hint(trim(p_login)));
end $$;

create or replace function public.delete_order_login(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  o := public.order_for_client(p_code);
  perform public.order_login_wipe(o.id);
  perform public.audit('order_login.delete', 'order', o.id::text, null, jsonb_build_object('code', o.code));
end $$;

-- what the client sees: whether details are stored, the hint, and how often they were opened. Never the secret.
create or replace function public.order_login_state(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; l public.order_logins;
begin
  o := public.order_for_client(p_code);
  select * into l from public.order_logins where order_id = o.id;
  return jsonb_build_object('has', l.secret_id is not null, 'hint', case when l.secret_id is not null then l.login_hint end, 'deleted_at', l.deleted_at,
    'can_set', o.status = 'pending' or (o.status = 'in_progress' and o.client_id is not null),
    'views', (select count(*) from public.order_login_views where order_id = o.id), 'last_view', (select max(viewed_at) from public.order_login_views where order_id = o.id));
end $$;

-- staff: is there a login for this order, may I open it, and who opened it
create or replace function public.order_login_status(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; l public.order_logins;
begin
  select * into o from public.orders where id = p_order; if not found then raise exception 'Order not found'; end if;
  if not (public.has_perm('orders') or public.is_team_admin(o.team_id) or public.is_team_admin(coalesce(o.fulfil_team, o.team_id)) or o.assigned_to = auth.uid()) then
    raise exception 'Not allowed'; end if;
  select * into l from public.order_logins where order_id = o.id;
  return jsonb_build_object('has', l.secret_id is not null, 'hint', case when l.secret_id is not null then l.login_hint end, 'deleted_at', l.deleted_at,
    'can_view', l.secret_id is not null and o.status = 'in_progress' and o.assigned_to = auth.uid(),
    'views', (select coalesce(jsonb_agg(jsonb_build_object('name', v.viewer_name, 'at', v.viewed_at) order by v.id desc), '[]'::jsonb) from public.order_login_views v where v.order_id = o.id));
end $$;

-- the ONLY way to read the secret: the assigned booster, while the order is in progress. Logged every time.
create or replace function public.view_order_login(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; l public.order_logins; sec text; nm text;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order; if not found then raise exception 'Order not found'; end if;
  if o.assigned_to is distinct from auth.uid() then raise exception 'Only the booster assigned to this order can see the login'; end if;
  if o.status <> 'in_progress' then raise exception 'The login can only be opened while the order is in progress'; end if;
  select * into l from public.order_logins where order_id = o.id;
  if l.secret_id is null then raise exception 'The client has not added login details'; end if;
  if (select count(*) from public.order_login_views where order_id = o.id and viewer = auth.uid() and viewed_at > now() - interval '1 minute') >= 5 then
    raise exception 'Too many views in a minute. Try again shortly'; end if;
  select decrypted_secret into sec from vault.decrypted_secrets where id = l.secret_id;
  nm := coalesce(o.assigned_name, (select display_name from public.team_members where user_id = auth.uid() limit 1), 'booster');
  insert into public.order_login_views(order_id, viewer, viewer_name) values (o.id, auth.uid(), nm);
  perform public.audit('order_login.view', 'order', o.id::text, null, jsonb_build_object('code', o.code));
  return sec::jsonb;
end $$;

-- delete automatically when the order is completed or cancelled, and before an order is deleted
create or replace function public.orders_login_cleanup() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('completed', 'cancelled') and old.status is distinct from new.status then perform public.order_login_wipe(new.id); end if;
  return null;
end $$;
drop trigger if exists orders_login_cleanup_trg on public.orders;
create trigger orders_login_cleanup_trg after update of status on public.orders for each row execute function public.orders_login_cleanup();
create or replace function public.order_logins_vault_delete() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.secret_id is not null then delete from vault.secrets where id = old.secret_id; end if;
  return old;
end $$;
drop trigger if exists order_logins_vault_delete_trg on public.order_logins;
create trigger order_logins_vault_delete_trg before delete on public.order_logins for each row execute function public.order_logins_vault_delete();

-- safety net for the SQL editor / a schedule: wipe anything left on closed orders
create or replace function public.purge_order_logins() returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; r record;
begin
  if not (public.is_platform_admin() or (auth.uid() is null and coalesce(public.jwt_claim('role'), '') not in ('anon', 'authenticated'))) then raise exception 'Platform admins only'; end if;
  for r in select l.order_id from public.order_logins l join public.orders o on o.id = l.order_id where l.secret_id is not null and o.status in ('completed', 'cancelled') loop
    perform public.order_login_wipe(r.order_id); n := n + 1;
  end loop;
  return n;
end $$;
-- the wipe runs right away for orders that were already closed before this file
select public.order_login_wipe(l.order_id) from public.order_logins l join public.orders o on o.id = l.order_id where l.secret_id is not null and o.status in ('completed', 'cancelled');

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 5. Permissions. Supabase gives new functions to everyone by default, so say exactly who may call what.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
revoke all on function public.opt_addon(text), public.opt_ticks(jsonb), public.run_discord(public.runs, int), public.save_run(jsonb, int), public.delete_run(uuid),
  public.runs_guard(), public.orders_run_seats(), public.login_hint(text), public.order_login_wipe(uuid), public.order_for_client(text),
  public.set_order_login(text, text, text, text), public.delete_order_login(text), public.order_login_state(text), public.order_login_status(uuid),
  public.view_order_login(uuid), public.orders_login_cleanup(), public.order_logins_vault_delete(), public.purge_order_logins() from public, anon, authenticated;
grant execute on function public.opt_addon(text), public.opt_ticks(jsonb), public.opt_parse(text), public.opt_price(numeric, jsonb, jsonb), public.opt_labels(jsonb, jsonb) to anon, authenticated;
grant execute on function public.set_order_login(text, text, text, text), public.delete_order_login(text), public.order_login_state(text) to anon, authenticated;
grant execute on function public.save_run(jsonb, int), public.delete_run(uuid), public.order_login_status(uuid), public.view_order_login(uuid), public.purge_order_logins() to authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text,text,text) to anon, authenticated;

select 'Runs, checkout and login vault ready' as result;

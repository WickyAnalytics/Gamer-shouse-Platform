-- 11 · Catalog tools (v8, Phase 2): private competitor prices, "from → to" range options, catalog import with a
-- merge report, and a bulk save for the catalog grid.
-- Run once after 10_roles.sql. Safe to run again. Then run 12_catalog_data.sql (or use Admin › Import catalog).

do $$ begin
  if to_regprocedure('public.has_perm(text)') is null or to_regclass('public.platform_roles') is null then
    raise exception 'Run supabase/10_roles.sql first, then run this file again.';
  end if;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 1. Private service fields. The items table is readable by the public (visible rows), so anything only admins may
--    see lives here, one row per service. Only people with the "catalog" permission can read or change it.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create table if not exists public.item_private (
  item_id     uuid primary key references public.items(id) on delete cascade,
  ref_price   numeric check (ref_price is null or ref_price >= 0),   -- competitor price, shown to admins only
  ref_note    text,                                                  -- competitor notes, admins only, never public
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
alter table public.item_private enable row level security;
drop policy if exists "item_private catalog read" on public.item_private;
create policy "item_private catalog read" on public.item_private for select using (public.has_perm('catalog'));
drop policy if exists "item_private catalog insert" on public.item_private;
create policy "item_private catalog insert" on public.item_private for insert with check (public.has_perm('catalog'));
drop policy if exists "item_private catalog update" on public.item_private;
create policy "item_private catalog update" on public.item_private for update using (public.has_perm('catalog')) with check (public.has_perm('catalog'));
drop policy if exists "item_private catalog delete" on public.item_private;
create policy "item_private catalog delete" on public.item_private for delete using (public.has_perm('catalog'));
revoke all on public.item_private from anon, public;
grant select, insert, update, delete on public.item_private to authenticated;
drop trigger if exists item_private_touch on public.item_private;
create trigger item_private_touch before update on public.item_private for each row execute function public.touch_updated_at();
drop trigger if exists audit_item_private on public.item_private;
create trigger audit_item_private after insert or update or delete on public.item_private for each row execute function public.audit_row('catalog.ref_price', 'item_id');

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 2. Range options: "Levels: range 1-60 step 1 @ 2 | 40-60 @ 3"
--    The customer picks "from" and "to". Each step costs the rate of the first bracket "A-B @ RATE" with
--    A <= step < B, otherwise the rate after "@", otherwise 0. Same rules as parseRange() in render.js.
--    A pick is the text "from-to". A line that is not a valid range is read as normal choices.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.opt_range(p_line text) returns jsonb
language plpgsql immutable as $$
declare spec text; parts text[]; p text; m text[]; mn int; mx int; st int; rt numeric; br jsonb := '[]'; first boolean := true;
begin
  if position(':' in coalesce(p_line, '')) <= 1 then return null; end if;
  spec := trim(substr(p_line, position(':' in p_line) + 1));
  select array_agg(trim(x)) into parts from unnest(string_to_array(spec, '|')) x where trim(x) <> '';
  if parts is null then return null; end if;
  foreach p in array parts loop
    if first then
      m := regexp_match(p, '^range\s+(\d+)\s*-\s*(\d+)(?:\s+step\s+(\d+))?(?:\s*@\s*\$?(\d+(?:\.\d+)?))?$', 'i');
      if m is null or length(m[1]) > 9 or length(m[2]) > 9 or length(coalesce(m[3], '1')) > 9 then return null; end if;
      mn := m[1]::int; mx := m[2]::int; st := coalesce(m[3]::int, 1); rt := coalesce(m[4]::numeric, 0);
      if not (mn < mx) or st < 1 or (mx - mn) % st <> 0 or (mx - mn) / st > 10000 then return null; end if;
      first := false;
    else
      m := regexp_match(p, '^(\d+)\s*-\s*(\d+)\s*@\s*\$?(\d+(?:\.\d+)?)$');
      if m is null or length(m[1]) > 9 or length(m[2]) > 9 or not (m[1]::int < m[2]::int) then return null; end if;
      br := br || jsonb_build_array(jsonb_build_object('from', m[1]::int, 'to', m[2]::int, 'rate', m[3]::numeric));
    end if;
  end loop;
  return jsonb_build_object('min', mn, 'max', mx, 'step', st, 'rate', rt, 'brackets', br);
end $$;

-- the valid "from-to" text for a pick, or null when the pick is not allowed
create or replace function public.opt_range_pick(p_rg jsonb, p_pick text) returns text
language plpgsql immutable as $$
declare m text[]; a bigint; b bigint; mn int := (p_rg->>'min')::int; mx int := (p_rg->>'max')::int; st int := (p_rg->>'step')::int;
begin
  if p_pick is null then return mn || '-' || (mn + st); end if;
  m := regexp_match(p_pick, '^(\d{1,9})-(\d{1,9})$'); if m is null then return null; end if;
  a := m[1]::bigint; b := m[2]::bigint;
  if mn <= a and a < b and b <= mx and (a - mn) % st = 0 and (b - mn) % st = 0 then return a || '-' || b; end if;
  return null;
end $$;

create or replace function public.opt_range_price(p_rg jsonb, p_pick text) returns numeric
language plpgsql immutable as $$
declare pk text := public.opt_range_pick(p_rg, p_pick); a int; b int; s int; st int := (p_rg->>'step')::int; t numeric := 0; r numeric; k jsonb;
begin
  if pk is null then raise exception 'That option is no longer available. Please refresh the page'; end if;
  a := split_part(pk, '-', 1)::int; b := split_part(pk, '-', 2)::int; s := a;
  while s < b loop
    r := null;
    for k in select * from jsonb_array_elements(p_rg->'brackets') loop
      if (k->>'from')::int <= s and s < (k->>'to')::int then r := (k->>'rate')::numeric; exit; end if;
    end loop;
    t := t + coalesce(r, (p_rg->>'rate')::numeric); s := s + st;
  end loop;
  return t;
end $$;

-- same as 09, plus: a range line gives one row with kind 'range' (label '', amount 0)
create or replace function public.opt_parse(p_line text) returns table(grp text, idx int, label text, kind text, amt numeric)
language plpgsql immutable as $$
declare g text; parts text[]; p text; i int := 0; m text[];
begin
  if position(':' in coalesce(p_line,'')) <= 1 then return; end if;
  g := trim(split_part(p_line, ':', 1));
  if public.opt_range(p_line) is not null then grp := g; idx := 0; label := ''; kind := 'range'; amt := 0; return next; return; end if;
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

create or replace function public.opt_price(p_base numeric, p_opts jsonb, p_picks jsonb) returns numeric
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; add_sum numeric := 0; mult numeric := 1; pct numeric := 0; found_pick boolean; is_group boolean;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return p_base; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end; found_pick := false; is_group := false;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if r.kind = 'range' then add_sum := add_sum + public.opt_range_price(public.opt_range(ln #>> '{}'), pick); found_pick := true; exit; end if;
      if (pick is null and r.idx = 0) or r.label = pick then
        found_pick := true;
        if r.kind = 'add' then add_sum := add_sum + r.amt; elsif r.kind = 'pct' then pct := pct + r.amt; else mult := mult * r.amt; end if;
        exit;
      end if;
    end loop;
    if not is_group then continue; end if;
    if pick is not null and not found_pick then raise exception 'That option is no longer available. Please refresh the page'; end if;
    gi := gi + 1;
  end loop;
  return round((p_base * mult + add_sum) * (1 + pct / 100.0), 2);
end $$;

create or replace function public.opt_labels(p_opts jsonb, p_picks jsonb) returns text
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; o text[] := '{}'; is_group boolean; pk text;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return null; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end; is_group := false;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if r.kind = 'range' then
        pk := public.opt_range_pick(public.opt_range(ln #>> '{}'), pick);
        if pk is not null then o := o || (r.grp || ': ' || replace(pk, '-', ' → ')); end if; exit;
      end if;
      if (pick is null and r.idx = 0) or r.label = pick then o := o || (r.grp || ': ' || r.label); exit; end if;
    end loop;
    if is_group then gi := gi + 1; end if;
  end loop;
  return nullif(array_to_string(o, ' · '), '');
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 3. Catalog import. Input (made by source/tools/prepare-catalog.mjs, or by Admin › Import catalog from the raw
--    catalog file):  { "games": [{slug, name, ...}], "categories": [{game, name, ...}],
--                      "services": [{game, category, title, ..., ref_price?, ref_note?}] }
--    Rules: everything new is added HIDDEN. Rows that already exist win: a game matches by slug, a category by
--    game + name, a service by game + category + title (case is ignored). For an existing row only EMPTY fields
--    are filled in ("merged"); a row with nothing to fill is "skipped". Prices are never changed.
--    p_dry_run = true (the default) changes nothing and only returns the report.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.catalog_fill(p_old jsonb, p_new jsonb) returns jsonb
language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from jsonb_each(p_new) e(k, v)
  where k not in ('price', 'ref_price', 'ref_note', 'game', 'slug', 'name', 'title', 'category')
    and v not in ('null'::jsonb, '""'::jsonb, '[]'::jsonb, '{}'::jsonb)
    and (not p_old ? k or p_old->k in ('null'::jsonb, '""'::jsonb, '[]'::jsonb, '{}'::jsonb)) $$;

create or replace function public.import_catalog(p jsonb, p_dry_run boolean default true, p_team text default 'gamers-house') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  tid uuid; e jsonb; d jsonb; fill jsonb; ex record; slug text; nm text; ti text; ca text;
  srt int; new_id uuid; rep jsonb := '{}'; priv int := 0;
  ga text[] := '{}'; gm text[] := '{}'; gs text[] := '{}'; ca_a text[] := '{}'; ca_m text[] := '{}'; ca_s text[] := '{}';
  sa text[] := '{}'; sm text[] := '{}'; ss text[] := '{}'; bad text[] := '{}';
  seen_g text[] := '{}'; seen_c text[] := '{}'; seen_s text[] := '{}';
begin
  -- who may run it: anyone with the catalog permission, or the SQL editor (no signed-in user, not the public key)
  if not (public.has_perm('catalog') or (auth.uid() is null and coalesce(public.jwt_claim('role'), '') not in ('anon', 'authenticated'))) then
    raise exception 'You need the Catalog permission to import a catalog';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'The import file is not a catalog'; end if;
  select t.id into tid from public.teams t where t.slug = coalesce(nullif(p_team, ''), 'gamers-house');
  if tid is null then raise exception 'Team % not found', p_team; end if;
  select coalesce(max(sort_order), 0) into srt from public.items where team_id = tid;

  -- games
  for e in select * from jsonb_array_elements(coalesce(p->'games', '[]')) loop
    slug := lower(trim(coalesce(e->>'slug', ''))); nm := trim(coalesce(e->>'name', ''));
    if slug !~ '^[a-z0-9][a-z0-9-]{0,60}$' or nm = '' then bad := bad || ('game ' || coalesce(e->>'slug', '?')); continue; end if;
    if slug = any(seen_g) then continue; end if; seen_g := seen_g || slug;
    d := jsonb_strip_nulls(e - 'ref_price' - 'ref_note' || jsonb_build_object('slug', slug, 'name', nm));
    select * into ex from public.items where team_id = tid and kind = 'game' and lower(data->>'slug') = slug order by created_at limit 1;
    if ex.id is null then
      ga := ga || nm;
      if not p_dry_run then srt := srt + 1;
        insert into public.items(team_id, kind, data, sort_order, visible) values (tid, 'game', d || jsonb_build_object('status', coalesce(d->>'status', 'Coming soon')), srt, false); end if;
    else
      fill := public.catalog_fill(ex.data, d);
      if fill = '{}' then gs := gs || nm; else gm := gm || (nm || ' (' || (select string_agg(k, ', ') from jsonb_object_keys(fill) k) || ')');
        if not p_dry_run then update public.items set data = data || fill where id = ex.id; end if; end if;
    end if;
  end loop;

  -- categories
  for e in select * from jsonb_array_elements(coalesce(p->'categories', '[]')) loop
    slug := lower(trim(coalesce(e->>'game', ''))); nm := trim(coalesce(e->>'name', ''));
    if slug = '' or nm = '' then bad := bad || ('category ' || coalesce(e->>'name', '?')); continue; end if;
    if (slug || '|' || lower(nm)) = any(seen_c) then continue; end if; seen_c := seen_c || (slug || '|' || lower(nm));
    d := jsonb_strip_nulls(e - 'ref_price' - 'ref_note' || jsonb_build_object('game', slug, 'name', nm));
    select * into ex from public.items where team_id = tid and kind = 'category' and lower(data->>'game') = slug and lower(data->>'name') = lower(nm) order by created_at limit 1;
    if ex.id is null then
      ca_a := ca_a || (slug || ' › ' || nm);
      if not p_dry_run then srt := srt + 1; insert into public.items(team_id, kind, data, sort_order, visible) values (tid, 'category', d, srt, false); end if;
    else
      fill := public.catalog_fill(ex.data, d);
      if fill = '{}' then ca_s := ca_s || (slug || ' › ' || nm); else ca_m := ca_m || (slug || ' › ' || nm);
        if not p_dry_run then update public.items set data = data || fill where id = ex.id; end if; end if;
    end if;
  end loop;

  -- services
  for e in select * from jsonb_array_elements(coalesce(p->'services', '[]')) loop
    slug := lower(trim(coalesce(e->>'game', ''))); ca := trim(coalesce(e->>'category', '')); ti := trim(coalesce(e->>'title', ''));
    if slug = '' or ca = '' or ti = '' then bad := bad || ('service ' || coalesce(e->>'title', '?')); continue; end if;
    if (slug || '|' || lower(ca) || '|' || lower(ti)) = any(seen_s) then continue; end if; seen_s := seen_s || (slug || '|' || lower(ca) || '|' || lower(ti));
    d := jsonb_strip_nulls(e - 'ref_price' - 'ref_note' || jsonb_build_object('game', slug, 'category', ca, 'title', ti));
    select * into ex from public.items where team_id = tid and kind = 'service' and lower(data->>'game') = slug
      and lower(coalesce(data->>'category', 'Other')) = lower(ca) and lower(data->>'title') = lower(ti) order by created_at limit 1;
    new_id := ex.id;
    if ex.id is null then
      sa := sa || (slug || ' › ' || ca || ' › ' || ti);
      if not p_dry_run then srt := srt + 1;
        insert into public.items(team_id, kind, data, sort_order, visible) values (tid, 'service', d, srt, false) returning id into new_id; end if;
    else
      fill := public.catalog_fill(ex.data, d);
      if fill = '{}' then ss := ss || (slug || ' › ' || ca || ' › ' || ti); else sm := sm || (slug || ' › ' || ca || ' › ' || ti);
        if not p_dry_run then update public.items set data = data || fill where id = ex.id; end if; end if;
    end if;
    -- competitor price and notes go to the private table, never into the public item; an existing value wins
    if (e ? 'ref_price' and jsonb_typeof(e->'ref_price') = 'number') or coalesce(e->>'ref_note', '') <> '' then
      if new_id is null or not exists (select 1 from public.item_private where item_id = new_id) then priv := priv + 1; end if;
      if not p_dry_run and new_id is not null then
        insert into public.item_private(item_id, ref_price, ref_note)
        values (new_id, case when jsonb_typeof(e->'ref_price') = 'number' then (e->>'ref_price')::numeric end, nullif(e->>'ref_note', ''))
        on conflict (item_id) do update set ref_price = coalesce(item_private.ref_price, excluded.ref_price), ref_note = coalesce(item_private.ref_note, excluded.ref_note);
      end if;
    end if;
  end loop;

  rep := jsonb_build_object('dry_run', p_dry_run,
    'games', jsonb_build_object('added', to_jsonb(ga), 'merged', to_jsonb(gm), 'skipped', to_jsonb(gs)),
    'categories', jsonb_build_object('added', to_jsonb(ca_a), 'merged', to_jsonb(ca_m), 'skipped', to_jsonb(ca_s)),
    'services', jsonb_build_object('added', to_jsonb(sa), 'merged', to_jsonb(sm), 'skipped', to_jsonb(ss)),
    'competitor_prices', priv, 'invalid', to_jsonb(bad));
  rep := rep || jsonb_build_object('summary', format('Games: %s added, %s merged, %s skipped. Categories: %s added, %s merged, %s skipped. Services: %s added, %s merged, %s skipped. Competitor prices saved: %s.%s',
    cardinality(ga), cardinality(gm), cardinality(gs), cardinality(ca_a), cardinality(ca_m), cardinality(ca_s), cardinality(sa), cardinality(sm), cardinality(ss), priv,
    case when cardinality(bad) > 0 then ' Invalid entries left out: ' || cardinality(bad) || '.' else '' end));
  if not p_dry_run then perform public.audit('catalog.import', 'items', tid::text, null, jsonb_build_object('summary', rep->>'summary')); end if;
  return rep;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 4. Bulk save for the catalog grid: one call for many rows.
--    p_rows = [{ "id": uuid, "data": {title, category, price, eta, badge, ...}, "visible": bool, "ref_price": number|null }]
--    Only the keys sent are changed. Only games, categories and services. Needs the Catalog permission.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.save_catalog_rows(p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare e jsonb; n int := 0; allowed text[] := array['title', 'category', 'price', 'eta', 'badge', 'unit', 'status', 'name', 'hot', 'summary', 'tags', 'group'];
        patch jsonb; k text;
begin
  if not public.has_perm('catalog') then raise exception 'You need the Catalog permission to edit the catalog'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 2000 then raise exception 'Send a list of at most 2000 rows'; end if;
  for e in select * from jsonb_array_elements(p_rows) loop
    patch := '{}';
    for k in select jsonb_object_keys(coalesce(e->'data', '{}')) loop
      if k = any(allowed) then patch := patch || jsonb_build_object(k, e->'data'->k); end if;
    end loop;
    if patch ? 'title' and coalesce(trim(patch->>'title'), '') = '' then raise exception 'A service needs a title'; end if;
    update public.items set data = data || patch, visible = coalesce((e->>'visible')::boolean, visible)
      where id = (e->>'id')::uuid and kind in ('game', 'category', 'service');
    if found then n := n + 1;
      if e ? 'ref_price' then
        insert into public.item_private(item_id, ref_price) values ((e->>'id')::uuid, case when jsonb_typeof(e->'ref_price') = 'number' then (e->>'ref_price')::numeric end)
        on conflict (item_id) do update set ref_price = excluded.ref_price;
      end if;
    end if;
  end loop;
  perform public.audit('catalog.bulk_edit', 'items', null, null, jsonb_build_object('rows', n));
  return n;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
-- 5. Permissions. Supabase gives new functions to everyone by default, so say exactly who may call what.
-- ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
revoke all on function public.import_catalog(jsonb, boolean, text), public.save_catalog_rows(jsonb), public.catalog_fill(jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.import_catalog(jsonb, boolean, text), public.save_catalog_rows(jsonb) to authenticated;
grant execute on function public.opt_range(text), public.opt_range_pick(jsonb, text), public.opt_range_price(jsonb, text),
  public.opt_parse(text), public.opt_price(numeric, jsonb, jsonb), public.opt_labels(jsonb, jsonb) to anon, authenticated;

select 'Catalog tools ready. Next: run 12_catalog_data.sql, or use Admin › Import catalog' as result;

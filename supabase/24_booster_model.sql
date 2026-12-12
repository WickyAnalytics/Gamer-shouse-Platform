-- 24_booster_model.sql: one booster model, platform-owned prices, and only the main shop sells (owner decisions D1/D7,
-- 2026-12-12; fixes SEC-4 and the "solo booster is a team owner" finding of MVP_CORE_FLOW_PLAN.md section 2.2).
-- Needs 01–23. Additive and safe to run twice: replaces three functions with the same signature (create or replace),
-- adds RESTRICTIVE policies and two triggers. No policy, trigger or function is dropped, nothing is deleted, and no
-- existing data or membership changes (live has no solo teams; checked by the owner on 2026-12-12).
--
--  1. Booster approval: "approve" always puts the person into the main (host) team as a plain `booster`. No new solo
--     team is ever created, so nobody becomes the owner of a team just by being approved. Approving into a platform-run
--     squad (p_team) still works.
--  2. Prices belong to the platform. Writes to `items` need the Catalog (or Content) permission, to `discount_codes` the
--     Discounts permission, and `save_run` sets run prices only for the Catalog permission. A team leader who is not
--     platform staff can no longer touch them. (RESTRICTIVE policies narrow the old team-admin policies; they stay.)
--  3. Customers order from the main shop only: an order placed through the site/API must be on the host team, and a run
--     booked through it must belong to the host team or to a platform-run squad (type 'team'), never to a solo team.
--     Marketplace orders (kind = 'market'), imports and staff working in the SQL Editor are not affected.
--     check_discount answers only for the main shop.
do $$ begin
  if to_regprocedure('public.admin_archive(uuid, text)') is null then raise exception 'Run 23_archive_only.sql first'; end if;
end $$;

-- ═══ 1. approval: always the host team as a booster ═══════════════════════════════════════════════════════════════
create or replace function public.review_booster_application(p_id uuid, p_decision text, p_team uuid default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare a public.booster_applications; target uuid; nm text; own boolean;
begin
  select * into a from public.booster_applications where id = p_id for update;
  if not found then raise exception 'Application not found'; end if;
  if a.status <> 'pending' then raise exception 'This application was already %', a.status; end if;
  if not (public.has_perm('teams') or (a.mode = 'join' and a.team_id is not null and public.is_team_admin(a.team_id) and p_team is null)) then
    raise exception 'Only an admin with the Teams permission, or the leader of the team they asked to join, can decide'; end if;
  if p_decision not in ('approve', 'reject') then raise exception 'Approve or reject'; end if;
  if p_decision = 'reject' then
    update public.booster_applications set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000) where id = p_id;
    perform public.audit('booster_application.reject', 'booster_applications', p_id::text, null, jsonb_build_object('note', p_note));
    return jsonb_build_object('status', 'rejected');
  end if;
  if public.is_suspended(a.user_id) then raise exception 'That account is suspended'; end if;
  select left(coalesce(nullif(display_name, ''), split_part((select email from auth.users where id = a.user_id), '@', 1)), 60) into nm from public.profiles where user_id = a.user_id;
  nm := coalesce(nm, 'Booster');
  target := coalesce(p_team, case when a.mode = 'join' then a.team_id end);
  own := target is null;   -- "on my own": the person works for the platform, in the main team
  if own then
    select id into target from public.teams where is_host order by created_at limit 1;
    if target is null then raise exception 'The main team is missing, so nobody can be approved'; end if;
  elsif not exists (select 1 from public.teams where id = target and (type = 'team' or is_host)) then
    raise exception 'Choose a team (not a solo booster)';
  end if;
  -- always a plain booster: never an owner or admin of a team. (If they already belong to it, their role is kept.)
  insert into public.team_members(team_id, user_id, role, display_name) values (target, a.user_id, 'booster', nm) on conflict (team_id, user_id) do nothing;
  update public.profiles set account_type = 'team', discord = coalesce(discord, a.discord) where user_id = a.user_id;
  update public.booster_applications set status = 'approved', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000), result_team = target where id = p_id;
  perform public.audit('booster_application.approve', 'booster_applications', p_id::text, null, jsonb_build_object('team', target, 'solo', false, 'own', own));
  return jsonb_build_object('status', 'approved', 'team', target, 'solo', false);
end $$;

-- ═══ 2. prices belong to the platform ═════════════════════════════════════════════════════════════════════════════
-- items: writing needs the permission of the kind (Catalog for games, categories and services, Content for site pages).
-- The platform owner has every permission. service_role, SECURITY DEFINER functions and the SQL Editor skip RLS as before.
drop policy if exists "items need permission to insert" on public.items;
create policy "items need permission to insert" on public.items as restrictive for insert with check (public.has_perm(public.item_perm(kind)));
drop policy if exists "items need permission to update" on public.items;
create policy "items need permission to update" on public.items as restrictive for update
  using (public.has_perm(public.item_perm(kind))) with check (public.has_perm(public.item_perm(kind)));
drop policy if exists "items need permission to delete" on public.items;
create policy "items need permission to delete" on public.items as restrictive for delete using (public.has_perm(public.item_perm(kind)));

-- discount codes: Discounts permission only (reading is unchanged)
drop policy if exists "discounts need permission to insert" on public.discount_codes;
create policy "discounts need permission to insert" on public.discount_codes as restrictive for insert with check (public.has_perm('discounts'));
drop policy if exists "discounts need permission to update" on public.discount_codes;
create policy "discounts need permission to update" on public.discount_codes as restrictive for update
  using (public.has_perm('discounts')) with check (public.has_perm('discounts'));
drop policy if exists "discounts need permission to delete" on public.discount_codes;
create policy "discounts need permission to delete" on public.discount_codes as restrictive for delete using (public.has_perm('discounts'));

-- runs: a team leader may still schedule runs, but the price is the platform's. Without the Catalog permission a NEW run
-- takes its price from the linked service (set by the catalog admins) and cannot have a sale price; an existing run keeps
-- its price and sale price. Same function as 13_runs_checkout.sql plus the price rules (marked "24:").
create or replace function public.save_run(p jsonb, p_weeks int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.runs; old public.runs; tid uuid; ids uuid[] := '{}'; i int; sid uuid; st timestamptz; svc uuid; cat boolean := public.has_perm('catalog'); sp text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  if coalesce(p->>'id', '') <> '' then
    select * into old from public.runs where id = (p->>'id')::uuid;
    if not found then raise exception 'Run not found'; end if;
  end if;
  tid := coalesce(nullif(p->>'team_id', '')::uuid, old.team_id, (select id from public.teams where is_host order by created_at limit 1));
  if not (cat or public.is_team_admin(tid)) or (old.id is not null and not (cat or public.is_team_admin(old.team_id))) then
    raise exception 'Only admins and the team leader can manage runs';
  end if;
  -- 24: prices are set by the Catalog permission only
  if not cat then
    if old.id is not null then
      if nullif(p->>'price', '')::numeric is distinct from old.price or nullif(p->>'sale_price', '')::numeric is distinct from old.sale_price then
        raise exception 'Only an admin with the Catalog permission can set or change run prices'; end if;
    else
      select s.data->>'price' into sp from public.items s where s.id = nullif(p->>'service_id', '')::uuid and s.kind = 'service';
      if sp is null or sp !~ '^\s*\$?\d+(\.\d{1,2})?\s*$' then
        raise exception 'Only an admin with the Catalog permission can set a run price. Pick a service that has a price, or ask a catalog admin to create the run'; end if;
      p := (p - 'sale_price') || jsonb_build_object('price', regexp_replace(sp, '[^0-9.]', '', 'g'));
    end if;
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

-- ═══ 3. customers order from the main shop only ═══════════════════════════════════════════════════════════════════
-- Why triggers and not a new create_order: create_order is long and still evolving; these checks sit next to the data,
-- cover every path (create_order, create_order_checked, chat_create_order) and keep working if create_order changes.
-- Who is "a customer through the site": the request's JWT role is anon or authenticated (PostgREST sets it on every request).
-- We look at the JWT and not at current_user, because create_order is SECURITY DEFINER and runs as its owner. The SQL
-- Editor, migrations, the service key and imports carry no such role and are not checked.
create or replace function public.orders_main_shop_only() returns trigger
language plpgsql set search_path = public as $$
begin
  if coalesce(public.jwt_claim('role'), '') in ('anon', 'authenticated') and new.kind = 'boost' and not coalesce(new.imported, false)
     and not exists (select 1 from public.teams t where t.id = new.team_id and t.is_host) then
    raise exception 'Orders can only be placed in the main Gamers House shop';
  end if;
  return new;
end $$;
drop trigger if exists orders_main_shop_only on public.orders;
create trigger orders_main_shop_only before insert on public.orders for each row execute function public.orders_main_shop_only();

create or replace function public.run_bookings_main_shop_only() returns trigger
language plpgsql set search_path = public as $$
begin
  -- a run of the main team or of a platform-run squad can be booked; a solo team's run (or a missing run) can't
  if coalesce(public.jwt_claim('role'), '') in ('anon', 'authenticated')
     and not exists (select 1 from public.runs r join public.teams t on t.id = r.team_id where r.id = new.run_id and (t.is_host or t.type = 'team')) then
    raise exception 'That run is no longer available. Please refresh the page';
  end if;
  return new;
end $$;
drop trigger if exists run_bookings_main_shop_only on public.run_bookings;
create trigger run_bookings_main_shop_only before insert on public.run_bookings for each row execute function public.run_bookings_main_shop_only();

-- discount codes answer only for the main shop (05_storefront.sql plus "t.is_host")
create or replace function public.check_discount(p_team text, p_code text, p_total numeric default null) returns int
language plpgsql stable security definer set search_path = public as $$
declare dc public.discount_codes;
begin
  select d.* into dc from public.discount_codes d join public.teams t on t.id = d.team_id
   where t.slug = p_team and t.is_host and upper(d.code) = upper(trim(p_code)) and d.active and (d.max_uses is null or d.uses < d.max_uses) and (d.expires_at is null or d.expires_at > now());
  if not found then raise exception 'That code is not valid'; end if;
  if dc.min_total is not null and coalesce(p_total, 0) < dc.min_total then raise exception 'This code needs an order of at least $%', dc.min_total; end if;
  return dc.percent;
end $$;

-- Runs of a solo team are not shown to the public (the storefront lists runs of every team; a solo team's run is not for sale).
-- RESTRICTIVE: it narrows the existing read policies and replaces none of them. The team's own staff and platform admins still see everything.
create or replace function public.run_team_is_open(p_team uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.teams t where t.id = p_team and (t.is_host or t.type = 'team')) or public.is_team_staff(p_team) $$;
drop policy if exists "runs only open teams" on public.runs;
create policy "runs only open teams" on public.runs as restrictive for select using (public.run_team_is_open(team_id));

-- ═══ grants (same as before for the replaced functions; the triggers are not callable) ════════════════════════════
revoke all on function public.orders_main_shop_only(), public.run_bookings_main_shop_only() from public, anon, authenticated;
grant execute on function public.run_team_is_open(uuid) to anon, authenticated;

select 'Booster model and platform prices: ready' as result;

-- ════════════════════════════════════════════════════════════════════
--  06 · Booster payouts (the "Private Boosters" spreadsheet, as a real system)
--  Run AFTER 05_storefront.sql. Safe to run twice.
--
--  How a split works (same maths as your sheets):
--    pool      = order total  −  house %           (house % is 0 unless you set it)
--    per seat  = pool ÷ seats                       (seats = people who worked; you can override)
--    booster   = per seat × (runs done ÷ runs ordered)
--    leftover  = what the unfinished runs did not earn. It goes to
--                · "finishers"  boosters who completed 100 % share it equally (your sheet's rule)
--                · "pro_rata"   everybody, in proportion to runs done
--                · "house"      nobody; the team keeps it
--    Example: $100 order, 5 boosters, all at 100 %  →  $20 each.
--    Other modes:  "units"  pool split by runs done   ·   "manual"  you type each amount.
--  The rule is stored on every order, so each game can use its own.
-- ════════════════════════════════════════════════════════════════════

-- ── 1. extra order fields ───────────────────────────────────────────
alter table public.orders add column if not exists runs           numeric not null default 1 check (runs > 0);
alter table public.orders add column if not exists seats          int     not null default 0 check (seats >= 0);    -- 0 = number of boosters on the order
alter table public.orders add column if not exists split_mode     text    not null default 'seats' check (split_mode in ('seats','units','manual'));
alter table public.orders add column if not exists leftover_mode  text    not null default 'finishers' check (leftover_mode in ('finishers','pro_rata','house'));
alter table public.orders add column if not exists house_percent  numeric check (house_percent between 0 and 100);   -- null = team default
alter table public.orders add column if not exists split_locked_at timestamptz;
alter table public.orders add column if not exists run_type       text;       -- Pilot / Selfplay
alter table public.orders add column if not exists source         text;       -- "Boost from"
alter table public.orders add column if not exists currency       text not null default 'USD';
alter table public.orders add column if not exists orig_price     numeric;
alter table public.orders add column if not exists fx_rate        numeric not null default 1;
alter table public.orders add column if not exists imported       boolean not null default false;
alter table public.orders add column if not exists import_key     text;
create unique index if not exists orders_import_key on public.orders(team_id, import_key) where import_key is not null;
alter table public.teams  add column if not exists house_percent  numeric not null default 0 check (house_percent between 0 and 100);

-- ── 2. boosters, shares, batches ────────────────────────────────────
create table if not exists public.boosters (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams(id) on delete cascade,
  name       text not null check (char_length(name) between 1 and 60),
  user_id    uuid references auth.users(id) on delete set null,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists boosters_team_name on public.boosters(team_id, lower(name));
create unique index if not exists boosters_team_user on public.boosters(team_id, user_id) where user_id is not null;
create table if not exists public.booster_private (
  booster_id    uuid primary key references public.boosters(id) on delete cascade,
  email         text,
  payout_method text,
  notes         text
);
create table if not exists public.payout_batches (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams(id) on delete cascade,
  code       text not null unique,
  fx_rate    numeric not null default 1 check (fx_rate > 0),     -- 1 USD = fx_rate EGP (or any local currency)
  note       text,
  created_by uuid,
  created_at timestamptz not null default now()
);
create table if not exists public.payout_lines (
  batch_id   uuid not null references public.payout_batches(id) on delete cascade,
  booster_id uuid not null references public.boosters(id) on delete cascade,
  gross      numeric not null,
  fee        numeric not null default 0,
  net        numeric not null,
  runs       numeric not null default 0,
  orders     int not null default 0,
  primary key (batch_id, booster_id)
);
create table if not exists public.order_shares (
  order_id    uuid not null references public.orders(id) on delete cascade,
  booster_id  uuid not null references public.boosters(id) on delete cascade,
  done        numeric not null default 0 check (done >= 0),      -- runs done (use 0.5 for "half the work")
  manual_amount numeric check (manual_amount >= 0),
  note        text,
  batch_id    uuid references public.payout_batches(id) on delete set null,
  paid_amount numeric,
  paid_at     timestamptz,
  primary key (order_id, booster_id)
);
create index if not exists order_shares_booster on public.order_shares(booster_id);

-- every team member is a booster automatically
create or replace function public.member_to_booster() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.boosters set user_id = new.user_id where team_id = new.team_id and user_id is null and lower(name) = lower(new.display_name)
    and not exists (select 1 from public.boosters x where x.team_id = new.team_id and x.user_id = new.user_id);
  insert into public.boosters(team_id, name, user_id) values (new.team_id, new.display_name, new.user_id) on conflict do nothing;
  insert into public.booster_private(booster_id, email)
    select b.id, lower(u.email) from public.boosters b join auth.users u on u.id = new.user_id where b.team_id = new.team_id and b.user_id = new.user_id on conflict do nothing;
  return new;
end $$;
drop trigger if exists member_to_booster on public.team_members;
create trigger member_to_booster after insert on public.team_members for each row execute function public.member_to_booster();
insert into public.boosters(team_id, name, user_id) select team_id, display_name, user_id from public.team_members on conflict do nothing;
insert into public.booster_private(booster_id, email)
  select b.id, lower(u.email) from public.boosters b join auth.users u on u.id = b.user_id on conflict do nothing;

-- ── 3. access: read through policies, write only through the functions below ──
alter table public.boosters        enable row level security;
alter table public.booster_private enable row level security;
alter table public.payout_batches  enable row level security;
alter table public.payout_lines    enable row level security;
alter table public.order_shares    enable row level security;
drop policy if exists "boosters staff read" on public.boosters;
create policy "boosters staff read" on public.boosters for select using (public.is_team_staff(team_id));
drop policy if exists "booster private read" on public.booster_private;
create policy "booster private read" on public.booster_private for select using (
  exists (select 1 from public.boosters b where b.id = booster_id and (public.is_team_admin(b.team_id) or b.user_id = auth.uid())));
drop policy if exists "batches read" on public.payout_batches;
create policy "batches read" on public.payout_batches for select using (
  public.is_team_admin(team_id) or exists (select 1 from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = payout_batches.id and b.user_id = auth.uid()));
drop policy if exists "lines read" on public.payout_lines;
create policy "lines read" on public.payout_lines for select using (
  exists (select 1 from public.boosters b where b.id = booster_id and (public.is_team_admin(b.team_id) or b.user_id = auth.uid())));
drop policy if exists "shares read" on public.order_shares;
create policy "shares read" on public.order_shares for select using (
  exists (select 1 from public.orders o where o.id = order_id and public.is_team_staff(coalesce(o.fulfil_team, o.team_id))));
revoke insert, update, delete on public.boosters, public.booster_private, public.payout_batches, public.payout_lines, public.order_shares from anon, authenticated;

-- the split settings only change through the functions (staff can still update other order fields)
create or replace function public.orders_split_guard() returns trigger language plpgsql as $$
begin
  if coalesce(current_setting('app.split', true), '') <> '1' then
    new.runs := old.runs; new.seats := old.seats; new.split_mode := old.split_mode; new.leftover_mode := old.leftover_mode;
    new.house_percent := old.house_percent; new.split_locked_at := old.split_locked_at; new.run_type := old.run_type; new.source := old.source;
    new.currency := old.currency; new.orig_price := old.orig_price; new.fx_rate := old.fx_rate; new.imported := old.imported; new.import_key := old.import_key;
  end if;
  return new;
end $$;
drop trigger if exists orders_split_guard on public.orders;
create trigger orders_split_guard before update on public.orders for each row execute function public.orders_split_guard();

-- imports must not spam Discord
create or replace function public.discord_post(p_team uuid, p_payload jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare w text;
begin
  if coalesce(current_setting('app.import', true), '') = '1' then return; end if;
  select discord_webhook into w from public.team_secrets where team_id = p_team;
  if coalesce(w,'') = '' then return; end if;
  begin
    perform net.http_post(url := w, body := p_payload, headers := '{"Content-Type":"application/json"}'::jsonb);
  exception when others then
    raise warning 'discord_post failed: %', sqlerrm;
  end;
end $$;

-- ── 4. the split maths (one function, used everywhere) ──────────────
create or replace function public.calc_shares(p_order uuid)
returns table(b_id uuid, b_done numeric, b_share numeric, b_full boolean)
language plpgsql stable set search_path = public as $$
declare o public.orders; hp numeric; pool numeric; n int; sd numeric; seats numeric; lft numeric; fin int;
begin
  select * into o from public.orders where id = p_order; if not found then return; end if;
  select count(*), coalesce(sum(case when o.split_mode = 'units' then s.done else least(s.done, o.runs) end), 0) into n, sd from public.order_shares s where s.order_id = p_order;
  if n = 0 then return; end if;
  hp := coalesce(o.house_percent, (select t.house_percent from public.teams t where t.id = coalesce(o.fulfil_team, o.team_id)), 0);
  pool := o.total * (1 - hp / 100);
  if o.split_mode = 'manual' then
    return query select s.booster_id, s.done, coalesce(s.manual_amount, 0), s.done >= o.runs from public.order_shares s where s.order_id = p_order; return;
  end if;
  if o.split_mode = 'units' then
    return query select s.booster_id, s.done, case when sd > 0 then pool * s.done / sd else 0 end, s.done >= o.runs from public.order_shares s where s.order_id = p_order; return;
  end if;
  seats := case when o.seats > 0 then o.seats else n end;
  lft := greatest(pool - sd * pool / (seats * o.runs), 0);
  select count(*) into fin from public.order_shares s where s.order_id = p_order and s.done >= o.runs;
  return query select s.booster_id, s.done,
    pool / seats * least(s.done, o.runs) / o.runs
      + case when o.leftover_mode = 'finishers' and fin > 0 and s.done >= o.runs then lft / fin
             when o.leftover_mode = 'pro_rata' and sd > 0 then lft * least(s.done, o.runs) / sd else 0 end,
    s.done >= o.runs
  from public.order_shares s where s.order_id = p_order;
end $$;

-- ── 5. functions the app calls ──────────────────────────────────────
create or replace function public.order_team(p_order uuid) returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(fulfil_team, team_id) from public.orders where id = p_order $$;

create or replace function public.booster_save(p_team uuid, p_id uuid, p_name text, p_email text, p_method text, p_active boolean) returns uuid
language plpgsql security definer set search_path = public as $$
declare bid uuid := p_id; uid uuid;
begin
  if not public.is_team_admin(p_team) then raise exception 'Only team owners and admins manage boosters'; end if;
  p_name := trim(coalesce(p_name, '')); if p_name = '' then raise exception 'Give the booster a name'; end if;
  if nullif(trim(coalesce(p_email,'')), '') is not null then select id into uid from auth.users where lower(email) = lower(trim(p_email)) limit 1; end if;
  if bid is null then
    insert into public.boosters(team_id, name, user_id, active) values (p_team, p_name, uid, coalesce(p_active, true)) returning id into bid;
  else
    update public.boosters set name = p_name, active = coalesce(p_active, active), user_id = coalesce(uid, user_id) where id = bid and team_id = p_team;
    if not found then raise exception 'Booster not found'; end if;
  end if;
  if uid is not null then   -- an account with this email: give it booster access to the team
    insert into public.team_members(team_id, user_id, role, display_name) values (p_team, uid, 'booster', p_name) on conflict do nothing;
  end if;
  insert into public.booster_private(booster_id, email, payout_method) values (bid, nullif(lower(trim(coalesce(p_email,''))), ''), nullif(trim(coalesce(p_method,'')), ''))
    on conflict (booster_id) do update set email = excluded.email, payout_method = excluded.payout_method;
  return bid;
end $$;

create or replace function public.booster_delete(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
declare t uuid;
begin
  select team_id into t from public.boosters where id = p_id; if t is null then return; end if;
  if not public.is_team_admin(t) then raise exception 'Not allowed'; end if;
  if exists (select 1 from public.order_shares where booster_id = p_id) then raise exception 'This booster has work on record. Mark them inactive instead.'; end if;
  delete from public.boosters where id = p_id;
end $$;

create or replace function public.set_order_split(p_order uuid, p_runs numeric, p_seats int, p_mode text, p_leftover text, p_house numeric, p_run_type text, p_source text) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order);
begin
  if t is null or not public.is_team_admin(t) then raise exception 'Only team owners and admins edit the split'; end if;
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized. Re-open it first.'; end if;
  if coalesce(p_runs, 0) <= 0 then raise exception 'Runs must be above 0'; end if;
  perform set_config('app.split', '1', true);
  update public.orders set runs = p_runs, seats = greatest(coalesce(p_seats, 0), 0), split_mode = coalesce(p_mode, 'seats'), leftover_mode = coalesce(p_leftover, 'finishers'),
    house_percent = p_house, run_type = nullif(trim(coalesce(p_run_type,'')), ''), source = nullif(trim(coalesce(p_source,'')), '') where id = p_order;
end $$;

-- p_shares: [{"booster_id": "...", "done": 1, "manual": null, "note": ""}]  replaces the unpaid list
create or replace function public.save_shares(p_order uuid, p_shares jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); r jsonb;
begin
  if t is null or not public.is_team_admin(t) then raise exception 'Only team owners and admins edit the split'; end if;
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized. Re-open it first.'; end if;
  delete from public.order_shares where order_id = p_order and batch_id is null;
  for r in select * from jsonb_array_elements(coalesce(p_shares, '[]'::jsonb)) loop
    if not exists (select 1 from public.boosters where id = (r->>'booster_id')::uuid and team_id = t) then raise exception 'That booster is not on this team'; end if;
    insert into public.order_shares(order_id, booster_id, done, manual_amount, note)
    values (p_order, (r->>'booster_id')::uuid, greatest(coalesce((r->>'done')::numeric, 0), 0), nullif(r->>'manual', '')::numeric, nullif(r->>'note', ''))
    on conflict (order_id, booster_id) do update set done = excluded.done, manual_amount = excluded.manual_amount, note = excluded.note;
  end loop;
end $$;

-- many orders at once: everyone in p_boosters did all the runs
create or replace function public.bulk_assign(p_orders uuid[], p_boosters uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare o record; b uuid; n int := 0;
begin
  for o in select id, runs, coalesce(fulfil_team, team_id) as t from public.orders where id = any(p_orders) and split_locked_at is null loop
    if not public.is_team_admin(o.t) then raise exception 'Not allowed'; end if;
    foreach b in array p_boosters loop
      if not exists (select 1 from public.boosters where id = b and team_id = o.t) then raise exception 'That booster is not on this team'; end if;
      insert into public.order_shares(order_id, booster_id, done) values (o.id, b, o.runs) on conflict (order_id, booster_id) do update set done = excluded.done where public.order_shares.batch_id is null;
    end loop;
    n := n + 1;
  end loop;
  return n;
end $$;

-- a booster adds / updates their own line (the owner reviews it before it is finalized)
create or replace function public.join_order(p_order uuid, p_done numeric) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); bid uuid;
begin
  select id into bid from public.boosters where team_id = t and user_id = auth.uid() and active;
  if bid is null then raise exception 'You are not on this team''s booster list'; end if;
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized'; end if;
  insert into public.order_shares(order_id, booster_id, done) values (p_order, bid, greatest(coalesce(p_done, 0), 0))
    on conflict (order_id, booster_id) do update set done = excluded.done where public.order_shares.batch_id is null;
end $$;

create or replace function public.lock_split(p_order uuid, p_lock boolean) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order);
begin
  if t is null or not public.is_team_admin(t) then raise exception 'Only team owners and admins finalize a split'; end if;
  perform set_config('app.split', '1', true);
  if p_lock then
    if not exists (select 1 from public.order_shares where order_id = p_order) then raise exception 'Add at least one booster first'; end if;
    update public.orders set split_locked_at = now() where id = p_order and split_locked_at is null;
  else
    if exists (select 1 from public.order_shares where order_id = p_order and batch_id is not null) then raise exception 'Part of this order is already paid out'; end if;
    update public.orders set split_locked_at = null where id = p_order;
  end if;
end $$;

-- the ledger: the spreadsheet, one json row per order with every booster's computed share
create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_team_staff(p_team) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', o.code, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', o.customer_name, 'service', coalesce(o.items->0->>'title', ''), 'total', o.total, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', o.house_percent,
      'locked', o.split_locked_at is not null, 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', o.orig_price, 'fx_rate', o.fx_rate,
      'imported', o.imported, 'notes', o.notes, 'game_rule', (select jsonb_build_object('mode', i.data->>'split_mode', 'leftover', i.data->>'split_leftover', 'seats', i.data->>'split_seats') from public.items i where i.team_id = o.team_id and i.kind = 'game' and i.data->>'slug' = o.game limit 1), 'house', coalesce(o.house_percent, (select tt.house_percent from public.teams tt where tt.id = p_team), 0),
      'shares', coalesce((select jsonb_agg(jsonb_build_object('booster_id', s.booster_id, 'name', b.name, 'done', s.done, 'manual', s.manual_amount, 'note', s.note,
          'share', round(coalesce(s.paid_amount, c.b_share), 4), 'full', c.b_full, 'paid', s.batch_id is not null, 'paid_at', s.paid_at) order by b.name)
        from public.order_shares s join public.boosters b on b.id = s.booster_id
        left join lateral (select * from public.calc_shares(o.id) cc where cc.b_id = s.booster_id) c on true
        where s.order_id = o.id), '[]'::jsonb)) as x
    from public.orders o
    where coalesce(o.fulfil_team, o.team_id) = p_team and o.status in ('in_progress', 'completed')
    order by coalesce(o.completed_at, o.created_at) desc limit greatest(least(coalesce(p_limit, 400), 2000), 1)) q), '[]'::jsonb);
end $$;

-- balances per booster: owed now (finalized, unpaid), still pending (not finalized), and paid history
create or replace function public.team_balances(p_team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team);
begin
  if not public.is_team_staff(p_team) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'active', b.active, 'user_id', b.user_id, 'linked', b.user_id is not null,
      'email', case when adm or b.user_id = auth.uid() then bp.email end, 'payout_method', case when adm or b.user_id = auth.uid() then bp.payout_method end,
      'owed', coalesce(w.owed, 0), 'pending', coalesce(w.pending, 0), 'owed_runs', coalesce(w.owed_runs, 0), 'pending_runs', coalesce(w.pending_runs, 0),
      'paid_gross', coalesce(p.gross, 0), 'paid_fee', coalesce(p.fee, 0), 'paid_net', coalesce(p.net, 0), 'paid_runs', coalesce(p.runs, 0), 'batches', coalesce(p.batches, 0),
      'last_paid', p.last_paid) order by b.active desc, b.name)
    from public.boosters b
    left join public.booster_private bp on bp.booster_id = b.id
    left join lateral (
      select sum(case when o.split_locked_at is not null and s.batch_id is null then c.b_share end) as owed,
             sum(case when o.split_locked_at is null then c.b_share end) as pending,
             sum(case when o.split_locked_at is not null and s.batch_id is null then least(s.done, o.runs) end) as owed_runs,
             sum(case when o.split_locked_at is null then least(s.done, o.runs) end) as pending_runs
      from public.order_shares s join public.orders o on o.id = s.order_id
      cross join lateral public.calc_shares(o.id) c
      where s.booster_id = b.id and c.b_id = b.id and s.batch_id is null) w on true
    left join lateral (
      select sum(l.gross) as gross, sum(l.fee) as fee, sum(l.net) as net, sum(l.runs) as runs, count(*) as batches, max(pb.created_at) as last_paid
      from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where l.booster_id = b.id) p on true
    where b.team_id = p_team and (adm or b.user_id = auth.uid())), '[]'::jsonb);
end $$;

-- create a payout batch: pays every finalized, unpaid share (or only the boosters you pick)
create or replace function public.make_payout_batch(p_team uuid, p_boosters uuid[], p_fx numeric, p_fee_percent numeric, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare bid uuid := gen_random_uuid(); bcode text; seq int; res jsonb;
begin
  if not public.is_team_admin(p_team) then raise exception 'Only team owners and admins pay out'; end if;
  if coalesce(p_fx, 0) <= 0 then raise exception 'Enter the exchange rate (1 USD = ? local currency)'; end if;
  create temporary table if not exists _owed(order_id uuid, booster_id uuid, amount numeric, runs numeric) on commit drop;
  truncate _owed;
  insert into _owed select s.order_id, s.booster_id, round(c.b_share, 4), least(s.done, o.runs)
    from public.order_shares s join public.orders o on o.id = s.order_id join public.boosters b on b.id = s.booster_id
    cross join lateral public.calc_shares(o.id) c
    where c.b_id = s.booster_id and o.split_locked_at is not null and s.batch_id is null and b.team_id = p_team and coalesce(o.fulfil_team, o.team_id) = p_team
      and (p_boosters is null or s.booster_id = any(p_boosters));
  if not exists (select 1 from _owed where amount > 0) then raise exception 'Nothing to pay. Finalize some orders first.'; end if;
  select count(*) + 1 into seq from public.payout_batches where code like 'PAY-' || to_char(now(), 'YYYYMMDD') || '-%';
  bcode := 'PAY-' || to_char(now(), 'YYYYMMDD') || '-' || lpad(seq::text, 4, '0');
  insert into public.payout_batches(id, team_id, code, fx_rate, note, created_by) values (bid, p_team, bcode, p_fx, nullif(trim(coalesce(p_note, '')), ''), auth.uid());
  insert into public.payout_lines(batch_id, booster_id, gross, fee, net, runs, orders)
    select bid, booster_id, round(sum(amount), 2), round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), round(sum(amount), 2) - round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), sum(runs), count(*)
    from _owed group by booster_id having sum(amount) > 0;
  update public.order_shares s set batch_id = bid, paid_at = now(), paid_amount = w.amount from _owed w where s.order_id = w.order_id and s.booster_id = w.booster_id;
  select jsonb_build_object('id', bid, 'code', bcode, 'lines', (select count(*) from public.payout_lines where batch_id = bid), 'gross', (select sum(gross) from public.payout_lines where batch_id = bid)) into res;
  return res;
end $$;

create or replace function public.set_line_fee(p_batch uuid, p_booster uuid, p_fee numeric) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid;
begin
  select team_id into t from public.payout_batches where id = p_batch;
  if t is null or not public.is_team_admin(t) then raise exception 'Not allowed'; end if;
  update public.payout_lines set fee = greatest(coalesce(p_fee, 0), 0), net = gross - greatest(coalesce(p_fee, 0), 0) where batch_id = p_batch and booster_id = p_booster;
end $$;

-- payout history: batches with their lines (admins see all, a booster sees only their own line)
create or replace function public.team_batches(p_team uuid, p_limit int default 60) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team);
begin
  if not public.is_team_staff(p_team) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', pb.id, 'code', pb.code, 'fx_rate', pb.fx_rate, 'note', pb.note, 'created_at', pb.created_at,
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('booster_id', l.booster_id, 'name', b.name, 'gross', l.gross, 'fee', l.fee, 'net', l.net, 'runs', l.runs, 'orders', l.orders, 'local', round(l.net * pb.fx_rate, 2)) order by b.name), '[]'::jsonb)
                from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and (adm or b.user_id = auth.uid()))) order by pb.created_at desc)
    from (select * from public.payout_batches where team_id = p_team order by created_at desc limit greatest(least(coalesce(p_limit, 60), 300), 1)) pb
    where adm or exists (select 1 from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and b.user_id = auth.uid())), '[]'::jsonb);
end $$;

-- platform owner overview across all teams
create or replace function public.platform_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  return jsonb_build_object(
    'teams', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'slug', t.slug, 'listed', t.listed, 'is_host', t.is_host, 'house_percent', t.house_percent,
        'members', (select count(*) from public.team_members m where m.team_id = t.id),
        'boosters', (select count(*) from public.boosters b where b.team_id = t.id and b.active),
        'orders', (select count(*) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id),
        'open_orders', (select count(*) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status in ('pending', 'in_progress') and not o.archived),
        'revenue', (select coalesce(sum(o.total), 0) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status = 'completed'),
        'unpaid_clients', (select coalesce(sum(o.total), 0) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status = 'completed' and o.payment_status = 'unpaid'),
        'paid_out', (select coalesce(sum(l.net), 0) from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where pb.team_id = t.id)) order by t.created_at) from public.teams t), '[]'::jsonb),
    'orders_total', (select count(*) from public.orders),
    'clients', (select count(*) from public.profiles where account_type = 'client'),
    'admins', coalesce((select jsonb_agg(email order by email) from public.platform_admins), '[]'::jsonb));
end $$;

-- the share the house keeps from every order of a team (platform owner only)
create or replace function public.set_team_house(p_team uuid, p_percent numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  if p_percent < 0 or p_percent > 100 then raise exception 'Percent must be 0 to 100'; end if;
  update public.teams set house_percent = p_percent where id = p_team;
end $$;

-- history import: p_rows = [{date, ref, service, run_type, runs, seats, price, currency, rate, buyer, source, note, shares:[{name, done}], lock}]
create or replace function public.import_ledger(p_team uuid, p_game text, p_rows jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.teams; r jsonb; s jsonb; oid uuid; bid uuid; n int := 0; skipped int := 0; seq int; gname text; key text; usd numeric; d timestamptz; cur text; fx numeric;
begin
  if not public.is_team_admin(p_team) then raise exception 'Only team owners and admins import history'; end if;
  select * into t from public.teams where id = p_team;
  select coalesce(data->>'name', p_game) into gname from public.items where team_id = p_team and kind = 'game' and data->>'slug' = p_game limit 1;
  perform set_config('app.import', '1', true); perform set_config('app.split', '1', true);
  select coalesce(max((substring(code from '-H(\d+)$'))::int), 0) into seq from public.orders where team_id = p_team and code ~ '-H\d+$';
  for r in select * from jsonb_array_elements(p_rows) loop
    cur := upper(coalesce(nullif(r->>'currency', ''), 'USD')); fx := coalesce(nullif(r->>'rate', '')::numeric, 1);
    usd := round(coalesce((r->>'price')::numeric, 0) * fx, 2);
    d := coalesce(nullif(r->>'date', '')::timestamptz, now());
    key := concat_ws('|', r->>'date', r->>'ref', r->>'service', r->>'price', r->>'buyer', r->>'runs');
    if exists (select 1 from public.orders where team_id = p_team and import_key = key) then skipped := skipped + 1; continue; end if;
    seq := seq + 1; oid := gen_random_uuid();
    insert into public.orders(id, code, team_id, fulfil_team, game, game_name, customer_name, items, total, notes, payment_plan, status, payment_status, runs, seats, run_type, source, currency, orig_price, fx_rate,
        imported, import_key, created_at, completed_at, paid_at, assigned_name)
      values (oid, t.code_prefix || '-H' || lpad(seq::text, 4, '0'), p_team, p_team, p_game, gname, coalesce(nullif(r->>'buyer', ''), 'Imported'),
        jsonb_build_array(jsonb_build_object('title', coalesce(nullif(r->>'service', ''), 'Imported order'), 'qty', coalesce((r->>'runs')::numeric, 1), 'price', round(usd / greatest(coalesce((r->>'runs')::numeric, 1), 1), 2))),
        usd, nullif(concat_ws(' · ', nullif(r->>'ref', ''), nullif(r->>'note', '')), ''), 'after', 'completed', 'paid', greatest(coalesce((r->>'runs')::numeric, 1), 1), greatest(coalesce((r->>'seats')::int, 0), 0),
        nullif(r->>'run_type', ''), nullif(r->>'source', ''), cur, (r->>'price')::numeric, fx, true, key, d, d, d, nullif(r->>'source', ''));
    for s in select * from jsonb_array_elements(coalesce(r->'shares', '[]'::jsonb)) loop
      insert into public.boosters(team_id, name) values (p_team, trim(s->>'name')) on conflict do nothing;
      select id into bid from public.boosters where team_id = p_team and lower(name) = lower(trim(s->>'name'));
      insert into public.order_shares(order_id, booster_id, done) values (oid, bid, coalesce((s->>'done')::numeric, 0)) on conflict do nothing;
    end loop;
    if coalesce((r->>'lock')::boolean, false) and exists (select 1 from public.order_shares where order_id = oid) then update public.orders set split_locked_at = now() where id = oid; end if;
    n := n + 1;
  end loop;
  return jsonb_build_object('imported', n, 'skipped', skipped);
end $$;

-- ── 6. grants ───────────────────────────────────────────────────────
grant select on public.boosters, public.booster_private, public.payout_batches, public.payout_lines, public.order_shares to authenticated;
grant execute on function
  public.booster_save(uuid, uuid, text, text, text, boolean), public.booster_delete(uuid), public.set_order_split(uuid, numeric, int, text, text, numeric, text, text),
  public.save_shares(uuid, jsonb), public.bulk_assign(uuid[], uuid[]), public.join_order(uuid, numeric), public.lock_split(uuid, boolean),
  public.team_ledger(uuid, int), public.team_balances(uuid), public.make_payout_batch(uuid, uuid[], numeric, numeric, text), public.set_line_fee(uuid, uuid, numeric),
  public.team_batches(uuid, int), public.platform_overview(), public.import_ledger(uuid, text, jsonb), public.order_team(uuid), public.set_team_house(uuid, numeric)
  to authenticated;
revoke execute on function
  public.booster_save(uuid, uuid, text, text, text, boolean), public.booster_delete(uuid), public.set_order_split(uuid, numeric, int, text, text, numeric, text, text),
  public.save_shares(uuid, jsonb), public.bulk_assign(uuid[], uuid[]), public.join_order(uuid, numeric), public.lock_split(uuid, boolean),
  public.team_ledger(uuid, int), public.team_balances(uuid), public.make_payout_batch(uuid, uuid[], numeric, numeric, text), public.set_line_fee(uuid, uuid, numeric),
  public.team_batches(uuid, int), public.platform_overview(), public.import_ledger(uuid, text, jsonb), public.order_team(uuid), public.calc_shares(uuid), public.set_team_house(uuid, numeric)
  from public, anon;
revoke execute on function public.calc_shares(uuid) from authenticated;

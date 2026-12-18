-- 32_ledger.sql: the money ledger (Phase 7 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, T-11, decision D6).
-- Needs 20 (closeout), 26, 27 (job_settings) and 29. Additive and safe to run twice: ONE new table, new functions and new
-- triggers. RECORD ONLY (owner's choice of 2026-12-19): no payout rule, no payment rule, no refund rule and no marketplace
-- rule changes. record_payout, the payout gate, admin_reopen and the payments function are untouched. The only existing
-- function re-created is job_earnings (27), and it returns exactly what it returned before while the commission is 0%.
--
--   ledger_entries            append-only. One row per money fact. Rows are never changed or deleted (a trigger refuses it,
--                             also for TRUNCATE); a mistake is fixed by a reversal row that points at the row it cancels.
--   job_settings.commission_percent   the platform default commission, 0 to 100, default 0 (the owner's choice for now)
--   ledger_percent(order)     the percent the house keeps on an order: the order's own house_percent, else the team's
--                             house_percent when it is above 0, else the platform default
--   ledger_book(order)        books the booster's earning (+ the house commission) for a completed, paid order, once
--   ledger_reverse(order)     cancels the order's earning and commission rows (a refund, or a reopen before the payout)
--   orders_ledger             trigger: an order completes -> book; it is refunded -> reverse; it is reopened before the
--                             payout -> reverse; (a reopen after the payout keeps the earning: the booster was paid)
--   closeout_ledger           trigger: a payout is recorded -> make sure the earning is booked, then book the payout (negative)
--   my_earnings()             the caller's balance and latest entries
--   ledger_admin(...)         staff (Payouts, Payments or full admin): balances per booster, the house total, entries
--   commission_save(percent)  Settings permission, audited
--   ledger_backfill()         OWNER-RUN, never automatic: books the earning of older completed orders that have none yet
--   ledger_sync_order(order)  staff: runs the booking again for one order (after a failure was reported on it)
--
-- SIGNS: + is money the account is owed (an earning, the house's commission); - is money paid out. Booster balance =
-- sum of the booster's entries = earned - paid. A refund after the booster was paid leaves a negative balance (they owe it).
-- Marketplace orders (kind = 'market') have their own flow and are never booked here.
-- ORDERS BEFORE 32: nothing is written for them automatically. When one of them is paid out later, its earning is booked
-- first, so the balance stays right. For the ones not paid yet, the owner may press "Book older orders" (ledger_backfill).
-- A ledger failure never blocks an order action: it writes an order history line "Ledger: ..." and ledger_sync_order fixes it.
do $$ begin
  if to_regclass('public.order_closeout') is null then raise exception 'Run 20_closeout.sql first'; end if;
  if to_regclass('public.job_settings') is null then raise exception 'Run 27_job_board.sql first'; end if;
  if to_regprocedure('public.order_payout_problem(public.orders)') is null then raise exception 'Run 29_confirm_and_payout_gate.sql first'; end if;
end $$;

-- ═══ 1. table and setting ═══════════════════════════════════════════
alter table public.job_settings add column if not exists commission_percent numeric not null default 0;
alter table public.job_settings drop constraint if exists job_settings_commission;
alter table public.job_settings add constraint job_settings_commission check (commission_percent between 0 and 100);

create table if not exists public.ledger_entries (
  id         uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  order_id   uuid not null references public.orders(id) on delete restrict,
  kind       text not null check (kind in ('earning', 'commission', 'payout', 'reversal')),
  account    text not null check (account in ('booster', 'house')),
  user_id    uuid references auth.users(id) on delete restrict,
  amount     numeric(12, 2) not null check (amount <> 0),
  currency   text not null default 'USD',
  percent    numeric,
  reverses   uuid references public.ledger_entries(id) on delete restrict,
  note       text check (note is null or char_length(note) <= 500),
  by_user    uuid,
  check ((account = 'booster') = (user_id is not null)),
  check ((kind = 'reversal') = (reverses is not null))
);
create unique index if not exists ledger_one_reversal on public.ledger_entries(reverses) where reverses is not null;
create index if not exists ledger_order on public.ledger_entries(order_id);
create index if not exists ledger_user on public.ledger_entries(user_id, created_at desc) where user_id is not null;

create or replace function public.ledger_append_only() returns trigger language plpgsql as $$
begin raise exception 'The ledger is append-only. Add a reversal entry instead of changing or deleting a row'; end $$;
drop trigger if exists ledger_no_change on public.ledger_entries;
create trigger ledger_no_change before update or delete on public.ledger_entries for each row execute function public.ledger_append_only();
drop trigger if exists ledger_no_truncate on public.ledger_entries;
create trigger ledger_no_truncate before truncate on public.ledger_entries for each statement execute function public.ledger_append_only();

create or replace function public.ledger_can_see() returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.is_platform_admin() or public.has_perm('payments') or public.has_perm('payouts')) $$;

alter table public.ledger_entries enable row level security;
drop policy if exists "ledger own read" on public.ledger_entries;
create policy "ledger own read" on public.ledger_entries for select to authenticated using (account = 'booster' and user_id = auth.uid());
drop policy if exists "ledger staff read" on public.ledger_entries;
create policy "ledger staff read" on public.ledger_entries for select to authenticated using (public.ledger_can_see());
revoke all on public.ledger_entries from anon, authenticated;
grant select on public.ledger_entries to authenticated;   -- rows are written only by the functions below

-- ═══ 2. the commission ═══════════════════════════════════════════════
create or replace function public.ledger_percent(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(o.house_percent,
                  (select nullif(t.house_percent, 0) from public.teams t where t.id = coalesce(o.fulfil_team, o.team_id)),
                  (select s.commission_percent from public.job_settings s where s.id = 1), 0) $$;

-- 27's job_earnings, now through the one commission rule (same answer while the platform default is 0%)
create or replace function public.job_earnings(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select round(o.total * (1 - public.ledger_percent(o) / 100), 2) $$;

-- ═══ 3. booking ══════════════════════════════════════════════════════
-- who is owed for this order: the closeout's payee, else the assigned booster (never a seller: marketplace has its own flow)
create or replace function public.ledger_payee(o public.orders) returns uuid
language sql stable security definer set search_path = public as $$
  select case when o.kind = 'market' then null
              else coalesce((select c.payee_user from public.order_closeout c where c.order_id = o.id and c.payee_kind = 'booster'), o.assigned_to) end $$;

create or replace function public.ledger_net(p_order uuid, p_account text) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount) filter (where kind in ('earning', 'commission', 'reversal')), 0)
    from public.ledger_entries where order_id = p_order and account = p_account $$;

-- the booster's earning (+ the house commission) for a completed, paid order. Does nothing if already booked or not due yet.
create or replace function public.ledger_book(o public.orders, p_by uuid default null) returns boolean
language plpgsql security definer set search_path = public as $$
declare who uuid := public.ledger_payee(o); pct numeric := public.ledger_percent(o); earn numeric; com numeric;
begin
  if who is null or o.status <> 'completed' or o.payment_status <> 'paid' or coalesce(o.total, 0) <= 0 then return false; end if;
  if public.ledger_net(o.id, 'booster') <> 0 then return false; end if;
  earn := round(o.total * (1 - pct / 100), 2);
  com := round(o.total - earn, 2);
  if earn > 0 then
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, percent, note, by_user)
      values (o.id, 'earning', 'booster', who, earn, pct, 'Order completed', p_by);
  end if;
  if com > 0 then
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, percent, note, by_user)
      values (o.id, 'commission', 'house', null, com, pct, 'Order completed', p_by);
  end if;
  return earn > 0 or com > 0;
end $$;

-- cancels every earning / commission row of the order that is not cancelled yet
create or replace function public.ledger_reverse(o public.orders, p_why text, p_by uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select e.* from public.ledger_entries e
            where e.order_id = o.id and e.kind in ('earning', 'commission')
              and not exists (select 1 from public.ledger_entries x where x.reverses = e.id) loop
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, percent, reverses, note, by_user)
      values (o.id, 'reversal', r.account, r.user_id, -r.amount, r.currency, r.percent, r.id, left(p_why, 500), p_by);
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.orders_ledger() returns trigger
language plpgsql security definer set search_path = public as $$
declare paid_out boolean;
begin
  begin
    if new.kind = 'market' then return null; end if;
    select coalesce(c.payout_sent, false) into paid_out from public.order_closeout c where c.order_id = new.id;
    paid_out := coalesce(paid_out, false);
    if new.payment_status = 'refunded' then
      if old.payment_status is distinct from 'refunded' then perform public.ledger_reverse(new, 'The order was refunded', auth.uid()); end if;
    elsif new.status = 'completed' and new.payment_status = 'paid' then
      perform public.ledger_book(new, auth.uid());
    elsif old.status = 'completed' and new.status <> 'completed' and not paid_out then
      perform public.ledger_reverse(new, 'The order was reopened before the payout', auth.uid());
    end if;
  exception when others then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      values (new.id, new.team_id, 'System', 'ledger', left('Ledger: could not write the entry (' || sqlerrm || '). Ask an admin to press "Sync" on this order', 500));
  end;
  return null;
end $$;
drop trigger if exists orders_ledger on public.orders;
create trigger orders_ledger after update on public.orders for each row
  when (old.status is distinct from new.status or old.payment_status is distinct from new.payment_status) execute function public.orders_ledger();

create or replace function public.closeout_ledger() returns trigger
language plpgsql security definer set search_path = public as $$
declare o public.orders; who uuid; amt numeric; noted text;
begin
  begin
    select * into o from public.orders where id = new.order_id;
    who := public.ledger_payee(o);
    if who is null then return null; end if;
    perform public.ledger_book(o, new.payout_by);      -- an older order: its earning is booked before the payout
    amt := coalesce(new.payout_amount, nullif(public.ledger_net(o.id, 'booster'), 0));
    noted := case when new.payout_amount is null then 'Payout recorded without an amount: booked as the earned amount' else coalesce(new.payout_method, 'Payout recorded') end;
    if amt is not null and amt > 0 then
      insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, note, by_user)
        values (o.id, 'payout', 'booster', who, -round(amt, 2), coalesce(new.payout_currency, 'USD'), left(noted, 500), new.payout_by);
    end if;
  exception when others then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      select new.order_id, o2.team_id, 'System', 'ledger', left('Ledger: could not write the payout entry (' || sqlerrm || '). Ask an admin to press "Sync" on this order', 500)
        from public.orders o2 where o2.id = new.order_id;
  end;
  return null;
end $$;
drop trigger if exists closeout_ledger on public.order_closeout;
create trigger closeout_ledger after update on public.order_closeout for each row
  when (new.payout_sent and not old.payout_sent) execute function public.closeout_ledger();

-- ═══ 4. reading ══════════════════════════════════════════════════════
create or replace function public.ledger_entry_json(e public.ledger_entries) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', e.id, 'at', e.created_at, 'kind', e.kind, 'amount', e.amount, 'currency', e.currency, 'note', e.note,
    'job', public.job_ref(e.order_id), 'reverses', e.reverses) $$;

create or replace function public.my_earnings(p_limit int default 100) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object(
    'balance', coalesce((select sum(amount) from public.ledger_entries where user_id = uid), 0),
    'earned', coalesce((select sum(amount) from public.ledger_entries where user_id = uid and kind in ('earning', 'reversal')), 0),
    'paid', coalesce(-(select sum(amount) from public.ledger_entries where user_id = uid and kind = 'payout'), 0),
    'entries', coalesce((select jsonb_agg(public.ledger_entry_json(x) order by x.created_at desc)
                           from (select * from public.ledger_entries where user_id = uid order by created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x), '[]'::jsonb));
end $$;

create or replace function public.ledger_admin(p_user uuid default null, p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.ledger_can_see() then raise exception 'You need the Payments or Payouts permission'; end if;
  return jsonb_build_object(
    'commission_percent', (select commission_percent from public.job_settings where id = 1),
    'house', coalesce((select sum(amount) from public.ledger_entries where account = 'house'), 0),
    'owed', coalesce((select sum(b) from (select sum(amount) b from public.ledger_entries where user_id is not null group by user_id having sum(amount) > 0) q), 0),
    'boosters', coalesce((select jsonb_agg(x order by (x->>'balance')::numeric desc) from (
        select jsonb_build_object('user_id', e.user_id,
          'name', coalesce((select bp.display_name from public.booster_profiles bp where bp.user_id = e.user_id),
                           (select m.display_name from public.team_members m where m.user_id = e.user_id limit 1), 'Booster'),
          'earned', sum(e.amount) filter (where e.kind in ('earning', 'reversal')),
          'paid', -coalesce(sum(e.amount) filter (where e.kind = 'payout'), 0),
          'balance', sum(e.amount)) x
        from public.ledger_entries e where e.user_id is not null group by e.user_id) q), '[]'::jsonb),
    'entries', coalesce((select jsonb_agg(public.ledger_entry_json(x) || jsonb_build_object('account', x.account, 'user_id', x.user_id, 'order_code', (select o.code from public.orders o where o.id = x.order_id)) order by x.created_at desc)
                           from (select * from public.ledger_entries where p_user is null or user_id = p_user order by created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 1000)) x), '[]'::jsonb));
end $$;

-- ═══ 5. settings and owner tools ═════════════════════════════════════
create or replace function public.commission_save(p_percent numeric) returns numeric
language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_percent is null or p_percent < 0 or p_percent > 100 then raise exception 'The commission must be between 0 and 100 percent'; end if;
  select to_jsonb(s) into before from public.job_settings s where id = 1;
  update public.job_settings set commission_percent = round(p_percent, 2), updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('commission', 'job_settings', '1', before, (select to_jsonb(s) from public.job_settings s where id = 1));
  return (select commission_percent from public.job_settings where id = 1);
end $$;

create or replace function public.ledger_sync_order(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; booked boolean;
begin
  if not public.ledger_can_see() then raise exception 'You need the Payments or Payouts permission'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  booked := public.ledger_book(o, auth.uid());
  return jsonb_build_object('booked', booked, 'booster_net', public.ledger_net(o.id, 'booster'), 'house_net', public.ledger_net(o.id, 'house'));
end $$;

-- books the earning of every completed, paid order that has none (orders from before 32). Writes ledger rows only: no money
-- moves, no notification, no order changes. Safe to press twice. Owner / full admin only.
create or replace function public.ledger_backfill() returns integer
language plpgsql security definer set search_path = public as $$
declare o public.orders; n int := 0;
begin
  if not public.is_platform_admin() then raise exception 'Only a full admin can book older orders'; end if;
  for o in select * from public.orders x where x.kind <> 'market' and x.status = 'completed' and x.payment_status = 'paid'
              and not exists (select 1 from public.ledger_entries e where e.order_id = x.id) order by x.created_at loop
    if public.ledger_book(o, auth.uid()) then n := n + 1; end if;
  end loop;
  perform public.audit('ledger.backfill', 'ledger_entries', 'all', null, jsonb_build_object('orders', n));
  return n;
end $$;

-- ═══ 6. grants ═══════════════════════════════════════════════════════
revoke all on function public.ledger_percent(public.orders), public.ledger_payee(public.orders), public.ledger_net(uuid, text),
  public.ledger_book(public.orders, uuid), public.ledger_reverse(public.orders, text, uuid), public.ledger_entry_json(public.ledger_entries),
  public.ledger_append_only(), public.orders_ledger(), public.closeout_ledger() from public, anon, authenticated;
revoke all on function public.my_earnings(int), public.ledger_admin(uuid, int), public.commission_save(numeric),
  public.ledger_sync_order(uuid), public.ledger_backfill(), public.ledger_can_see() from public, anon;
grant execute on function public.my_earnings(int), public.ledger_admin(uuid, int), public.commission_save(numeric),
  public.ledger_sync_order(uuid), public.ledger_backfill(), public.ledger_can_see() to authenticated;
-- job_earnings (27) keeps its old grants

select 'ledger ready' as result;

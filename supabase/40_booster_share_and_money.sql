-- 40_booster_share_and_money.sql: booster share 60%, 4-day protection, PayPal partial refunds, bulk "Confirm for buyer".
-- Needs 39. Safe to run twice. Additive: nothing is dropped except this file's own triggers (so it can run again).
--
-- 1. SHARE: when a boosting order is PAID FOR THE FIRST TIME after this file, orders.house_percent is set to
--    100 - the booster share (default 60, so the platform keeps 40; provider fees come out of the platform's part).
--    The hub (calc_shares), the ledger (32) and "you receive" (job_earnings) already read house_percent first, so there
--    is still one system. A booster's own share (booster_shares) applies when the job is given to them. Orders paid
--    before this file are never touched. Imports and marketplace orders are not touched.
-- 2. PROTECTION: 4 days (was 3). Set ONCE; a later change in the admin is kept when the file is run again.
--    The 14-day problem-report window and the marketplace are unchanged.
-- 3. PAYPAL PARTIAL REFUNDS: new payment_refund() for the payments function. A part refunded stays "paid".
-- 4. BULK CONFIRM: confirm_waiting() lists, admin_confirm_for_buyer_bulk() confirms, with one Discord message.
--
-- RE-CREATES (nothing is removed): job_earnings (a booster's own share on the job board), discord_post (can be quiet
-- during a bulk confirmation).
do $$ begin
  if to_regprocedure('public.admin_confirm_for_buyer(uuid, text)') is null then raise exception 'Run 39_refund_disputes_admin_confirm.sql first'; end if;
end $$;

-- ═══ 1. data ══════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.job_settings add column if not exists booster_share_percent numeric not null default 60 check (booster_share_percent between 0 and 100);
alter table public.job_settings add column if not exists money_rules_at timestamptz;   -- when this file first ran
alter table public.job_settings alter column protection_days set default 4;
update public.job_settings set protection_days = 4, money_rules_at = now() where id = 1 and money_rules_at is null;

alter table public.orders add column if not exists share_base numeric;       -- the default share when the order was paid
alter table public.orders add column if not exists share_percent numeric;    -- the share applied (base, or the booster's own)

create table if not exists public.booster_shares (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  percent    numeric not null check (percent between 0 and 100),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.booster_shares enable row level security;   -- no policies: read and written through the functions below
revoke all on public.booster_shares from anon, authenticated;

-- ═══ 2. the share ═════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.booster_share_of(p_user uuid, p_base numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select percent from public.booster_shares where user_id = p_user), p_base) $$;

create or replace function public.orders_booster_share() returns trigger
language plpgsql security definer set search_path = public as $$
declare auto boolean;
begin
  if new.kind = 'market' or coalesce(current_setting('app.import', true), '') = '1' then return new; end if;
  -- paid for the first time (an order paid before this file has paid_at, so it keeps what it had)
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
       and old.status <> 'completed' and new.split_locked_at is null then
      new.share_percent := public.booster_share_of(new.assigned_to, new.share_base);
      new.house_percent := 100 - new.share_percent;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists orders_zzzzzz_booster_share on public.orders;   -- runs after the guards
create trigger orders_zzzzzz_booster_share before insert or update on public.orders for each row execute function public.orders_booster_share();

-- 32's job_earnings, plus: on a job nobody has yet, a booster with their own share sees their own amount
create or replace function public.job_earnings(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select round(o.total * case
    when o.share_percent is not null and o.assigned_to is null and o.house_percent = 100 - o.share_percent and auth.uid() is not null
      then public.booster_share_of(auth.uid(), o.share_base) / 100
    else 1 - public.ledger_percent(o) / 100 end, 2) $$;

create or replace function public.booster_shares_admin() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('settings') or public.has_perm('payouts') or public.has_perm('teams')) then
    raise exception 'You need the Settings, Payouts or Teams permission'; end if;
  return jsonb_build_object(
    'default_percent', (select booster_share_percent from public.job_settings where id = 1),
    'can_edit_default', public.has_perm('settings'),
    'can_edit_boosters', public.has_perm('payouts') or public.has_perm('teams'),
    'boosters', coalesce((select jsonb_agg(jsonb_build_object('user_id', q.user_id, 'name', q.display_name, 'percent', s.percent) order by q.display_name)
        from (select distinct on (m.user_id) m.user_id, m.display_name from public.team_members m where m.role = 'booster' order by m.user_id) q
        left join public.booster_shares s on s.user_id = q.user_id), '[]'::jsonb));
end $$;

create or replace function public.booster_share_default_save(p_percent numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before numeric;
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_percent is null or p_percent < 0 or p_percent > 100 then raise exception 'The booster share must be between 0 and 100 percent'; end if;
  select booster_share_percent into before from public.job_settings where id = 1;
  update public.job_settings set booster_share_percent = round(p_percent, 2), updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('money.booster_share', 'job_settings', '1', jsonb_build_object('percent', before), jsonb_build_object('percent', round(p_percent, 2)));
  return public.booster_shares_admin();
end $$;

create or replace function public.booster_share_set(p_user uuid, p_percent numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before numeric;
begin
  if not (public.has_perm('payouts') or public.has_perm('teams')) then raise exception 'You need the Payouts or Teams permission'; end if;
  if p_percent is not null and (p_percent < 0 or p_percent > 100) then raise exception 'The booster share must be between 0 and 100 percent'; end if;
  if not exists (select 1 from public.team_members where user_id = p_user) then raise exception 'That person is not a booster'; end if;
  select percent into before from public.booster_shares where user_id = p_user;
  if p_percent is null then delete from public.booster_shares where user_id = p_user;
  else insert into public.booster_shares(user_id, percent, updated_by) values (p_user, round(p_percent, 2), auth.uid())
         on conflict (user_id) do update set percent = excluded.percent, updated_at = now(), updated_by = auth.uid();
  end if;
  perform public.audit('money.booster_share', 'booster_shares', p_user::text, jsonb_build_object('percent', before), jsonb_build_object('percent', p_percent));
  return public.booster_shares_admin();
end $$;

-- ═══ 3. PayPal partial refunds ════════════════════════════════════════════════════════════════════════════════════
-- p_amount: this refund. p_total: everything refunded on the capture so far (PayPal's number, may be null).
create or replace function public.payment_refund(p_payment uuid, p_ref text, p_capture text, p_refund_id text, p_amount numeric, p_total numeric, p_currency text, p_detail jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.payments; o public.orders; r public.refunds; amt numeric := round(p_amount, 2); paid numeric; total numeric;
begin
  if p_payment is not null then select * into p from public.payments where id = p_payment and provider = 'paypal' for update; end if;
  if p.id is null and p_ref is not null then select * into p from public.payments where provider = 'paypal' and provider_ref = p_ref for update; end if;
  if p.id is null and p_capture is not null then select * into p from public.payments where provider = 'paypal' and provider_txn = p_capture for update; end if;
  if p.id is null then
    return public.payment_record('paypal', p_payment, p_ref, 'refunded', p_capture, null, null, p_detail);   -- logs "unknown payment"
  end if;
  if p_refund_id is not null and exists (select 1 from public.payment_events e where e.payment_id = p.id and e.detail->>'refund_id' = p_refund_id) then
    return jsonb_build_object('ok', true, 'ignored', true);          -- PayPal sends the same notice more than once
  end if;
  paid := coalesce(p.paid_amount, p.amount);
  total := greatest(coalesce(p_total, 0),
    coalesce(amt, 0) + coalesce((select sum((e.detail->>'refunded')::numeric) from public.payment_events e where e.payment_id = p.id and e.kind = 'partial_refund'), 0));
  -- no amount, another currency we can't compare, or everything is back: a full refund, as before
  if amt is null or amt <= 0 or upper(coalesce(p_currency, p.currency)) <> p.currency or total >= paid - 0.005 then
    return public.payment_record('paypal', p.id, p.provider_ref, 'refunded', p_capture, null, null,
                                 coalesce(p_detail, '{}') || jsonb_build_object('refund_id', p_refund_id));
  end if;
  insert into public.payment_events(payment_id, provider, kind, detail)
    values (p.id, 'paypal', 'partial_refund', coalesce(p_detail, '{}') || jsonb_build_object('refund_id', p_refund_id, 'refunded', amt, 'total', total));
  select * into o from public.orders where id = p.order_id for update;
  if o.payment_status <> 'paid' then return jsonb_build_object('ok', true, 'ignored', true); end if;
  -- an admin already recorded this money by hand (39): only tie PayPal's number to it, don't count it twice
  update public.refunds set provider_ref = left(coalesce(p_refund_id, 'PayPal'), 200)
   where order_id = o.id and status = 'done' and partial and provider_ref is null and amount = amt;
  if found then return jsonb_build_object('ok', true, 'status', 'already_recorded', 'order', o.code); end if;
  -- one refund row per order (39): finish the waiting partial one, else add it, else add to the recorded partial one.
  -- A waiting FULL request stays as it is.
  select * into r from public.refunds where order_id = o.id and status = 'pending' for update;
  if r.id is not null and r.partial then
    update public.refunds set status = 'done', amount = amt, done_at = now(), provider_ref = left(p_refund_id, 200), note = 'Refunded in PayPal', error = null where id = r.id;
  elsif r.id is null and not exists (select 1 from public.refunds x where x.order_id = o.id and x.status = 'done') then
    insert into public.refunds(order_id, payment_id, amount, currency, reason, method, status, done_at, provider_ref, partial)
      values (o.id, p.id, amt, p.currency, 'Part refunded in PayPal', 'paypal', 'done', now(), left(p_refund_id, 200), true);
  elsif r.id is null then
    update public.refunds set amount = amount + amt, note = left(coalesce(note || ' · ', '') || 'another $' || amt || ' in PayPal', 500)
     where order_id = o.id and status = 'done' and partial;
  end if;
  insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, note)
    values (o.id, 'refund', 'house', null, -amt, p.currency, 'Partial refund to the customer (PayPal)');
  update public.disputes set ledger_done = true where order_id = o.id and status = 'resolved' and resolution = 'partial_refund' and not ledger_done;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, 'Payments', 'refund', 'Partial refund of $' || amt || ' sent from PayPal. The order stays paid');
  perform public.notify(o.client_id, 'refund_done', 'Part of your money was sent back', 'Order ' || o.code || ': $' || amt || ' was refunded.', '/track/?code=' || o.code, o.id);
  return jsonb_build_object('ok', true, 'status', 'partial_refund', 'order', o.code);
end $$;
revoke all on function public.payment_refund(uuid, text, text, text, numeric, numeric, text, jsonb) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.payment_refund(uuid, text, text, text, numeric, numeric, text, jsonb) to service_role;
  end if;
end $$;

-- A later FULL refund gives everything back, including what a partial one already did: cancel the partial ledger lines,
-- or the shop would lose that amount twice.
create or replace function public.orders_refund_partial_undo() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'market' then
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, reverses, note)
      select e.order_id, 'reversal', e.account, e.user_id, -e.amount, e.currency, e.id, 'Replaced by the full refund'
        from public.ledger_entries e
       where e.order_id = new.id and e.kind = 'refund' and not exists (select 1 from public.ledger_entries x where x.reverses = e.id);
  end if;
  return null;
end $$;
drop trigger if exists orders_refund_partial_undo on public.orders;
create trigger orders_refund_partial_undo after update on public.orders for each row
  when (old.payment_status is distinct from new.payment_status and new.payment_status = 'refunded') execute function public.orders_refund_partial_undo();

-- ═══ 4. bulk "Confirm for buyer" ══════════════════════════════════════════════════════════════════════════════════
-- 07's discord_post, plus: quiet while a bulk confirmation runs (one summary is sent instead)
create or replace function public.discord_post(p_team uuid, p_payload jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare w text;
begin
  if coalesce(current_setting('app.import', true), '') = '1' or coalesce(current_setting('app.discord_quiet', true), '') = '1' then return; end if;
  if public.bot_enabled() and coalesce(current_setting('app.discord_force', true), '') <> '1' then return; end if;
  select discord_webhook into w from public.team_secrets where team_id = p_team;
  if coalesce(w,'') = '' then return; end if;
  begin
    perform net.http_post(url := w, body := p_payload, headers := '{"Content-Type":"application/json"}'::jsonb);
  exception when others then
    raise warning 'discord_post failed: %', sqlerrm;
  end;
end $$;

-- orders that are checked, not confirmed, not paid out, with no open problem report
create or replace function public.confirm_waiting() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'code', o.code, 'completed_at', o.completed_at, 'total', o.total,
             'due', public.order_confirm_due(o)) order by o.completed_at)
      from public.orders o
     where public.order_confirm_due(o) is not null and not public.order_has_open_dispute(o.id) and public.order_stage_of(o) = 'awaiting_customer'
       and not exists (select 1 from public.order_shares s where s.order_id = o.id and s.batch_id is not null)), '[]'::jsonb);
end $$;

create or replace function public.admin_confirm_for_buyer_bulk(p_orders uuid[], p_reason text) returns integer
language plpgsql security definer set search_path = public as $$
declare i uuid; n int := 0; why text; t record;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to confirm for the buyer'; end if;
  why := public.admin_reason(p_reason, 'why you confirm for the buyer');
  if coalesce(cardinality(p_orders), 0) = 0 then raise exception 'Tick at least one order'; end if;
  if cardinality(p_orders) > 200 then raise exception 'At most 200 orders at a time'; end if;
  perform set_config('app.discord_skip', '1', true);
  perform set_config('app.discord_quiet', '1', true);
  foreach i in array (select array_agg(distinct x) from unnest(p_orders) x) loop
    perform public.admin_confirm_for_buyer(i, why);   -- same checks and history line as one by one; any refusal undoes all
    n := n + 1;
  end loop;
  perform set_config('app.discord_quiet', '', true);
  perform set_config('app.discord_skip', '', true);
  perform set_config('app.discord_force', '1', true);   -- the summary goes through the webhook even when the bot is on
  for t in select o.team_id, count(*) as c, string_agg(o.code, ', ' order by o.code) as codes from public.orders o where o.id = any(p_orders) group by o.team_id loop
    perform public.discord_post(t.team_id, jsonb_build_object('allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
      'content', left('🎉 ' || t.c || ' order(s) confirmed for their buyers by an admin: ' || t.codes, 1900)));
  end loop;
  perform set_config('app.discord_force', '', true);
  return n;
end $$;

-- ═══ 5. who may call what ═════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.booster_share_of(uuid, numeric), public.orders_booster_share(), public.orders_refund_partial_undo() from public, anon, authenticated;
revoke all on function public.booster_shares_admin(), public.booster_share_default_save(numeric), public.booster_share_set(uuid, numeric),
  public.confirm_waiting(), public.admin_confirm_for_buyer_bulk(uuid[], text) from public, anon;
grant execute on function public.booster_shares_admin(), public.booster_share_default_save(numeric), public.booster_share_set(uuid, numeric),
  public.confirm_waiting(), public.admin_confirm_for_buyer_bulk(uuid[], text) to authenticated;

select 'money rules ready: booster share ' || s.booster_share_percent || '%, protection ' || s.protection_days || ' days' as result
  from public.job_settings s where s.id = 1;

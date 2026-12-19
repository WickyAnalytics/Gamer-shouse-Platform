-- 33_refunds.sql: refunds (Phase 8 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, T-16). Needs 16 (disputes), 17 (payments), 25, 29,
-- 31 (notify) and 32 (ledger). Additive and safe to run twice: ONE new table, new functions and one new trigger. FULL refunds
-- only in this phase (a partial refund is still handled by hand, as before). Re-creates ONE existing function,
-- order_payout_problem (29), and the only change is one extra reason to refuse a payout (see below).
--
-- THE FLOW
--   1. An admin with the Payments permission asks for a refund of a paid order: refund_request (a reason is required;
--      optionally the dispute it settles). It is "pending". Nothing is sent and no money moves yet.
--   2. PayPal payments: the site calls the payments Edge Function (action "refund"), which asks PayPal to refund the capture
--      and then tells the database (refund_finish). Crypto and hand-paid orders have no refund API: the admin sends the money
--      back themselves and presses "Mark refunded" (refund_complete) with a reference.
--   3. When a refund is done: the payment and the order become "refunded" (the same state a provider refund event already
--      sets), the ledger reverses the booster's earning (32), the buyer gets a bell message, and a dispute it settles gets
--      its ledger_done flag. A refund the admin makes directly in the PayPal dashboard also finishes a pending request.
--   4. A failed PayPal refund is kept as "failed" with PayPal's reason; the admin can ask again.
--
-- WHAT CHANGES FOR PAYOUTS: while a refund is pending for an order, record_payout is refused ("A refund is waiting...").
-- That is the only new payout rule. A refund requested AFTER the booster was paid is allowed: the ledger then shows the
-- booster owing the money back (nothing claws it back automatically).
--   refunds                      one row per request: pending / done / failed / cancelled (one pending and one done per order)
--   refund_request / refund_request_by_code / refund_cancel / refund_complete    Payments permission
--   refund_prepare(id)           Payments permission: what the Edge Function needs to ask PayPal (checked as the caller)
--   refund_finish / refund_failed    service role only (the Edge Function)
--   refunds_admin(status)        Payments permission: the list for the Refunds tab
do $$ begin
  if to_regprocedure('public.payment_record(text, uuid, text, text, text, numeric, text, jsonb)') is null then raise exception 'Run 17_payments.sql first'; end if;
  if to_regprocedure('public.notify(uuid, text, text, text, text, uuid)') is null then raise exception 'Run 31_notifications.sql first'; end if;
  if to_regclass('public.ledger_entries') is null then raise exception 'Run 32_ledger.sql first'; end if;
end $$;

-- ═══ 1. table ═══════════════════════════════════════════════════
create table if not exists public.refunds (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references public.orders(id) on delete restrict,
  payment_id   uuid references public.payments(id) on delete restrict,
  dispute_id   uuid references public.disputes(id) on delete set null,
  amount       numeric(12, 2) not null check (amount > 0),
  currency     text not null default 'USD',
  reason       text not null check (char_length(reason) between 5 and 500),
  method       text not null check (method in ('paypal', 'manual')),
  status       text not null default 'pending' check (status in ('pending', 'done', 'failed', 'cancelled')),
  requested_by uuid,
  requested_at timestamptz not null default now(),
  decided_by   uuid,
  done_at      timestamptz,
  provider_ref text check (provider_ref is null or char_length(provider_ref) <= 200),
  note         text check (note is null or char_length(note) <= 500),
  error        text check (error is null or char_length(error) <= 500)
);
create unique index if not exists refunds_one_pending on public.refunds(order_id) where status = 'pending';
create unique index if not exists refunds_one_done on public.refunds(order_id) where status = 'done';
create index if not exists refunds_status on public.refunds(status, requested_at desc);
alter table public.refunds enable row level security;
drop policy if exists "refunds staff read" on public.refunds;
create policy "refunds staff read" on public.refunds for select to authenticated using (public.has_perm('payments'));
revoke all on public.refunds from anon, authenticated;
grant select on public.refunds to authenticated;   -- the policy limits it to the Payments permission; writes go through the functions

-- ═══ 2. the one extra payout rule ═══════════════════════════════════════
-- 29's order_payout_problem, plus ONE new first reason: a pending refund. Everything else is unchanged.
create or replace function public.order_payout_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
declare due timestamptz;
begin
  if o.kind = 'market' then return null; end if;
  if exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'pending') then      -- 33
    return 'A refund is waiting for this order. Finish or cancel the refund before paying the booster';
  end if;
  if public.order_has_open_dispute(o.id) then
    return 'The client reported a problem with this order (open dispute). Resolve it before paying the booster';
  end if;
  if o.status = 'completed' and o.client_confirmed_at is null then
    due := public.order_confirm_due(o);
    if due is null or due > now() then
      return 'Waiting for the client to confirm. If nobody reports a problem, the order confirms itself on '
             || to_char(due at time zone 'UTC', 'Mon DD, YYYY HH24:MI') || ' UTC. Pay the booster after that';
    end if;
  end if;
  return null;
end $$;

-- ═══ 3. finishing a refund (internal) ═════════════════════════════════════
create or replace function public.refund_finish_core(p_id uuid, p_ref text, p_note text, p_by uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.refunds; o public.orders; p public.payments;
begin
  select * into r from public.refunds where id = p_id for update;
  if not found then raise exception 'Refund not found'; end if;
  if r.status = 'done' then return jsonb_build_object('ok', true, 'status', 'done', 'already', true); end if;
  if r.status = 'cancelled' then raise exception 'This refund was cancelled'; end if;
  update public.refunds set status = 'done', done_at = now(), decided_by = coalesce(p_by, decided_by), error = null,
         provider_ref = coalesce(left(p_ref, 200), provider_ref), note = coalesce(left(p_note, 500), note) where id = r.id;
  select * into o from public.orders where id = r.order_id for update;
  -- the payments that paid this order become refunded, then the order (payment_record does the order, once no paid payment is left)
  for p in select * from public.payments where order_id = o.id and status = 'paid' loop
    perform public.payment_record(p.provider, p.id, p.provider_ref, 'refunded', p.provider_txn, null, null,
                                  jsonb_build_object('refund', r.id, 'by_hand', r.method = 'manual'));
  end loop;
  select * into o from public.orders where id = o.id for update;
  if o.payment_status <> 'refunded' then update public.orders set payment_status = 'refunded' where id = o.id; end if;   -- ledger reverses (32)
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, case when p_by is null then 'Payments' else public.chat_staff_name() end, 'refund',
            left('Refund of $' || r.amount || ' sent (' || case r.method when 'paypal' then 'PayPal' else 'by hand' end || ')'
                 || coalesce(' · ' || nullif(p_ref, ''), '') || coalesce(' · ' || nullif(p_note, ''), ''), 500));
  if r.dispute_id is not null then update public.disputes set ledger_done = true where id = r.dispute_id; end if;
  perform public.notify(o.client_id, 'refund_done', 'Your refund was sent', 'Order ' || o.code || ' was refunded ($' || r.amount || ').', '/track/?code=' || o.code, o.id);
  perform public.audit('money.refund', 'orders', o.code, jsonb_build_object('payment_status', 'paid'),
                       jsonb_build_object('payment_status', 'refunded', 'amount', r.amount, 'method', r.method, 'ref', p_ref), left(r.reason, 200));
  return jsonb_build_object('ok', true, 'status', 'done', 'order', o.code);
end $$;

-- ═══ 4. staff functions ══════════════════════════════════════════════
create or replace function public.refund_request(p_order uuid, p_reason text, p_dispute uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500); pay public.payments; amt numeric; m text; rid uuid;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission to refund an order'; end if;
  if r is null or char_length(r) < 5 then raise exception 'Write the reason for the refund (at least 5 characters)'; end if;
  o := public.admin_order_lock(p_order);                       -- refuses marketplace orders
  if o.payment_status = 'refunded' then raise exception 'This order is already refunded'; end if;
  if o.payment_status <> 'paid' then raise exception 'Only a paid order can be refunded'; end if;
  if exists (select 1 from public.refunds x where x.order_id = o.id and x.status = 'pending') then raise exception 'A refund is already waiting for this order'; end if;
  if p_dispute is not null and not exists (select 1 from public.disputes d where d.id = p_dispute and d.order_id = o.id) then raise exception 'That problem report belongs to another order'; end if;
  select * into pay from public.payments where order_id = o.id and status = 'paid' and provider = 'paypal' and provider_txn is not null order by paid_at desc nulls last limit 1;
  m := case when pay.id is not null then 'paypal' else 'manual' end;
  amt := coalesce(pay.paid_amount, (select pp.paid_amount from public.payments pp where pp.order_id = o.id and pp.status = 'paid' order by pp.paid_at desc nulls last limit 1), o.total);
  insert into public.refunds(order_id, payment_id, dispute_id, amount, reason, method, requested_by) values (o.id, pay.id, p_dispute, amt, r, m, auth.uid()) returning id into rid;
  perform public.admin_order_event(o, 'refund', 'Refund requested ($' || amt || ', ' || case m when 'paypal' then 'through PayPal' else 'by hand' end || ') · ' || r);
  return jsonb_build_object('id', rid, 'method', m, 'amount', amt);
end $$;

-- the Refunds tab asks by order code
create or replace function public.refund_request_by_code(p_code text, p_reason text, p_dispute uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare oid uuid;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission to refund an order'; end if;
  select id into oid from public.orders where code = upper(trim(coalesce(p_code, '')));
  if oid is null then raise exception 'No order with that code'; end if;
  return public.refund_request(oid, p_reason, p_dispute);
end $$;

create or replace function public.refund_cancel(p_refund uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r public.refunds; o public.orders;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  select * into r from public.refunds where id = p_refund for update;
  if not found then raise exception 'Refund not found'; end if;
  if r.status <> 'pending' then raise exception 'Only a waiting refund can be cancelled'; end if;
  update public.refunds set status = 'cancelled', decided_by = auth.uid() where id = r.id;
  select * into o from public.orders where id = r.order_id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, public.chat_staff_name(), 'refund', 'Refund request cancelled');
end $$;

-- "I sent the money back myself" (crypto, hand-paid orders, or a PayPal refund made in PayPal's own dashboard)
create or replace function public.refund_complete(p_refund uuid, p_ref text default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  if not exists (select 1 from public.refunds where id = p_refund and status in ('pending', 'failed')) then raise exception 'Only a waiting or failed refund can be marked as refunded'; end if;
  return public.refund_finish_core(p_refund, nullif(trim(coalesce(p_ref, '')), ''), nullif(trim(coalesce(p_note, '')), ''), auth.uid());
end $$;

-- what the Edge Function needs, answered to the SIGNED-IN admin (so the permission is checked as them)
create or replace function public.refund_prepare(p_refund uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.refunds; p public.payments; o public.orders;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  select * into r from public.refunds where id = p_refund for update;
  if not found then raise exception 'Refund not found'; end if;
  if r.status not in ('pending', 'failed') then raise exception 'This refund is already %', r.status; end if;
  if r.method <> 'paypal' or r.payment_id is null then raise exception 'This refund is sent by hand: press "Mark refunded" after you send the money'; end if;
  select * into p from public.payments where id = r.payment_id;
  select * into o from public.orders where id = r.order_id;
  if p.provider_txn is null then raise exception 'PayPal has no capture for this payment'; end if;
  update public.refunds set status = 'pending', error = null where id = r.id and status = 'failed';
  return jsonb_build_object('refund', r.id, 'payment', p.id, 'provider', p.provider, 'mode', p.mode, 'txn', p.provider_txn,
    'amount', to_char(r.amount, 'FM999999990.00'), 'currency', r.currency, 'code', o.code);
end $$;

create or replace function public.refund_finish(p_refund uuid, p_ref text, p_detail jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return public.refund_finish_core(p_refund, p_ref, null, null);
end $$;

create or replace function public.refund_failed(p_refund uuid, p_error text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  update public.refunds set status = 'failed', error = left(coalesce(p_error, 'PayPal did not refund'), 500) where id = p_refund and status = 'pending';
  select ord.* into o from public.refunds r join public.orders ord on ord.id = r.order_id where r.id = p_refund;
  if found then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      values (o.id, o.team_id, 'Payments', 'refund', left('Refund failed: ' || coalesce(p_error, 'PayPal did not refund'), 500));
  end if;
end $$;

create or replace function public.refunds_admin(p_status text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'order', o.code, 'client', o.customer_name, 'amount', r.amount, 'method', r.method,
        'status', r.status, 'reason', r.reason, 'error', r.error, 'ref', r.provider_ref, 'note', r.note, 'dispute', r.dispute_id is not null,
        'requested_at', r.requested_at, 'done_at', r.done_at, 'paid_out', coalesce(c.payout_sent, false)) order by r.requested_at desc)
      from (select * from public.refunds where p_status is null or p_status = 'all' or status = p_status order by requested_at desc limit 200) r
      join public.orders o on o.id = r.order_id left join public.order_closeout c on c.order_id = o.id), '[]'::jsonb);
end $$;

-- ═══ 5. a refund made in PayPal's own dashboard finishes the waiting request ═══════════════
create or replace function public.payments_refund_follow() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.refunds where order_id = new.order_id and status in ('pending', 'failed') and (payment_id is null or payment_id = new.id) order by requested_at limit 1 loop
    perform public.refund_finish_core(r.id, new.provider_txn, 'The provider reported the refund', null);
  end loop;
  return null;
end $$;
drop trigger if exists payments_refund_follow on public.payments;
create trigger payments_refund_follow after update of status on public.payments for each row
  when (new.status = 'refunded' and old.status is distinct from 'refunded') execute function public.payments_refund_follow();

-- ═══ 6. grants ═══════════════════════════════════════════════════════
revoke all on function public.refund_finish_core(uuid, text, text, uuid), public.payments_refund_follow() from public, anon, authenticated;
revoke all on function public.refund_request(uuid, text, uuid), public.refund_request_by_code(text, text, uuid), public.refund_cancel(uuid), public.refund_complete(uuid, text, text),
  public.refund_prepare(uuid), public.refunds_admin(text), public.refund_finish(uuid, text, jsonb), public.refund_failed(uuid, text) from public, anon;
grant execute on function public.refund_request(uuid, text, uuid), public.refund_request_by_code(text, text, uuid), public.refund_cancel(uuid), public.refund_complete(uuid, text, text),
  public.refund_prepare(uuid), public.refunds_admin(text) to authenticated;
revoke execute on function public.refund_finish(uuid, text, jsonb), public.refund_failed(uuid, text) from authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.refund_finish(uuid, text, jsonb), public.refund_failed(uuid, text) to service_role;
  end if;
end $$;

select 'refunds ready' as result;

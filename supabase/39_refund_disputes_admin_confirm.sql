-- 39_refund_disputes_admin_confirm.sql: refund fixes, one payout rule, confirm-for-buyer.
-- Needs 06, 16, 25, 26, 27, 29, 32, 33 and 34. Safe to run twice. It contains 37's Discord Start rule, so 37 is not needed.
--
-- 1. MONEY BUG: resolving a problem report as "full refund" marked the order refunded although no money moved, and the
--    Refunds tab then refused the refund. Now a refund decision opens a WAITING refund. Full refund: the order becomes
--    "refunded" only when the money is recorded as sent. Partial refund (owner's choice): by hand, the admin records the
--    amount and a note, the order stays "paid", the booster's earning does not change, the shop's share of the ledger
--    drops by that amount (ledger kind 'refund'). One recorded refund per order. Marketplace orders are unchanged.
-- 2. ONE PAYOUT RULE (order_payout_rule) for "Pay booster" and the Team hub (finalize and batch): the order is completed
--    AND confirmed (buyer, admin, or the protection period ended), no open problem report, no full refund done, no refund
--    waiting or decided-but-not-recorded, and not already paid through the other door. The hub used to check none of this.
--    Orders completed or imported before this need "Confirm for buyer" once before the hub pays them.
-- 3. A refund in the way also stops the automatic confirmation; a full refund takes the order off the job board, expires
--    its applications and blocks starting it (Discord says why). Running this file also expires applications already
--    sitting on such orders.
-- 4. admin_confirm_for_buyer: an admin (Orders permission) confirms a finished order for the buyer, with a reason.
--
-- ADDS: column refunds.partial, ledger kind 'refund', refund_complete_partial, admin_confirm_for_buyer, order_full_refund,
-- order_refund_hold, order_payout_rule, order_hub_problem and two triggers.
-- RE-CREATES (nothing is removed): resolve_dispute, disputes_admin, refund_request, refund_complete, refund_finish_core,
-- payments_refund_follow, refunds_admin, order_payout_problem, order_tick, order_staff_actions, order_views, orders_audit,
-- job_is_open, lock_split, make_payout_batch, team_balances, team_ledger, discord_order_action.
-- The ledger's list of allowed kinds is widened (the check constraint is replaced by a longer one; no row changes).
-- Do NOT run 06, 27, 29, 33, 34, 35 or 37 after this file: they would put old functions back. If you do, run 39 again.
do $$ begin
  if to_regclass('public.refunds') is null then raise exception 'Run 33_refunds.sql first'; end if;
  if to_regprocedure('public.assert_stage(uuid, text[])') is null then raise exception 'Run 26_order_stage.sql first'; end if;
  if to_regprocedure('public.admin_reason(text, text)') is null then raise exception 'Run 25_admin_order_rpcs.sql first'; end if;
  if to_regprocedure('public.job_is_open(public.orders)') is null then raise exception 'Run 27_job_board.sql first'; end if;
  if to_regprocedure('public.order_mine(uuid)') is null then raise exception 'Run 34_privacy.sql first'; end if;
end $$;

-- ═══ 1. data ══════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.refunds add column if not exists partial boolean not null default false;
alter table public.ledger_entries drop constraint if exists ledger_entries_kind_check;
alter table public.ledger_entries add constraint ledger_entries_kind_check check (kind in ('earning', 'commission', 'payout', 'reversal', 'refund'));

-- ═══ 1b. what a refund blocks ═════════════════════════════════════════════════════════════════════════════════════
-- A FULL refund: the money is back (payment or a done refund row), a request is waiting, or a problem report decided it
-- and it is not recorded yet. The refund rows count too because a later "paid" button can flip payment_status back.
create or replace function public.order_full_refund(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select o.payment_status = 'refunded'
      or exists (select 1 from public.refunds r where r.order_id = o.id and r.status in ('pending', 'done') and not r.partial)
      or (o.kind <> 'market'
          and exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'resolved' and d.resolution = 'full_refund' and not d.ledger_done)
          and not exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done')) $$;

-- Why no booster may be paid for this order because of a refund (NULL = no refund in the way). Used by both payout doors.
create or replace function public.order_refund_hold(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if o.payment_status = 'refunded'
     or exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done' and not r.partial) then
    return 'This order was refunded, so there is no booster payment for it';
  end if;
  if exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'pending') then
    return 'A refund is waiting for this order. Finish or cancel the refund before paying the booster';
  end if;
  if o.kind <> 'market'
     and exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'resolved' and d.resolution in ('full_refund', 'partial_refund') and not d.ledger_done)
     and not exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done') then
    return 'A refund was decided for this order and is not recorded as sent yet. Finish it in the Refunds tab before paying the booster';
  end if;
  return null;
end $$;
revoke all on function public.order_full_refund(public.orders), public.order_refund_hold(public.orders) from public, anon, authenticated;

-- ═══ 2. asking for a refund ═══════════════════════════════════════════════════════════════════════════════════════
-- 33's refund_request, plus (marked "39:"): a report decided "partial refund" opens a partial refund for the decided
-- amount; and an order that the old bug marked "refunded" can still have its refund recorded.
create or replace function public.refund_request(p_order uuid, p_reason text, p_dispute uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500); pay public.payments; amt numeric; m text; rid uuid;
        dis public.disputes; part boolean := false; owed uuid;
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission to refund an order'; end if;
  if r is null or char_length(r) < 5 then raise exception 'Write the reason for the refund (at least 5 characters)'; end if;
  o := public.admin_order_lock(p_order);                       -- refuses marketplace orders
  if p_dispute is not null and not exists (select 1 from public.disputes d where d.id = p_dispute and d.order_id = o.id) then raise exception 'That problem report belongs to another order'; end if;
  -- 39: the report that decided a refund nobody has recorded yet
  select d.id into owed from public.disputes d where d.order_id = o.id and d.status = 'resolved' and d.resolution in ('full_refund', 'partial_refund')
     and not d.ledger_done and (p_dispute is null or d.id = p_dispute) order by d.resolved_at desc limit 1;
  if o.payment_status = 'refunded' then
    -- 39: only to record the money of a decision that the old code marked refunded without a refund
    if owed is null or exists (select 1 from public.refunds x where x.order_id = o.id and x.status = 'done') then raise exception 'This order is already refunded'; end if;
    p_dispute := owed;
  elsif o.payment_status <> 'paid' then raise exception 'Only a paid order can be refunded';
  else p_dispute := coalesce(p_dispute, owed);   -- asked by code: follow the decision (a partial one stays partial)
  end if;
  if exists (select 1 from public.refunds x where x.order_id = o.id and x.status = 'pending') then raise exception 'A refund is already waiting for this order'; end if;
  if exists (select 1 from public.refunds x where x.order_id = o.id and x.status = 'done') then raise exception 'A refund was already recorded for this order. Send any extra money by hand'; end if;
  if p_dispute is not null then
    select * into dis from public.disputes where id = p_dispute;
    part := dis.status = 'resolved' and dis.resolution = 'partial_refund' and o.payment_status = 'paid';
  end if;
  select * into pay from public.payments where order_id = o.id and status = 'paid' and provider = 'paypal' and provider_txn is not null order by paid_at desc nulls last limit 1;
  m := case when pay.id is not null and not part then 'paypal' else 'manual' end;       -- 39: partial refunds are always by hand
  amt := case when part then dis.amount
              else coalesce(pay.paid_amount, (select pp.paid_amount from public.payments pp where pp.order_id = o.id and pp.status = 'paid' order by pp.paid_at desc nulls last limit 1), o.total) end;
  insert into public.refunds(order_id, payment_id, dispute_id, amount, reason, method, requested_by, partial)
  values (o.id, case when m = 'paypal' then pay.id end, p_dispute, amt, r, m, auth.uid(), part) returning id into rid;
  perform public.admin_order_event(o, 'refund', case when part then 'Partial refund' else 'Refund' end || ' requested ($' || amt || ', ' || case m when 'paypal' then 'through PayPal' else 'by hand' end || ') · ' || r);
  return jsonb_build_object('id', rid, 'method', m, 'amount', amt, 'partial', part);
end $$;

-- ═══ 3. recording refunds ═════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.refund_complete(p_refund uuid, p_ref text default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  if not exists (select 1 from public.refunds where id = p_refund and status in ('pending', 'failed')) then raise exception 'Only a waiting or failed refund can be marked as refunded'; end if;
  if exists (select 1 from public.refunds where id = p_refund and partial) then raise exception 'This is a partial refund: write the amount you sent'; end if;   -- 39
  return public.refund_finish_core(p_refund, nullif(trim(coalesce(p_ref, '')), ''), nullif(trim(coalesce(p_note, '')), ''), auth.uid());
end $$;

-- "I sent part of the money back": the order stays paid, the booster's earning stays, the shop absorbs the amount.
create or replace function public.refund_complete_partial(p_refund uuid, p_amount numeric, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.refunds; o public.orders; amt numeric := round(p_amount, 2); paid numeric;
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 500);
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  select * into r from public.refunds where id = p_refund for update;
  if not found then raise exception 'Refund not found'; end if;
  if not r.partial then raise exception 'This is a full refund: use "Mark refunded" without an amount'; end if;
  if r.status not in ('pending', 'failed') then raise exception 'Only a waiting or failed refund can be marked as refunded'; end if;
  if n is null or char_length(n) < 3 then raise exception 'Write how you sent the money (at least 3 letters)'; end if;
  select * into o from public.orders where id = r.order_id for update;
  if o.payment_status <> 'paid' then raise exception 'This order is not "paid" any more. Cancel this partial refund instead'; end if;
  paid := coalesce((select p.paid_amount from public.payments p where p.order_id = o.id and p.status = 'paid' order by p.paid_at desc nulls last limit 1), o.total);
  if amt is null or amt <= 0 or amt >= paid then raise exception 'A partial refund is more than 0 and less than what was paid ($%)', paid; end if;
  update public.refunds set status = 'done', amount = amt, done_at = now(), decided_by = auth.uid(), note = n, error = null where id = r.id;
  insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, note, by_user)
  values (o.id, 'refund', 'house', null, -amt, r.currency, 'Partial refund to the customer', auth.uid());
  if r.dispute_id is not null then update public.disputes set ledger_done = true where id = r.dispute_id; end if;
  perform public.admin_order_event(o, 'refund', left('Partial refund of $' || amt || ' sent by hand · ' || n, 500));
  perform public.notify(o.client_id, 'refund_done', 'Part of your money was sent back', 'Order ' || o.code || ': $' || amt || ' was refunded.', '/track/?code=' || o.code, o.id);
  perform public.audit('money.partial_refund', 'orders', o.code, null, jsonb_build_object('amount', amt), left(n, 200));
  return jsonb_build_object('ok', true, 'status', 'done', 'order', o.code, 'amount', amt);
end $$;
revoke all on function public.refund_complete_partial(uuid, numeric, text) from public, anon;
grant execute on function public.refund_complete_partial(uuid, numeric, text) to authenticated;

-- 33's refund_finish_core, plus: it refuses a partial refund (that one is recorded by refund_complete_partial)
create or replace function public.refund_finish_core(p_id uuid, p_ref text, p_note text, p_by uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.refunds; o public.orders; p public.payments;
begin
  select * into r from public.refunds where id = p_id for update;
  if not found then raise exception 'Refund not found'; end if;
  if r.status = 'done' then return jsonb_build_object('ok', true, 'status', 'done', 'already', true); end if;
  if r.status = 'cancelled' then raise exception 'This refund was cancelled'; end if;
  if r.partial then raise exception 'A partial refund is recorded with its amount: press "Mark refunded" in the Refunds tab'; end if;   -- 39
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

-- 33's payments_refund_follow, plus: a provider's refund report never finishes a partial request by itself
create or replace function public.payments_refund_follow() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.refunds where order_id = new.order_id and status in ('pending', 'failed') and not partial and (payment_id is null or payment_id = new.id) order by requested_at limit 1 loop
    perform public.refund_finish_core(r.id, new.provider_txn, 'The provider reported the refund', null);
  end loop;
  return null;
end $$;

-- 33's refunds_admin, plus partial and the order total
create or replace function public.refunds_admin(p_status text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'order', o.code, 'client', o.customer_name, 'amount', r.amount, 'method', r.method, 'partial', r.partial, 'total', o.total,   -- 39
        
        'status', r.status, 'reason', r.reason, 'error', r.error, 'ref', r.provider_ref, 'note', r.note, 'dispute', r.dispute_id is not null,
        'requested_at', r.requested_at, 'done_at', r.done_at, 'paid_out', coalesce(c.payout_sent, false)) order by r.requested_at desc)
      from (select * from public.refunds where p_status is null or p_status = 'all' or status = p_status order by requested_at desc limit 200) r
      join public.orders o on o.id = r.order_id left join public.order_closeout c on c.order_id = o.id), '[]'::jsonb);
end $$;

-- ═══ 4. deciding a problem report ═════════════════════════════════════════════════════════════════════════════════
-- 16's resolve_dispute; the changes are marked "39:"
create or replace function public.resolve_dispute(p_id uuid, p_resolution text, p_amount numeric default null, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare d public.disputes; o public.orders; nm text := public.chat_staff_name(); msg text; refunding boolean; pend public.refunds;
begin
  select * into d from public.disputes where id = p_id for update;
  if not found then raise exception 'Dispute not found'; end if;
  if d.status <> 'open' then raise exception 'This dispute is already closed'; end if;
  select * into o from public.orders where id = d.order_id for update;
  if p_resolution in ('full_refund', 'partial_refund') and not public.has_perm('payments') then raise exception 'Refunds need the Payments permission'; end if;
  if p_resolution = 'redo' and not public.has_perm('orders') then raise exception 'A redo needs the Orders permission'; end if;
  if p_resolution = 'reject' and not (public.has_perm('orders') or public.has_perm('payments')) then raise exception 'You need the Orders or Payments permission'; end if;
  if p_resolution not in ('full_refund', 'partial_refund', 'redo', 'reject') then raise exception 'Pick a decision'; end if;
  if p_resolution = 'partial_refund' and (p_amount is null or p_amount <= 0 or p_amount >= coalesce(o.total, 0)) then raise exception 'A partial refund is more than 0 and less than the order total'; end if;
  -- 39: a refund decision moves no money and no longer marks the order refunded: it opens a waiting refund in the Refunds
  -- tab. Marketplace orders are not handled there, so they keep the old behaviour.
  refunding := p_resolution in ('full_refund', 'partial_refund') and o.kind <> 'market';
  if refunding then
    if o.payment_status = 'unpaid' then raise exception 'Nothing was paid for this order, so there is nothing to refund. Mark it paid first, or decide Redo or Reject'; end if;
    if o.payment_status = 'refunded' and p_resolution = 'partial_refund' then raise exception 'This order is already fully refunded. Decide Full refund or Reject'; end if;
    if o.payment_status = 'paid' then
      if exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done') then
        raise exception 'A refund was already recorded for this order, and only one can be recorded here. Send any extra money by hand, then decide Redo or Reject'; end if;
      select * into pend from public.refunds r where r.order_id = o.id and r.status = 'pending' for update;
      if pend.id is not null and (pend.partial or p_resolution = 'partial_refund') then
        raise exception 'Another refund is already waiting for this order. Cancel it in the Refunds tab first, then decide'; end if;
    end if;
  end if;
  update public.disputes set status = case when p_resolution = 'reject' then 'rejected' else 'resolved' end, resolution = p_resolution,
    amount = case p_resolution when 'full_refund' then o.total when 'partial_refund' then round(p_amount, 2) end,
    note = left(nullif(trim(p_note), ''), 1000), resolved_by = auth.uid(), resolved_name = nm, resolved_at = now() where id = p_id returning * into d;
  -- the order follows the decision (through the usual order rules and triggers)
  if p_resolution = 'full_refund' and o.kind = 'market' and o.payment_status = 'paid' then update public.orders set payment_status = 'refunded' where id = o.id; end if;
  if refunding and o.payment_status = 'paid' then
    if pend.id is not null then update public.refunds set dispute_id = d.id where id = pend.id;          -- already asked from the tab
    else perform public.refund_request(o.id, 'Problem report decided: ' || replace(p_resolution, '_', ' '), d.id); end if;
  elsif refunding then
    update public.disputes set ledger_done = true where id = d.id;                                    -- the money is already back
  end if;
  if p_resolution = 'redo' and o.status = 'completed' then update public.orders set status = 'in_progress' where id = o.id; end if;
  msg := case p_resolution when 'full_refund' then 'We will refund the full amount ($' || coalesce(o.total, 0) || ').'
              when 'partial_refund' then 'We will refund $' || d.amount || '.'
              when 'redo' then 'Your order will be done again. The team has been told.'
              else 'After checking, we could not accept this request.' end;
  if d.thread_id is not null then
    insert into public.chat_messages(thread_id, role, author_name, body, meta) values (d.thread_id, 'system', null,
      'Problem report closed: ' || msg || coalesce(' ' || nullif(trim(p_note), ''), ''), jsonb_build_object('kind', 'dispute_closed', 'dispute', d.id));
    update public.chat_threads set unread_client = unread_client + 1, last_message_at = now() where id = d.thread_id;
  end if;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, nm, 'dispute', 'Problem report: ' || replace(p_resolution, '_', ' ') || coalesce(' $' || d.amount, ''));
  perform public.audit('dispute_' || p_resolution, 'disputes', p_id::text, null, jsonb_build_object('order', o.code, 'amount', d.amount, 'note', p_note));
end $$;

-- 16's disputes_admin, plus the state of the order's refund
create or replace function public.disputes_admin(p_status text default 'open') returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('orders') or public.has_perm('payments') or public.has_perm('chat')) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'order', o.code, 'order_id', o.id, 'game', o.game_name, 'total', o.total, 'payment', o.payment_status,
           'refund', (select r.status from public.refunds r where r.order_id = o.id and r.status <> 'cancelled' order by r.requested_at desc limit 1),  -- 39
           'settled', d.ledger_done,
           'order_status', o.status, 'client', o.customer_name, 'reason', d.reason, 'details', d.details, 'status', d.status, 'resolution', d.resolution,
           'amount', d.amount, 'note', d.note, 'resolved_name', d.resolved_name, 'resolved_at', d.resolved_at, 'thread', d.thread_id, 'at', d.created_at,
           'team', (select name from public.teams where id = coalesce(o.fulfil_team, o.team_id)), 'booster', o.assigned_name) order by d.created_at desc)
    from public.disputes d join public.orders o on o.id = d.order_id where p_status = 'all' or d.status = p_status), '[]'::jsonb);
end $$;

-- ═══ 4a. ONE payout rule for both doors ═══════════════════════════════════════════════════════════════════════════
-- NULL = the booster may be paid for this order. Otherwise the reason, in words the admin sees.
create or replace function public.order_payout_rule(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
declare due timestamptz; why text := public.order_refund_hold(o);
begin
  if why is not null then return why; end if;
  if o.kind = 'market' then return null; end if;
  if public.order_has_open_dispute(o.id) then
    return 'The client reported a problem with this order (open dispute). Resolve it before paying the booster';
  end if;
  if o.status <> 'completed' then
    return 'This order is not completed yet. The booster is paid after the work is checked and confirmed';
  end if;
  if o.client_confirmed_at is null then
    due := public.order_confirm_due(o);
    if due is null then
      return 'Waiting for the client to confirm. If the client has confirmed to you, use "Confirm for buyer" in the order details';
    end if;
    if due > now() then
      return 'Waiting for the client to confirm. If nobody reports a problem, the order confirms itself on '
             || to_char(due at time zone 'UTC', 'Mon DD, YYYY HH24:MI') || ' UTC. Pay the booster after that';
    end if;
  end if;
  return null;
end $$;

-- the "Pay booster" door (record_payout, its button and the dashboard note)
create or replace function public.order_payout_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from public.order_shares s where s.order_id = o.id and s.batch_id is not null) then
    return 'This order was already paid in a Team hub batch';
  end if;
  return public.order_payout_rule(o);
end $$;

-- the Team hub door (finalize and batch)
create or replace function public.order_hub_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if o.kind = 'market' then return 'Marketplace orders are paid to their seller, not from the Team hub'; end if;
  if exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payout_sent) then
    return 'Already paid with "Pay booster" on the order';
  end if;
  return public.order_payout_rule(o);
end $$;
revoke all on function public.order_payout_rule(public.orders), public.order_hub_problem(public.orders) from public, anon, authenticated;

-- 29's order_tick, plus: an order with a refund in the way is left as it is (marked "39:")
create or replace function public.order_tick(p_order uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
        claims text := current_setting('request.jwt.claims', true);
        sub text := current_setting('request.jwt.claim.sub', true);
        rl text := current_setting('request.jwt.claim.role', true);
begin
  for r in select o.id from public.orders o
            where o.status = 'completed' and o.client_confirmed_at is null and o.kind <> 'market' and o.payment_status <> 'refunded'
              and (p_order is null or o.id = p_order)
              and public.order_confirm_due(o) <= now() and not public.order_has_open_dispute(o.id)
              and public.order_refund_hold(o) is null   -- 39: a refund in the way: it stays as it is   -- (due is NULL unless checked and unpaid)
            order by o.completed_at limit 500
            for update skip locked loop
    -- as the database itself (like order_stage_sync): the guards check people, and this is not a person's edit
    perform set_config('request.jwt.claims', '', true);
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', '', true);
    perform set_config('app.confirm', '1', true);
    perform set_config('app.auto_confirm', '1', true);
    update public.orders set client_confirmed_at = now() where id = r.id and client_confirmed_at is null;
    n := n + 1;
  end loop;
  perform set_config('app.confirm', '', true);
  perform set_config('app.auto_confirm', '', true);
  perform set_config('request.jwt.claims', coalesce(claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(sub, ''), true);
  perform set_config('request.jwt.claim.role', coalesce(rl, ''), true);
  return n;
end $$;

-- ═══ 4b. the Team hub follows the rule ════════════════════════════════════════════════════════════════════════════
-- 06's lock_split (finalize), make_payout_batch and team_balances, and 34's team_ledger ("hold" = why not payable)
create or replace function public.lock_split(p_order uuid, p_lock boolean) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); o public.orders; why text;
begin
  if t is null or not public.is_team_admin(t) then raise exception 'Only team owners and admins finalize a split'; end if;
  perform set_config('app.split', '1', true);
  if p_lock then
    if not exists (select 1 from public.order_shares where order_id = p_order) then raise exception 'Add at least one booster first'; end if;
    perform public.order_tick(p_order);                     -- 39: a protection period that has ended confirms first
    select * into o from public.orders where id = p_order for update;
    why := public.order_hub_problem(o);                     -- 39: the payout rule
    if why is not null then raise exception '%', why; end if;
    update public.orders set split_locked_at = now() where id = p_order and split_locked_at is null;
  else
    if exists (select 1 from public.order_shares where order_id = p_order and batch_id is not null) then raise exception 'Part of this order is already paid out'; end if;
    update public.orders set split_locked_at = null where id = p_order;
  end if;
end $$;

create or replace function public.make_payout_batch(p_team uuid, p_boosters uuid[], p_fx numeric, p_fee_percent numeric, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare bid uuid := gen_random_uuid(); bcode text; seq int; res jsonb; skipped jsonb; why text;
begin
  if not public.is_team_admin(p_team) then raise exception 'Only team owners and admins pay out'; end if;
  if coalesce(p_fx, 0) <= 0 then raise exception 'Enter the exchange rate (1 USD = ? local currency)'; end if;
  perform public.order_tick(null);      -- 39: protection periods that have ended confirm first
  -- 39: hold the orders, so "Pay booster" can't pay one of them at the same moment
  perform 1 from public.orders o where o.id in (select s.order_id from public.order_shares s join public.boosters b on b.id = s.booster_id
                                                where s.batch_id is null and b.team_id = p_team) order by o.id for update;
  create temporary table if not exists _owed(order_id uuid, booster_id uuid, amount numeric, runs numeric) on commit drop;
  truncate _owed;
  insert into _owed select s.order_id, s.booster_id, round(c.b_share, 4), least(s.done, o.runs)
    from public.order_shares s join public.orders o on o.id = s.order_id join public.boosters b on b.id = s.booster_id
    cross join lateral public.calc_shares(o.id) c
    where c.b_id = s.booster_id and o.split_locked_at is not null and s.batch_id is null and b.team_id = p_team and coalesce(o.fulfil_team, o.team_id) = p_team
      and (p_boosters is null or s.booster_id = any(p_boosters))
      and public.order_hub_problem(o) is null;   -- 39: the payout rule
  -- 39: what was left out, and why
  select coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'reason', q.reason) order by q.code), '[]'::jsonb) into skipped from (
    select distinct o.code, public.order_hub_problem(o) as reason
      from public.order_shares s join public.orders o on o.id = s.order_id join public.boosters b on b.id = s.booster_id
     where o.split_locked_at is not null and s.batch_id is null and b.team_id = p_team and coalesce(o.fulfil_team, o.team_id) = p_team
       and (p_boosters is null or s.booster_id = any(p_boosters))) q
   where q.reason is not null;
  if not exists (select 1 from _owed where amount > 0) then
    select string_agg((x.v->>'code') || ': ' || (x.v->>'reason'), ' · ') into why from (select v from jsonb_array_elements(skipped) v limit 3) x;
    if why is null then raise exception 'Nothing to pay. Finalize some orders first.'; end if;
    raise exception 'Nothing to pay. Not payable yet: %', why;
  end if;
  select count(*) + 1 into seq from public.payout_batches where code like 'PAY-' || to_char(now(), 'YYYYMMDD') || '-%';
  bcode := 'PAY-' || to_char(now(), 'YYYYMMDD') || '-' || lpad(seq::text, 4, '0');
  insert into public.payout_batches(id, team_id, code, fx_rate, note, created_by) values (bid, p_team, bcode, p_fx, nullif(trim(coalesce(p_note, '')), ''), auth.uid());
  insert into public.payout_lines(batch_id, booster_id, gross, fee, net, runs, orders)
    select bid, booster_id, round(sum(amount), 2), round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), round(sum(amount), 2) - round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), sum(runs), count(*)
    from _owed group by booster_id having sum(amount) > 0;
  update public.order_shares s set batch_id = bid, paid_at = now(), paid_amount = w.amount from _owed w where s.order_id = w.order_id and s.booster_id = w.booster_id;
  select jsonb_build_object('id', bid, 'code', bcode, 'lines', (select count(*) from public.payout_lines where batch_id = bid), 'gross', (select sum(gross) from public.payout_lines where batch_id = bid), 'skipped', skipped) into res;
  return res;
end $$;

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
      select sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then c.b_share end) as owed,   -- 39
             sum(case when o.split_locked_at is null then c.b_share end) as pending,
             sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then least(s.done, o.runs) end) as owed_runs,
             sum(case when o.split_locked_at is null then least(s.done, o.runs) end) as pending_runs
      from public.order_shares s join public.orders o on o.id = s.order_id
      cross join lateral public.calc_shares(o.id) c
      where s.booster_id = b.id and c.b_id = b.id and s.batch_id is null and not public.order_full_refund(o)
        and not exists (select 1 from public.order_closeout x where x.order_id = o.id and x.payout_sent)) w on true
    left join lateral (
      select sum(l.gross) as gross, sum(l.fee) as fee, sum(l.net) as net, sum(l.runs) as runs, count(*) as batches, max(pb.created_at) as last_paid
      from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where l.booster_id = b.id) p on true
    where b.team_id = p_team and (adm or b.user_id = auth.uid())), '[]'::jsonb);
end $$;

create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_team_staff(p_team) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', o.code, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', o.customer_name, 'service', coalesce(o.items->0->>'title', ''), 'total', o.total, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', o.house_percent,
      'locked', o.split_locked_at is not null, 'hold', public.order_hub_problem(o), 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', o.orig_price, 'fx_rate', o.fx_rate,
      'imported', o.imported, 'notes', o.notes, 'game_rule', (select jsonb_build_object('mode', i.data->>'split_mode', 'leftover', i.data->>'split_leftover', 'seats', i.data->>'split_seats') from public.items i where i.team_id = o.team_id and i.kind = 'game' and i.data->>'slug' = o.game limit 1), 'house', coalesce(o.house_percent, (select tt.house_percent from public.teams tt where tt.id = p_team), 0),
      'shares', coalesce((select jsonb_agg(jsonb_build_object('booster_id', s.booster_id, 'name', b.name, 'done', s.done, 'manual', s.manual_amount, 'note', s.note,
          'share', round(coalesce(s.paid_amount, c.b_share), 4), 'full', c.b_full, 'paid', s.batch_id is not null, 'paid_at', s.paid_at) order by b.name)
        from public.order_shares s join public.boosters b on b.id = s.booster_id
        left join lateral (select * from public.calc_shares(o.id) cc where cc.b_id = s.booster_id) c on true
        where s.order_id = o.id
          and (b.user_id = auth.uid() or not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team))), '[]'::jsonb)) as x   -- 34:
    from public.orders o
    where coalesce(o.fulfil_team, o.team_id) = p_team and o.status in ('in_progress', 'completed')
      and (not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team) or public.order_mine(o.id))                        -- 34:
    order by coalesce(o.completed_at, o.created_at) desc limit greatest(least(coalesce(p_limit, 400), 2000), 1)) q), '[]'::jsonb);
end $$;

-- ═══ 4c. a fully refunded order is no longer a job ════════════════════════════════════════════════════════════════
-- 27's job_is_open, plus the refund rule: off the job board, no applications, no accepting
create or replace function public.job_is_open(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select o.kind = 'boost' and o.status = 'pending' and o.assigned_to is null and not o.archived
     and o.payment_status = 'paid' and not public.order_awaits_payment(o)
     and not public.order_full_refund(o) $$;   -- 39

-- can't be started by any route (Start work, the dashboard, Discord, reopen to "in progress", a problem report "redo")
create or replace function public.orders_refund_no_start() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'market' and public.order_full_refund(new) then
    raise exception 'This order is refunded or being refunded, so work can''t start on it';
  end if;
  return new;
end $$;
revoke all on function public.orders_refund_no_start() from public, anon, authenticated;
drop trigger if exists orders_zzzzz_refund_no_start on public.orders;   -- the name sorts it after the pay-first gate, whose message wins
create trigger orders_zzzzz_refund_no_start before update on public.orders for each row
  when (old.status is distinct from new.status and new.status = 'in_progress') execute function public.orders_refund_no_start();

-- applications still open on the order expire the moment a full refund is asked for or done
create or replace function public.refunds_close_job() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.order_applications set status = 'expired', decided_at = now(), decision_note = 'The order is being refunded'
   where order_id = new.order_id and status = 'applied';
  if found then perform public.order_stage_sync(new.order_id); end if;     -- "applied" -> the order's real stage
  return null;
end $$;
revoke all on function public.refunds_close_job() from public, anon, authenticated;
drop trigger if exists refunds_close_job on public.refunds;
create trigger refunds_close_job after insert or update of status on public.refunds for each row
  when (not new.partial and new.status in ('pending', 'done')) execute function public.refunds_close_job();

-- once, for orders already in this state when 39 first runs
update public.order_applications a set status = 'expired', decided_at = now(), decision_note = 'The order is being refunded'
  from public.orders o where o.id = a.order_id and a.status = 'applied' and public.order_full_refund(o);

-- 37's discord_order_action, plus a clear answer for an order that is being refunded (marked "39:")
create or replace function public.discord_order_action(p_order uuid, p_action text, p_discord_id text) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare o public.orders; uid uuid; nm text; plat boolean; resp uuid; lead boolean; tm uuid;
begin
  select user_id into uid from public.profiles where discord_id = p_discord_id;
  if uid is null then return jsonb_build_object('ok', false, 'error', 'Your Discord is not linked to an account. On the website open My orders and paste your Discord ID under "Link Discord".'); end if;
  select * into o from public.orders where id = p_order; if not found then return jsonb_build_object('ok', false, 'error', 'Order not found.'); end if;
  plat := exists (select 1 from auth.users u join public.platform_admins p on lower(u.email) = p.email where u.id = uid and u.email_confirmed_at is not null);
  resp := coalesce(o.fulfil_team, o.requested_team, o.team_id);
  lead := exists (select 1 from public.team_members m where m.user_id = uid and m.role in ('owner','admin') and m.team_id in (resp, o.team_id));
  if not (plat or lead) then return jsonb_build_object('ok', false, 'error', 'Only admins and the team leader of this order can use these buttons.'); end if;
  select coalesce((select display_name from public.team_members where user_id = uid order by (team_id = resp) desc limit 1), (select split_part(email, '@', 1) from auth.users where id = uid)) into nm;
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('app.discord_skip', '1', true);
  if p_action = 'take' then
    if o.fulfil_team is not null then return jsonb_build_object('ok', false, 'error', 'This order already has a team.'); end if;
    tm := coalesce(o.requested_team, o.team_id);
    perform set_config('app.routing', '1', true);
    update public.orders set fulfil_team = tm where id = o.id;
  elsif p_action = 'start' then
    if public.order_full_refund(o) then return jsonb_build_object('ok', false, 'error', 'This order is being refunded (or was refunded), so work can''t start on it.'); end if;   -- 39:
    if public.order_awaits_payment(o) then return jsonb_build_object('ok', false, 'error', 'Not paid yet. Work starts only after payment. Press "Mark paid" once the client has paid, then Start.'); end if;
    -- 37 (as 28): boosters apply on the website and an admin picks one (unless the owner chose first come, first served)
    if o.assigned_to is null and o.status = 'pending' and public.job_mode() = 'apply' then
      return jsonb_build_object('ok', false, 'error', 'Boosters apply on the website (Jobs page) and an admin picks one. Open this order on the website to accept a booster; then the booster presses Start.');
    end if;
    -- 37 (as 28): keep the booster who has the order
    update public.orders set status = 'in_progress', assigned_to = coalesce(o.assigned_to, uid),
      assigned_name = case when o.assigned_to is null then nm else o.assigned_name end
     where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;
revoke execute on function public.discord_order_action(uuid, text, text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_action(uuid, text, text) to service_role;
  end if;
end $$;

-- ═══ 5. confirm for the buyer ═════════════════════════════════════════════════════════════════════════════════════
create or replace function public.admin_confirm_for_buyer(p_order uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; why text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to confirm for the buyer'; end if;
  why := public.admin_reason(p_reason, 'why you confirm for the buyer');
  o := public.admin_order_lock(p_order);
  if public.order_has_open_dispute(o.id) then raise exception 'The client reported a problem with this order. Decide the report first'; end if;
  perform public.assert_stage(o.id, array['awaiting_customer']);
  perform set_config('app.confirm', '1', true);
  perform set_config('app.admin_confirm', why, true);       -- orders_audit writes the history line with this reason
  update public.orders set client_confirmed_at = now() where id = o.id and client_confirmed_at is null;
  perform set_config('app.confirm', '', true);
  perform set_config('app.admin_confirm', '', true);
  perform public.audit('order.confirm_for_buyer', 'orders', o.code, null, jsonb_build_object('confirmed', true), left(why, 200));
end $$;
revoke all on function public.admin_confirm_for_buyer(uuid, text) from public, anon;
grant execute on function public.admin_confirm_for_buyer(uuid, text) to authenticated;

-- 29's order_staff_actions, plus "confirm_for_buyer"
create or replace function public.order_staff_actions(o public.orders) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); a text[] := '{}'; c public.order_closeout;
        live boolean := o.status in ('pending', 'in_progress');
        lead boolean; job boolean; closer boolean; payer boolean; orders_p boolean; pay_p boolean; router boolean; checked boolean;
        open_job boolean; starter boolean;
begin
  if uid is null then return a; end if;
  select * into c from public.order_closeout where order_id = o.id;
  checked := coalesce(c.checked, false);
  lead := public.order_is_lead(o.team_id, o.fulfil_team);
  closer := public.can_close_orders(); payer := public.can_pay_out();
  orders_p := public.has_perm('orders'); pay_p := public.has_perm('payments');
  router := public.is_team_admin(o.team_id) or public.has_perm('routing');
  open_job := public.job_is_open(o);
  -- job_check (22): signed in, not a market order, on the order's team, not archived
  job := o.kind <> 'market' and not o.archived
         and (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team)));

  -- job buttons (start_job, release_job, request_release; pay-first: orders_zzzz_pay_first)
  -- 27: a plain booster starts an order nobody has only in first_come mode, and only if they could apply for it
  starter := o.assigned_to = uid or lead
             or (o.assigned_to is null and public.job_mode() = 'first_come'
                 and coalesce(public.job_apply_problem(o, uid), 'You already applied for this job') = 'You already applied for this job');
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and starter and not public.order_full_refund(o) then a := array_append(a, 'start_job'); end if;   -- 39
  if job and o.status = 'pending' and o.assigned_to = uid and not lead then a := array_append(a, 'release_job'); end if;   -- 27: before the start only
  if job and o.status = 'in_progress' and o.assigned_to = uid
     and not exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending') then
    a := array_append(a, 'request_release'); end if;

  -- 27: the job board
  if open_job and public.job_apply_problem(o, uid) is null then a := array_append(a, 'apply'); end if;
  if exists (select 1 from public.order_applications x where x.order_id = o.id and x.booster_id = uid and x.status = 'applied') then
    a := array_append(a, 'withdraw_application'); end if;
  if orders_p and open_job and exists (select 1 from public.order_applications x where x.order_id = o.id and x.status = 'applied') then
    a := a || array['accept_application', 'decline_application']; end if;
  if orders_p and o.kind <> 'market' and exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending') then
    a := a || array['approve_release', 'reject_release']; end if;

  -- proof, check and payout (submit_job_proof, review_order_proof, send_back_proof, record_payout)
  if (closer or job) and o.status = 'in_progress' and (o.assigned_to = uid or lead) and not checked then a := array_append(a, 'send_proof'); end if;
  if closer and o.status = 'in_progress' and c.work_state = 'submitted' and not checked then a := array_append(a, 'check_proof'); end if;
  if closer and checked and not c.payout_sent then a := array_append(a, 'uncheck_proof'); end if;
  if closer and c.work_state = 'submitted' then a := array_append(a, 'send_back_proof'); end if;
  if payer and checked and o.status = 'completed' and not c.payout_sent and public.order_payout_problem(o) is null then a := array_append(a, 'record_payout'); end if;   -- 29: payout gate
  if c.order_id is not null and (closer or payer or lead or o.assigned_to = uid) then a := array_append(a, 'view_proof'); end if;

  -- admin buttons (admin_mark_paid, admin_assign, admin_cancel, admin_reopen, admin_archive, admin_unarchive)
  if pay_p and o.kind <> 'market' and o.status <> 'cancelled' and o.payment_status = 'unpaid' then a := array_append(a, 'mark_paid'); end if;
  if orders_p and o.kind <> 'market' and not o.archived and live then a := array_append(a, 'assign'); end if;
  if orders_p and o.kind <> 'market' and live then a := array_append(a, 'cancel'); end if;
  if orders_p and o.kind <> 'market' and o.status in ('completed', 'cancelled')
     and not (o.assigned_to is not null and (public.order_awaits_payment(o) or public.order_full_refund(o))) then a := array_append(a, 'reopen'); end if;   -- 39
  if orders_p and not o.archived and o.status in ('completed', 'cancelled') then a := array_append(a, 'archive'); end if;
  if orders_p and o.archived then a := array_append(a, 'unarchive'); end if;

  -- routing between teams (route_order)
  if router and live and o.fulfil_team is distinct from o.team_id then a := array_append(a, 'take'); end if;
  if router and live then a := array_append(a, 'pass'); end if;
  if not router and o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team)
     and (o.assigned_to is null or public.is_team_staff(o.team_id)) then
    a := a || array['accept', 'decline'];
  elsif not router and o.fulfil_team is not null and o.status = 'pending' and public.is_team_staff(o.fulfil_team) then
    a := array_append(a, 'decline');
  end if;
  -- 39: confirm on the buyer's behalf (admin_confirm_for_buyer: Orders permission, waiting for the client, no open dispute)
  if orders_p and o.kind <> 'market' and public.order_stage_of(o) = 'awaiting_customer' and not public.order_has_open_dispute(o.id) then
    a := array_append(a, 'confirm_for_buyer'); end if;
  return a;
end $$;

-- 29's order_views, plus "refund"
create or replace function public.order_views(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare orders_p boolean := public.has_perm('orders'); payer boolean := public.can_pay_out();
begin
  if cardinality(coalesce(p_ids, '{}')) > 5000 then raise exception 'Too many orders at once'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'stage', o.stage, 'actions', to_jsonb(public.order_staff_actions(o)),
             'applicants', case when orders_p then (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied') end,
             'release_requested', exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'
                                          and (orders_p or r.booster_id = auth.uid())),
             -- 29: the automatic confirmation date, and why the booster can't be paid yet (Payouts permission)
             'confirm_due', public.order_confirm_due(o),
             -- 39: the latest refund of the order (Payments or Orders permission)
             'refund', case when orders_p or public.has_perm('payments') then (select jsonb_build_object('status', r.status, 'amount', r.amount, 'partial', r.partial)
                        from public.refunds r where r.order_id = o.id and r.status <> 'cancelled' order by r.requested_at desc limit 1) end,
             'payout_wait', case when payer and o.status = 'completed' and not coalesce((select c.payout_sent from public.order_closeout c where c.order_id = o.id), false)
                                 then public.order_payout_problem(o) end))
                     from public.orders o where o.id = any(p_ids) and public.order_staff_visible(o)), '[]'::jsonb);
end $$;

-- 29's orders_audit, plus the history line for an admin's confirmation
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
  if new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null
     and coalesce(current_setting('app.admin_confirm', true), '') <> '' then
    -- 39: an admin confirmed for the buyer; the setting carries the reason
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'confirmed',
      left('Confirmed for the buyer by an admin · ' || current_setting('app.admin_confirm', true), 600));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || new.code || ' · Confirmed by an admin', 2278750, false));
  elsif new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id,
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then 'System' else 'Client' end, 'confirmed',
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1'
           then 'Confirmed automatically: the protection period ended with no problem report' else 'Client confirmed the job is done' end);
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || new.code || case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then ' · Confirmed automatically (no problem reported)' else ' · Client confirmed the job is done' end || case when new.payment_status <> 'paid' then ' · payment still due' else '' end, 2278750, false));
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

select 'refund fix and confirm-for-buyer ready' as result;

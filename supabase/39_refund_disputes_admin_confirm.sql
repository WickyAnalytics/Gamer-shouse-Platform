-- 39_refund_disputes_admin_confirm.sql: two fixes. Needs 16, 25, 26, 29, 32 and 33. Safe to run twice.
--
-- 1. MONEY BUG: resolving a problem report as "full refund" marked the order refunded although no money moved, and the
--    Refunds tab then refused the refund ("already refunded"). A partial refund recorded nothing and let the booster be paid.
--    Now: a refund decision opens a WAITING refund (linked to the report). The booster can't be paid until the refund is
--    recorded as sent. Full refund: the order becomes "refunded" only then (as in 33). Partial refund (owner's choice):
--    sent by hand, the admin records the amount and a note, the order stays "paid", the booster's earning does not change,
--    and the shop's share of the ledger drops by that amount (a new ledger kind, 'refund'). One recorded refund per order.
--    Marketplace orders keep their old behaviour.
-- 2. admin_confirm_for_buyer: an admin (Orders permission) confirms a finished order for the buyer, with a reason.
--
-- ADDS: column refunds.partial, ledger kind 'refund', refund_complete_partial(), admin_confirm_for_buyer().
-- RE-CREATES (nothing is removed): resolve_dispute, disputes_admin, refund_request, refund_complete, refund_finish_core,
-- payments_refund_follow, refunds_admin, order_payout_problem, order_staff_actions, order_views, orders_audit.
-- The ledger's list of allowed kinds is widened (the check constraint is replaced by a longer one; no row changes).
-- Do NOT re-run 29 or 33 after this file: they would put the old functions back. If you do, run 39 again.
do $$ begin
  if to_regclass('public.refunds') is null then raise exception 'Run 33_refunds.sql first'; end if;
  if to_regprocedure('public.assert_stage(uuid, text[])') is null then raise exception 'Run 26_order_stage.sql first'; end if;
  if to_regprocedure('public.admin_reason(text, text)') is null then raise exception 'Run 25_admin_order_rpcs.sql first'; end if;
end $$;

-- ═══ 1. data ══════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.refunds add column if not exists partial boolean not null default false;
alter table public.ledger_entries drop constraint if exists ledger_entries_kind_check;
alter table public.ledger_entries add constraint ledger_entries_kind_check check (kind in ('earning', 'commission', 'payout', 'reversal', 'refund'));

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

-- 33's order_payout_problem, plus one reason (marked "39:")
create or replace function public.order_payout_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
declare due timestamptz;
begin
  if o.kind = 'market' then return null; end if;
  if exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'pending') then      -- 33
    return 'A refund is waiting for this order. Finish or cancel the refund before paying the booster';
  end if;
  -- 39: a problem report was decided with a refund that is not recorded as sent yet (also when the request was cancelled or failed)
  if exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'resolved' and d.resolution in ('full_refund', 'partial_refund') and not d.ledger_done)
     and not exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done') then
    return 'A refund was decided for this order and is not recorded as sent yet. Finish it in the Refunds tab before paying the booster';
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
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and starter then a := array_append(a, 'start_job'); end if;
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
     and not (o.assigned_to is not null and public.order_awaits_payment(o)) then a := array_append(a, 'reopen'); end if;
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

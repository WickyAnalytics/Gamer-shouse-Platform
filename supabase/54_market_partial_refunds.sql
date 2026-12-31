-- 54_market_partial_refunds.sql  (owner's decision of 2026-12-31)
-- When a buyer gets PART of the money of a MARKETPLACE sale back, the sale counts for the rest: the commission and the seller's share
-- are worked out again from what the buyer really paid ($100 sale, $40 back: as if it was a $60 sale). Before, the seller kept the
-- full share and the house lost the refund. It happens when the refund is recorded as sent, by hand or by PayPal.
-- Marketplace refunds are no longer written in the booster money ledger as a loss of the house (marketplace sales were never in it).
-- Boosting orders are not touched: a booster still keeps the full earning after a partial refund.
-- Needs 53. Safe to run twice. Refunds recorded before this file are not changed. Nothing is removed.

do $$ begin
  if to_regprocedure('public.market_pay_seller(uuid, numeric, text, text, text)') is null then raise exception 'Run 53_seller_ranks.sql first'; end if;
end $$;

create or replace function public.refunds_market_share() returns trigger
language plpgsql security definer set search_path = public as $$
declare d public.market_deals; o public.orders; back numeric; sp jsonb;
begin
  select * into d from public.market_deals where order_id = new.order_id for update;
  if not found or d.state in ('awaiting_payment', 'refunded', 'cancelled') then return null; end if;
  select * into o from public.orders where id = new.order_id;
  if d.payout_id is not null then
    -- only PayPal's own report can get here (by hand is refused below). The money is already with the seller.
    perform public.notify_admins('dispute', 'Refund after the seller was paid', 'Order ' || o.code || ': part of the money went back to the buyer, but the seller already has the full share. Settle it with the seller.', '/trust/refunds/', o.id);
    return null;
  end if;
  back := (select coalesce(sum(r.amount), 0) from public.refunds r where r.order_id = new.order_id and r.status = 'done' and r.partial);
  sp := public.market_split(greatest(0, d.gross - back), d.commission_percent);
  update public.market_deals set commission = (sp->>'commission')::numeric, seller_amount = (sp->>'seller')::numeric, updated_at = now() where order_id = d.order_id;
  perform public.notify(d.seller_id, 'sale_refund', 'Part of a sale was refunded', 'Order ' || o.code || ': the buyer got $' || back || ' back. You receive $' || (sp->>'seller') || ' for this sale.', '/sell/', o.id);
  return null;
end $$;
revoke all on function public.refunds_market_share() from public, anon, authenticated;
drop trigger if exists refunds_market_share on public.refunds;
create trigger refunds_market_share after insert or update of status, amount on public.refunds for each row
  when (new.status = 'done' and new.partial) execute function public.refunds_market_share();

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
  if exists (select 1 from public.market_deals md where md.order_id = o.id and md.payout_id is not null) then   -- 54
    raise exception 'The seller was already paid for this order. Settle it with the seller first'; end if;
  if amt is null or amt <= 0 or amt >= paid then raise exception 'A partial refund is more than 0 and less than what was paid ($%)', paid; end if;
  update public.refunds set status = 'done', amount = amt, done_at = now(), decided_by = auth.uid(), note = n, error = null where id = r.id;
  if o.kind <> 'market' then   -- 54: a marketplace sale is not in this ledger, its share went down instead
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, note, by_user)
    values (o.id, 'refund', 'house', null, -amt, r.currency, 'Partial refund to the customer', auth.uid());
  end if;
  if r.dispute_id is not null then update public.disputes set ledger_done = true where id = r.dispute_id; end if;
  perform public.admin_order_event(o, 'refund', left('Partial refund of $' || amt || ' sent by hand · ' || n, 500));
  perform public.notify(o.client_id, 'refund_done', 'Part of your money was sent back', 'Order ' || o.code || ': $' || amt || ' was refunded.', '/track/?code=' || o.code, o.id);
  perform public.audit('money.partial_refund', 'orders', o.code, null, jsonb_build_object('amount', amt), left(n, 200));
  return jsonb_build_object('ok', true, 'status', 'done', 'order', o.code, 'amount', amt);
end $$;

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
  if o.kind <> 'market' then   -- 54
    insert into public.ledger_entries(order_id, kind, account, user_id, amount, currency, note)
      values (o.id, 'refund', 'house', null, -amt, p.currency, 'Partial refund to the customer (PayPal)');
  end if;
  update public.disputes set ledger_done = true where order_id = o.id and status = 'resolved' and resolution = 'partial_refund' and not ledger_done;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, 'Payments', 'refund', 'Partial refund of $' || amt || ' sent from PayPal. The order stays paid');
  perform public.notify(o.client_id, 'refund_done', 'Part of your money was sent back', 'Order ' || o.code || ': $' || amt || ' was refunded.', '/track/?code=' || o.code, o.id);
  return jsonb_build_object('ok', true, 'status', 'partial_refund', 'order', o.code);
end $$;

create or replace function public.refunds_admin(p_status text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'order', o.code, 'client', o.customer_name, 'amount', r.amount, 'method', r.method, 'partial', r.partial, 'total', o.total, 'market', o.kind = 'market',   -- 39, 54
        
        'status', r.status, 'reason', r.reason, 'error', r.error, 'ref', r.provider_ref, 'note', r.note, 'dispute', r.dispute_id is not null,
        'requested_at', r.requested_at, 'done_at', r.done_at, 'paid_out', coalesce(c.payout_sent, false)) order by r.requested_at desc)
      from (select * from public.refunds where p_status is null or p_status = 'all' or status = p_status order by requested_at desc limit 200) r
      join public.orders o on o.id = r.order_id left join public.order_closeout c on c.order_id = o.id), '[]'::jsonb);
end $$;

create or replace function public.seller_orders(p_state text default 'open') returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if (select user_id from public.sellers where user_id = auth.uid()) is null then raise exception 'Only sellers can do this'; end if;
  perform public.market_tick();
  return coalesce((select jsonb_agg(jsonb_build_object('order', o.id, 'code', o.code, 'game_name', o.game_name, 'items', o.items, 'notes', o.notes,
      'buyer', o.customer_name, 'state', d.state, 'qty', d.qty, 'unit_price', d.unit_price, 'gross', d.gross, 'commission', d.commission,
      'refunded', coalesce((select sum(r.amount) from public.refunds r where r.order_id = o.id and r.status = 'done' and r.partial), 0),   -- 54
      'seller_amount', d.seller_amount, 'delivered_at', d.delivered_at, 'delivery_note', d.delivery_note, 'release_after', d.release_after,
      'completed_at', d.completed_at, 'paid_out', d.payout_id is not null, 'created_at', o.created_at,
      'dispute', exists (select 1 from public.disputes x where x.order_id = o.id and x.status = 'open'),
      'messages', coalesce((select jsonb_agg(jsonb_build_object('sender', m.sender, 'name', m.sender_name, 'body', m.body, 'at', m.created_at) order by m.id)
                            from public.order_messages m where m.order_id = o.id), '[]'::jsonb)) order by o.created_at desc)
    from public.market_deals d join public.orders o on o.id = d.order_id
    where d.seller_id = auth.uid() and d.state <> 'awaiting_payment'
      and (p_state = 'all' or (p_state = 'open' and d.state in ('paid', 'delivered')) or d.state = p_state)), '[]'::jsonb);
end $$;

notify pgrst, 'reload schema';

select '54 ready: a partial refund of a marketplace sale lowers the seller''s share (' || (select count(*) from public.market_deals d where d.state <> 'refunded'
  and exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'done' and r.partial) and d.commission = (public.market_split(d.gross, d.commission_percent)->>'commission')::numeric) || ' older refunded sales left as they were)' as result;

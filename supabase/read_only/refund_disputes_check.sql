-- READ ONLY (one SELECT, changes nothing). Paste into Supabase → SQL Editor. Works before and after 39.
-- Lists problem reports decided with a refund where NO refund is recorded as sent: the orders the old code could have
-- marked "refunded" without any money moving (full), or left with nothing recorded (partial). No rows = nothing to fix.
select o.code                                                                    as order_code,
       d.resolution                                                              as decision,
       coalesce(d.amount, o.total)                                               as amount,
       d.resolved_at                                                             as decided_at,
       d.resolved_name                                                           as decided_by,
       o.payment_status                                                          as order_payment,
       exists (select 1 from public.payments p where p.order_id = o.id and p.status = 'refunded') as provider_says_refunded,
       exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payout_sent)   as booster_already_paid,
       (select r.status from public.refunds r where r.order_id = o.id order by r.requested_at desc limit 1) as refund_row,
       case
         when exists (select 1 from public.refunds r where r.order_id = o.id and r.status in ('pending', 'failed')) then 'Normal: finish it in the Refunds tab'
         when exists (select 1 from public.payments p where p.order_id = o.id and p.status = 'refunded') then 'The provider already sent it: record it (Start the refund, Mark refunded)'
         else 'CHECK your bank or chat: was the money sent? If not, send it. Then Start the refund, Mark refunded'
       end                                                                       as what_to_do
  from public.disputes d
  join public.orders o on o.id = d.order_id
 where d.status = 'resolved' and d.resolution in ('full_refund', 'partial_refund') and o.kind <> 'market'
   and not d.ledger_done
   and not exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done')
 order by d.resolved_at;

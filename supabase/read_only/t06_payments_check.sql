-- READ ONLY (one SELECT, changes nothing). Paste into Supabase → SQL Editor after a sandbox payment (T-06).
-- Shows the last 10 payment attempts with their order and the last events. No keys, no secrets, no card or wallet data.
select p.created_at                                                        as started,
       p.provider, p.mode, p.status,
       p.amount, p.paid_amount,
       o.code                                                              as order_code,
       o.payment_status                                                    as order_payment,
       o.total                                                             as order_total,
       o.points_value                                                      as points_value,
       (select string_agg(e.kind, ' > ' order by e.at) from public.payment_events e where e.payment_id = p.id) as events
  from public.payments p
  join public.orders o on o.id = p.order_id
 order by p.created_at desc
 limit 10;

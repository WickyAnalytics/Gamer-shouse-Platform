-- READ ONLY. Run BEFORE 40. Open boosting orders already paid: they KEEP the share they have today (40 does not touch them).
select o.code, o.paid_at::date as paid_on, o.total,
       coalesce(o.house_percent, nullif(t.house_percent, 0), (select commission_percent from public.job_settings where id = 1), 0) as house_percent_today,
       count(*) over () as how_many
  from public.orders o join public.teams t on t.id = o.team_id
 where o.kind <> 'market' and o.payment_status = 'paid' and o.status <> 'cancelled'
   and not exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payout_sent)
   and not exists (select 1 from public.order_shares s where s.order_id = o.id and s.batch_id is not null)
 order by o.paid_at;

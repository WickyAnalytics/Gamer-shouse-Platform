-- READ ONLY. Finished orders the client never confirmed and that are not paid out.
-- "can bulk confirm" = yes: it will be in the dashboard list "Confirm for buyers". "no": its proof was never checked,
-- or a problem report is open; open the order itself.
select o.code, o.completed_at::date as completed_on, o.total,
       case when public.order_confirm_due(o) is not null and not public.order_has_open_dispute(o.id) then 'yes' else 'no' end as can_bulk_confirm,
       count(*) over () as how_many
  from public.orders o
 where o.kind <> 'market' and public.order_stage_of(o) = 'awaiting_customer'
   and not exists (select 1 from public.order_shares s where s.order_id = o.id and s.batch_id is not null)
 order by o.completed_at;

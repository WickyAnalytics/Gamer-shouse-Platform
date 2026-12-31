-- READ ONLY. Run it after 47_buyer_key_and_booster_privacy.sql.
-- Open guest orders that have no private key (they were placed before 47). Their buyers can no longer act with the code
-- alone. What to do for each one:
--   "sign in"  = the buyer can sign in with that e-mail, open the order and press "Add this order to my account"
--   "attach"   = no e-mail on the order: check it is theirs, then Orders desk → the order → "Guest order: the buyer lost
--                their private link?"
--   A finished order can also be confirmed by you with "Confirm for buyer".
select o.code, public.job_ref(o.id) as job, o.created_at::date as placed_on, o.customer_name, o.email, o.discord,
       o.stage, o.payment_status, o.total,
       case when coalesce(trim(o.email), '') <> '' then 'sign in' else 'attach' end as what_to_do,
       count(*) over () as how_many
  from public.orders o
 where o.client_id is null and o.kind = 'boost' and not o.archived and not coalesce(o.imported, false)
   and o.status <> 'cancelled' and o.payment_status <> 'refunded' and o.client_confirmed_at is null
   and not exists (select 1 from public.order_keys k where k.order_id = o.id)
 order by o.created_at desc;

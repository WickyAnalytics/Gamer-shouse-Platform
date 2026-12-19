-- READ ONLY. Run BEFORE 40. Orders waiting for the client now: they get one more day (3 → 4).
select o.code, o.total, public.order_confirm_due(o) as confirms_today_on,
       greatest(o.completed_at, s.gate_start) + interval '4 days' as confirms_after_40_on,
       count(*) over () as how_many
  from public.orders o, public.job_settings s
 where s.id = 1 and public.order_confirm_due(o) is not null
 order by 3;

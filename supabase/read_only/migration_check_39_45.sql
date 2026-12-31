-- READ ONLY (one SELECT, changes nothing). Paste into Supabase → SQL Editor and send me the result.
-- For each migration from 39 to 45 it checks that a few key things from that file exist on live.
-- The last row says the highest migration that is complete with nothing missing below it.
with chk(mig, what, ok) as (values
  (39, 'column refunds.partial',                 exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'refunds' and column_name = 'partial')),
  (39, 'function order_full_refund',             to_regprocedure('public.order_full_refund(public.orders)') is not null),
  (39, 'function resolve_dispute',               exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'resolve_dispute')),
  (39, 'function refund_complete_partial',       exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'refund_complete_partial')),
  (40, 'column job_settings.booster_share_percent', exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'job_settings' and column_name = 'booster_share_percent')),
  (40, 'table booster_shares',                   to_regclass('public.booster_shares') is not null),
  (40, 'function booster_share_of',              exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'booster_share_of')),
  (40, 'trigger orders_zzzzzz_booster_share',    exists (select 1 from pg_trigger where tgname = 'orders_zzzzzz_booster_share' and not tgisinternal)),
  (41, 'Terms page exists',                      exists (select 1 from public.items where kind = 'page' and data->>'title' ilike '%terms%')),
  (41, 'Refund policy page exists',              exists (select 1 from public.items where kind = 'page' and data->>'title' ilike '%refund%')),
  (41, 'Privacy page exists',                    exists (select 1 from public.items where kind = 'page' and data->>'title' ilike '%privacy%')),
  (42, 'column booster_applications.new_team_name', exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'booster_applications' and column_name = 'new_team_name')),
  (42, 'function apply_as_team',                 exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'apply_as_team')),
  (42, 'function admin_make_booster',            exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'admin_make_booster')),
  (42, 'function admin_make_seller',             exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'admin_make_seller')),
  (43, 'table booster_ranks',                    to_regclass('public.booster_ranks') is not null),
  (43, 'table custom_offers',                    to_regclass('public.custom_offers') is not null),
  (43, 'column job_settings.legendary_share_percent', exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'job_settings' and column_name = 'legendary_share_percent')),
  (43, 'function custom_offer_accept',           exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'custom_offer_accept')),
  (44, 'table client_points',                    to_regclass('public.client_points') is not null),
  (44, 'table client_rank_tiers',                to_regclass('public.client_rank_tiers') is not null),
  (44, 'function my_client_status',              exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'my_client_status')),
  (44, 'trigger orders_client_points',           exists (select 1 from pg_trigger where tgname = 'orders_client_points' and not tgisinternal)),
  (45, 'column orders.points_used',              exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'orders' and column_name = 'points_used')),
  (45, 'function order_use_points',              exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'order_use_points')),
  (45, 'trigger orders_points_cancel',           exists (select 1 from pg_trigger where tgname = 'orders_points_cancel' and not tgisinternal))
), per as (
  select mig, count(*) as checks, count(*) filter (where not ok) as missing_count,
         coalesce(string_agg(what, '; ') filter (where not ok), '') as missing
    from chk group by mig
), run as (
  select *, bool_and(missing_count = 0) over (order by mig) as complete_through_here from per
)
select mig::text as migration, checks, missing_count, missing, (missing_count = 0) as all_present from run
union all
select 'HIGHEST COMPLETE (nothing missing at or below it)', null, null, coalesce(max(mig)::text, 'none below 39'), null from run where complete_through_here
order by 1;

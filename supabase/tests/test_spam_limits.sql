-- Phase 11 (36_spam_limits.sql): per-customer order limit and coupon holds. Local test database only; rolled back.
\set ON_ERROR_STOP 1
begin;
create schema if not exists sl; grant usage on schema sl to anon, authenticated;
create or replace function sl.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function sl.fails(q text, want text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm !~* want then raise exception 'expected /%/ but got: %', want, sqlerrm; end if; return;
  end;
  raise exception 'expected /%/ but it worked: %', want, q;
end $$;
create or replace function sl.ip(a text) returns void language sql as $$ select set_config('request.headers', case when a is null then '' else json_build_object('cf-connecting-ip', a)::text end, false) $$;
create or replace function sl.order(c text, disc text default null) returns text language sql as $$
  insert into public.orders(code, team_id, game, game_name, customer_name, items, total, discount_code)
  select c, id, 'wow', 'World of Warcraft', 'Limit Client', '[{"title":"Raid","qty":1,"price":40}]', 40, disc from public.teams where is_host returning code $$;
create or replace function sl.uses() returns int language sql stable as $$ select uses from public.discount_codes where code = 'SL10' $$;
grant execute on all functions in schema sl to anon, authenticated;

-- A. 5 a minute per address; another address and the SQL Editor are not affected
select sl.ip('10.0.0.1');
select sl.order('SL-A' || g) from generate_series(1, 5) g;
select sl.fails($q$select sl.order('SL-A6')$q$, 'several orders');
select sl.ip('10.0.0.2');
select sl.order('SL-B1');
select sl.ip(null);
select sl.order('SL-C' || g) from generate_series(1, 8) g;
-- an hour: 30
update public.order_rate set at = now() - interval '5 minutes';
select sl.ip('10.0.0.3');
insert into public.order_rate(key, at) select 'ip:' || md5('10.0.0.3'), now() - interval '10 minutes' from generate_series(1, 30);
select sl.fails($q$select sl.order('SL-D1')$q$, 'several orders');
select sl.ip(null);

-- B. coupons. create_order counts the use itself; here the same +1 is done by hand next to the insert
insert into public.discount_codes(team_id, code, percent, max_uses) select id, 'SL10', 10, 2 from public.teams where is_host;
select sl.order('SL-K1', 'SL10'), sl.order('SL-K2', 'SL10');
update public.discount_codes set uses = 2 where code = 'SL10';
select sl.ok((select count(*) from public.discount_holds) = 2, 'a hold per discounted order');
select sl.fails($q$select public.check_discount((select slug from public.teams where is_host), 'SL10', 40)$q$, 'not valid');
-- cancelled unpaid: back at once
update public.orders set status = 'cancelled' where code = 'SL-K1';
select sl.ok(sl.uses() = 1, 'cancel gives the use back');
-- 24 hours unpaid: back on the next check
update public.discount_holds set created_at = now() - interval '25 hours';
select sl.ok(public.check_discount((select slug from public.teams where is_host), 'SL10', 40) = 10, 'code usable again');
select sl.ok(sl.uses() = 0, 'the old unpaid order released its use');
select public.discount_release_due(null);
select sl.ok(sl.uses() = 0, 'releasing twice changes nothing');
-- paid later: counted again, once
update public.orders set payment_status = 'paid' where code = 'SL-K2';
select sl.ok(sl.uses() = 1, 'paid after release: counted again');
update public.orders set payment_status = 'unpaid' where code = 'SL-K2';
update public.orders set payment_status = 'paid' where code = 'SL-K2';
select sl.ok(sl.uses() = 1, 'not counted twice');
-- a paid order is never released
update public.discount_holds set created_at = now() - interval '25 hours' where released_at is null;
select public.discount_release_due(null);
select sl.ok(sl.uses() = 1, 'paid orders keep their use');
select sl.ok(pg_get_functiondef('public.create_order(text,text,text,text,text,jsonb,text,text,text,text)'::regprocedure) ~ 'discount_release_due', 'checkout releases old holds first');
rollback;

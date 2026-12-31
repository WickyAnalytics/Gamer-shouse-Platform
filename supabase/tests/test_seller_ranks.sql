-- Seller ranks and the withdrawal fee (53_seller_ranks.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists sr; grant usage on schema sr to anon, authenticated, service_role;
create or replace function sr.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function sr.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function sr.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function sr.as_db() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claims', '', false); end $$;
create or replace function sr.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create table sr.box (k text primary key, v text); grant all on sr.box to anon, authenticated, service_role;
create or replace function sr.v(k text) returns text language sql stable as $$ select v from sr.box where box.k = $1 $$;
grant execute on all functions in schema sr to anon, authenticated, service_role;

-- 531 seller, 532 buyer, 533 Payouts admin, 534 Settings admin
insert into auth.users(id, email, email_confirmed_at) select sr.u(n), 'sr' || n || '@x.test', now() from unnest(array['531', '532', '533', '534']) n;
insert into public.platform_roles(user_id, role, perms) values (sr.u('533'), 'admin', array['payouts']), (sr.u('534'), 'admin', array['settings']);
insert into public.sellers(user_id, display_name, slug) values (sr.u('531'), 'Rank Seller', 'rank-seller');
insert into public.market_games(slug, name) values ('sr-game', 'SR Game');
insert into sr.box select 'l', id::text from (select gen_random_uuid() as id) x;
insert into public.market_categories(id, game, name) values (sr.u('5390'), 'sr-game', 'Gold');
insert into public.market_listings(id, seller_id, category_id, title, price, stock) values (sr.v('l')::uuid, sr.u('531'), sr.u('5390'), 'Gold pack', 100, 10000);

-- a completed sale, made by the database itself
create or replace function sr.sale(p_gross numeric, p_days int, p_state text default 'completed') returns uuid language plpgsql as $$
declare oid uuid;
begin
  insert into public.orders(code, team_id, client_id, customer_name, items, total, kind, status, payment_status)
    select 'MK-SR' || upper(substr(md5(random()::text), 1, 8)), id, sr.u('532'), 'Buyer', '[]', p_gross, 'market', 'pending', 'unpaid' from public.teams where is_host returning id into oid;
  insert into public.market_deals(order_id, listing_id, seller_id, buyer_id, qty, unit_price, gross, commission_percent, commission, seller_amount, state, completed_at)
    values (oid, sr.v('l')::uuid, sr.u('531'), sr.u('532'), 1, p_gross, p_gross, 0, 0, p_gross, p_state, now() - make_interval(days => p_days));
  return oid;
end $$;
create or replace function sr.is_rank(p_rank text, p_pct numeric) returns void language plpgsql as $$
begin perform sr.ok((public.seller_rank_of(sr.u('531'))).rank = p_rank and public.seller_commission(sr.u('531')) = p_pct, p_rank || ' at ' || p_pct || '%, got ' || (public.seller_rank_of(sr.u('531'))).rank); end $$;

-- 1. the steps, one cent below and exactly on the line
select sr.is_rank('bronze', 8.99);
select sr.sale(999.99, 1);  select sr.is_rank('bronze', 8.99);
select sr.sale(0.01, 1);    select sr.is_rank('silver', 7.99);
select sr.sale(1999.99, 1); select sr.is_rank('silver', 7.99);
select sr.sale(0.01, 1);    select sr.is_rank('gold', 6.99);
select sr.sale(3000, 1);    select sr.is_rank('ruby', 5.99);
select sr.sale(8999.99, 59); select sr.is_rank('ruby', 5.99);
select sr.sale(0.01, 59);   select sr.is_rank('diamond', 4.99);
-- older than 60 days, not completed or refunded: does not count
select sr.sale(50000, 61); select sr.sale(50000, 1, 'paid'); select sr.sale(50000, 1, 'refunded');
select sr.ok(public.seller_sales_60(sr.u('531')) = 15000, 'only completed sales of 60 days count');
update public.market_deals set completed_at = now() - interval '61 days' where seller_id = sr.u('531') and gross = 8999.99;
select sr.is_rank('ruby', 5.99);   -- moves down by itself

-- money that went back to the buyer does not count
insert into public.refunds(order_id, amount, reason, method, status) select order_id, 500, 'part of it', 'manual', 'done' from public.market_deals where seller_id = sr.u('531') and gross = 3000 and state = 'completed';
select sr.ok(public.seller_sales_60(sr.u('531')) = 5500.01, 'a partly refunded sale counts for the rest');
select sr.is_rank('gold', 6.99);
delete from public.refunds where order_id in (select order_id from public.market_deals where seller_id = sr.u('531'));

-- 2. a new sale takes the commission of the rank; the own commission wins
select sr.as_user(sr.u('532'));
insert into sr.box values ('o1', public.market_buy(null, sr.v('l')::uuid, 1, 'Buyer', null, null));
reset role;
select sr.ok((select d.commission_percent = 5.99 and d.commission = 5.99 and d.seller_amount = 94.01 from public.market_deals d join public.orders o on o.id = d.order_id where o.code = sr.v('o1')), 'Ruby sale: 5.99% of $100');
update public.sellers set commission_percent = 3 where user_id = sr.u('531');
select sr.as_user(sr.u('532'));
insert into sr.box values ('o2', public.market_buy(null, sr.v('l')::uuid, 1, 'Buyer', null, null));
reset role;
select sr.ok((select d.commission_percent = 3 from public.market_deals d join public.orders o on o.id = d.order_id where o.code = sr.v('o2')), 'own commission wins');
select sr.ok((select d.commission_percent = 5.99 from public.market_deals d join public.orders o on o.id = d.order_id where o.code = sr.v('o1')), 'the earlier sale keeps its commission');

-- 3. what the seller sees
select sr.as_user(sr.u('531'));
select sr.ok(public.my_seller() -> 'seller' @> '{"commission_percent": 3, "own_commission": true, "rank": {"rank": "ruby", "fee_percent": 1.5, "fee_fixed": 1}}', 'seller sees rank and commission');
select sr.ok(jsonb_array_length(public.my_seller() -> 'ranks') = 5, 'and the five ranks');
select sr.expect_error($q$select * from public.seller_ranks$q$, 'permission denied');
select sr.expect_error(format($q$select public.seller_rank_of(%L)$q$, sr.u('531')), 'permission denied');
select sr.expect_error(format($q$select public.market_pay_seller(%L, null, 'x', 'y')$q$, sr.u('531')), 'Payouts permission');
select sr.expect_error($q$select public.seller_ranks_save(public.seller_ranks_get())$q$, 'Settings permission');
reset role;

-- 4. payouts: fee by rank, only the amount the admin saw, never twice
delete from public.market_deals where seller_id = sr.u('531') and gross not in (3000, 3000.01) and state = 'completed';
select sr.sale(3000, 2);   -- 6000 in 60 days = Ruby, 6000 to pay
select sr.as_user(sr.u('533'));
select sr.ok(public.market_sellers_admin() @> '[{"name": "Rank Seller", "available": 6000, "payout_fee": 91, "rank": {"rank": "ruby"}}]', 'the admin sees the fee: 1.5% + $1');
select sr.expect_error(format($q$select public.market_pay_seller(%L, 6000, 'PayPal', 'T1')$q$, sr.u('531')), 'amount changed: it is \$5909\.00');
select sr.ok(public.market_pay_seller(sr.u('531'), 5909, 'PayPal', 'T1') @> '{"amount": 5909, "gross": 6000, "fee": 91}', 'paid after the fee');
select sr.expect_error(format($q$select public.market_pay_seller(%L, null, 'PayPal', 'T1')$q$, sr.u('531')), 'Nothing to pay');
reset role;
select sr.ok((select amount = 5909 and gross = 6000 and fee = 91 and rank = 'ruby' from public.seller_payouts where seller_id = sr.u('531')), 'the payout keeps gross, fee and rank');
-- Bronze pays 2% + $1; the older function charges the same; less than the fee is not paid
update public.market_deals set completed_at = now() - interval '61 days' where seller_id = sr.u('531');
select sr.sale(1.02, 1);
select sr.as_user(sr.u('533'));
select sr.expect_error(format($q$select public.market_pay_seller(%L, null, 'PayPal', 'T2')$q$, sr.u('531')), 'not more than the withdrawal fee');
reset role;
select sr.sale(98.98, 1);
select sr.as_user(sr.u('533'));
select sr.ok((public.market_record_payout(sr.u('531'), 'PayPal', 'T2') ->> 'amount')::numeric = 97, 'Bronze: 100 - 2% - $1');
reset role;

-- 5. changing the numbers
select sr.as_user(sr.u('534'));
select sr.expect_error($q$select public.seller_ranks_save('[]')$q$, 'all five');
select sr.expect_error($q$select public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{1,rank}', '"bronze"'))$q$, 'all five');
select sr.expect_error($q$select public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{0,min_sales}', '5'))$q$, 'Bronze starts');
select sr.expect_error($q$select public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{2,min_sales}', '900'))$q$, 'above the rank before');
select sr.expect_error($q$select public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{2,commission_percent}', '100'))$q$, '0 to 99');
select sr.expect_error($q$select public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{2,fee_fixed}', 'null'))$q$, '0 to 99');
select sr.ok((public.seller_ranks_save(jsonb_set(public.seller_ranks_get(), '{0,commission_percent}', '9.5')) -> 0 ->> 'commission_percent')::numeric = 9.5, 'saved');
reset role;
update public.sellers set commission_percent = null where user_id = sr.u('531');
select sr.ok(public.seller_commission(sr.u('531')) = 9.5, 'the new number counts at once');
rollback;

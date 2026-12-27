-- 44_client_points.sql: client ranks and points.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists bm; grant usage on schema bm to anon, authenticated, service_role;
create table bm.box (k text primary key, v text); grant all on bm.box to anon, authenticated, service_role;
create or replace function bm.id(k text) returns uuid language sql stable as $$ select v::uuid from bm.box where box.k = $1 $$;
create or replace function bm.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function bm.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function bm.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function bm.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function bm.fails(q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception 'expected /%/ got: %', want, sqlerrm; end; raise exception 'expected /%/ but it worked: %', want, q; end $$;
create or replace function bm.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = bm.id(k) $$;
-- job_earnings is internal (the job board calls it): read it as the signed-in person
create or replace function bm.see(k text) returns numeric language sql stable security definer set search_path = public as $q$ select public.job_earnings(o) from public.orders o where o.id = bm.id(k) $q$;
create or replace function bm.earn(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'booster' and kind <> 'payout' $$;
create or replace function bm.house(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'house' $$;
grant execute on all functions in schema bm to anon, authenticated, service_role;


-- c01 client · c02 a client with a market order · a01 owner
insert into auth.users(id, email, email_confirmed_at) select bm.u(x), x || '@bm.test', now() from unnest(array['c01', 'c02', 'a01']) x;
insert into public.platform_roles(user_id, role, perms, preset) values (bm.u('a01'), 'owner', '{}', null);
insert into bm.box select 'host', id::text from public.teams where is_host;
create or replace function bm.order(k text, who text, total numeric, kind text default 'boost') returns void language plpgsql as $$
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, items, total, payment_status, client_id, kind, status)
  values ('CP-' || upper(k) || '000', bm.id('host'), 'wow', 'World of Warcraft', 'Client', '[{"title":"Raid","qty":1,"price":100}]', total, 'paid', bm.u(who), kind, 'completed');
  insert into bm.box select k, id::text from public.orders where code = 'CP-' || upper(k) || '000';
end $$;
create or replace function bm.confirm(k text) returns void language plpgsql as $$
begin perform set_config('app.confirm', '1', true); update public.orders set client_confirmed_at = now() where id = bm.id(k); perform set_config('app.confirm', '', true); end $$;
create or replace function bm.pts(who text, pool text) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(delta), 0) from public.client_points where user_id = bm.u(who) and client_points.pool = $2 $$;
grant execute on function bm.confirm(text), bm.pts(text, text), bm.order(text, text, numeric, text) to anon, authenticated, service_role;

select bm.ok((select count(*) from public.client_rank_tiers) = 5 and (select points_per_dollar from public.client_rank_tiers where rank = 'diamond') = 50, 'five ranks');
select bm.ok((public.client_rank_for(0)).rank = 'bronze' and (public.client_rank_for(99.99)).rank = 'bronze' and (public.client_rank_for(100)).rank = 'silver'
  and (public.client_rank_for(300)).rank = 'gold' and (public.client_rank_for(2000)).rank = 'platinum' and (public.client_rank_for(10000)).rank = 'diamond', 'rank edges');

-- earning: nothing before the order is confirmed; Bronze rate 10 on the first order
select bm.order('a', 'c01', 100);
select bm.ok(bm.pts('c01', 'boosting') = 0, 'no points before the order is confirmed');
select bm.confirm('a');
select bm.ok(bm.pts('c01', 'boosting') = 1000, 'first $100 at Bronze: 1000 points');
select bm.confirm('a');
select bm.ok(bm.pts('c01', 'boosting') = 1000, 'confirming twice gives nothing more');
-- second order: the rank is now Silver (spend 100 before it): 20 per $
select bm.order('b', 'c01', 50); select bm.confirm('b');
select bm.ok(bm.pts('c01', 'boosting') = 2000 and public.client_spend(bm.u('c01')) = 150, 'second order at Silver: +1000, spend 150');
select bm.as_user(bm.u('c01'));
select bm.ok((public.my_client_status()->>'rank') = 'silver' and (public.my_client_status()->>'boosting_points')::int = 2000
  and (public.my_client_status()->>'market_points')::int = 0 and (public.my_client_status()->>'next_label') = 'Gold' and (public.my_client_status()->>'next_at')::numeric = 300
  and jsonb_array_length(public.my_client_status()->'history') = 2, 'my status');
select bm.as_db();
-- the marketplace is a separate balance
select bm.order('m', 'c01', 40, 'market'); select bm.confirm('m');
select bm.ok(bm.pts('c01', 'market') = 800 and bm.pts('c01', 'boosting') = 2000, 'market points are separate (Silver, 20 per $)');
-- a guest order (no account) or an unpaid order earns nothing
insert into public.orders(code, team_id, game, customer_name, items, total, payment_status, status) values ('CP-G000', bm.id('host'), 'wow', 'Guest', '[]', 100, 'paid', 'completed');
select set_config('app.confirm', '1', true); update public.orders set client_confirmed_at = now() where code = 'CP-G000'; select set_config('app.confirm', '', true);
select bm.ok((select count(*) from public.client_points) = 3, 'a guest earns nothing');
-- a partial refund takes back the same share (25 of 100 on order a: 1000 -> 250 back)
insert into public.refunds(order_id, amount, currency, reason, method, status, done_at, partial) values (bm.id('a'), 25, 'USD', 'Part of it was not done', 'manual', 'done', now(), true);
select bm.ok(bm.pts('c01', 'boosting') = 1750, 'partial refund: 250 points back');
-- a pending refund that is finished later does the same, once
insert into public.refunds(order_id, amount, currency, reason, method, status, partial) values (bm.id('b'), 10, 'USD', 'A small part is missing', 'manual', 'pending', true);
select bm.ok(bm.pts('c01', 'boosting') = 1750, 'pending: nothing yet');
update public.refunds set status = 'done', done_at = now() where order_id = bm.id('b');
select bm.ok(bm.pts('c01', 'boosting') = 1550, 'finished: 200 points back (10 of 50 of 1000)');
-- a full refund takes back what is left of the order, and not twice
update public.orders set payment_status = 'refunded' where id = bm.id('a');
select bm.ok(bm.pts('c01', 'boosting') = 800, 'full refund of order a: its remaining 750 back (800 left from b)');
update public.orders set payment_status = 'paid' where id = bm.id('a');
update public.orders set payment_status = 'refunded' where id = bm.id('a');
select bm.ok(bm.pts('c01', 'boosting') = 800, 'not taken twice');
-- the rank follows what is really paid
select bm.ok(public.client_spend(bm.u('c01')) = (50 - 10) + 40, 'spend after the refunds: order b (50 - 10) and the market order (40)');
-- nobody can read other people's points or write them
select bm.as_user(bm.u('c02'));
select bm.ok((public.my_client_status()->>'boosting_points')::int = 0, 'another client sees only their own');
select bm.ok((select count(*) from public.client_points) = 0, 'the table shows nothing to a client');
select bm.fails($q$insert into public.client_points(user_id, pool, delta, kind) values (auth.uid(), 'boosting', 999999, 'earn')$q$, 'row-level security|permission denied');
select bm.as_db();
rollback;

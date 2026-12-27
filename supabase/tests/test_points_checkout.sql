-- 45_points_at_checkout.sql: spend boosting points on an unpaid order; the house pays, the booster is paid on the full price.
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


-- c01 client · c02 another client · b01 booster · a01 owner
insert into auth.users(id, email, email_confirmed_at) select bm.u(x), x || '@bm.test', now() from unnest(array['c01', 'c02', 'b01', 'a01']) x;
insert into public.platform_roles(user_id, role, perms, preset) values (bm.u('a01'), 'owner', '{}', null);
insert into bm.box select 'host', id::text from public.teams where is_host;
insert into public.team_members(team_id, user_id, role, display_name) values (bm.id('host'), bm.u('b01'), 'booster', 'Booster');
update public.job_settings set gate_start = now() - interval '30 days';
create or replace function bm.order(k text, who text, total numeric default 100, kind text default 'boost') returns void language plpgsql as $$
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, items, total, subtotal, payment_status, client_id, kind, status)
  values ('PC-' || upper(k) || '000', bm.id('host'), 'wow', 'World of Warcraft', 'Client', '[{"title":"Raid","qty":1,"price":100}]', total, total, 'unpaid', bm.u(who), kind, 'pending');
  insert into bm.box select k, id::text from public.orders where code = 'PC-' || upper(k) || '000';
end $$;
create or replace function bm.code(k text) returns text language sql stable security definer set search_path = public as $$ select code from public.orders where id = bm.id(k) $$;
create or replace function bm.pts(who text) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(delta), 0) from public.client_points where user_id = bm.u(who) and pool = 'boosting' $$;
create or replace function bm.give(who text, n int) returns void language plpgsql security definer set search_path = public as $$
begin insert into public.client_points(user_id, pool, delta, kind, ref, note) values (bm.u(who), 'boosting', n, 'earn', gen_random_uuid()::text, 'test'); end $$;
grant execute on function bm.code(text), bm.pts(text), bm.give(text, int), bm.order(text, text, numeric, text) to anon, authenticated, service_role;
create or replace function bm.done(k text, who text) returns void language plpgsql as $$
begin
  update public.orders set assigned_to = bm.u(who), assigned_name = who where id = bm.id(k);
  update public.orders set status = 'in_progress' where id = bm.id(k);
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (bm.id(k), bm.u(who), who, 'checked', now(), true, now());
  update public.orders set status = 'completed' where id = bm.id(k);
end $$;

select bm.give('c01', 30000);
select bm.order('a', 'c01', 100);

-- ═══ the client uses points ═══
select bm.as_user(bm.u('c01'));
select bm.ok((public.order_points_quote(bm.code('a'))->>'can_use')::boolean and (public.order_points_quote(bm.code('a'))->>'max_points')::int = 30000, 'quote: 30000 points of 50000 allowed');
select bm.fails($q$select public.order_use_points(bm.code('a'), 250)$q$, 'steps of 100');
select bm.fails($q$select public.order_use_points(bm.code('a'), 30100)$q$, 'at most');
select public.order_use_points(bm.code('a'), 20000);
select bm.as_db();
select bm.ok((bm.o('a')).total = 80 and (bm.o('a')).points_used = 20000 and (bm.o('a')).points_value = 20 and bm.pts('c01') = 10000, 'total 80, 20000 points spent, 10000 left');
-- once only, and nobody else can touch it
select bm.as_user(bm.u('c01'));
select bm.fails($q$select public.order_use_points(bm.code('a'), 100)$q$, 'cannot be used');
select bm.as_user(bm.u('c02'));
select bm.fails($q$select public.order_use_points(bm.code('a'), 100)$q$, 'not in your account');
select bm.fails($q$select public.order_points_release(bm.code('a'))$q$, 'not in your account');
select bm.ok(public.order_points_quote(bm.code('a')) is null, 'another client sees nothing');
select bm.as_db();
-- the client cannot set the total or the points on the order by writing to it
select bm.as_user(bm.u('c01'));
update public.orders set total = 1, points_value = 99 where id = bm.id('a');
select bm.as_db();
select bm.ok((bm.o('a')).total = 80 and (bm.o('a')).points_value = 20, 'a direct write changes nothing');

-- change of mind: take them back, the price is 100 again, then use 10000
select bm.as_user(bm.u('c01'));
select public.order_points_release(bm.code('a'));
select bm.as_db();
select bm.ok((bm.o('a')).total = 100 and (bm.o('a')).points_used = 0 and bm.pts('c01') = 30000, 'released: 100 and 30000 points');
select bm.as_user(bm.u('c01'));
select public.order_use_points(bm.code('a'), 20000);
select bm.as_db();

-- pay, do the job: the booster is paid on the full price (60 of 100), the house keeps 20 (40 minus the 20 of points)
update public.orders set payment_status = 'paid' where id = bm.id('a');
select bm.ok((bm.o('a')).share_percent = 60, 'share set at payment');
select bm.done('a', 'b01');
select bm.ok(bm.earn('a') = 60 and bm.house('a') = 20, 'booster 60 on the full price, house 20 after paying the points');
select bm.ok(public.client_spend(bm.u('c01')) = 80, 'rank spend counts the cash paid (80)');
select bm.as_user(bm.u('b01')); select bm.ok(bm.see('a') = 60, 'the booster sees 60 on the job');
select bm.as_db();
-- once paid, the points can not be taken back
select bm.as_user(bm.u('c01'));
select bm.fails($q$select public.order_points_release(bm.code('a'))$q$, 'no points to take back');
select bm.as_db();
-- a full refund returns the points too
update public.orders set payment_status = 'refunded' where id = bm.id('a');
select bm.ok(bm.pts('c01') = 30000, 'full refund: spent points are back');
update public.orders set payment_status = 'paid' where id = bm.id('a');
update public.orders set payment_status = 'refunded' where id = bm.id('a');
select bm.ok(bm.pts('c01') = 30000, 'and only once');

-- ═══ cancel an unpaid order: points back ═══
select bm.order('b', 'c01', 40);
select bm.as_user(bm.u('c01')); select public.order_use_points(bm.code('b'), 10000); select bm.as_db();
select bm.ok(bm.pts('c01') = 20000 and (bm.o('b')).total = 30, '10000 points = $10 off a $40 order');
update public.orders set status = 'cancelled' where id = bm.id('b');
select bm.ok(bm.pts('c01') = 30000, 'cancelled unpaid order: points back');

-- ═══ cap and other rules ═══
select bm.order('c', 'c01', 10);
select bm.as_user(bm.u('c01'));
select bm.ok((public.order_points_quote(bm.code('c'))->>'max_points')::int = 5000, '$10 order: at most 50% = 5000 points');
select bm.fails($q$select public.order_use_points(bm.code('c'), 6000)$q$, 'at most 5000');
select bm.as_db();
-- a payment already started at the provider blocks it
insert into public.payments(order_id, provider, mode, amount, status, provider_txn) values (bm.id('c'), 'paypal', 'sandbox', 10, 'pending', 'TXN1');
select bm.as_user(bm.u('c01'));
select bm.fails($q$select public.order_use_points(bm.code('c'), 100)$q$, 'cannot be used');
select bm.as_db();
-- marketplace orders can not use boosting points yet
select bm.order('m', 'c01', 40, 'market');
select bm.as_user(bm.u('c01'));
select bm.fails($q$select public.order_use_points(bm.code('m'), 100)$q$, 'cannot be used|only be used on boosting');
select bm.as_db();
-- not signed in
select bm.as_user(bm.u('c02'));
select bm.fails($q$select public.order_use_points('NOPE', 100)$q$, 'not in your account|cannot be used');
select bm.as_db();
set role anon;
select bm.fails($q$select public.order_use_points('PC-A000', 100)$q$, 'permission denied');
reset role;
rollback;

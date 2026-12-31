-- Test (sandbox) payments are only for the owner and Payments admins (55_test_payments_admins_only.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists pt; grant usage on schema pt to anon, authenticated, service_role;
create or replace function pt.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function pt.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function pt.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function pt.as_anon() returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function pt.as_db() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claims', '', false); end $$;
create or replace function pt.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema pt to anon, authenticated, service_role;

-- 551 client, 552 Payments admin, 553 Orders admin (no Payments)
insert into auth.users(id, email, email_confirmed_at) select pt.u(n), 'pt' || n || '@x.test', now() from unnest(array['551', '552', '553']) n;
insert into public.platform_roles(user_id, role, perms) values (pt.u('552'), 'admin', array['payments']), (pt.u('553'), 'admin', array['orders']);
insert into public.orders(id, code, team_id, customer_name, client_id, items, total, status, payment_status, game_name)
  select pt.u('55' || x.n), 'GH-PT0000' || x.n, (select id from public.teams where is_host limit 1), 'PT', pt.u(x.c), '[]', 20, 'pending', 'unpaid', 'WoW'
    from (values ('01', '551'), ('02', '552'), ('03', '553')) x(n, c);
update public.payment_settings set paypal_on = true, paypal_mode = 'sandbox', crypto_on = false, crypto_mode = 'sandbox', site_url = 'https://shop.test', manual_on = true;

-- 1. who sees the button
select pt.as_anon();
select pt.ok(public.payment_config() @> '{"paypal": false, "crypto": false, "test": false, "manual": true}' and public.payment_config() ? 'manual_text', 'a visitor sees no test button, only "pay by hand"');
select pt.as_user(pt.u('551'));
select pt.ok(public.payment_config() @> '{"paypal": false, "test": false}' and public.order_payments('GH-PT000001') -> 'config' @> '{"paypal": false}', 'a client neither, also on the order page');
select pt.expect_error($q$select public.payment_start('GH-PT000001', 'paypal')$q$, 'being tested');
select pt.expect_error(format($q$select public.payment_tester(%L)$q$, pt.u('551')), 'permission denied');
select pt.as_user(pt.u('553'));
select pt.ok(public.payment_config() @> '{"paypal": false}', 'an admin without Payments neither');
select pt.expect_error($q$select public.payment_start('GH-PT000003', 'paypal')$q$, 'being tested');
select pt.as_user(pt.u('552'));
select pt.ok(public.payment_config() @> '{"paypal": true, "test": true}', 'a Payments admin sees it');
select pt.ok(public.payment_start('GH-PT000002', 'paypal') ? 'ticket', 'and can pay their own test order');
select pt.expect_error($q$select public.payment_start('GH-PT000001', 'paypal')$q$, 'not found');

-- 2. test money
select pt.as_db();
select pt.ok(public.payment_record('paypal', (select id from public.payments where order_id = pt.u('5502')), 'R2', 'paid', 'C2', 20, 'USD', '{}') ->> 'status' = 'paid', 'recorded');
select pt.ok((select payment_status from public.orders where id = pt.u('5502')) = 'paid', 'the admin''s test order is paid');
-- a client's attempt from before this file finishes late: written down, but the order stays unpaid
insert into public.payments(id, order_id, client_id, provider, mode, amount, status) values (pt.u('5591'), pt.u('5501'), pt.u('551'), 'paypal', 'sandbox', 20, 'pending');
select public.payment_record('paypal', pt.u('5591'), 'R1', 'paid', 'C1', 20, 'USD', '{}');
select pt.ok((select payment_status from public.orders where id = pt.u('5501')) = 'unpaid', 'test money does not pay a client''s order');
select pt.ok(exists (select 1 from public.order_events where order_id = pt.u('5501') and detail like 'A TEST payment arrived%'), 'and it is written on the order');

-- 3. live mode is as before, for everybody
update public.payment_settings set paypal_mode = 'live';
select pt.as_anon();
select pt.ok(public.payment_config() @> '{"paypal": true, "test": false}', 'live: visitors see the button');
select pt.as_user(pt.u('551'));
select pt.ok(public.payment_start('GH-PT000001', 'paypal') ? 'ticket', 'live: a client can pay');
select pt.as_db();
select public.payment_record('paypal', (select id from public.payments where order_id = pt.u('5501') and mode = 'live'), 'R3', 'paid', 'C3', 20, 'USD', '{}');
select pt.ok((select payment_status from public.orders where id = pt.u('5501')) = 'paid', 'live: the order is paid');
rollback;

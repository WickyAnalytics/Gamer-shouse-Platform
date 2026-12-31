-- Phase 6B (17_payments.sql): online payments. Who can start, claim and record payments; amounts come from the order.
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tp; grant usage on schema tp to anon, authenticated, service_role;
create or replace function tp.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tp.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tp.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tp.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tp.as_service() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"service_role"}', false); set role service_role; end $$;
create or replace function tp.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tp to anon, authenticated, service_role;
create table tp.box (k text primary key, v text); grant all on tp.box to anon, authenticated, service_role;
create or replace function tp.v(k text) returns text language sql stable as $$ select v from tp.box where box.k = $1 $$;
create or replace function tp.put(k text, v text) returns void language sql as $$ insert into tp.box values (k, v) on conflict (k) do update set v = excluded.v $$;
grant execute on function tp.v(text), tp.put(text, text) to anon, authenticated, service_role;

-- p1 client, p2 another client, pp payments admin, pc content admin
insert into auth.users(id, email) values (tp.u('91'), 'payer@x.test'), (tp.u('92'), 'other@x.test'), (tp.u('93'), 'money@x.test'), (tp.u('94'), 'words@x.test');
insert into public.platform_roles(user_id, role, perms) values (tp.u('93'), 'admin', '{payments}'), (tp.u('94'), 'admin', '{content}');
insert into public.orders(id, code, team_id, customer_name, email, client_id, items, total, status, payment_status, game_name) values
  (tp.u('b1'), 'GH-PAYME001', (select id from public.teams where is_host limit 1), 'Pat Payer', 'payer@x.test', tp.u('91'), '[]', 49.50, 'pending', 'unpaid', 'WoW'),
  (tp.u('b2'), 'GH-GUESTPAY', (select id from public.teams where is_host limit 1), 'Gail Guest', 'g@x.test', null, '[]', 20, 'pending', 'unpaid', 'WoW'),
  (tp.u('b3'), 'GH-QUOTE001', (select id from public.teams where is_host limit 1), 'Pat Payer', 'payer@x.test', tp.u('91'), '[]', 0, 'pending', 'unpaid', 'WoW'),
  (tp.u('b4'), 'GH-CANCELPY', (select id from public.teams where is_host limit 1), 'Pat Payer', 'payer@x.test', tp.u('91'), '[]', 10, 'pending', 'unpaid', 'WoW');
update public.orders set status = 'cancelled' where id = tp.u('b4');
update public.payment_settings set paypal_on = false, crypto_on = false, site_url = null, manual_on = true;

-- 1. no table access for anyone but staff with Payments (read only)
select tp.as_anon();
select tp.expect_error($q$select * from public.payments$q$, 'permission denied');
select tp.expect_error($q$select * from public.payment_events$q$, 'permission denied');
select tp.expect_error($q$select * from public.payment_settings$q$, 'permission denied');
select tp.expect_error($q$select public.payment_record('paypal', null, 'X', 'paid', 'T', 49.5, 'USD', '{}')$q$, 'permission denied');
select tp.expect_error($q$select public.payment_claim(gen_random_uuid(), 'x')$q$, 'permission denied');
select tp.as_user(tp.u('91'));
select tp.expect_error($q$select * from public.payments$q$, 'permission denied');
select tp.expect_error($q$select public.payment_record('paypal', null, 'X', 'paid', 'T', 49.5, 'USD', '{}')$q$, 'permission denied');
select tp.expect_error($q$select public.payment_opened(gen_random_uuid(), 'x', 'https://x')$q$, 'permission denied');
select tp.expect_error($q$select public.payment_settings_save('{"paypal_on":true}')$q$, 'Payments permission');
select tp.ok((select count(*) from public.payment_settings) = 0, 'a client sees no settings row (policy)');

-- 2. settings: Payments permission only, https site address required to switch a method on, audited
select tp.as_user(tp.u('94'));
select tp.expect_error($q$select public.payment_settings_save('{"paypal_on":true}')$q$, 'Payments permission');
select tp.as_user(tp.u('93'));
select tp.expect_error($q$select public.payment_settings_save('{"paypal_on":true}')$q$, 'site address');
select tp.expect_error($q$select public.payment_settings_save('{"site_url":"http://shop.test"}')$q$, 'https');
select tp.expect_error($q$select public.payment_settings_save('{"site_url":"https://shop.test/#/"}')$q$, '#');
select public.payment_settings_save('{"site_url":"https://shop.test/store/","paypal_on":true,"crypto_on":true,"paypal_mode":"live","crypto_mode":"live"}');   -- 55: test mode is for admins only, see test_payment_test_mode.sql
select tp.ok((public.payment_settings_get()->>'site_url') = 'https://shop.test/store', 'trailing slash removed');
select tp.ok((select count(*) from public.payment_settings) = 1, 'payments admin reads the settings row');
reset role;
select tp.ok(exists (select 1 from public.audit_log where action = 'payment_settings'), 'settings change audited');

-- 3. config and the order page
select tp.as_anon();
select tp.ok((public.payment_config()->>'paypal')::boolean and (public.payment_config()->>'crypto')::boolean and not (public.payment_config()->>'test')::boolean, 'config: both on, live mode');
select tp.expect_error($q$select public.order_payments('GH-PAYME001')$q$, 'not found');           -- account order: visitors can't see it
select tp.ok((public.order_payments('GH-GUESTPAY')->>'can_pay')::boolean, 'guest order with its code can be paid');
select tp.as_user(tp.u('92'));
select tp.expect_error($q$select public.payment_start('GH-PAYME001', 'paypal')$q$, 'not found');   -- another client's order
select tp.as_user(tp.u('91'));
select tp.ok((public.order_payments('GH-PAYME001')->>'amount')::numeric = 49.50, 'order page shows the database total');
select tp.ok(not (public.order_payments('GH-QUOTE001')->>'can_pay')::boolean, 'quote orders (no price yet) can''t be paid online');
select tp.expect_error($q$select public.payment_start('GH-QUOTE001', 'paypal')$q$, 'can''t be paid');
select tp.expect_error($q$select public.payment_start('GH-CANCELPY', 'paypal')$q$, 'can''t be paid');
select tp.expect_error($q$select public.payment_start('GH-PAYME001', 'cash')$q$, 'Pick a payment');

-- 4. start → claim (once) → opened → paid
select tp.put('s1', public.payment_start('GH-PAYME001', 'paypal')::text);
reset role;
select tp.ok((select amount from public.payments where id = (tp.v('s1')::jsonb->>'payment')::uuid) = 49.50, 'amount copied from the order, not the browser');
select tp.ok((select ticket_hash from public.payments where id = (tp.v('s1')::jsonb->>'payment')::uuid) <> (tp.v('s1')::jsonb->>'ticket'), 'only the key''s fingerprint is stored');
select tp.as_service();
select tp.expect_error(format($q$select public.payment_claim(%L, 'wrong')$q$, tp.v('s1')::jsonb->>'payment'), 'expired');
select tp.put('c1', public.payment_claim((tp.v('s1')::jsonb->>'payment')::uuid, tp.v('s1')::jsonb->>'ticket')::text);
select tp.ok(tp.v('c1')::jsonb->>'amount' = '49.50' and tp.v('c1')::jsonb->>'site_url' = 'https://shop.test/store' and tp.v('c1')::jsonb->>'mode' = 'live', 'claim returns amount, site and mode');
select tp.expect_error(format($q$select public.payment_claim(%L, %L)$q$, tp.v('s1')::jsonb->>'payment', tp.v('s1')::jsonb->>'ticket'), 'expired');   -- one time only
select public.payment_opened((tp.v('s1')::jsonb->>'payment')::uuid, 'PAYPAL-ORDER-1', 'https://www.sandbox.paypal.com/checkoutnow?token=PAYPAL-ORDER-1');
-- a smaller amount or another currency is never "paid"
select tp.ok(public.payment_record('paypal', null, 'PAYPAL-ORDER-1', 'paid', 'CAP-1', 10, 'USD', '{}')->>'status' = 'partial', 'too little money → partial');
reset role;
select tp.ok((select payment_status from public.orders where id = tp.u('b1')) = 'unpaid', 'order stays unpaid after a partial payment');
select tp.ok(exists (select 1 from public.order_events where order_id = tp.u('b1') and detail like '%does not match the order total%'), 'partial payment noted on the order');
select tp.as_service();
select tp.ok(public.payment_record('paypal', null, 'PAYPAL-ORDER-1', 'paid', 'CAP-1', 49.50, 'EUR', '{}')->>'status' = 'partial', 'wrong currency → partial');
select tp.ok(public.payment_record('paypal', null, 'PAYPAL-ORDER-1', 'paid', 'CAP-1', 49.50, 'USD', '{"event":"x"}')->>'status' = 'paid', 'full amount in USD → paid');
reset role;
select tp.ok((select payment_status from public.orders where id = tp.u('b1')) = 'paid', 'the order is now paid');
select tp.ok((select paid_at from public.orders where id = tp.u('b1')) is not null, 'paid_at set by the order rules');
select tp.ok(exists (select 1 from public.order_events where order_id = tp.u('b1') and detail like 'Paid online (PayPal) $49.50'), 'order event written');
select tp.ok(exists (select 1 from public.order_events where order_id = tp.u('b1') and detail = 'Unpaid → Paid'), 'the usual order trigger ran (Discord message and event)');
select tp.as_service();
-- a late "pending" does not undo it; an unknown reference is logged, not applied; a wrong reference is refused
select tp.ok(public.payment_record('paypal', null, 'PAYPAL-ORDER-1', 'pending', null, null, null, '{}')->>'ignored' = 'true', 'late pending ignored');
select tp.ok(public.payment_record('paypal', null, 'NOPE', 'paid', 'X', 49.5, 'USD', '{}')->>'ok' = 'false', 'unknown payment not applied');
select tp.expect_error(format($q$select public.payment_record('paypal', %L, 'OTHER-REF', 'paid', 'X', 49.5, 'USD', '{}')$q$, tp.v('s1')::jsonb->>'payment'), 'mismatch');
select tp.ok(public.payment_record('crypto', (tp.v('s1')::jsonb->>'payment')::uuid, null, 'paid', 'X', 49.5, 'USD', '{}')->>'ok' = 'false', 'a PayPal payment can''t be paid by a crypto message');
-- refund from PayPal → order refunded
select tp.ok(public.payment_record('paypal', null, 'PAYPAL-ORDER-1', 'refunded', 'CAP-1', 49.50, 'USD', '{}')->>'status' = 'refunded', 'refund recorded');
reset role;
select tp.ok((select payment_status from public.orders where id = tp.u('b1')) = 'refunded', 'order marked refunded');

-- 5. a paid order can't be paid again; a new attempt closes the old unfinished one
select tp.as_anon();
select tp.put('g1', public.payment_start('GH-GUESTPAY', 'crypto')::text);
select tp.put('g2', public.payment_start('GH-GUESTPAY', 'crypto')::text);
reset role;
select tp.ok((select status from public.payments where id = (tp.v('g1')::jsonb->>'payment')::uuid) = 'cancelled', 'older attempt closed');
select tp.as_service();
select public.payment_claim((tp.v('g2')::jsonb->>'payment')::uuid, tp.v('g2')::jsonb->>'ticket');
select public.payment_opened((tp.v('g2')::jsonb->>'payment')::uuid, '5077125051', 'https://nowpayments.io/payment/?iid=5077125051');
select tp.ok(public.payment_record('crypto', (tp.v('g2')::jsonb->>'payment')::uuid, '5077125051', 'paid', '4409701815', 20, 'usd', '{}')->>'status' = 'paid', 'crypto paid (currency case-insensitive)');
-- the closed attempt still gets money (client paid the old page): recorded, order already paid → warning
select public.payment_opened((tp.v('g1')::jsonb->>'payment')::uuid, 'OLD-INV', 'https://x');
select tp.ok(public.payment_record('crypto', (tp.v('g1')::jsonb->>'payment')::uuid, null, 'paid', 'P2', 20, 'USD', '{}')->>'status' = 'paid', 'second payment recorded');
reset role;
select tp.ok(exists (select 1 from public.order_events where order_id = tp.u('b2') and detail like 'A second online payment%'), 'double payment flagged on the order');
select tp.as_anon();
select tp.expect_error($q$select public.payment_start('GH-GUESTPAY', 'crypto')$q$, 'already paid');
select tp.ok(jsonb_array_length(public.order_payments('GH-GUESTPAY')->'payments') = 2, 'the order page lists the attempts');
select tp.ok(not (public.order_payments('GH-GUESTPAY')->'payments'->0 ? 'ref'), 'no provider references shown to the client');

-- 6. methods switched off → refused; staff list
select tp.as_user(tp.u('93'));
select public.payment_settings_save('{"crypto_on":false}');
select tp.as_user(tp.u('91'));
select tp.expect_error($q$select public.payment_start('GH-QUOTE001', 'crypto')$q$, 'switched off');
select tp.as_user(tp.u('93'));
select tp.ok(jsonb_array_length(public.payments_admin('all', 'GH-GUESTPAY')) = 2, 'payments admin finds payments by order code');
select tp.ok(jsonb_array_length(public.payments_admin('all', '5077125051')) = 1, 'payments admin finds a payment by provider reference');
select tp.as_user(tp.u('94'));
select tp.expect_error($q$select public.payments_admin()$q$, 'Payments permission');
select tp.expect_error($q$select * from public.payments$q$, 'permission denied');
-- 7. too many attempts
reset role;
insert into public.orders(id, code, team_id, customer_name, email, client_id, items, total, status, payment_status, game_name) values
  (tp.u('b5'), 'GH-MANYTRY1', (select id from public.teams where is_host limit 1), 'Pat Payer', 'payer@x.test', tp.u('91'), '[]', 5, 'pending', 'unpaid', 'WoW');
select tp.as_user(tp.u('93')); select public.payment_settings_save('{"crypto_on":true}');
select tp.as_user(tp.u('91'));
do $$ begin for i in 1..10 loop perform public.payment_start('GH-MANYTRY1', 'paypal'); end loop; end $$;
select tp.expect_error($q$select public.payment_start('GH-MANYTRY1', 'paypal')$q$, 'Too many');
reset role;
rollback;

-- No $0 orders for services without a fixed price (21_no_zero_orders.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists nz; grant usage on schema nz to anon, authenticated, service_role;
create or replace function nz.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function nz.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function nz.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function nz.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function nz.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema nz to anon, authenticated, service_role;
create table nz.box (k text primary key, v text); grant all on nz.box to anon, authenticated, service_role;
create or replace function nz.v(k text) returns text language sql stable as $$ select v from nz.box where box.k = $1 $$;
grant execute on function nz.v(text) to anon, authenticated, service_role;

-- people: a chat agent with Chat only, an admin with Chat + Orders
insert into auth.users(id, email, email_confirmed_at) values (nz.u('211'), 'agent@x.test', now()), (nz.u('212'), 'quoter@x.test', now());
insert into public.platform_roles(user_id, role, perms) values (nz.u('211'), 'admin', '{chat}'), (nz.u('212'), 'admin', '{chat,orders}');
-- a game, one priced service and one without a price
insert into public.items(team_id, kind, data, visible) values
  ((select id from public.teams where is_host limit 1), 'game', '{"slug":"zgame","name":"Z Game"}', true),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"zgame","category":"Boost","title":"Priced Boost","price":"30"}', true),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"zgame","category":"Boost","title":"Custom Coaching","price":"from $50","options":["Mode: Selfplay | Piloted +15"]}', true);
insert into nz.box values ('priced', (select id::text from public.items where data->>'title' = 'Priced Boost')),
                          ('quote', (select id::text from public.items where data->>'title' = 'Custom Coaching'));
update public.chat_settings set bot = 'off';
insert into public.chat_threads(guest_name, guest_email, token_hash, status) values ('Quote Client', 'qc@x.test', 'nz-token', 'assigned');
insert into nz.box values ('thread', (select id::text from public.chat_threads where token_hash = 'nz-token'));

-- 1. a customer can still order a priced service
select nz.as_anon();
insert into nz.box values ('o1', public.create_order('gamers-house', 'zgame', 'Client', 'c#1', null, format('[{"id":"%s","qty":2}]', nz.v('priced'))::jsonb, null, null));
reset role;
select nz.ok((select total = 60 from public.orders where code = nz.v('o1')), 'priced order total 60');

-- 2. a customer can't order a service without a price, alone or next to a priced one
select nz.as_anon();
select nz.expect_error(format($q$select public.create_order('gamers-house', 'zgame', 'Client', 'c#1', null, '[{"id":"%s","qty":1}]', null, null)$q$, nz.v('quote')), 'no fixed price');
select nz.expect_error(format($q$select public.create_order('gamers-house', 'zgame', 'Client', 'c#1', null, '[{"id":"%s","qty":1},{"id":"%s","qty":1}]', null, null)$q$, nz.v('priced'), nz.v('quote')), 'no fixed price');
-- 3. a request without services (homepage form) still works
insert into nz.box values ('o2', public.create_order('gamers-house', 'zgame', 'Client', 'c#1', null, '[]', 'please help me with a custom thing', null));
reset role;
select nz.ok((select count(*) = 1 from public.orders where code = nz.v('o2')), 'request without services accepted');

-- 4. a chat agent without Orders/Catalog can't set a price, and can't create a $0 order either
select nz.as_user(nz.u('211'));
select nz.expect_error(format($q$select public.chat_quote_order('%s', '[{"id":"%s","qty":1,"game":"zgame"}]', 80)$q$, nz.v('thread'), nz.v('quote')), 'Orders or Catalog');
select nz.expect_error(format($q$select public.chat_create_order('%s', '[{"id":"%s","qty":1,"game":"zgame"}]', '')$q$, nz.v('thread'), nz.v('quote')), 'no fixed price');
-- a session flag alone gives no price: the trigger checks the permission again
select set_config('app.quote_price', '1', false);
select nz.expect_error(format($q$select public.chat_create_order('%s', '[{"id":"%s","qty":1,"game":"zgame"}]', '')$q$, nz.v('thread'), nz.v('quote')), 'no fixed price');
select set_config('app.quote_price', '', false);
reset role;

-- 5. an admin with Orders sets the price in chat: order priced, pay-first, history line, flag cleared
select nz.as_user(nz.u('212'));
select nz.expect_error(format($q$select public.chat_quote_order('%s', '[{"id":"%s","qty":1,"game":"zgame"}]', 0)$q$, nz.v('thread'), nz.v('quote')), 'price between');
insert into nz.box values ('o3', public.chat_quote_order(nz.v('thread')::uuid, format('[{"id":"%s","qty":2,"opts":["Piloted"],"game":"zgame"}]', nz.v('quote'))::jsonb, 75, 'agreed in chat'));
select nz.ok(coalesce(current_setting('app.quote_price', true), '') = '', 'quote flag cleared after the order');
reset role;
select nz.ok((select total = 150 and subtotal = 150 and payment_plan = 'upfront' and payment_status = 'unpaid' from public.orders where code = nz.v('o3')), 'quoted order: 2 x 75 = 150, pay-first');
select nz.ok((select (items->0->>'price')::numeric = 75 and (items->0->>'quoted')::boolean from public.orders where code = nz.v('o3')), 'line carries the quoted price');
select nz.ok((select count(*) = 1 from public.order_events e join public.orders o on o.id = e.order_id where o.code = nz.v('o3') and e.kind = 'quote' and e.detail ~ '75.00'), 'history line written');

-- 6. imported history is never blocked
insert into public.orders(code, team_id, customer_name, items, total, imported)
  values ('IMP-NZ1', (select id from public.teams where is_host limit 1), 'Old', '[{"title":"Old thing","qty":1,"price":null}]', 0, true);
select nz.ok((select count(*) = 1 from public.orders where code = 'IMP-NZ1'), 'imported order kept');

rollback;

-- Turnstile passes (08_turnstile.sql). Runs on the local test database only (see run.sh).
\set ON_ERROR_STOP 1
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tst; grant usage on schema tst to anon, authenticated, service_role;
create or replace function tst.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tst.as_role(r text, uid text default null) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', r, 'sub', uid)::text, false); execute format('set role %I', r); end $$;
create or replace function tst.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
grant execute on all functions in schema tst to anon, authenticated, service_role;
create table if not exists tst.box (k text primary key, v text); grant all on tst.box to anon, authenticated, service_role;
-- client user (not staff)
insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000000c1', 'client@example.com') on conflict do nothing;

-- 1. switched off: a customer can order directly, like v7
select tst.as_role('anon');
select tst.ok(public.create_order('gamers-house', null, 'Guest', 'guest#1', null, '[]'::jsonb, 'Need help with a raid', 'after') is not null, 'order works while off');
reset role;

-- 2. only a platform admin can switch it on, and only with keys
select tst.as_role('authenticated', '00000000-0000-0000-0000-0000000000c1');
select tst.expect_error($q$select public.set_turnstile('0x4AAAAAAAtestkey', '0x4AAAAAAAsecretkey', true, true)$q$, 'Platform admins only|Settings permission');
reset role;
select tst.as_role('authenticated', '00000000-0000-0000-0000-00000000000a');
select tst.expect_error($q$select public.set_turnstile('0x4AAAAAAAtestkey', null, true, true)$q$, 'secret key before');
select tst.ok((public.set_turnstile('0x4AAAAAAAtestkey', '0x4AAAAAAAsecretkey', true, true) ->> 'forms')::boolean, 'admin turned it on');
-- staff (the owner) can still create orders without a pass (imports, manual orders)
select tst.ok(public.create_order('gamers-house', null, 'Owner manual', 'own#1', null, '[]'::jsonb, 'Manual order by staff', 'after') is not null, 'staff skip the check');
reset role;

-- 3. public config never exposes the secret
do $$ begin if public.turnstile_config()::text ~ 'secretkey' then raise exception 'secret leaked in turnstile_config'; end if; end $$;

-- 4. switched on: direct create_order is refused for customers, signed in or not
select tst.as_role('anon');
select tst.expect_error($q$select public.create_order('gamers-house', null, 'Bot', 'bot#1', null, '[]'::jsonb, 'spam spam spam', 'after')$q$, 'anti-spam');
select tst.expect_error($q$select public.create_order_checked(null, 'gamers-house', null, 'Bot', 'bot#1', null, '[]'::jsonb, 'spam spam spam', 'after')$q$, 'anti-spam');
select tst.expect_error($q$select public.create_order_checked('6d1f5b3e-0000-4000-8000-000000000000', 'gamers-house', null, 'Bot', 'bot#1', null, '[]'::jsonb, 'spam spam spam', 'after')$q$, 'expired');
-- customers cannot mint passes or read them
select tst.expect_error($q$select public.captcha_issue('order')$q$, 'permission denied');
select tst.expect_error($q$select public.captcha_use('6d1f5b3e-0000-4000-8000-000000000000', 'order')$q$, 'permission denied');
select tst.expect_error($q$select public.captcha_secret()$q$, 'permission denied');
select tst.expect_error($q$select * from public.captcha_passes$q$, 'permission denied');
reset role;
select tst.as_role('authenticated', '00000000-0000-0000-0000-0000000000c1');
select tst.expect_error($q$select public.create_order('gamers-house', null, 'Client', 'c#1', null, '[]'::jsonb, 'signed in but no pass', 'after')$q$, 'anti-spam');
reset role;

-- 5. a pass from the Edge Function (service role) works once, only for its action
select tst.as_role('service_role');
insert into tst.box values ('p1', public.captcha_issue('order')::text), ('p2', public.captcha_issue('chat')::text), ('p3', public.captcha_issue('chat')::text);
reset role;
select tst.as_role('anon');
insert into tst.box select 'code', public.create_order_checked((select v from tst.box where k = 'p1'), 'gamers-house', null, 'Real person', 'real#1', null, '[]'::jsonb, 'Please boost my character', 'after');
select tst.expect_error(format($q$select public.create_order_checked(%L, 'gamers-house', null, 'Replay', 'r#1', null, '[]'::jsonb, 'replayed pass', 'after')$q$, (select v from tst.box where k = 'p1')), 'expired');
select tst.expect_error(format($q$select public.create_order_checked(%L, 'gamers-house', null, 'Wrong', 'w#1', null, '[]'::jsonb, 'chat pass used for order', 'after')$q$, (select v from tst.box where k = 'p2')), 'expired');

-- 6. chat: the first client message needs a pass, later ones do not
select tst.expect_error(format($q$select public.post_order_message(%L, 'hello')$q$, (select v from tst.box where k = 'code')), 'anti-spam');
select tst.expect_error(format($q$select public.post_order_message_checked(null, %L, 'hello')$q$, (select v from tst.box where k = 'code')), 'anti-spam');
select public.post_order_message_checked((select v from tst.box where k = 'p3'), (select v from tst.box where k = 'code'), 'hello, first message');
select public.post_order_message_checked(null, (select v from tst.box where k = 'code'), 'second message, no pass needed');
reset role;
do $$ begin if (select count(*) from public.order_messages m join public.orders o on o.id = m.order_id where o.code = (select v from tst.box where k = 'code')) <> 2 then raise exception 'expected 2 chat messages'; end if; end $$;

-- 7. expired passes are refused
select tst.as_role('service_role'); insert into tst.box values ('p4', public.captcha_issue('order')::text); reset role;
update public.captcha_passes set created_at = now() - interval '11 minutes' where id = (select v from tst.box where k = 'p4')::uuid;
select tst.as_role('anon');
select tst.expect_error(format($q$select public.create_order_checked(%L, 'gamers-house', null, 'Late', 'l#1', null, '[]'::jsonb, 'too late pass', 'after')$q$, (select v from tst.box where k = 'p4')), 'expired');
reset role;

-- 8. switching it off again restores v7 behaviour
select tst.as_role('authenticated', '00000000-0000-0000-0000-00000000000a');
select tst.ok((public.set_turnstile('0x4AAAAAAAtestkey', '', false, false) ->> 'forms')::boolean = false, 'admin turned it off');
reset role;
select tst.as_role('anon');
select tst.ok(public.create_order('gamers-house', null, 'Guest again', 'g#2', null, '[]'::jsonb, 'Works when off', 'after') is not null, 'order works after switching off');
reset role;
drop schema tst cascade;

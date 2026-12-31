-- Payment comes before the work (19_pay_first.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists pf; grant usage on schema pf to anon, authenticated, service_role;
create or replace function pf.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function pf.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function pf.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function pf.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function pf.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema pf to anon, authenticated, service_role;
create table pf.box (k text primary key, v text); grant all on pf.box to anon, authenticated, service_role;
create or replace function pf.v(k text) returns text language sql stable as $$ select v from pf.box where box.k = $1 $$;
grant execute on function pf.v(text) to anon, authenticated, service_role;

insert into auth.users(id, email, email_confirmed_at) values (pf.u('191'), 'pflead@x.test', now()), (pf.u('192'), 'pfboost@x.test', now());
insert into public.team_members(team_id, user_id, role, display_name)
  select t.id, x.uid, x.role, x.name from public.teams t, (values (pf.u('191'), 'admin', 'Pay Lead'), (pf.u('192'), 'booster', 'Pay Booster')) x(uid, role, name)
  where t.is_host;

-- 1. a new order is pay-first even when the browser asks for "after"
select pf.as_anon();
insert into pf.box values ('o1', public.create_order('gamers-house', 'wow', 'Pay Client', 'pc#1', null, '[]', 'order one please', 'after'));
insert into pf.box values ('o2', public.create_order('gamers-house', 'wow', 'Pay Client', 'pc#1', null, '[]', 'order two please', null));
reset role;
insert into pf.box select 'id' || right(k, 1), (select id::text from public.orders where code = v) from pf.box where k in ('o1', 'o2');
update public.orders set total = 40 where code in (pf.v('o1'), pf.v('o2'));
select pf.ok((select bool_and(payment_plan = 'upfront' and payment_status = 'unpaid') from public.orders where code in (pf.v('o1'), pf.v('o2'))), 'new orders are pay-first');

-- 2. a booster can't see or start an unpaid order
select pf.as_user(pf.u('192'));
select pf.ok((select count(*) from public.orders where code = pf.v('o1')) = 0, 'unpaid order hidden from the open job list');
select pf.expect_error(format($q$select public.start_job(%L)$q$, pf.v('id1')), 'not paid yet');
reset role;

-- 48: a direct change that finds no row (the person can't read the order), so nothing is written
create or replace function pf.no_row(q text) returns void language plpgsql as $$ declare n int; begin execute q; get diagnostics n = row_count; if n <> 0 then raise exception 'expected no row, but % changed: %', n, q; end if; end $$;
grant execute on function pf.no_row(text) to authenticated;

-- 3. the team leader can't start or complete it either, but can assign it in advance
select pf.as_user(pf.u('191'));
select pf.no_row(format($q$update public.orders set status = 'in_progress' where code = %L$q$, pf.v('o1')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
select pf.no_row(format($q$update public.orders set status = 'completed' where code = %L$q$, pf.v('o1')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
select pf.expect_error(format($q$select public.start_job(%L)$q$, pf.v('id1')), 'not paid yet');
select pf.no_row(format($q$update public.orders set assigned_to = %L, assigned_name = 'Pay Booster' where code = %L$q$, pf.u('192'), pf.v('o2')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
reset role;
select pf.as_user(pf.u('0a')); select public.admin_assign(pf.v('id2')::uuid, pf.u('192'), 'in advance'); reset role;
select pf.ok((select status = 'pending' from public.orders where code = pf.v('o1')), 'order one still pending');
select pf.ok((select assigned_to = pf.u('192') and status = 'pending' from public.orders where code = pf.v('o2')), 'order two assigned but not started');
select pf.as_user(pf.u('192'));
select pf.expect_error(format($q$select public.start_job(%L)$q$, pf.v('id2')), 'not paid yet');
reset role;

-- 4. Discord "Start" on an unpaid order: a clear answer, nothing changes
insert into public.profiles(user_id, display_name) values (pf.u('191'), 'Pay Lead') on conflict (user_id) do nothing;
update public.profiles set discord_id = '191191191191191191' where user_id = pf.u('191');
select pf.ok((select (r->>'ok')::boolean = false and r->>'error' ~* 'not paid yet' from (select public.discord_order_action(pf.v('id1')::uuid, 'start', '191191191191191191') r) x), 'Discord Start refuses unpaid');
select pf.ok((select status = 'pending' from public.orders where code = pf.v('o1')), 'still pending after Discord');
select pf.ok(public.discord_order_payload(pf.v('id1')::uuid)->'message'->'embeds'->0->>'title' ~* 'waiting for payment', 'Discord title says waiting for payment');

-- 5. once paid (webhook or leader), the booster sees it and starts it
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
update public.orders set payment_status = 'paid' where code = pf.v('o1');
select set_config('request.jwt.claims', '', false);
select pf.ok(public.discord_order_payload(pf.v('id1')::uuid)->'message'->'embeds'->0->>'title' ~* 'paid' and public.discord_order_payload(pf.v('id1')::uuid)->'message'->'embeds'->0->>'title' !~* 'waiting', 'Discord title says paid');
-- (27_job_board.sql: open jobs are on the job board, not readable as orders (SEC-5), and in 'apply' mode an admin picks
--  the booster; here the owner assigns it, then the booster starts it)
-- discord_order_action (section 4) set request.jwt.claim.sub for the rest of this transaction: clear it
select set_config('request.jwt.claim.sub', '', false);
select pf.as_user(pf.u('192'));
select pf.ok((select count(*) from public.orders where code = pf.v('o1')) = 0, 'paid open order is not readable as an order (job board only)');
reset role;
select pf.as_user(pf.u('0a')); select public.admin_assign(pf.v('id1')::uuid, pf.u('192'), 'picked'); reset role;
select pf.as_user(pf.u('192'));
select public.start_job(pf.v('id1')::uuid);
reset role;
-- (20_closeout.sql: only an admin completes, after checking proof; here the database itself completes it)
select set_config('request.jwt.claims', '', false), set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claim.role', '', false);
update public.orders set status = 'completed' where code = pf.v('o1');
select pf.ok((select status = 'completed' from public.orders where code = pf.v('o1')), 'paid order started and completed');
select pf.as_user(pf.u('191'));
select pf.no_row(format($q$update public.orders set payment_status = 'paid' where code = %L$q$, pf.v('o2')));   -- 48: the leader reads no order row
reset role;
select pf.as_user(pf.u('0a')); select public.admin_mark_paid(pf.v('id2')::uuid, 'paid by bank transfer'); reset role;
insert into public.profiles(user_id, display_name) values (pf.u('0a'), 'Owner') on conflict (user_id) do nothing;
update public.profiles set discord_id = '190190190190190190' where user_id = pf.u('0a');
select pf.ok((select r->>'error' ~* 'Only the booster' from (select public.discord_order_action(pf.v('id2')::uuid, 'start', '191191191191191191') r) x), 'the leader cannot start somebody else''s job');
select set_config('request.jwt.claim.sub', '', false);
select pf.ok((select (r->>'ok')::boolean from (select public.discord_order_action(pf.v('id2')::uuid, 'start', '190190190190190190') r) x), 'Discord Start works once paid');   -- 50, changed on purpose: the owner, not the team leader
select pf.ok((select status = 'in_progress' from public.orders where code = pf.v('o2')), 'order two in progress');

-- 6. a refund while work runs is allowed; reopening a cancelled unpaid order straight into work is not
-- the refund itself comes from the dispute or the payment provider (not tested here): set it as the database
update public.orders set payment_status = 'refunded' where code = pf.v('o2');
select set_config('request.jwt.claims', '', false), set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claim.role', '', false);
update public.orders set status = 'completed' where code = pf.v('o2');   -- the database itself (20_closeout.sql: leaders can't complete)
select pf.as_user(pf.u('0a'));
select public.admin_reopen(pf.v('id2')::uuid, 'back to the list', 'pending');
select public.admin_cancel(pf.v('id2')::uuid, 'client changed their mind');
select pf.expect_error(format($q$select public.admin_reopen(%L, 'try to restart', 'in_progress')$q$, pf.v('id2')), 'not paid yet');
reset role;

-- 7. older "pay after" orders keep working as before
alter table public.orders disable trigger orders_pay_first_new;
select pf.as_anon();
insert into pf.box values ('o3', public.create_order('gamers-house', 'wow', 'Old Client', 'oc#1', null, '[]', 'older order please', 'after'));
reset role;
alter table public.orders enable trigger orders_pay_first_new;
insert into pf.box select 'id3', id::text from public.orders where code = pf.v('o3');
select pf.ok((select payment_plan = 'after' from public.orders where code = pf.v('o3')), 'older order keeps pay after');
-- (27: the booster gets it from an admin; an unpaid pay-after order is not on the job board, which lists paid orders only)
select pf.as_user(pf.u('0a')); select public.admin_assign((select id from public.orders where code = pf.v('o3')), pf.u('192'), 'picked'); reset role;
select pf.as_user(pf.u('192'));
select pf.ok(exists (select 1 from jsonb_array_elements(public.my_jobs()) j where j->>'id' = pf.v('id3')), 'older unpaid order in My jobs once assigned');   -- 47: through my_jobs, not the row
select public.start_job(pf.v('id3')::uuid);
reset role;
select pf.ok((select status = 'in_progress' from public.orders where code = pf.v('o3')), 'older pay-after order starts unpaid');

-- 8. the column default is pay-first
select pf.ok((select column_default like '%upfront%' from information_schema.columns where table_schema = 'public' and table_name = 'orders' and column_name = 'payment_plan'), 'default is upfront');

rollback;

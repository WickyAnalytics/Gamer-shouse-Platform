-- Boosters work on orders only through the job buttons; claim_order works (18_lockdown.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tl; grant usage on schema tl to anon, authenticated, service_role;
create or replace function tl.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tl.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tl.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tl.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tl.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tl to anon, authenticated, service_role;
create table tl.box (k text primary key, v text); grant all on tl.box to anon, authenticated, service_role;
create or replace function tl.v(k text) returns text language sql stable as $$ select v from tl.box where box.k = $1 $$;
grant execute on function tl.v(text) to anon, authenticated, service_role;

-- people: a team leader, two boosters, a client, an outsider (all on the main team except the last two)
insert into auth.users(id, email, email_confirmed_at) values (tl.u('181'), 'lklead@x.test', now()), (tl.u('182'), 'lkboost1@x.test', now()),
  (tl.u('183'), 'lkboost2@x.test', now()), (tl.u('184'), 'lkclient@x.test', now()), (tl.u('185'), 'lkoutsider@x.test', now());
insert into public.team_members(team_id, user_id, role, display_name)
  select t.id, x.uid, x.role, x.name from public.teams t,
    (values (tl.u('181'), 'admin', 'Lock Lead'), (tl.u('182'), 'booster', 'Booster One'), (tl.u('183'), 'booster', 'Booster Two')) x(uid, role, name)
  where t.is_host;

-- three guest orders, placed as older "pay after" orders (19_pay_first.sql makes new ones pay-first; see test_pay_first.sql)
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders disable trigger orders_pay_first_new; end if; end $$;
select tl.as_anon();
insert into tl.box values ('o1', public.create_order('gamers-house', 'wow', 'Lock Client', 'lc#1', null, '[]', 'order one please', 'after'));
insert into tl.box values ('o2', public.create_order('gamers-house', 'wow', 'Lock Client', 'lc#1', null, '[]', 'order two please', 'after'));
insert into tl.box values ('o3', public.create_order('gamers-house', 'wow', 'Lock Client', 'lc#1', null, '[]', 'order three please', 'after'));
reset role;
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders enable trigger orders_pay_first_new; end if; end $$;
insert into tl.box select 'id' || right(k, 1), (select id::text from public.orders where code = v) from tl.box where k in ('o1', 'o2', 'o3');
update public.orders set total = 50 where code in (tl.v('o1'), tl.v('o2'), tl.v('o3'));

-- 1. a booster can no longer change orders directly
select tl.as_user(tl.u('182'));
-- (27_job_board.sql, SEC-5: a plain booster no longer reads orders nobody is assigned to; open jobs come from job_board(),
--  without contacts. So a direct write can't even find the row. The lockdown message itself is checked in section 4.)
select tl.ok((select count(*) from public.orders where code in (tl.v('o1'), tl.v('o2'), tl.v('o3'))) = 0, 'open jobs are not readable by boosters');
update public.orders set payment_status = 'paid' where code = tl.v('o1');
update public.orders set status = 'completed' where code = tl.v('o1');
update public.orders set assigned_to = tl.u('182') where code = tl.v('o1');
reset role;
select tl.ok((select payment_status = 'unpaid' and status = 'pending' and assigned_to is null from public.orders where code = tl.v('o1')), 'order one untouched');

-- 2. start_job takes the job; a second booster can't take it or see it
-- (27: in the default 'apply' mode a booster gets an open job from an admin, here admin_assign; test_job_board.sql has the board)
select tl.as_user(tl.u('182'));
select tl.expect_error(format($q$select public.start_job(%L)$q$, tl.v('id1')), 'Apply for this job');
reset role;
select tl.as_user(tl.u('0a'));
select public.admin_assign(tl.v('id1')::uuid, tl.u('182'), 'test');
reset role;
select tl.as_user(tl.u('182'));
select public.start_job(tl.v('id1')::uuid);
reset role;
select tl.ok((select status = 'in_progress' and assigned_to = tl.u('182') and assigned_name = 'Booster One' from public.orders where code = tl.v('o1')), 'booster one started order one');
select tl.as_user(tl.u('183'));
select tl.ok((select count(*) from public.orders where code = tl.v('o1')) = 0, 'booster two no longer sees order one');
select tl.ok((select count(*) from public.order_events where order_id = tl.v('id1')::uuid) = 0, 'nor its history');
select tl.expect_error(format($q$select public.start_job(%L)$q$, tl.v('id1')), 'not waiting');
select tl.expect_error(format($q$select public.submit_job_proof(%L, array['x'])$q$, tl.v('id1')), 'Only the booster working');
select tl.expect_error(format($q$select public.release_job(%L)$q$, tl.v('id1')), 'only release your own');
reset role;

-- 48: a direct change that finds no row (the person can't read the order), so nothing is written
create or replace function tl.no_row(q text) returns void language plpgsql as $$ declare n int; begin execute q; get diagnostics n = row_count; if n <> 0 then raise exception 'expected no row, but % changed: %', n, q; end if; end $$;
grant execute on function tl.no_row(text) to authenticated;

-- 3. an admin assigns order two to booster one: booster two can't grab it. (25_admin_order_rpcs.sql: a team leader without
--    platform permissions can no longer change assignment directly; the platform owner assigns through admin_assign.)
select tl.as_user(tl.u('181'));
select tl.no_row(format($q$update public.orders set assigned_to = %L, assigned_name = 'Booster One' where code = %L$q$, tl.u('182'), tl.v('o2')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
reset role;
select tl.as_user(tl.u('0a'));
select public.admin_assign(tl.v('id2')::uuid, tl.u('182'), 'test');
reset role;
select tl.as_user(tl.u('181'));
-- 48 (changed on purpose): the leader gets the team's list, without contacts or prices, and no order row
select tl.ok((select count(*) from jsonb_array_elements(public.team_orders()) x where x->>'id' in (tl.v('id1'), tl.v('id2'), tl.v('id3'))) = 3 and not exists (select 1 from public.orders), 'the leader sees the orders of the team in their list');
reset role;
select tl.as_user(tl.u('183'));
select tl.expect_error(format($q$select public.start_job(%L)$q$, tl.v('id2')), 'not waiting');   -- 51: it already runs
reset role;

-- 4. 47 (changed on purpose): a booster no longer reads order rows, so a direct edit finds nothing, own job or not
select tl.as_user(tl.u('182'));
update public.orders set staff_notes = 'logged in, starting now' where code = tl.v('o1');
update public.orders set staff_notes = 'x' where code = tl.v('o3');   -- 27: an open job is not readable, so this finds no row
update public.orders set staff_notes = 'x', payment_status = 'paid' where code = tl.v('o1');
reset role;
select tl.ok((select staff_notes is null and payment_status = 'unpaid' from public.orders where code = tl.v('o1')), 'nothing written, payment unchanged');
select tl.ok((select staff_notes is null from public.orders where code = tl.v('o3')), 'someone else''s job notes unchanged');

-- 5. complete with proof; release a job
select set_config('request.jwt.claims', '', false); update public.orders set status = 'pending' where code = tl.v('o2');   -- 51: an order that waited with a booster before the update
select tl.as_user(tl.u('182'));
-- (since 20_closeout.sql "complete" means "send a proof screenshot"; only an admin completes. Full checks in test_closeout.sql)
select tl.expect_error(format($q$select public.complete_job(%L, 'https://imgur.com/proof')$q$, tl.v('id1')), 'Send proof');
reset role;
insert into storage.objects(bucket_id, name) values ('order-proofs', tl.v('id1') || '/work/proof-1.png');
select tl.as_user(tl.u('182'));
select public.submit_job_proof(tl.v('id1')::uuid, array[tl.v('id1') || '/work/proof-1.png'], 'https://imgur.com/proof');
select tl.ok(exists (select 1 from jsonb_array_elements(public.my_jobs()) j where j->>'id' = tl.v('id1')), 'the booster still sees their finished job');   -- 47: in My jobs
select tl.ok(exists (select 1 from jsonb_array_elements(public.job_history(tl.v('id1')::uuid)) h where h->>'text' ilike '%proof%'), 'proof is in the history');
select public.release_job(tl.v('id2')::uuid);
reset role;
select tl.ok((select status = 'in_progress' from public.orders where code = tl.v('o1')), 'order one waits for the admin check');
select tl.ok((select status = 'pending' and assigned_to is null from public.orders where code = tl.v('o2')), 'order two back on the open list');

-- 6. leaders, webhooks and admins keep their powers
-- (25: marking paid by hand needs the Payments permission and a note, through admin_mark_paid; a leader without it can't any more)
select tl.as_user(tl.u('181'));
select tl.no_row(format($q$update public.orders set payment_status = 'paid' where code = %L$q$, tl.v('o1')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
select tl.expect_error(format($q$select public.admin_mark_paid(%L, 'paid in cash')$q$, tl.v('id1')), 'Payments permission');
reset role;
select tl.as_user(tl.u('0a'));
select public.admin_mark_paid(tl.v('id1')::uuid, 'paid by bank transfer');
reset role;
select tl.ok((select payment_status = 'paid' from public.orders where code = tl.v('o1')), 'the owner can mark paid through admin_mark_paid');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
update public.orders set payment_status = 'paid' where code = tl.v('o2');
select set_config('request.jwt.claims', '', false);
select tl.ok((select payment_status = 'paid' from public.orders where code = tl.v('o2')), 'the payment webhook (service role) still marks paid');

-- 7. outsiders can't use the job buttons
select tl.as_user(tl.u('185'));
select tl.expect_error(format($q$select public.start_job(%L)$q$, tl.v('id3')), 'not for your team');
reset role;
select tl.as_anon();
select tl.expect_error(format($q$select public.start_job(%L)$q$, tl.v('id3')), 'permission denied|Sign in');
reset role;

-- 8. claim_order: a signed-in client links a guest order, once
select tl.as_user(tl.u('184'));
select public.claim_order(lower(tl.v('o3')));
select tl.ok(jsonb_array_length(public.my_orders()) = 1, 'the claimed order shows in My orders');
reset role;
select tl.ok((select client_id = tl.u('184') from public.orders where code = tl.v('o3')), 'client_id set');
select tl.as_user(tl.u('185'));
select tl.expect_error(format($q$select public.claim_order(%L)$q$, tl.v('o3')), 'not available to claim');
reset role;

-- 9. a claimed, open order of the team is not readable by a booster (27, SEC-5: open jobs only through job_board()),
--    and neither is someone else's finished one
select tl.as_user(tl.u('183'));
select tl.ok((select count(*) from public.orders where code = tl.v('o3')) = 0, 'open job not readable (job board only)');
select tl.ok((select count(*) from public.orders where code = tl.v('o1')) = 0, 'someone else''s finished job hidden');
reset role;

rollback;

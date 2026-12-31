-- Only an admin completes an order, after checking the booster's proof; payout needs a screenshot (20_closeout.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tc; grant usage on schema tc to anon, authenticated, service_role;
create or replace function tc.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tc.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tc.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tc.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tc.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tc to anon, authenticated, service_role;
create table tc.box (k text primary key, v text); grant all on tc.box to anon, authenticated, service_role;
create or replace function tc.v(k text) returns text language sql stable as $$ select v from tc.box where box.k = $1 $$;
grant execute on function tc.v(text) to anon, authenticated, service_role;
create or replace function tc.file(p text) returns void language sql as $$ insert into storage.objects(bucket_id, name) values ('order-proofs', p) $$;
grant execute on function tc.file(text) to anon, authenticated, service_role;

-- people: owner (seeded, ...0a), team leader, booster, second booster, an Orders admin, a Payouts admin, a client
insert into auth.users(id, email, email_confirmed_at) values (tc.u('201'), 'colead@x.test', now()), (tc.u('202'), 'coboost@x.test', now()),
  (tc.u('203'), 'coboost2@x.test', now()), (tc.u('204'), 'coorders@x.test', now()), (tc.u('205'), 'copay@x.test', now()), (tc.u('206'), 'coclient@x.test', now());
insert into public.team_members(team_id, user_id, role, display_name)
  select t.id, x.uid, x.role, x.name from public.teams t,
    (values (tc.u('201'), 'admin', 'Close Lead'), (tc.u('202'), 'booster', 'Proof Booster'), (tc.u('203'), 'booster', 'Other Booster')) x(uid, role, name)
  where t.is_host;
insert into public.platform_roles(user_id, role, perms, preset) values (tc.u('204'), 'admin', array['orders'], null), (tc.u('205'), 'admin', array['payouts'], null);

-- 48: a direct change that finds no row (the person can't read the order), so nothing is written
create or replace function tc.no_row(q text) returns void language plpgsql as $$ declare n int; begin execute q; get diagnostics n = row_count; if n <> 0 then raise exception 'expected no row, but % changed: %', n, q; end if; end $$;
grant execute on function tc.no_row(text) to authenticated;

select tc.as_anon();
insert into tc.box values ('o1', public.create_order('gamers-house', 'wow', 'Close Client', 'cc#1', null, '[]', 'order one', 'after'));
insert into tc.box values ('o2', public.create_order('gamers-house', 'wow', 'Close Client', 'cc#1', null, '[]', 'order two', 'after'));
reset role;
insert into tc.box select 'id' || right(k, 1), (select id::text from public.orders where code = v) from tc.box where k in ('o1', 'o2');
-- the customer paid (19_pay_first.sql: work starts only after payment)
update public.orders set payment_status = 'paid' where code in (tc.v('o1'), tc.v('o2'));

-- 1. the booster starts; nobody but an admin can set Completed
-- (27_job_board.sql: starting an open job yourself is the 'first_come' mode, for a booster who plays the game)
update public.job_settings set assignment_mode = 'first_come' where id = 1;
insert into public.booster_profiles(user_id, slug, display_name, games) values (tc.u('202'), 'proof-booster', 'Proof Booster', array['wow']);
select tc.as_user(tc.u('202'));
select public.start_job(tc.v('id1')::uuid);
select tc.expect_error(format($q$select public.complete_job(%L)$q$, tc.v('id1')), 'Send proof');
reset role;
select tc.as_user(tc.u('201'));
select tc.no_row(format($q$update public.orders set status = 'completed' where code = %L$q$, tc.v('o1')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select tc.expect_error(format($q$update public.orders set status = 'completed' where code = %L$q$, tc.v('o1')), 'Only an admin can complete');
select set_config('request.jwt.claims', '', false);
select tc.as_user(tc.u('a'));
select tc.expect_error(format($q$update public.orders set status = 'completed' where code = %L$q$, tc.v('o1')), 'Only an admin can complete');
select tc.expect_error(format($q$select public.review_order_proof(%L, true)$q$, tc.v('id1')), 'not sent proof');
reset role;

-- 2. storage rules: the booster may upload work proof for their job only; nobody but payout admins uploads payment proof
select tc.as_user(tc.u('202'));
select tc.ok(public.proof_can_upload(tc.v('id1') || '/work/a.png'), 'booster may upload proof for their job');
select tc.ok(not public.proof_can_upload(tc.v('id2') || '/work/a.png'), 'not for a job that is not started');
select tc.ok(not public.proof_can_upload(tc.v('id1') || '/payout/a.png'), 'never payment proof');
select tc.ok(not public.proof_can_upload(tc.v('id1') || '/work/../x.png'), 'odd file names refused');
reset role;
select tc.as_user(tc.u('203'));
select tc.ok(not public.proof_can_upload(tc.v('id1') || '/work/a.png'), 'another booster may not upload to this job');
select tc.ok(not public.proof_can_read(tc.v('id1') || '/work/a.png'), 'nor see its screenshots');
reset role;
select tc.as_user(tc.u('206'));
select tc.ok(not public.proof_can_read(tc.v('id1') || '/work/a.png'), 'a client does not see staff screenshots');
reset role;

-- 3. send proof
select tc.file(tc.v('id1') || '/work/one.png'); select tc.file(tc.v('id1') || '/work/two.png'); select tc.file(tc.v('id2') || '/work/x.png');
select tc.as_user(tc.u('202'));
select tc.expect_error(format($q$select public.submit_job_proof(%L, '{}')$q$, tc.v('id1')), 'at least one');
select tc.expect_error(format($q$select public.submit_job_proof(%L, array[%L])$q$, tc.v('id1'), tc.v('id2') || '/work/x.png'), 'does not belong');
select tc.expect_error(format($q$select public.submit_job_proof(%L, array[%L])$q$, tc.v('id1'), tc.v('id1') || '/work/missing.png'), 'not found');
select public.submit_job_proof(tc.v('id1')::uuid, array[tc.v('id1') || '/work/one.png'], 'boss killed');
select tc.ok((select work_state = 'submitted' and payee_user = tc.u('202') and not checked from public.order_closeout where order_id = tc.v('id1')::uuid), 'proof waiting for check');
select tc.ok((select j->>'status' = 'in_progress' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = tc.v('id1')), 'still in progress');
select tc.ok(jsonb_array_length(public.order_closeout_get(tc.v('id1')::uuid)->'proofs') = 1, 'the booster sees their proof');
select tc.expect_error($q$insert into public.order_closeout(order_id) values (gen_random_uuid())$q$, 'permission denied');
select tc.expect_error(format($q$update public.order_closeout set checked = true where order_id = %L$q$, tc.v('id1')), 'permission denied');
reset role;
select tc.as_user(tc.u('203'));
select tc.ok((select count(*) from public.order_closeout where order_id = tc.v('id1')::uuid) = 0, 'other boosters do not see it');
reset role;

-- 4. send back, new proof, then Checked by an Orders admin
select tc.as_user(tc.u('201'));
select tc.expect_error(format($q$select public.review_order_proof(%L, true)$q$, tc.v('id1')), 'Only an admin');
select tc.expect_error(format($q$select public.send_back_proof(%L, 'redo')$q$, tc.v('id1')), 'Only an admin');
reset role;
select tc.as_user(tc.u('204'));
select tc.expect_error(format($q$select public.send_back_proof(%L, '  ')$q$, tc.v('id1')), 'what the booster needs');
select public.send_back_proof(tc.v('id1')::uuid, 'Screenshot is cut off');
select tc.expect_error(format($q$select public.review_order_proof(%L, true)$q$, tc.v('id1')), 'sent this proof back');
reset role;
select tc.as_user(tc.u('202'));
select public.submit_job_proof(tc.v('id1')::uuid, array[tc.v('id1') || '/work/two.png']);
select tc.expect_error(format($q$select public.submit_job_proof(%L, array[%L])$q$, tc.v('id1'), tc.v('id1') || '/work/two.png'), 'already sent');
reset role;
select tc.as_user(tc.u('204'));
select tc.ok(public.proof_can_read(tc.v('id1') || '/work/two.png'), 'the admin can open the screenshot');
select tc.expect_error(format($q$select public.record_payout(%L, array['x'])$q$, tc.v('id1')), 'Payouts permission');
select public.review_order_proof(tc.v('id1')::uuid, true, 'Talked to client, all good');
reset role;
select tc.ok((select status = 'completed' and completed_at is not null from public.orders where id = tc.v('id1')::uuid), 'admin check completes the order');
select tc.ok((select checked and checked_by = tc.u('204') and checked_at is not null and work_state = 'checked' from public.order_closeout where order_id = tc.v('id1')::uuid), 'who and when recorded');
select tc.ok((select count(*) from public.order_events where order_id = tc.v('id1')::uuid and kind = 'review') = 2, 'send back + check in history');
select tc.ok(exists (select 1 from public.audit_log where action = 'order.checked' and target_id = tc.v('o1')), 'check in the audit log');

-- 5. a team leader can't reopen a checked order; the admin can untick (back to in progress) and tick again
select tc.as_user(tc.u('201'));
select tc.no_row(format($q$update public.orders set status = 'in_progress' where code = %L$q$, tc.v('o1')));   -- 48 (changed on purpose): a leader reads no order row, so a direct edit finds nothing
reset role;
select tc.as_user(tc.u('204'));
select public.review_order_proof(tc.v('id1')::uuid, false, 'client found a problem');
reset role;
select tc.ok((select status = 'in_progress' from public.orders where id = tc.v('id1')::uuid), 'untick puts the order back in progress');
select tc.as_user(tc.u('204'));
select public.review_order_proof(tc.v('id1')::uuid, true);
reset role;

-- 6. payment sent: Payouts admin only, needs a payment screenshot, only once
select tc.file(tc.v('id1') || '/payout/paypal.png');
select tc.as_user(tc.u('202'));
select tc.expect_error(format($q$select public.record_payout(%L, array[%L], 20)$q$, tc.v('id1'), tc.v('id1') || '/payout/paypal.png'), 'Payouts permission');
reset role;
-- 29 (payout gate, D9): no payment before the client confirms (or the protection period ends)
select tc.as_user(tc.u('205'));
select tc.expect_error(format($q$select public.record_payout(%L, array[%L], 20)$q$, tc.v('id1'), tc.v('id1') || '/payout/paypal.png'), 'Waiting for the client to confirm');
reset role;
select public.confirm_order(tc.v('o1'));
select tc.as_user(tc.u('205'));
select tc.ok(public.proof_can_upload(tc.v('id1') || '/payout/p.png'), 'payout admin may upload payment proof');
select tc.expect_error(format($q$select public.record_payout(%L, '{}', 20)$q$, tc.v('id1')), 'at least one');
select tc.expect_error(format($q$select public.record_payout(%L, array[%L], 20)$q$, tc.v('id1'), tc.v('id1') || '/work/one.png'), 'does not belong');
select tc.expect_error(format($q$select public.record_payout(%L, array[%L], 20)$q$, tc.v('id2'), tc.v('id1') || '/payout/paypal.png'), 'Checked');
select public.record_payout(tc.v('id1')::uuid, array[tc.v('id1') || '/payout/paypal.png'], 20, 'PayPal', 'ref 123');
select tc.expect_error(format($q$select public.record_payout(%L, array[%L])$q$, tc.v('id1'), tc.v('id1') || '/payout/paypal.png'), 'already recorded');
reset role;
select tc.ok((select payout_sent and payout_by = tc.u('205') and payout_amount = 20 and payout_method = 'PayPal' from public.order_closeout where order_id = tc.v('id1')::uuid), 'payout recorded');
select tc.ok(exists (select 1 from public.audit_log where action = 'money.payout_sent' and target_id = tc.v('o1')), 'payout in the audit log');
select tc.as_user(tc.u('202'));
select tc.ok(public.proof_can_read(tc.v('id1') || '/payout/paypal.png'), 'the booster can see the payment screenshot');
select tc.ok(jsonb_array_length(public.order_closeout_get(tc.v('id1')::uuid)->'proofs') = 3, 'and both kinds are listed for them');
reset role;
select tc.as_user(tc.u('203'));
select tc.ok(not public.proof_can_read(tc.v('id1') || '/payout/paypal.png'), 'another booster can not');
reset role;
select tc.as_user(tc.u('204'));
select tc.expect_error(format($q$select public.review_order_proof(%L, false)$q$, tc.v('id1')), 'already paid');
reset role;

-- 7. evidence can't be lost: no hard delete of an order with proof
select tc.expect_error(format($q$delete from public.orders where id = %L$q$, tc.v('id1')), 'Archive it instead');
delete from public.orders where id = tc.v('id2')::uuid;
select tc.ok(not exists (select 1 from public.orders where id = tc.v('id2')::uuid), 'orders without proof can still be deleted');

rollback;

-- Phase 8 (33_refunds.sql): full refunds. Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- this file checks other rules: the booster gets the whole amount (the 60% share of 40 is tested in test_booster_money.sql)
update public.job_settings set booster_share_percent = 100;
create schema if not exists rf; grant usage on schema rf to anon, authenticated, service_role;
create table rf.box (k text primary key, v text); grant all on rf.box to anon, authenticated, service_role;
create or replace function rf.v(k text) returns text language sql stable as $$ select v from rf.box where box.k = $1 $$;
create or replace function rf.id(k text) returns uuid language sql stable as $$ select v::uuid from rf.box where box.k = $1 $$;
create or replace function rf.put(k text, v text) returns void language sql as $$ insert into rf.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function rf.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function rf.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function rf.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function rf.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function rf.as_service() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"service_role"}', false); set role service_role; end $$;
create or replace function rf.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function rf.try(q text) returns text language plpgsql as $$
begin begin execute q; raise exception 'rf_rollback'; exception when others then if sqlerrm = 'rf_rollback' then return 'ok'; end if; return sqlerrm; end; end $$;
create or replace function rf.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := rf.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
create or replace function rf.n(k text, st text default null) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.refunds where order_id = rf.id(k) and ($2 is null or refunds.status = $2) $$;
create or replace function rf.pst(k text) returns text language sql stable security definer set search_path = public as $$ select payment_status from public.orders where id = rf.id(k) $$;
create or replace function rf.bal(who uuid) returns numeric language sql stable security definer set search_path = public as $$ select coalesce(sum(amount), 0) from public.ledger_entries where user_id = who $$;
create or replace function rf.rid(k text, st text default null) returns uuid language sql stable security definer set search_path = public as $$
  select id from public.refunds where order_id = rf.id(k) and ($2 is null or refunds.status = $2) order by requested_at desc limit 1 $$;
grant execute on all functions in schema rf to anon, authenticated, service_role;

-- b01 booster · a91 admin Payments+Payouts · a93 admin Orders only · c01 client
insert into auth.users(id, email, email_confirmed_at) values (rf.u('b01'), 'r1@x.test', now()), (rf.u('a91'), 'r2@x.test', now()), (rf.u('a93'), 'r3@x.test', now()), (rf.u('c01'), 'r4@x.test', now());
select rf.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values (rf.id('host'), rf.u('b01'), 'booster', 'Refund Booster');
insert into public.platform_roles(user_id, role, perms, preset) values (rf.u('a91'), 'admin', array['payments', 'payouts'], null), (rf.u('a93'), 'admin', array['orders'], null);
update public.job_settings set gate_start = now() - interval '30 days';

-- a paid order. paypal => with a PayPal payment row (as the webhook would leave it); crypto => a crypto payment; none => paid by hand.
create or replace function rf.order(k text, pay text default 'none', done boolean default false, total numeric default 40) returns void language plpgsql as $$
declare c text := 'RF-' || upper(k) || '0000';
begin
  perform rf.as_db();
  insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status)
  values (c, rf.id('host'), 'wow', 'World of Warcraft', 'Refund Client', rf.u('c01'), jsonb_build_array(jsonb_build_object('title', 'Raid', 'qty', 1, 'price', total)), total, 'paid');
  perform rf.put(k, (select id::text from public.orders where code = c));
  perform rf.put('code_' || k, c);
  if pay <> 'none' then
    insert into public.payments(order_id, client_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
    values (rf.id(k), rf.u('c01'), pay, 'sandbox', 'paid', total, total, 'REF-' || k, 'TXN-' || k, now());
  end if;
  if done then
    update public.orders set assigned_to = rf.u('b01'), assigned_name = 'Refund Booster' where code = c;
    update public.orders set status = 'in_progress' where code = c;
    insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (rf.id(k), rf.u('b01'), 'Refund Booster', 'checked', now(), true, now());
    insert into storage.objects(bucket_id, name) values ('order-proofs', rf.id(k)::text || '/payout/sent.png');
    update public.orders set status = 'completed' where code = c;
  end if;
end $$;

-- ═══ A. who may ask, and for what ═══════════════════════════════════════════════════════════
select rf.order('a1', 'paypal');
select rf.expect('nobody signed in', format('select public.refund_request(%L, %L)', rf.id('a1'), 'Client changed their mind'), 'permission denied|Payments permission');
select rf.as_user(rf.u('a93'));
select rf.expect('an Orders-only admin', format('select public.refund_request(%L, %L)', rf.id('a1'), 'Client changed their mind'), 'Payments permission');
select rf.as_user(rf.u('c01'));
select rf.expect('the client', format('select public.refund_request(%L, %L)', rf.id('a1'), 'Client changed their mind'), 'Payments permission');
select rf.as_user(rf.u('a91'));
select rf.expect('a reason is required', format('select public.refund_request(%L, %L)', rf.id('a1'), 'no'), 'reason');
select rf.as_db();
insert into public.orders(code, team_id, game, customer_name, items, total, payment_status) values ('RF-UNPAID0000', rf.id('host'), 'wow', 'X', '[{"title":"Raid","qty":1,"price":9}]', 9, 'unpaid');
select rf.put('un', (select id::text from public.orders where code = 'RF-UNPAID0000'));
select rf.as_user(rf.u('a91'));
select rf.expect('an unpaid order', format('select public.refund_request(%L, %L)', rf.id('un'), 'Client changed their mind'), 'Only a paid order');
select rf.as_db();
insert into public.orders(code, team_id, game, customer_name, items, total, kind, payment_status) values ('MK-RF0001', rf.id('host'), 'wow', 'Market Buyer', '[{"title":"Gold","qty":1,"price":5}]', 5, 'market', 'paid');
select rf.put('mk', (select id::text from public.orders where code = 'MK-RF0001'));
select rf.as_user(rf.u('a91'));
select rf.expect('a marketplace order', format('select public.refund_request(%L, %L)', rf.id('mk'), 'Client changed their mind'), 'arketplace');

-- ═══ B. a PayPal refund, start to finish ═══════════════════════════════════════════════════
select rf.order('b1', 'paypal', true);
select rf.ok(rf.bal(rf.u('b01')) = 40, 'the booster earned 40 (ledger)');
select rf.as_user(rf.u('a91'));
select rf.ok((public.refund_request(rf.id('b1'), 'Client changed their mind')->>'method') = 'paypal', 'a PayPal payment: the refund goes through PayPal');
select rf.ok(rf.n('b1', 'pending') = 1 and (select amount = 40 from public.refunds where order_id = rf.id('b1')), 'pending, for the amount paid');
select rf.expect('a second request', format('select public.refund_request(%L, %L)', rf.id('b1'), 'Asking again'), 'already waiting');
select rf.ok(public.refund_prepare(rf.rid('b1'))->>'txn' = 'TXN-b1', 'prepare gives the Edge Function the PayPal capture');
select rf.as_db();
select rf.ok(rf.pst('b1') = 'paid' and rf.n('b1', 'pending') = 1, 'nothing changes until PayPal answers');
-- while it waits, the booster can't be paid
select rf.as_user(rf.u('c01')); select public.confirm_order(rf.v('code_b1')); select rf.as_db();
select rf.ok(public.order_payout_problem((select o from public.orders o where o.id = rf.id('b1'))) ilike 'A refund is waiting%', 'payout is refused while a refund is waiting');
select rf.as_user(rf.u('a91'));
select rf.expect('record_payout refused', format('select public.record_payout(%L, array[%L], 40, %L)', rf.id('b1'), rf.v('b1') || '/payout/sent.png', 'PayPal'), 'refund is waiting');
select rf.as_db();
-- who may finish it
select rf.as_user(rf.u('a91'));
select rf.expect('an admin cannot call refund_finish', format('select public.refund_finish(%L, %L)', rf.rid('b1'), 'X'), 'permission denied');
select rf.expect('nor refund_failed', format('select public.refund_failed(%L, %L)', rf.rid('b1'), 'x'), 'permission denied');
select rf.as_anon();
select rf.expect('a visitor cannot', format('select public.refund_finish(%L, %L)', rf.rid('b1'), 'X'), 'permission denied');
select rf.as_service();
select public.refund_finish(rf.rid('b1'), 'PP-REFUND-1');   -- the Edge Function, after PayPal said yes
select rf.as_db();
select rf.ok(rf.pst('b1') = 'refunded' and rf.n('b1', 'done') = 1 and (select status from public.payments where order_id = rf.id('b1')) = 'refunded', 'done: payment and order are refunded');
select rf.ok((select stage from public.orders where id = rf.id('b1')) = 'refunded', 'the order stage is refunded');
select rf.ok(rf.bal(rf.u('b01')) = 0, 'the ledger reversed the booster''s earning');
select rf.ok(exists (select 1 from public.notifications where user_id = rf.u('c01') and kind = 'refund_done' and link = '/track/?code=' || rf.v('code_b1')), 'the buyer is told');
select rf.ok(exists (select 1 from public.order_events where order_id = rf.id('b1') and kind = 'refund' and detail like 'Refund of $40.00 sent (PayPal)%PP-REFUND-1%'), 'history line with the PayPal reference');
select rf.ok((select provider_ref = 'PP-REFUND-1' and done_at is not null from public.refunds where order_id = rf.id('b1')), 'the row keeps the reference');
select rf.as_service(); select public.refund_finish(rf.rid('b1'), 'PP-REFUND-1'); select rf.as_db();
select rf.ok(rf.n('b1', 'done') = 1 and (select count(*) from public.notifications where user_id = rf.u('c01') and kind = 'refund_done') = 1, 'finishing twice changes nothing and tells the buyer once');
select rf.as_user(rf.u('a91'));
select rf.expect('refund again', format('select public.refund_request(%L, %L)', rf.id('b1'), 'Second try'), 'already refunded');
select rf.as_db();

-- ═══ C. a refund by hand (crypto or hand-paid) ═════════════════════════════════════════════════
select rf.order('c1', 'none');
select rf.order('c2', 'crypto');
select rf.as_user(rf.u('a91'));
select rf.ok((public.refund_request(rf.id('c1'), 'Paid by hand, client left')->>'method') = 'manual', 'hand-paid: refund by hand');
select rf.ok((public.refund_request(rf.id('c2'), 'Crypto payment, client left')->>'method') = 'manual', 'crypto: refund by hand');
select rf.expect('prepare refuses a by-hand refund', format('select public.refund_prepare(%L)', rf.rid('c1')), 'sent by hand');
select rf.as_user(rf.u('a93'));
select rf.expect('an Orders-only admin cannot mark it', format('select public.refund_complete(%L, %L)', rf.rid('c1'), 'x'), 'Payments permission');
select rf.as_user(rf.u('a91'));
select public.refund_complete(rf.rid('c1'), 'Sent by bank transfer', 'ref 123');
select public.refund_complete(rf.rid('c2'), '0xabc');
select rf.as_db();
select rf.ok(rf.pst('c1') = 'refunded' and rf.pst('c2') = 'refunded', 'both orders are refunded');
select rf.ok((select status from public.payments where order_id = rf.id('c2')) = 'refunded', 'the crypto payment is marked refunded');
select rf.ok(exists (select 1 from public.order_events where order_id = rf.id('c1') and detail like 'Refund of $40.00 sent (by hand)%Sent by bank transfer%ref 123%'), 'history says by hand, with the note');

-- ═══ D. cancel, fail, try again ══════════════════════════════════════════════════════════════
select rf.order('d1', 'paypal');
select rf.as_user(rf.u('a91'));
select public.refund_request(rf.id('d1'), 'Client asked, then changed their mind');
select public.refund_cancel(rf.rid('d1', 'pending'));
select rf.as_db();
select rf.ok(rf.n('d1', 'cancelled') = 1 and rf.pst('d1') = 'paid', 'cancelled: the order stays paid');
select rf.ok(public.order_payout_problem((select o from public.orders o where o.id = rf.id('d1'))) is null or public.order_payout_problem((select o from public.orders o where o.id = rf.id('d1'))) not ilike 'A refund%', 'a cancelled refund no longer blocks payouts');
select rf.as_user(rf.u('a91')); select public.refund_request(rf.id('d1'), 'Client really wants it back'); select rf.as_db();
select rf.as_service(); select public.refund_failed(rf.rid('d1', 'pending'), 'INSTRUMENT_DECLINED'); select rf.as_db();
select rf.ok(rf.n('d1', 'failed') = 1 and (select error from public.refunds where order_id = rf.id('d1') and status = 'failed') = 'INSTRUMENT_DECLINED' and rf.pst('d1') = 'paid', 'failed: kept with the reason, the order stays paid');
select rf.as_user(rf.u('a91'));
select rf.ok((public.refund_request(rf.id('d1'), 'Trying again after the failure')->>'method') = 'paypal', 'a failed refund can be asked again');
select rf.expect('cancel something not waiting', format('select public.refund_cancel(%L)', rf.rid('d1', 'failed')), 'waiting refund');
select rf.as_db();

-- ═══ E. PayPal refunds it in its own dashboard: the waiting request finishes by itself ════════════════
select rf.order('e1', 'paypal');
select rf.as_user(rf.u('a91')); select public.refund_request(rf.id('e1'), 'Refunded straight in PayPal'); select rf.as_db();
select public.payment_record('paypal', (select id from public.payments where order_id = rf.id('e1')), 'REF-e1', 'refunded', 'TXN-e1', null, null, '{"event":"PAYMENT.CAPTURE.REFUNDED"}');
select rf.ok(rf.n('e1', 'done') = 1 and rf.pst('e1') = 'refunded', 'the provider''s refund event finished the waiting request');

-- ═══ F. a dispute, and a refund after the booster was paid ════════════════════════════════════════
select rf.order('f1', 'paypal', true);
select rf.as_user(rf.u('c01')); select public.confirm_order(rf.v('code_f1')); select public.open_dispute(rf.v('code_f1'), 'not_finished', 'It was never finished properly, please look'); select rf.as_db();
select rf.put('disp', (select id::text from public.disputes where order_id = rf.id('f1')));
select rf.as_user(rf.u('a91'));
select rf.expect('a dispute of another order', format('select public.refund_request(%L, %L, %L)', rf.id('a1'), 'Wrong dispute', rf.id('disp')), 'another order');
select public.refund_request(rf.id('f1'), 'Resolving the problem report with a refund', rf.id('disp'));
select rf.as_db();
select rf.as_service(); select public.refund_finish(rf.rid('f1'), 'PP-F1'); select rf.as_db();
select rf.ok((select ledger_done from public.disputes where id = rf.id('disp')), 'the dispute is marked as booked');
-- after a payout: allowed; the booster owes it back
select rf.order('g1', 'paypal', true);
select rf.as_user(rf.u('c01')); select public.confirm_order(rf.v('code_g1')); select rf.as_db();
select rf.as_user(rf.u('a91')); select public.record_payout(rf.id('g1'), array[rf.v('g1') || '/payout/sent.png'], 40, 'PayPal'); select rf.as_db();
select rf.put('bal', rf.bal(rf.u('b01'))::text);
select rf.as_user(rf.u('a91')); select public.refund_request(rf.id('g1'), 'Refund after the booster was paid'); select rf.as_db();
select rf.as_service(); select public.refund_finish(rf.rid('g1'), 'PP-G1'); select rf.as_db();
select rf.ok(rf.bal(rf.u('b01')) = rf.v('bal')::numeric - 40, 'refund after the payout: the booster''s balance drops by 40 (they owe it back)');

-- by order code (the Refunds tab)
select rf.order('h1', 'none');
select rf.as_user(rf.u('a91'));
select rf.expect('unknown code', $q$select public.refund_request_by_code('RF-NOPE', 'Whatever the reason')$q$, 'No order with that code');
select rf.ok((public.refund_request_by_code(' rf-h10000 ', 'Asked by code in lower case')->>'method') = 'manual', 'the code is trimmed and upper-cased');
select rf.as_user(rf.u('a93'));
select rf.expect('needs the Payments permission', $q$select public.refund_request_by_code('RF-A10000', 'Whatever the reason')$q$, 'Payments permission');
select rf.as_db();

-- ═══ G. who can read the list ═══════════════════════════════════════════════════════════════
select rf.as_user(rf.u('a91'));
select rf.ok(jsonb_array_length(public.refunds_admin()) >= 6 and jsonb_array_length(public.refunds_admin('failed')) >= 1, 'a Payments admin lists refunds, and can filter');
select rf.ok((select count(*) from public.refunds) >= 6, 'and reads the table');
select rf.as_user(rf.u('a93'));
select rf.expect('an Orders-only admin has no list', 'select public.refunds_admin()', 'Payments permission');
select rf.ok((select count(*) from public.refunds) = 0, 'and reads no rows');
select rf.as_user(rf.u('b01'));
select rf.ok((select count(*) from public.refunds) = 0, 'a booster reads no rows');
select rf.expect('no direct insert', $q$insert into public.refunds(order_id, amount, reason, method) values (gen_random_uuid(), 1, 'hello there', 'manual')$q$, 'permission denied');
select rf.as_user(rf.u('c01'));
select rf.ok((select count(*) from public.refunds) = 0, 'a client reads no rows (they get a bell message)');
select rf.as_anon();
select rf.expect('a visitor has no list', 'select public.refunds_admin()', 'permission denied');
select rf.as_db();
rollback;
select 'test_refunds: all checks passed' as result;

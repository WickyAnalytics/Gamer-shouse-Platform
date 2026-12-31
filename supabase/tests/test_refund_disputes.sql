-- 39_refund_disputes_admin_confirm.sql: refunds decided from a problem report, and confirm-for-buyer.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- this file checks other rules: the booster gets the whole amount (the 60% share of 40 is tested in test_booster_money.sql)
update public.job_settings set booster_share_percent = 100;
create schema if not exists rd; grant usage on schema rd to anon, authenticated, service_role;
create table rd.box (k text primary key, v text); grant all on rd.box to anon, authenticated, service_role;
create or replace function rd.v(k text) returns text language sql stable as $$ select v from rd.box where box.k = $1 $$;
create or replace function rd.id(k text) returns uuid language sql stable as $$ select v::uuid from rd.box where box.k = $1 $$;
create or replace function rd.put(k text, v text) returns void language sql as $$ insert into rd.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function rd.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function rd.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function rd.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function rd.as_service() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"service_role"}', false); set role service_role; end $$;
create or replace function rd.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function rd.try(q text) returns text language plpgsql as $$
begin begin execute q; raise exception 'rd_rollback'; exception when others then if sqlerrm = 'rd_rollback' then return 'ok'; end if; return sqlerrm; end; end $$;
create or replace function rd.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := rd.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
-- readers that ignore row rules
create or replace function rd.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = rd.id(k) $$;
create or replace function rd.why(k text) returns text language sql stable security definer set search_path = public as $$ select coalesce(public.order_payout_problem(rd.o(k)), 'none') $$;
create or replace function rd.n(k text, st text) returns bigint language sql stable security definer set search_path = public as $$ select count(*) from public.refunds where order_id = rd.id(k) and status = st $$;
create or replace function rd.rid(k text, st text default 'pending') returns uuid language sql stable security definer set search_path = public as $$
  select id from public.refunds where order_id = rd.id(k) and status = st order by requested_at desc limit 1 $$;
create or replace function rd.disp(k text) returns uuid language sql stable security definer set search_path = public as $$
  select id from public.disputes where order_id = rd.id(k) order by created_at desc, id limit 1 $$;
create or replace function rd.bal(who uuid) returns numeric language sql stable security definer set search_path = public as $$ select coalesce(sum(amount), 0) from public.ledger_entries where user_id = who $$;
create or replace function rd.house(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = rd.id(k) and account = 'house' $$;
grant execute on all functions in schema rd to anon, authenticated, service_role;

-- b01 booster · a91 full money admin (Payments + Payouts) · a93 Orders only · c01 client
insert into auth.users(id, email, email_confirmed_at) values (rd.u('b01'), 'd1@x.test', now()), (rd.u('a91'), 'd2@x.test', now()), (rd.u('a93'), 'd3@x.test', now()), (rd.u('c01'), 'd4@x.test', now());
select rd.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values (rd.id('host'), rd.u('b01'), 'booster', 'Dispute Booster');
insert into public.platform_roles(user_id, role, perms, preset) values (rd.u('a91'), 'admin', array['payments', 'payouts', 'orders'], null), (rd.u('a93'), 'admin', array['orders'], null);
update public.job_settings set gate_start = now() - interval '30 days';

-- an order. state: done (checked, completed, not confirmed) | started | open. pay: none | paypal | unpaid
create or replace function rd.order(k text, state text default 'done', pay text default 'none') returns void language plpgsql as $$
declare c text := 'RD-' || upper(k) || '0000';
begin
  perform rd.as_db();
  insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status)
  values (c, rd.id('host'), 'wow', 'World of Warcraft', 'Dispute Client', rd.u('c01'), '[{"title":"Raid","qty":1,"price":40}]', 40, case when pay = 'unpaid' then 'unpaid' else 'paid' end);
  perform rd.put(k, (select id::text from public.orders where code = c));
  perform rd.put('code_' || k, c);
  if pay = 'paypal' then
    insert into public.payments(order_id, client_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
    values (rd.id(k), rd.u('c01'), 'paypal', 'sandbox', 'paid', 40, 40, 'REF-' || k, 'TXN-' || k, now());
  end if;
  if state in ('done', 'started') then
    update public.orders set assigned_to = rd.u('b01'), assigned_name = 'Dispute Booster' where code = c;
    update public.orders set status = 'in_progress' where code = c;
  end if;
  if state = 'done' then
    insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (rd.id(k), rd.u('b01'), 'Dispute Booster', 'checked', now(), true, now());
    insert into storage.objects(bucket_id, name) values ('order-proofs', rd.id(k)::text || '/payout/sent.png');
    update public.orders set status = 'completed' where code = c;
  end if;
end $$;
-- the client reports a problem, the money admin decides
create or replace function rd.decide(k text, res text, amt numeric default null) returns void language plpgsql as $$
begin
  perform rd.as_user(rd.u('c01')); perform public.open_dispute(rd.v('code_' || k), 'not_finished', 'It was not finished, please look at it');
  perform rd.as_user(rd.u('a91')); perform public.resolve_dispute(rd.disp(k), res, amt, 'decided');
  perform rd.as_db();
end $$;
create or replace function rd.payout(k text) returns text language sql as $$
  select format('select public.record_payout(%L, array[%L], 40, %L)', rd.id(k), rd.v(k) || '/payout/sent.png', 'PayPal') $$;
grant execute on all functions in schema rd to anon, authenticated, service_role;

-- ═══ A. full refund from a report ═══════════════════════════════════════════════════════════
select rd.order('a1');
select rd.decide('a1', 'full_refund');
select rd.ok((rd.o('a1')).payment_status = 'paid' and rd.n('a1', 'pending') = 1, 'full: order still paid, one waiting refund');
select rd.ok((select dispute_id = rd.disp('a1') and amount = 40 and method = 'manual' and not partial from public.refunds where id = rd.rid('a1')), 'linked to the report, full amount');
select rd.ok(rd.why('a1') ilike 'A refund is waiting%', 'payout blocked while waiting');
select rd.as_user(rd.u('a91'));
select rd.expect('record_payout refused', rd.payout('a1'), 'refund is waiting');
select public.refund_cancel(rd.rid('a1'));
select rd.as_db();
select rd.ok(rd.why('a1') ilike 'A refund was decided%', 'cancelling the request does not open the payout');
select rd.as_user(rd.u('a91'));
select rd.expect('nor can it be paid', rd.payout('a1'), 'was decided');
select rd.ok((public.refund_request(rd.id('a1'), 'Starting it again', rd.disp('a1'))->>'partial') = 'false', 'can be started again from the report');
select public.refund_complete(rd.rid('a1'), 'bank transfer 1');   -- no "already refunded" any more
select rd.as_db();
select rd.ok((rd.o('a1')).payment_status = 'refunded' and (rd.o('a1')).stage = 'refunded', 'recorded: the order is refunded');
select rd.ok(rd.bal(rd.u('b01')) = 0, 'the booster earning is reversed (as before)');
select rd.ok((select ledger_done from public.disputes where id = rd.disp('a1')), 'report settled');

-- a failed PayPal refund keeps the payout blocked
select rd.order('a2', 'done', 'paypal');
select rd.decide('a2', 'full_refund');
select rd.ok((select method = 'paypal' from public.refunds where id = rd.rid('a2')), 'a PayPal payment: full refund goes through PayPal');
select rd.as_service(); select public.refund_failed(rd.rid('a2'), 'INSTRUMENT_DECLINED'); select rd.as_db();
select rd.ok(rd.why('a2') ilike 'A refund was decided%', 'failed refund: payout still blocked');

-- ═══ B. partial refund ══════════════════════════════════════════════════════════════════════
select rd.order('b1', 'done', 'paypal');
select rd.put('bal', rd.bal(rd.u('b01'))::text);
select rd.decide('b1', 'partial_refund', 15);
select rd.ok((select partial and amount = 15 and method = 'manual' and payment_id is null from public.refunds where id = rd.rid('b1')), 'partial: waiting, by hand even with PayPal');
select rd.ok((rd.o('b1')).payment_status = 'paid', 'partial: order stays paid');
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_b1'));
select rd.as_user(rd.u('a91'));
select rd.expect('confirmed, but payout still blocked', rd.payout('b1'), 'refund is waiting');
select rd.expect('the plain Mark refunded refuses it', format('select public.refund_complete(%L)', rd.rid('b1')), 'write the amount');
select rd.expect('PayPal door refuses it', format('select public.refund_prepare(%L)', rd.rid('b1')), 'sent by hand');
select rd.expect('note required', format('select public.refund_complete_partial(%L, 15, %L)', rd.rid('b1'), ' '), 'how you sent');
select rd.expect('zero', format('select public.refund_complete_partial(%L, 0, %L)', rd.rid('b1'), 'sent'), 'more than 0');
select rd.expect('the whole amount', format('select public.refund_complete_partial(%L, 40, %L)', rd.rid('b1'), 'sent'), 'less than what was paid');
select rd.expect('no amount', format('select public.refund_complete_partial(%L, null, %L)', rd.rid('b1'), 'sent'), 'more than 0');
select rd.as_user(rd.u('a93'));
select rd.expect('needs Payments', format('select public.refund_complete_partial(%L, 15, %L)', rd.rid('b1'), 'sent'), 'Payments permission');
select rd.as_service();
select rd.expect('the payments function cannot finish a partial', format('select public.refund_finish(%L, %L)', rd.rid('b1'), 'X'), 'partial refund');
select rd.as_user(rd.u('a91'));
select public.refund_complete_partial(rd.rid('b1'), 12.5, 'sent by Vodafone Cash');
select rd.as_db();
select rd.ok((rd.o('b1')).payment_status = 'paid' and (select status from public.payments where order_id = rd.id('b1')) = 'paid', 'recorded: order and payment stay paid');
select rd.ok((select status = 'done' and amount = 12.5 and note = 'sent by Vodafone Cash' from public.refunds where order_id = rd.id('b1')), 'the amount actually sent and the note are kept');
select rd.ok(rd.bal(rd.u('b01')) = rd.v('bal')::numeric, 'the booster balance does not change');
select rd.ok(rd.house('b1') = -12.5 and (select count(*) from public.ledger_entries where order_id = rd.id('b1') and kind = 'refund' and account = 'house' and amount = -12.5) = 1, 'ledger: the shop absorbs 12.50');
select rd.ok(exists (select 1 from public.order_events where order_id = rd.id('b1') and kind = 'refund' and detail like 'Partial refund of $12.50 sent by hand%Vodafone%'), 'history line');
select rd.ok(exists (select 1 from public.notifications where user_id = rd.u('c01') and kind = 'refund_done' and order_id = rd.id('b1')), 'buyer told');
select rd.ok(rd.why('b1') = 'none', 'payout open after the money is back');
select rd.as_user(rd.u('a91'));
select rd.ok((public.order_views(array[rd.id('b1')])->0->'refund'->>'partial') = 'true', 'order detail gets the refund');
select public.record_payout(rd.id('b1'), array[rd.v('b1') || '/payout/sent.png'], 40, 'PayPal');
select rd.as_db();
select rd.ok(rd.bal(rd.u('b01')) = rd.v('bal')::numeric - 40, 'the booster is paid in full');
-- a second report on the same order: only one refund can be recorded
select rd.as_user(rd.u('c01')); select public.open_dispute(rd.v('code_b1'), 'other', 'Another problem with this order');
select rd.as_user(rd.u('a91'));
select rd.expect('a second refund decision', format('select public.resolve_dispute(%L, %L)', (select (x->>'id')::uuid from jsonb_array_elements(public.disputes_admin('open')) x where x->>'order' = rd.v('code_b1')), 'full_refund'), 'already recorded');
select rd.expect('reject still works', format('select public.resolve_dispute(%L, %L)', (select (x->>'id')::uuid from jsonb_array_elements(public.disputes_admin('open')) x where x->>'order' = rd.v('code_b1')), 'reject'), 'ok');
select rd.as_db();
-- cancelled, then asked again by order code: it stays the decided partial refund, never a full one
select rd.order('b3');
select rd.decide('b3', 'partial_refund', 6);
select rd.as_user(rd.u('a91')); select public.refund_cancel(rd.rid('b3'));
select rd.ok((public.refund_request_by_code(rd.v('code_b3'), 'Asking again by code')->>'amount')::numeric = 6, 'the decided amount again');
select rd.as_db();
select rd.ok((select partial and dispute_id = rd.disp('b3') from public.refunds where id = rd.rid('b3')), 'still partial, linked to the report');
-- reopening before a payout reverses the earning but never the refund row
select rd.order('b2');
select rd.decide('b2', 'partial_refund', 10);
select rd.as_user(rd.u('a91')); select public.refund_complete_partial(rd.rid('b2'), 10, 'cash');
select public.admin_reopen(rd.id('b2'), 'redo one part'); select rd.as_db();
select rd.ok((select count(*) from public.ledger_entries where order_id = rd.id('b2') and kind = 'refund') = 1 and rd.house('b2') = -10, 'the refund entry stays after a reopen');

-- ═══ C. edge cases ══════════════════════════════════════════════════════════════════════════
select rd.order('c1', 'open', 'unpaid');
select rd.as_user(rd.u('c01')); select public.open_dispute(rd.v('code_c1'), 'payment', 'I paid but it says unpaid');
select rd.as_user(rd.u('a91'));
select rd.expect('nothing paid, nothing to refund', format('select public.resolve_dispute(%L, %L)', rd.disp('c1'), 'full_refund'), 'Nothing was paid');
-- a refund already asked from the tab is linked, not doubled
select rd.order('c2');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('c2'), 'Asked from the Refunds tab');
select rd.as_user(rd.u('c01')); select public.open_dispute(rd.v('code_c2'), 'other', 'Please refund me');
select rd.as_user(rd.u('a91'));
select rd.expect('partial while a full one waits', format('select public.resolve_dispute(%L, %L, 5)', rd.disp('c2'), 'partial_refund'), 'already waiting');
select public.resolve_dispute(rd.disp('c2'), 'full_refund');
select rd.as_db();
select rd.ok(rd.n('c2', 'pending') = 1 and (select dispute_id = rd.disp('c2') from public.refunds where id = rd.rid('c2')), 'one waiting refund, now linked');

-- ═══ D. orders hit by the old bug, and decisions made before 39 ═════════════════════════════
select rd.order('d1');
select rd.as_user(rd.u('c01')); select public.open_dispute(rd.v('code_d1'), 'not_finished', 'Old style decision on this one');
select rd.as_db();
update public.disputes set status = 'resolved', resolution = 'full_refund', amount = 40, resolved_at = now() where id = rd.disp('d1');
update public.orders set payment_status = 'refunded' where id = rd.id('d1');          -- what 16 did
select rd.as_user(rd.u('a91'));
select rd.ok((public.refund_request_by_code(rd.v('code_d1'), 'Recording the money of the old decision')->>'method') = 'manual', 'the Refunds tab accepts it now');
select public.refund_complete(rd.rid('d1'), 'sent last week');
select rd.expect('but only once', format('select public.refund_request(%L, %L)', rd.id('d1'), 'Trying again'), 'already refunded');
select rd.as_db();
select rd.ok(rd.n('d1', 'done') = 1 and (rd.o('d1')).payment_status = 'refunded' and (select ledger_done from public.disputes where id = rd.disp('d1')), 'recorded');
select rd.order('d2');
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_d2')); select public.open_dispute(rd.v('code_d2'), 'not_finished', 'Old partial decision on this one');
select rd.as_db();
update public.disputes set status = 'resolved', resolution = 'partial_refund', amount = 7, resolved_at = now() where id = rd.disp('d2');
select rd.ok(rd.why('d2') ilike 'A refund was decided%', 'an old partial decision blocks the payout until recorded');
select rd.as_user(rd.u('a91'));
select rd.ok((public.refund_request(rd.id('d2'), 'Recording the old partial refund', rd.disp('d2'))->>'partial') = 'true', 'and can be started');

-- a provider refund report never finishes a partial request by itself
select rd.order('d3', 'done', 'paypal');
select rd.decide('d3', 'partial_refund', 5);
select public.payment_record('paypal', (select id from public.payments where order_id = rd.id('d3')), 'REF-d3', 'refunded', 'TXN-d3', null, null, '{}');
select rd.ok(rd.n('d3', 'pending') = 1, 'the partial request is left for the admin');

-- ═══ E. confirm for the buyer ═══════════════════════════════════════════════════════════════
select rd.order('e1');
select rd.as_user(rd.u('a93'));
select rd.ok(public.order_view(rd.id('e1'))->'actions' ? 'confirm_for_buyer', 'an Orders admin gets the button');
select rd.expect('a reason is required', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e1'), ' '), 'why you confirm');
select rd.as_user(rd.u('b01'));
select rd.expect('a booster cannot', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e1'), 'please'), 'Orders permission');
select rd.ok(public.order_view(rd.id('e1')) is null, 'and gets nothing from order_view (47)');
select rd.as_user(rd.u('c01'));
select rd.expect('nor the buyer through this door', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e1'), 'please'), 'Orders permission');
select rd.order('e2', 'started');
select rd.order('e3');
select rd.as_user(rd.u('c01')); select public.open_dispute(rd.v('code_e3'), 'other', 'Open problem on this one');
select rd.as_user(rd.u('a93'));
select rd.expect('not finished yet', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e2'), 'buyer said so'), 'In progress');
select rd.expect('open problem report', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e3'), 'buyer said so'), 'reported a problem');
select public.admin_confirm_for_buyer(rd.id('e1'), 'Buyer confirmed on Discord');
select rd.expect('not twice', format('select public.admin_confirm_for_buyer(%L, %L)', rd.id('e1'), 'again'), 'Completed');
select rd.ok(not (public.order_view(rd.id('e1'))->'actions' ? 'confirm_for_buyer'), 'the button is gone');
select rd.as_db();
select rd.ok((rd.o('e1')).client_confirmed_at is not null and (rd.o('e1')).stage = 'completed', 'completed');
select rd.ok((select count(*) from public.order_events where order_id = rd.id('e1') and kind = 'confirmed') = 1
  and exists (select 1 from public.order_events where order_id = rd.id('e1') and kind = 'confirmed' and actor_id = rd.u('a93') and detail like 'Confirmed for the buyer by an admin · Buyer confirmed on Discord'), 'one history line, with who and why');
select rd.ok(rd.why('e1') = 'none', 'payable like a buyer confirm');
select rd.as_user(rd.u('a91')); select public.record_payout(rd.id('e1'), array[rd.v('e1') || '/payout/sent.png'], 40, 'PayPal'); select rd.as_db();
select rd.ok((rd.o('e1')).stage = 'paid_out', 'paid out');
-- a buyer's own confirmation is still written as the buyer's
select rd.order('e4');
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_e4')); select rd.as_db();
select rd.ok(exists (select 1 from public.order_events where order_id = rd.id('e4') and kind = 'confirmed' and actor_name = 'Client' and detail = 'Client confirmed the job is done'), 'buyer confirm unchanged');

-- ═══ F. no payout on a refunded order or one with a refund in the way, whatever the timer says ════════════════
select rd.as_db();
-- b02 booster with a games profile · a95 host team admin
insert into auth.users(id, email, email_confirmed_at) values (rd.u('b02'), 'd5@x.test', now()), (rd.u('a95'), 'd6@x.test', now());
-- 46: finalizing a split and paying a batch need the Payouts permission now, so a91 does it below (a team leader, a95, could before)
insert into public.team_members(team_id, user_id, role, display_name) values (rd.id('host'), rd.u('b02'), 'booster', 'Second Booster'), (rd.id('host'), rd.u('a95'), 'admin', 'Team Admin');
insert into public.booster_profiles(user_id, slug, display_name, games) values (rd.u('b02'), 'rd-second', 'Second Booster', array['wow']);
create or replace function rd.late(k text) returns void language sql as $$ update public.orders set completed_at = now() - interval '40 days' where id = rd.id(k) $$;

select rd.order('f1');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('f1'), 'Client changed their mind'); select public.refund_complete(rd.rid('f1'), 'sent');
select rd.as_db(); select rd.late('f1');
select public.order_tick(rd.id('f1'));
select rd.ok((rd.o('f1')).client_confirmed_at is null, 'a refunded order never confirms itself');
select rd.ok(rd.why('f1') ilike 'This order was refunded%', 'refunded: blocked although the waiting days are over');
select rd.as_user(rd.u('a91'));
select rd.expect('record_payout on a refunded order', rd.payout('f1'), 'was refunded');
select rd.ok(not (public.order_view(rd.id('f1'))->'actions' ? 'record_payout'), 'no Pay booster button');
select rd.ok((public.order_views(array[rd.id('f1')])->0->>'payout_wait') ilike '%was refunded%', 'and the card says why');
select rd.as_db();
update public.orders set payment_status = 'paid' where id = rd.id('f1');          -- what a later "Mark paid" button in Discord does
select rd.ok(rd.why('f1') ilike 'This order was refunded%', 'flipped back to paid: still blocked (the refund record counts)');

select rd.order('f2');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('f2'), 'Waiting to be sent');
select rd.as_db(); select rd.late('f2'); select public.order_tick(rd.id('f2'));
select rd.ok((rd.o('f2')).client_confirmed_at is null and (rd.o('f2')).stage = 'awaiting_customer', 'a waiting refund stops the automatic confirmation');
select rd.ok(rd.why('f2') ilike 'A refund is waiting%', 'waiting refund: blocked after the timer');
select rd.as_user(rd.u('a91'));
select rd.expect('record_payout with a waiting refund', rd.payout('f2'), 'refund is waiting');

-- the Team hub batch payout: f4 is clean, f5 is refunded, f6 has a waiting partial refund
select rd.as_db();
create or replace function rd.bb() returns uuid language sql stable security definer set search_path = public as $$ select id from public.boosters where team_id = rd.id('host') and user_id = rd.u('b02') $$;
grant execute on function rd.bb() to authenticated;
select rd.ok(rd.bb() is not null, 'the booster has a payout entry');
select rd.order('f4');
select rd.order('f5');
select rd.order('f6');
insert into public.order_shares(order_id, booster_id, done) values (rd.id('f4'), rd.bb(), 1), (rd.id('f5'), rd.bb(), 1), (rd.id('f6'), rd.bb(), 1);
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_f4')); select public.confirm_order(rd.v('code_f5')); select public.confirm_order(rd.v('code_f6'));
select rd.as_user(rd.u('a91')); select public.lock_split(rd.id('f4'), true); select public.lock_split(rd.id('f5'), true); select public.lock_split(rd.id('f6'), true);
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('f5'), 'Full refund of this one'); select public.refund_complete(rd.rid('f5'), 'sent');
select rd.decide('f6', 'partial_refund', 5);
create or replace function rd.share(k text) returns numeric language sql stable security definer set search_path = public as $$ select b_share from public.calc_shares(rd.id(k)) where b_id = rd.bb() $$;
grant execute on function rd.share(text) to authenticated;
select rd.as_user(rd.u('a91'));
select rd.ok((select (x->>'owed')::numeric = round(rd.share('f4'), 4) and rd.share('f4') > 0 from jsonb_array_elements(public.team_balances(rd.id('host'))) x where x->>'id' = rd.bb()::text), 'hub: only the clean order is owed');
select public.make_payout_batch(rd.id('host'), array[rd.bb()], 1, 0, 'test');
select rd.expect('nothing else to pay', format('select public.make_payout_batch(%L, array[%L::uuid], 1, 0, null)', rd.id('host'), rd.bb()), 'Nothing to pay');
select rd.as_db();
select rd.ok((select count(*) from public.order_shares where booster_id = rd.bb() and batch_id is not null) = 1
  and (select batch_id is not null from public.order_shares where booster_id = rd.bb() and order_id = rd.id('f4')), 'the batch paid the clean order only');
select rd.as_user(rd.u('a91')); select public.refund_complete_partial(rd.rid('f6'), 5, 'sent');
select rd.as_user(rd.u('a91')); select public.make_payout_batch(rd.id('host'), array[rd.bb()], 1, 0, 'after the partial');
select rd.as_db();
select rd.ok((select batch_id is not null from public.order_shares where order_id = rd.id('f6')) and (select batch_id is null from public.order_shares where order_id = rd.id('f5')), 'partial sent: payable; fully refunded: never');

-- ═══ G. a fully refunded (or being refunded) order is not a job ═══════════════════════════════════════════
create or replace function rd.on_board(k text) returns boolean language sql as $$
  select exists (select 1 from jsonb_array_elements(public.job_board()->'jobs') j where j->>'id' = rd.id(k)::text) $$;
create or replace function rd.apps(k text, st text) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.order_applications where order_id = rd.id(k) and status = st $$;
grant execute on function rd.on_board(text), rd.apps(text, text) to authenticated;

select rd.order('g1', 'open');
select rd.as_user(rd.u('b02'));
select rd.ok(rd.on_board('g1'), 'a paid order is on the board');
select public.apply_for_job(rd.id('g1'), null);
select rd.ok(rd.apps('g1', 'applied') = 1 and (rd.o('g1')).stage = 'applied', 'applied');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('g1'), 'Client left before the start');
select rd.as_db();
select rd.ok(rd.apps('g1', 'applied') = 0 and rd.apps('g1', 'expired') = 1 and (rd.o('g1')).stage = 'open', 'the application expired');
select rd.as_user(rd.u('b02'));
select rd.ok(not rd.on_board('g1'), 'off the board while the refund waits');
select rd.expect('apply', format('select public.apply_for_job(%L)', rd.id('g1')), 'no longer open');
select rd.as_user(rd.u('a95'));
select rd.expect('a lead cannot start it', format('select public.start_job(%L)', rd.id('g1')), 'Apply for this job');   -- 50: a leader is treated like every booster
select rd.ok(public.order_view(rd.id('g1')) is null and not exists (select 1 from jsonb_array_elements(public.team_orders()) x where x->'actions' ? 'start_job'), 'no Start button');   -- 48: a leader has the team list
select rd.as_user(rd.u('a93')); select public.admin_assign(rd.id('g1'), rd.u('b02'), 'test');
select rd.as_user(rd.u('b02'));
select rd.expect('nor the assigned booster', format('select public.start_job(%L)', rd.id('g1')), 'being refunded');
select rd.as_user(rd.u('a93')); select public.admin_assign(rd.id('g1'), null, 'back');
select rd.as_user(rd.u('a91')); select public.refund_cancel(rd.rid('g1'));
select rd.as_user(rd.u('b02'));
select rd.ok(rd.on_board('g1'), 'a cancelled request (no problem report): back on the board');
select rd.expect('and can be applied for again', format('select public.apply_for_job(%L)', rd.id('g1')), 'ok');

-- done full refund, also after payment flips back to "paid"
select rd.order('g2', 'open');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('g2'), 'Full refund before the start'); select public.refund_complete(rd.rid('g2'), 'sent');
select rd.as_db(); update public.orders set payment_status = 'paid' where id = rd.id('g2');
select rd.as_user(rd.u('b02'));
select rd.ok(not rd.on_board('g2'), 'refunded: never on the board again');
select rd.as_user(rd.u('a95'));
select rd.expect('nor started', format('select public.start_job(%L)', rd.id('g2')), 'refunded|Apply for this job|not paid');

-- decided in a report, request cancelled: the decision still stands
select rd.order('g3', 'open');
select rd.decide('g3', 'full_refund');
select rd.as_user(rd.u('a91')); select public.refund_cancel(rd.rid('g3'));
select rd.as_user(rd.u('b02'));
select rd.ok(not rd.on_board('g3'), 'decided full refund: off the board even with the request cancelled');

-- a partial refund does not stop the work
select rd.order('g4', 'open');
select rd.decide('g4', 'partial_refund', 5);
select rd.as_user(rd.u('b02'));
select rd.ok(rd.on_board('g4'), 'partial: still a job');
select rd.as_user(rd.u('a95'));
select rd.expect('a leader cannot take it with Start', format('select public.start_job(%L)', rd.id('g4')), 'Apply for this job');   -- 50, changed on purpose
select rd.as_user(rd.u('a93')); select public.admin_assign(rd.id('g4'), rd.u('b02'), 'picked');
select rd.as_user(rd.u('b02'));
select rd.expect('and can be started', format('select public.start_job(%L)', rd.id('g4')), 'ok');   -- 51: it runs already, an old page's Start is accepted quietly

-- ═══ H. the Team hub follows the same rule as "Pay booster" ══════════════════════════════════════════════════
select rd.as_db();
update public.job_settings set gate_start = now() - interval '30 days';
-- a finished order with b02's share, the split marked finalized directly (as a history import does), unless skip
create or replace function rd.share_order(k text, state text default 'done') returns void language plpgsql as $$
begin
  perform rd.order(k, state);
  insert into public.order_shares(order_id, booster_id, done) values (rd.id(k), rd.bb(), 1);
end $$;
create or replace function rd.lock_db(k text) returns void language sql as $$ update public.orders set split_locked_at = now() where id = rd.id(k) $$;
create or replace function rd.paid_share(k text) returns boolean language sql stable security definer set search_path = public as $$
  select batch_id is not null from public.order_shares where order_id = rd.id(k) and booster_id = rd.bb() $$;
create or replace function rd.hold(k text) returns text language sql stable security definer set search_path = public as $$ select public.order_hub_problem(rd.o(k)) $$;
grant execute on function rd.paid_share(text), rd.hold(text) to authenticated;

select rd.share_order('h1');                          -- checked, the buyer has not confirmed yet
select rd.share_order('h2'); select rd.share_order('h3', 'started'); select rd.share_order('h4'); select rd.share_order('h5'); select rd.share_order('h6'); select rd.share_order('h7'); select rd.share_order('ok');
select rd.as_user(rd.u('a91'));
select rd.expect('finalize: not confirmed', format('select public.lock_split(%L, true)', rd.id('h1')), 'Waiting for the client');
select rd.expect('finalize: not completed', format('select public.lock_split(%L, true)', rd.id('h3')), 'not completed yet');
-- h2 open problem report
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_h2')); select public.open_dispute(rd.v('code_h2'), 'other', 'Something is wrong here');
select rd.as_user(rd.u('a91'));
select rd.expect('finalize: open report', format('select public.lock_split(%L, true)', rd.id('h2')), 'open dispute');
-- h4 waiting refund, h5 full refund done
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('h4'), 'Waiting to be sent');
select public.refund_request(rd.id('h5'), 'Sent back'); select public.refund_complete(rd.rid('h5'), 'sent');
select rd.as_user(rd.u('a91'));
select rd.expect('finalize: waiting refund', format('select public.lock_split(%L, true)', rd.id('h4')), 'refund is waiting');
select rd.expect('finalize: refunded', format('select public.lock_split(%L, true)', rd.id('h5')), 'was refunded');
-- h6 is paid with "Pay booster"
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_h6'));
-- 48 (changed on purpose): not while it has a split; the split is taken off first (the row comes back below, like a late draft)
select rd.as_user(rd.u('a91')); select rd.expect('Pay booster on an order with a split', rd.payout('h6'), 'paid in the Team hub');
select rd.as_db(); create temp table h6_split as select * from public.order_shares where order_id = rd.id('h6'); delete from public.order_shares where order_id = rd.id('h6');
select rd.as_user(rd.u('a91')); select public.record_payout(rd.id('h6'), array[rd.v('h6') || '/payout/sent.png'], 40, 'PayPal');
select rd.as_db(); insert into public.order_shares select * from h6_split;
select rd.as_user(rd.u('a91'));
select rd.expect('finalize: already paid', format('select public.lock_split(%L, true)', rd.id('h6')), 'Already paid with');
-- h7: confirmed by nobody, but the protection period is over (not yet ticked) · ok: confirmed
select rd.as_db(); select rd.late('h7');
select rd.as_user(rd.u('c01')); select public.confirm_order(rd.v('code_ok'));
-- every one finalized anyway (imports set this directly), so the batch must check again
select rd.as_db();
select rd.lock_db(k) from unnest(array['h1','h2','h3','h4','h5','h6','h7','ok']) k;
select rd.as_user(rd.u('a91'));
select rd.ok((select x->>'hold' ilike 'Waiting for the client%' from jsonb_array_elements(public.team_ledger(rd.id('host'))) x where x->>'code' = rd.v('code_h1'))
  and (select x->>'hold' is null from jsonb_array_elements(public.team_ledger(rd.id('host'))) x where x->>'code' = rd.v('code_ok')), 'the hub list says why');
select rd.ok((select (x->>'owed')::numeric = round(rd.share('ok') + rd.share('h7'), 4) from jsonb_array_elements(public.team_balances(rd.id('host'))) x where x->>'id' = rd.bb()::text), 'owed counts only what can be paid');
select rd.put('batch', public.make_payout_batch(rd.id('host'), array[rd.bb()], 1, 0, 'rule')::text);
select rd.as_db();
select rd.ok(rd.paid_share('ok') and rd.paid_share('h7'), 'the confirmed order and the one past its protection period are paid');
select rd.ok((rd.o('h7')).client_confirmed_at is not null, 'the batch confirmed it first, as "Pay booster" does');
select rd.ok(not (rd.paid_share('h1') or rd.paid_share('h2') or rd.paid_share('h3') or rd.paid_share('h4') or rd.paid_share('h5') or rd.paid_share('h6')), 'unconfirmed, disputed, unfinished, refunded, waiting and already-paid orders are not');
select rd.ok((select count(*) = 6 from jsonb_array_elements(rd.v('batch')::jsonb->'skipped') s
  where (s->>'code' = rd.v('code_h1') and s->>'reason' ilike 'Waiting for the client%') or (s->>'code' = rd.v('code_h2') and s->>'reason' ilike '%open dispute%')
     or (s->>'code' = rd.v('code_h3') and s->>'reason' ilike '%not completed%') or (s->>'code' = rd.v('code_h4') and s->>'reason' ilike 'A refund is waiting%')
     or (s->>'code' = rd.v('code_h5') and s->>'reason' ilike '%was refunded%') or (s->>'code' = rd.v('code_h6') and s->>'reason' ilike 'Already paid%')), 'each skipped order comes back with its reason');
select rd.as_user(rd.u('a91'));
select rd.expect('nothing left: the message says why', format('select public.make_payout_batch(%L, array[%L::uuid], 1, 0, null)', rd.id('host'), rd.bb()), 'Nothing to pay. Not payable yet: RD-');
-- and the other way round: what the hub paid, "Pay booster" refuses
select rd.as_user(rd.u('a91'));
select rd.expect('no second payment', rd.payout('ok'), 'Team hub batch');
select rd.ok(not (public.order_view(rd.id('ok'))->'actions' ? 'record_payout'), 'and no button');
-- an order from before this rule: "Confirm for buyer" opens it
select public.admin_confirm_for_buyer(rd.id('h1'), 'Delivered long ago, buyer confirmed on Discord');
select rd.as_user(rd.u('a91')); select public.make_payout_batch(rd.id('host'), array[rd.bb()], 1, 0, 'after confirm'); select rd.as_db();
select rd.ok(rd.paid_share('h1'), 'paid once confirmed');

-- imported history: finalized by the import, paid only after "Confirm for buyer"
select rd.as_user(rd.u('a91'));
select public.import_ledger(rd.id('host'), 'wow', '[{"date":"2026-01-05","ref":"old-1","service":"Old raid","price":30,"buyer":"Old Buyer","runs":1,"lock":true,"shares":[{"name":"Second Booster","done":1}]}]');
select rd.expect('imported history waits too', format('select public.make_payout_batch(%L, array[%L::uuid], 1, 0, null)', rd.id('host'), rd.bb()), 'Nothing to pay');
select rd.as_db();
select rd.put('imp', (select id::text from public.orders where imported and customer_name = 'Old Buyer'));
select rd.as_user(rd.u('a93')); select public.admin_confirm_for_buyer(rd.id('imp'), 'Old history, delivered');
select rd.as_user(rd.u('a91')); select public.make_payout_batch(rd.id('host'), array[rd.bb()], 1, 0, 'history'); select rd.as_db();
select rd.ok((select batch_id is not null from public.order_shares where order_id = rd.id('imp')), 'imported order paid after the confirmation');

-- ═══ I. the automatic confirmation waits for the refund ═════════════════════════════════════════════════════
select rd.order('i1');
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('i1'), 'Asked then dropped');
select rd.as_db(); select rd.late('i1'); select public.order_tick();
select rd.ok((rd.o('i1')).client_confirmed_at is null and (rd.o('i1')).stage = 'awaiting_customer', 'the tick skips it');
select rd.as_user(rd.u('a91')); select public.refund_cancel(rd.rid('i1'));
select rd.as_db(); select public.order_tick(rd.id('i1'));
select rd.ok((rd.o('i1')).client_confirmed_at is not null, 'request cancelled: it confirms');

-- ═══ J. Discord "Start" says why ════════════════════════════════════════════════════════════════════════════
insert into public.profiles(user_id, display_name) values (rd.u('a95'), 'Team Admin') on conflict (user_id) do nothing;
update public.profiles set discord_id = '959595959595959595' where user_id = rd.u('a95');
insert into public.platform_roles(user_id, role, perms) values (rd.u('a95'), 'admin', array['orders']);   -- 50: a leader alone can't start somebody else's job
create or replace function rd.discord(k text) returns jsonb language sql as $$ select public.discord_order_action(rd.id(k), 'start', '959595959595959595') $$;
select rd.order('j1', 'open');
select rd.as_user(rd.u('a93')); select public.admin_assign(rd.id('j1'), rd.u('b02'), 'picked'); select rd.as_db();
update public.orders set status = 'pending' where id = rd.id('j1');   -- 51: an order that waited with a booster before the update
select rd.as_user(rd.u('a91')); select public.refund_request(rd.id('j1'), 'Client left');
select rd.as_db(); select rd.put('d', rd.discord('j1')::text); select rd.as_db();
select rd.ok(rd.v('d')::jsonb->>'ok' = 'false' and rd.v('d')::jsonb->>'error' ilike 'This order is being refunded%', 'waiting refund: a clear answer');
select rd.ok((rd.o('j1')).status = 'pending', 'nothing started');
select rd.as_user(rd.u('a91')); select public.refund_complete(rd.rid('j1'), 'sent');
select rd.as_db(); select rd.put('d', rd.discord('j1')::text); select rd.as_db();
select rd.ok(rd.v('d')::jsonb->>'error' ilike '%being refunded (or was refunded)%', 'refunded: the same clear answer, not "Mark paid first"');
select rd.order('j2', 'open');
select rd.as_user(rd.u('a93')); select public.admin_assign(rd.id('j2'), rd.u('b02'), 'picked');
select rd.as_db(); select rd.put('d', rd.discord('j2')::text); select rd.as_db();
select rd.ok(rd.v('d')::jsonb->>'ok' = 'true' and (rd.o('j2')).status = 'in_progress', 'a normal order still starts');

-- an application that was already there when 39 runs expires, and 39 runs again with data in place
select rd.as_db();
insert into public.order_applications(order_id, booster_id) values (rd.id('g3'), rd.u('b02'));
\ir ../39_refund_disputes_admin_confirm.sql
select rd.ok(rd.apps('g3', 'applied') = 0, 'running 39 expires it');
rollback;
select 'test_refund_disputes: all checks passed' as result;

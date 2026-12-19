-- 39_refund_disputes_admin_confirm.sql: refunds decided from a problem report, and confirm-for-buyer.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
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
select rd.ok(not (public.order_view(rd.id('e1'))->'actions' ? 'confirm_for_buyer'), 'and has no button');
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
rollback;
select 'test_refund_disputes: all checks passed' as result;

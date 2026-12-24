-- Phase 7 (32_ledger.sql): the append-only money ledger. Record only: no payout, payment or refund rule is tested here
-- because none changed (test_payout_gate / test_payments still pass). Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- this file checks 32's commission rule, which still applies to orders paid before 40: switch 40's stamp off (rolled back)
alter table public.orders disable trigger orders_zzzzzz_booster_share;
create schema if not exists lg; grant usage on schema lg to anon, authenticated, service_role;
create table lg.box (k text primary key, v text); grant all on lg.box to anon, authenticated, service_role;
create or replace function lg.v(k text) returns text language sql stable as $$ select v from lg.box where box.k = $1 $$;
create or replace function lg.id(k text) returns uuid language sql stable as $$ select v::uuid from lg.box where box.k = $1 $$;
create or replace function lg.put(k text, v text) returns void language sql as $$ insert into lg.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function lg.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function lg.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function lg.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function lg.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function lg.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function lg.try(q text) returns text language plpgsql as $$
begin begin execute q; raise exception 'lg_rollback'; exception when others then if sqlerrm = 'lg_rollback' then return 'ok'; end if; return sqlerrm; end; end $$;
create or replace function lg.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := lg.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
-- booster balance / house balance, and counts, read as the database
create or replace function lg.bal(who uuid) returns numeric language sql stable security definer set search_path = public as $$ select coalesce(sum(amount), 0) from public.ledger_entries where user_id = who $$;
create or replace function lg.house() returns numeric language sql stable security definer set search_path = public as $$ select coalesce(sum(amount), 0) from public.ledger_entries where account = 'house' $$;
create or replace function lg.n(k text, kind text default null) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.ledger_entries where order_id = lg.id(k) and ($2 is null or ledger_entries.kind = $2) $$;
create or replace function lg.pay(k text, amt numeric) returns text language sql as $$
  select format('select public.record_payout(%L, array[%L], %s, %L)', lg.v(k), lg.v(k) || '/payout/sent.png', amt, 'PayPal') $$;
grant execute on all functions in schema lg to anon, authenticated, service_role;

-- b01 booster · b02 booster · a91 admin Payments+Payouts · a92 admin Settings · a93 admin Orders only · c01 client
insert into auth.users(id, email, email_confirmed_at) values
  (lg.u('b01'), 'l1@x.test', now()), (lg.u('b02'), 'l2@x.test', now()), (lg.u('a91'), 'l3@x.test', now()),
  (lg.u('a92'), 'l4@x.test', now()), (lg.u('a93'), 'l5@x.test', now()), (lg.u('c01'), 'l6@x.test', now());
select lg.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values
  (lg.id('host'), lg.u('b01'), 'booster', 'Ledger One'), (lg.id('host'), lg.u('b02'), 'booster', 'Ledger Two');
insert into public.platform_roles(user_id, role, perms, preset) values
  (lg.u('a91'), 'admin', array['payments', 'payouts'], null), (lg.u('a92'), 'admin', array['settings'], null), (lg.u('a93'), 'admin', array['orders'], null);
update public.trust_settings set dispute_days = 14;
update public.job_settings set gate_start = now() - interval '30 days';

-- a finished order for a booster: paid, assigned, started, proof checked (as the database, like the SQL Editor). Not completed yet when p_done is false.
create or replace function lg.order(k text, booster text, total numeric, done boolean default true, kind text default 'boost', hp numeric default null) returns void language plpgsql as $$
declare c text := 'LG-' || upper(k) || '0000';
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status, kind, house_percent)
  values (c, lg.id('host'), 'wow', 'World of Warcraft', 'Ledger Client', lg.u('c01'), jsonb_build_array(jsonb_build_object('title', 'Raid', 'qty', 1, 'price', total)), total, 'paid', kind, hp);
  perform lg.put(k, (select id::text from public.orders where code = c));
  perform lg.put('code_' || k, c);
  if kind = 'market' then return; end if;
  update public.orders set assigned_to = lg.u(booster), assigned_name = 'Ledger ' || booster where code = c;
  update public.orders set status = 'in_progress' where code = c;
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at)
    values (lg.id(k), lg.u(booster), 'Ledger ' || booster, 'checked', now(), true, now());
  insert into storage.objects(bucket_id, name) values ('order-proofs', lg.id(k)::text || '/payout/sent.png');
  if done then update public.orders set status = 'completed' where code = c; end if;
end $$;

-- ═══ A. booking at completion ═══════════════════════════════════════════════════════════
select lg.order('a1', 'b01', 50, false);
select lg.ok(lg.bal(lg.u('b01')) = 0, 'nothing is booked while the order is in progress');
update public.orders set status = 'completed' where id = lg.id('a1');
select lg.ok(lg.n('a1', 'earning') = 1 and lg.bal(lg.u('b01')) = 50, 'completed: the booster is credited the full total at 0% commission');
select lg.ok(lg.n('a1', 'commission') = 0 and lg.house() = 0, 'no commission row at 0%');
select lg.ok((select percent = 0 and account = 'booster' and note = 'Order completed' from public.ledger_entries where order_id = lg.id('a1') and kind = 'earning'), 'entry details');
-- completing again changes nothing (not possible to complete twice, but the trigger path is idempotent anyway)
select lg.ok(public.ledger_book((select o from public.orders o where o.id = lg.id('a1'))) is false and lg.n('a1') = 1, 'booking twice books nothing new');
-- an unpaid order that completes is not booked
select lg.order('un', 'b02', 30, false);
update public.orders set payment_status = 'unpaid' where id = lg.id('un');
update public.orders set status = 'completed' where id = lg.id('un');
select lg.ok(lg.n('un') = 0, 'an unpaid order is not booked');
update public.orders set payment_status = 'paid' where id = lg.id('un');
select lg.ok(lg.n('un', 'earning') = 1 and lg.bal(lg.u('b02')) = 30, 'when it is paid later, it is booked');
-- a marketplace order is never booked
select lg.order('mk', 'b01', 40, true, 'market');
update public.orders set status = 'completed' where id = lg.id('mk');
select lg.ok(lg.n('mk') = 0, 'marketplace orders are not booked here');

-- ═══ B. commission ══════════════════════════════════════════════════════════════════════
select lg.expect('commission needs Settings', 'select public.commission_save(20)', 'permission denied|Settings permission');
select lg.as_user(lg.u('a93')); select lg.expect('Orders-only admin cannot set it', 'select public.commission_save(20)', 'Settings permission');
select lg.as_user(lg.u('a92'));
select lg.expect('over 100', 'select public.commission_save(101)', 'between 0 and 100');
select lg.expect('negative', 'select public.commission_save(-1)', 'between 0 and 100');
select lg.ok(public.commission_save(20) = 20, 'Settings admin sets 20%');
select lg.as_db();
select lg.ok((select count(*) from public.audit_log where action = 'commission') >= 1, 'audited');
select lg.order('b1', 'b01', 100);
select lg.ok((select amount from public.ledger_entries where order_id = lg.id('b1') and kind = 'earning') = 80
         and (select amount from public.ledger_entries where order_id = lg.id('b1') and kind = 'commission') = 20, '20%: 80 to the booster, 20 to the house');
select lg.ok(lg.house() = 20 and lg.bal(lg.u('b01')) = 130, 'balances');
select lg.ok(public.job_earnings((select o from public.orders o where o.id = lg.id('b1'))) = 80, 'the job board shows the same 80 (job_earnings uses the same rule)');
-- an order's own percent beats the default; a team percent above 0 beats the default too
select lg.order('b2', 'b01', 100, true, 'boost', 10);
select lg.ok((select amount from public.ledger_entries where order_id = lg.id('b2') and kind = 'earning') = 90, 'order percent wins');
update public.teams set house_percent = 5 where id = lg.id('host');
select lg.order('b3', 'b02', 100);
select lg.ok((select amount from public.ledger_entries where order_id = lg.id('b3') and kind = 'earning') = 95, 'team percent (above 0) beats the platform default');
update public.teams set house_percent = 0 where id = lg.id('host');
select lg.as_user(lg.u('a92')); select public.commission_save(0); select lg.as_db();

-- ═══ C. payout ══════════════════════════════════════════════════════════════════════════
select lg.order('c1', 'b01', 60);
select lg.as_user(lg.u('c01')); select public.confirm_order(lg.v('code_c1')); select lg.as_db();
select lg.as_user(lg.u('a91')); select public.record_payout(lg.id('c1'), array[lg.v('c1') || '/payout/sent.png'], 60, 'PayPal'); select lg.as_db();
select lg.ok(lg.n('c1', 'payout') = 1 and (select amount from public.ledger_entries where order_id = lg.id('c1') and kind = 'payout') = -60, 'payout booked as -60');
select lg.ok((select sum(amount) from public.ledger_entries where order_id = lg.id('c1')) = 0, 'that order nets to zero: earned 60, paid 60');
-- payout without an amount is booked as the earned amount, with a note saying so
select lg.order('c2', 'b02', 25);
select lg.as_user(lg.u('c01')); select public.confirm_order(lg.v('code_c2')); select lg.as_db();
select lg.as_user(lg.u('a91')); select public.record_payout(lg.id('c2'), array[lg.v('c2') || '/payout/sent.png']); select lg.as_db();
select lg.ok((select amount = -25 and note like '%without an amount%' from public.ledger_entries where order_id = lg.id('c2') and kind = 'payout'), 'no amount typed: booked as earned, with a note');
-- an older order (completed before 32, so no earning exists): paying it books the earning first
select lg.order('c3', 'b01', 70);
select lg.as_db();
alter table public.ledger_entries disable trigger ledger_no_change;
delete from public.ledger_entries where order_id = lg.id('c3');          -- simulate "completed before 32" (test database only)
alter table public.ledger_entries enable trigger ledger_no_change;
select lg.as_user(lg.u('c01')); select public.confirm_order(lg.v('code_c3')); select lg.as_db();
select lg.as_user(lg.u('a91')); select public.record_payout(lg.id('c3'), array[lg.v('c3') || '/payout/sent.png'], 70, 'PayPal'); select lg.as_db();
select lg.ok(lg.n('c3', 'earning') = 1 and lg.n('c3', 'payout') = 1 and (select sum(amount) from public.ledger_entries where order_id = lg.id('c3')) = 0, 'older order: earning booked at payout, nets to zero');

-- ═══ D. reversals ═══════════════════════════════════════════════════════════════════════
-- reopened before the payout: reversed; completed again: booked again
select lg.order('d1', 'b02', 40);
select lg.ok(lg.n('d1', 'earning') = 1, 'd1 booked');
select lg.as_user(lg.u('a93')); select public.admin_reopen(lg.id('d1'), 'Wrong account details'); select lg.as_db();
select lg.ok(lg.n('d1', 'reversal') = 1 and (select sum(amount) from public.ledger_entries where order_id = lg.id('d1')) = 0, 'reopened before the payout: reversed');
select lg.ok((select r.amount = -e.amount and r.reverses = e.id from public.ledger_entries r join public.ledger_entries e on e.id = r.reverses where r.order_id = lg.id('d1')), 'the reversal points at the row it cancels');
update public.orders set status = 'completed' where id = lg.id('d1');
select lg.ok(lg.n('d1', 'earning') = 2 and (select sum(amount) from public.ledger_entries where order_id = lg.id('d1')) = 40, 'completed again: booked again, net 40');
-- reopened after the payout: the earning stays
update public.order_closeout set checked = true, work_state = 'checked' where order_id = lg.id('d1');
select lg.as_user(lg.u('c01')); select public.confirm_order(lg.v('code_d1')); select lg.as_db();
select lg.as_user(lg.u('a91')); select public.record_payout(lg.id('d1'), array[lg.v('d1') || '/payout/sent.png'], 40, 'PayPal'); select lg.as_db();
select lg.as_user(lg.u('a93')); select public.admin_reopen(lg.id('d1'), 'Client wants more'); select lg.as_db();
select lg.ok(lg.n('d1', 'reversal') = 1 and lg.n('d1', 'payout') = 1, 'reopened after the payout: nothing is reversed (the booster was paid)');
-- refunded before the payout: reversed
select lg.order('d2', 'b01', 55);
update public.orders set payment_status = 'refunded' where id = lg.id('d2');
select lg.ok((select sum(amount) from public.ledger_entries where order_id = lg.id('d2')) = 0 and lg.n('d2', 'reversal') = 1, 'refund before the payout: reversed');
-- refunded after the payout: the booster's balance goes negative (they owe it back)
select lg.order('d3', 'b02', 35);
select lg.as_user(lg.u('c01')); select public.confirm_order(lg.v('code_d3')); select lg.as_db();
select lg.as_user(lg.u('a91')); select public.record_payout(lg.id('d3'), array[lg.v('d3') || '/payout/sent.png'], 35, 'PayPal'); select lg.as_db();
select lg.put('b02_before', lg.bal(lg.u('b02'))::text);
update public.orders set payment_status = 'refunded' where id = lg.id('d3');
select lg.ok(lg.bal(lg.u('b02')) = lg.v('b02_before')::numeric - 35, 'refund after the payout: the booster owes it back (balance -35)');
-- the refund reversed once, not twice
update public.orders set payment_status = 'refunded' where id = lg.id('d3');
select lg.ok(lg.n('d3', 'reversal') = 1, 'a second refund update reverses nothing more');

-- ═══ E. append-only, access ═════════════════════════════════════════════════════════════
select lg.expect('no update', $q$update public.ledger_entries set amount = 1$q$, 'append-only');
select lg.expect('no delete', $q$delete from public.ledger_entries$q$, 'append-only');
select lg.expect('no truncate', $q$truncate public.ledger_entries$q$, 'append-only');
select lg.expect('a reversal can only happen once', format($q$insert into public.ledger_entries(order_id, kind, account, user_id, amount, reverses) select order_id, 'reversal', account, user_id, -amount, id from public.ledger_entries where order_id = %L and kind = 'earning' limit 1$q$, lg.id('d2')), 'duplicate|unique');
select lg.as_user(lg.u('b01'));
select lg.expect('no direct insert', $q$insert into public.ledger_entries(order_id, kind, account, user_id, amount) values (gen_random_uuid(), 'earning', 'booster', auth.uid(), 5)$q$, 'permission denied');
select lg.expect('no direct update', $q$update public.ledger_entries set amount = 1$q$, 'permission denied');
select lg.ok((select count(*) from public.ledger_entries) = (select count(*) from public.ledger_entries where user_id = lg.u('b01')), 'a booster reads only their own rows (and not the house rows)');
select lg.ok((public.my_earnings()->>'balance')::numeric = lg.bal(lg.u('b01')), 'my_earnings balance = the sum of entries');
select lg.ok((public.my_earnings()->>'earned')::numeric - (public.my_earnings()->>'paid')::numeric = (public.my_earnings()->>'balance')::numeric, 'earned - paid = balance');
select lg.ok(jsonb_array_length(public.my_earnings(3)->'entries') = 3, 'the limit works');
select lg.ok(public.my_earnings()::text !~* 'ledger client|LG-', 'no customer name or order code in the booster''s earnings');
select lg.expect('a booster cannot open the staff ledger', 'select public.ledger_admin()', 'Payments or Payouts');
select lg.expect('a booster cannot sync', format('select public.ledger_sync_order(%L)', lg.id('a1')), 'Payments or Payouts');
select lg.expect('a booster cannot backfill', 'select public.ledger_backfill()', 'full admin');
select lg.as_user(lg.u('c01'));
select lg.ok((select count(*) from public.ledger_entries) = 0 and (public.my_earnings()->>'balance')::numeric = 0, 'a client sees nothing');
select lg.as_anon();
select lg.expect('a visitor has no earnings', 'select public.my_earnings()', 'permission denied');
select lg.expect('a visitor cannot read the table', 'select count(*) from public.ledger_entries', 'permission denied');
select lg.as_user(lg.u('a91'));
select lg.ok((select count(*) from public.ledger_entries) = (select count(*) from public.ledger_entries where true) and (select count(*) from public.ledger_entries where account = 'house') >= 1, 'a Payments/Payouts admin reads every row');
select lg.ok(jsonb_array_length(public.ledger_admin()->'boosters') = 2 and (public.ledger_admin()->>'house')::numeric = lg.house(), 'ledger_admin: two boosters, the house total');
select lg.ok((select sum((b->>'balance')::numeric) from jsonb_array_elements(public.ledger_admin()->'boosters') b) = lg.bal(lg.u('b01')) + lg.bal(lg.u('b02')), 'ledger_admin balances = the entries');
select lg.ok(jsonb_array_length(public.ledger_admin(lg.u('b01'), 5)->'entries') = 5, 'filter by booster and limit');
select lg.as_user(lg.u('a93'));
select lg.expect('an Orders-only admin cannot read it', 'select public.ledger_admin()', 'Payments or Payouts');
select lg.as_db();
select lg.ok((select count(*) from public.ledger_entries) = (select count(*) from public.ledger_entries), 'sanity');

-- ═══ F. backfill and sync (owner tools) ═════════════════════════════════════════════════
select lg.order('f1', 'b01', 45);
select lg.as_db();
alter table public.ledger_entries disable trigger ledger_no_change;
delete from public.ledger_entries where order_id = lg.id('f1');          -- "completed before 32" (test database only)
alter table public.ledger_entries enable trigger ledger_no_change;
select lg.as_user(lg.u('a91')); select public.ledger_sync_order(lg.id('f1'));   -- Payments/Payouts admins can sync one order
select lg.expect('but not backfill (full admin only)', 'select public.ledger_backfill()', 'full admin');
select lg.as_db();
select lg.ok(lg.n('f1', 'earning') = 1, 'sync booked it');
select lg.as_user(lg.u('a91'));
select public.ledger_sync_order(lg.id('f1'));
select lg.as_db();
select lg.ok(lg.n('f1', 'earning') = 1, 'sync twice: nothing new');
insert into auth.users(id, email, email_confirmed_at) values (lg.u('a94'), 'l7@x.test', now()) on conflict do nothing;
insert into public.platform_roles(user_id, role, perms, preset) values (lg.u('a94'), 'owner', '{}', null) on conflict do nothing;
select lg.order('f2', 'b02', 15);
alter table public.ledger_entries disable trigger ledger_no_change;
delete from public.ledger_entries where order_id = lg.id('f2');
alter table public.ledger_entries enable trigger ledger_no_change;
select lg.as_user(lg.u('a94'));
select lg.ok(public.ledger_backfill() >= 1, 'the owner books older orders');
select lg.ok(public.ledger_backfill() = 0, 'a second press books nothing');
select lg.as_db();
select lg.ok(lg.n('f2', 'earning') = 1, 'f2 booked by the backfill');

-- ═══ G. a ledger failure never blocks the order ═════════════════════════════════════════
alter table public.ledger_entries add constraint lg_break check (false) not valid;
select lg.order('g1', 'b01', 10, false);
select lg.expect('completion still works', $q$update public.orders set status = 'completed' where code = 'LG-G10000'$q$, 'ok');
update public.orders set status = 'completed' where id = lg.id('g1');
select lg.ok(lg.n('g1') = 0 and exists (select 1 from public.order_events where order_id = lg.id('g1') and kind = 'ledger' and detail like 'Ledger: could not write%'), 'the order completed; a visible history line says the ledger failed');
alter table public.ledger_entries drop constraint lg_break;
select lg.as_user(lg.u('a91')); select public.ledger_sync_order(lg.id('g1')); select lg.as_db();
select lg.ok(lg.n('g1', 'earning') = 1, 'Sync fixes it');

-- ═══ H. the whole ledger adds up ════════════════════════════════════════════════════════
select lg.ok((select sum(amount) from public.ledger_entries where account = 'booster') = lg.bal(lg.u('b01')) + lg.bal(lg.u('b02')), 'sum of all booster entries = the two balances');
select lg.ok((select sum(amount) from public.ledger_entries where kind = 'reversal') = -(select sum(amount) from public.ledger_entries e where kind in ('earning', 'commission') and exists (select 1 from public.ledger_entries r where r.reverses = e.id)), 'every reversal cancels exactly its row');
rollback;
select 'test_ledger: all checks passed' as result;

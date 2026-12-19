-- 40_booster_share_and_money.sql: 60% share, a booster's own share, 4 days, PayPal partial and full refunds, bulk confirm.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists bm; grant usage on schema bm to anon, authenticated, service_role;
create table bm.box (k text primary key, v text); grant all on bm.box to anon, authenticated, service_role;
create or replace function bm.id(k text) returns uuid language sql stable as $$ select v::uuid from bm.box where box.k = $1 $$;
create or replace function bm.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function bm.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function bm.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function bm.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function bm.fails(q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception 'expected /%/ got: %', want, sqlerrm; end; raise exception 'expected /%/ but it worked: %', want, q; end $$;
create or replace function bm.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = bm.id(k) $$;
-- job_earnings is internal (the job board calls it): read it as the signed-in person
create or replace function bm.see(k text) returns numeric language sql stable security definer set search_path = public as $q$ select public.job_earnings(o) from public.orders o where o.id = bm.id(k) $q$;
create or replace function bm.earn(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'booster' and kind <> 'payout' $$;
create or replace function bm.house(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'house' $$;
grant execute on all functions in schema bm to anon, authenticated, service_role;

-- b01 booster · b02 top booster (65%) · a01 owner · a93 Orders only
insert into auth.users(id, email, email_confirmed_at) select bm.u(x), x || '@bm.test', now() from unnest(array['b01', 'b02', 'a01', 'a93']) x;
insert into public.platform_roles(user_id, role, perms, preset) values (bm.u('a01'), 'owner', '{}', null), (bm.u('a93'), 'admin', array['orders'], null);
insert into bm.box select 'host', id::text from public.teams where is_host;
insert into public.team_members(team_id, user_id, role, display_name) values (bm.id('host'), bm.u('b01'), 'booster', 'Normal'), (bm.id('host'), bm.u('b02'), 'booster', 'Top');
update public.job_settings set gate_start = now() - interval '30 days';

create or replace function bm.order(k text, pay text default 'paid', total numeric default 100) returns void language plpgsql as $$
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, items, total, payment_status)
  values ('BM-' || upper(k) || '000', bm.id('host'), 'wow', 'World of Warcraft', 'Client', '[{"title":"Raid","qty":1,"price":100}]', total, pay);
  insert into bm.box select k, id::text from public.orders where code = 'BM-' || upper(k) || '000';
end $$;
create or replace function bm.done(k text, who text) returns void language plpgsql as $$
begin
  update public.orders set assigned_to = bm.u(who), assigned_name = who where id = bm.id(k);
  update public.orders set status = 'in_progress' where id = bm.id(k);
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (bm.id(k), bm.u(who), who, 'checked', now(), true, now());
  update public.orders set status = 'completed' where id = bm.id(k);
end $$;

-- ═══ A. the share ═══════════════════════════════════════════════════════════
select bm.ok((select protection_days from public.job_settings) = 4, '4 days');
select bm.ok((select protection_days from public.market_settings) = 3 and (select commission_percent from public.market_settings) = 10, 'marketplace untouched');
select bm.order('a', 'unpaid');
select bm.ok((bm.o('a')).house_percent is null, 'nothing is set before payment');
update public.orders set payment_status = 'paid' where id = bm.id('a');
select bm.ok((bm.o('a')).share_percent = 60 and (bm.o('a')).house_percent = 40 and bm.see('a') = 60, 'paid: 60 to the booster, 40 to the house');
-- own share: only Payouts or Teams
select bm.as_user(bm.u('a93'));
select bm.fails($q$select public.booster_share_set(bm.u('b02'), 65)$q$, 'Payouts or Teams');
select bm.fails($q$select public.booster_share_default_save(50)$q$, 'Settings');
select bm.as_user(bm.u('a01')); select public.booster_share_set(bm.u('b02'), 65);
select bm.as_user(bm.u('b02')); select bm.ok(bm.see('a') = 65, 'the 65% booster sees 65 on the open job');
select bm.as_user(bm.u('b01')); select bm.ok(bm.see('a') = 60, 'others see 60');
select bm.as_db();
select bm.done('a', 'b02');
select bm.ok((bm.o('a')).share_percent = 65 and bm.earn('a') = 65 and bm.house('a') = 35, '65% booster: ledger 65 / 35');
-- the total is what the customer paid (after a discount): a provider fee never touches the booster
select bm.order('b', 'paid', 80); select bm.done('b', 'b01');
select bm.ok(bm.earn('b') = 48 and bm.house('b') = 32, '60% of the 80 paid');
-- a changed default does not touch orders already paid; an empty split field does not give the booster everything
select bm.order('c');
select bm.as_user(bm.u('a01')); select public.booster_share_default_save(50); select bm.as_db();
update public.orders set assigned_to = bm.u('b01') where id = bm.id('c');
select bm.ok((bm.o('c')).share_percent = 60, 'paid at 60 stays 60');
select set_config('app.split', '1', true);
update public.orders set house_percent = null where id = bm.id('c');
select bm.ok((bm.o('c')).house_percent = 40, 'blank stays 40');
update public.orders set house_percent = 10 where id = bm.id('c');
update public.orders set assigned_to = bm.u('b02') where id = bm.id('c');
select bm.ok((bm.o('c')).house_percent = 10, 'a share typed by an admin is kept');
select set_config('app.split', '', true);
-- an order paid before 40 (it has paid_at, no share) keeps what it had
alter table public.orders disable trigger orders_zzzzzz_booster_share;
select bm.order('old', 'unpaid'); update public.orders set payment_status = 'paid' where id = bm.id('old');
alter table public.orders enable trigger orders_zzzzzz_booster_share;
update public.orders set payment_status = 'unpaid' where id = bm.id('old');
update public.orders set payment_status = 'paid' where id = bm.id('old');
select bm.ok((bm.o('old')).house_percent is null and (bm.o('old')).share_percent is null, 'old order unchanged');

-- ═══ B. PayPal refunds ══════════════════════════════════════════════════════
select bm.as_user(bm.u('a01')); select public.booster_share_default_save(60); select bm.as_db();
select bm.order('p'); select bm.done('p', 'b01');
insert into public.payments(order_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
  values (bm.id('p'), 'paypal', 'sandbox', 'paid', 100, 100, 'REF-P', 'CAP-P', now());
select public.payment_refund(null, null, 'CAP-P', 'R1', 25, 25, 'USD', '{}');
select public.payment_refund(null, null, 'CAP-P', 'R1', 25, 25, 'USD', '{}');   -- the same notice again
select bm.ok((bm.o('p')).payment_status = 'paid', 'a partial refund leaves the order paid');
select bm.ok((select count(*) = 1 and sum(amount) = 25 and bool_and(partial and status = 'done') from public.refunds where order_id = bm.id('p')), 'one partial refund of 25, not doubled');
select bm.ok(bm.earn('p') = 60 and bm.house('p') = 15, 'booster keeps 60, the house absorbs 25');
select bm.ok(public.order_refund_hold(bm.o('p')) is null, 'the booster can still be paid');
select public.payment_refund(null, null, 'CAP-P', 'R2', 10, 35, 'USD', '{}');
select bm.ok((select amount = 35 from public.refunds where order_id = bm.id('p')) and bm.house('p') = 5, 'a second part adds up');
select public.payment_refund(null, null, 'CAP-P', 'R3', 65, 100, 'USD', '{}');
select bm.ok((bm.o('p')).payment_status = 'refunded', 'the rest: now the order is refunded');
select bm.ok(bm.earn('p') = 0 and bm.house('p') = 0, 'ledger back to zero, nothing taken twice');
-- recorded by hand first, then PayPal's notice for the same money
select bm.order('h'); select bm.done('h', 'b01');
insert into public.payments(order_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
  values (bm.id('h'), 'paypal', 'sandbox', 'paid', 100, 100, 'REF-H', 'CAP-H', now());
insert into public.refunds(order_id, amount, currency, reason, method, status, done_at, partial) values (bm.id('h'), 20, 'USD', 'Sent by hand', 'manual', 'done', now(), true);
insert into public.ledger_entries(order_id, kind, account, amount, currency, note) values (bm.id('h'), 'refund', 'house', -20, 'USD', 'by hand');
select public.payment_refund(null, null, 'CAP-H', 'H1', 20, 20, 'USD', '{}');
select bm.ok(bm.house('h') = 20 and (select amount from public.refunds where order_id = bm.id('h')) = 20, 'counted once');
-- one full refund event
select bm.order('f'); select bm.done('f', 'b01');
insert into public.payments(order_id, provider, mode, status, amount, paid_amount, provider_ref, provider_txn, paid_at)
  values (bm.id('f'), 'paypal', 'sandbox', 'paid', 100, 100, 'REF-F', 'CAP-F', now());
select public.payment_refund(null, null, 'CAP-F', 'F1', 100, 100, 'USD', '{}');
select bm.ok((bm.o('f')).payment_status = 'refunded' and bm.earn('f') = 0, 'a full refund marks it refunded');
select bm.as_user(bm.u('a01'));
select bm.fails($q$select public.payment_refund(null, null, 'CAP-F', 'F2', 1, 1, 'USD', '{}')$q$, 'permission denied');
select bm.as_db();

-- ═══ C. bulk confirm ════════════════════════════════════════════════════════
select bm.order('w1'); select bm.done('w1', 'b01');
select bm.order('w2'); select bm.done('w2', 'b02');
insert into public.team_secrets(team_id) values (bm.id('host')) on conflict do nothing;
update public.team_secrets set discord_webhook = 'https://discord.test/hook' where team_id = bm.id('host');
select bm.as_user(bm.u('b01')); select bm.fails('select public.confirm_waiting()', 'Orders permission');
select bm.as_user(bm.u('a93'));
select bm.ok(jsonb_array_length(public.confirm_waiting()) >= 2 and public.confirm_waiting() @> '[{"code":"BM-W1000"},{"code":"BM-W2000"}]', 'both are listed');
select bm.fails(format('select public.admin_confirm_for_buyer_bulk(array[%L]::uuid[], %L)', bm.id('w1'), ''), 'why you confirm');
select bm.as_db(); delete from net.calls;
select bm.as_user(bm.u('a93'));
select bm.ok(public.admin_confirm_for_buyer_bulk(array[bm.id('w1'), bm.id('w2')], 'Old orders, checked with the clients') = 2, 'two confirmed');
select bm.as_db();
select bm.ok((bm.o('w1')).client_confirmed_at is not null and (bm.o('w2')).client_confirmed_at is not null, 'confirmed');
select bm.ok((select count(*) from net.calls where url = 'https://discord.test/hook') = 1
   and (select body->>'content' from net.calls where url = 'https://discord.test/hook') ~ 'BM-W1000, BM-W2000', 'ONE summary message with both codes');
select bm.ok((select count(*) from public.order_events where order_id in (bm.id('w1'), bm.id('w2')) and kind = 'confirmed' and actor_id = bm.u('a93')) = 2, 'one history line per order, with who did it');
rollback;

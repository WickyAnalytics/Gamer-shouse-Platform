-- A partial refund of a marketplace sale lowers the seller's share (54_market_partial_refunds.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists mp; grant usage on schema mp to anon, authenticated, service_role;
create or replace function mp.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function mp.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function mp.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function mp.as_db() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claims', '', false); end $$;
create or replace function mp.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema mp to anon, authenticated, service_role;
create table mp.box (k text primary key, v text); grant all on mp.box to anon, authenticated, service_role;
create or replace function mp.v(k text) returns text language sql stable as $$ select v from mp.box where box.k = $1 $$;
create or replace function mp.id(k text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.orders where code = mp.v(k) $$;
create or replace function mp.rid(k text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.refunds where order_id = mp.id(k) order by requested_at desc limit 1 $$;
create or replace function mp.deal(k text) returns public.market_deals language sql stable security definer set search_path = public as $$ select d.* from public.market_deals d where order_id = mp.id(k) $$;
grant execute on all functions in schema mp to anon, authenticated, service_role;

-- 541 seller (own commission 10% keeps the sums simple), 542 buyer, 543 Payments + Orders admin, 544 Payouts admin
insert into auth.users(id, email, email_confirmed_at) select mp.u(n), 'mp' || n || '@x.test', now() from unnest(array['541', '542', '543', '544']) n;
insert into public.platform_roles(user_id, role, perms) values (mp.u('543'), 'admin', array['payments', 'orders']), (mp.u('544'), 'admin', array['payouts']);
insert into public.sellers(user_id, display_name, slug, commission_percent) values (mp.u('541'), 'Part Seller', 'part-seller', 10);
insert into public.market_games(slug, name) values ('mp-game', 'MP Game');
insert into public.market_categories(id, game, name) values (mp.u('5490'), 'mp-game', 'Gold');
insert into public.market_listings(id, seller_id, category_id, title, price, stock) values (mp.u('5491'), mp.u('541'), mp.u('5490'), 'Gold pack', 100, 1000);
create or replace function mp.sale(k text) returns void language plpgsql as $$
begin
  perform mp.as_user(mp.u('542'));
  insert into mp.box values (k, public.market_buy(null, mp.u('5491'), 1, 'Buyer', null, null));
  perform mp.as_db();
  update public.orders set payment_status = 'paid' where code = mp.v(k);
end $$;
create or replace function mp.partial(k text, a numeric) returns void language plpgsql as $$
declare dsp uuid;
begin
  perform mp.as_user(mp.u('542')); perform public.open_dispute(mp.v(k), 'other', 'Only a part of it arrived here'); perform mp.as_db();
  select id into dsp from public.disputes where order_id = mp.id(k) and status = 'open';
  perform mp.as_user(mp.u('543')); perform public.resolve_dispute(dsp, 'partial_refund', a, 'Part came'); perform mp.as_db();
end $$;

-- 1. $100 sale, $40 back: as if it was a $60 sale
select mp.sale('a'); select mp.partial('a', 35);
select mp.ok((mp.deal('a')).seller_amount = 90, 'only decided, nothing sent: nothing changes yet');
select mp.as_user(mp.u('543')); select public.refund_complete_partial(mp.rid('a'), 40, 'sent by hand'); reset role;
select mp.ok((mp.deal('a')).commission = 6 and (mp.deal('a')).seller_amount = 54 and (mp.deal('a')).gross = 100, 'the amount really sent counts: 10% of $60, the seller gets $54');
select mp.ok((select payment_status from public.orders where id = mp.id('a')) = 'paid', 'the order stays paid');
select mp.ok(not exists (select 1 from public.ledger_entries where order_id = mp.id('a')), 'nothing in the booster ledger');
select mp.ok(exists (select 1 from public.notifications where user_id = mp.u('541') and kind = 'sale_refund' and body like '%$40.00 back. You receive $54.00%'), 'the seller is told');
select mp.as_user(mp.u('541'));
select mp.ok((public.my_seller() -> 'balance' ->> 'pending')::numeric = 54, 'on hold: 54');
select mp.ok(public.seller_orders() @> '[{"gross": 100, "refunded": 40, "commission": 6, "seller_amount": 54}]', 'the seller sees why');
select mp.as_user(mp.u('542')); select public.market_confirm(mp.v('a')); reset role;
select mp.ok(public.seller_sales_60(mp.u('541')) = 60, 'the rank counts $60');
-- 2. the payout: 54 - (2% + $1)
select mp.as_user(mp.u('544'));
select mp.ok((public.market_pay_seller(mp.u('541'), 51.92, 'PayPal', 'T1') ->> 'gross')::numeric = 54, 'the payout is made of the lower share');
reset role;

-- 3. PayPal reports it: once, a second part on top, and never twice for the same notice
select mp.sale('b'); select mp.as_db();
insert into public.payments(id, order_id, provider, mode, amount, currency, status, provider_ref, provider_txn, paid_at, paid_amount)
  select mp.u('5492'), id, 'paypal', 'sandbox', 100, 'USD', 'paid', 'MP-REF', 'MP-CAP', now(), 100 from public.orders where id = mp.id('b');
select public.payment_refund(mp.u('5492'), null, null, 'RF-1', 25, 25, 'USD', '{}');
select mp.ok((mp.deal('b')).commission = 7.5 and (mp.deal('b')).seller_amount = 67.5, 'PayPal: 10% of $75');
select public.payment_refund(mp.u('5492'), null, null, 'RF-1', 25, 25, 'USD', '{}');
select mp.ok((mp.deal('b')).seller_amount = 67.5, 'the same notice again changes nothing');
select public.payment_refund(mp.u('5492'), null, null, 'RF-2', 15, 40, 'USD', '{}');
select mp.ok((mp.deal('b')).seller_amount = 54, 'a second part: $40 back in total');
select mp.ok(not exists (select 1 from public.ledger_entries where order_id = mp.id('b')), 'nothing in the booster ledger from PayPal');

-- 4. the seller was already paid: by hand is refused; a PayPal report is kept, the share stays and the admins are told
select mp.sale('c'); select mp.partial('c', 10); select mp.as_db();
update public.market_deals set payout_id = (select id from public.seller_payouts limit 1) where order_id = mp.id('c');
select mp.as_user(mp.u('543'));
select mp.expect_error(format($q$select public.refund_complete_partial(%L, 10, 'sent')$q$, mp.rid('c')), 'already paid');
select mp.as_db();
select mp.ok((mp.deal('c')).seller_amount = 90, 'and nothing changed');
select mp.sale('d'); select mp.as_db();
update public.market_deals set payout_id = (select id from public.seller_payouts limit 1) where order_id = mp.id('d');
insert into public.payments(id, order_id, provider, mode, amount, currency, status, provider_ref, provider_txn, paid_at, paid_amount)
  select mp.u('5493'), id, 'paypal', 'sandbox', 100, 'USD', 'paid', 'MP-REF2', 'MP-CAP2', now(), 100 from public.orders where id = mp.id('d');
select mp.ok(public.payment_refund(mp.u('5493'), null, null, 'RF-3', 25, 25, 'USD', '{}') ->> 'ok' = 'true', 'the PayPal report is not lost');
select mp.ok((mp.deal('d')).seller_amount = 90 and exists (select 1 from public.notifications where order_id = mp.id('d') and title = 'Refund after the seller was paid'), 'the share stays, the admins are told');

-- 5. a cent does not get lost
select mp.sale('e'); select mp.partial('e', 33.33);
select mp.as_user(mp.u('543')); select public.refund_complete_partial(mp.rid('e'), 33.33, 'sent by hand'); reset role;
select mp.ok((mp.deal('e')).commission + (mp.deal('e')).seller_amount = 66.67 and (mp.deal('e')).commission = 6.67, 'commission + share = what the buyer paid');
rollback;

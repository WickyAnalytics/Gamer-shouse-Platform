-- The seller marketplace (22_seller_market.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists sm; grant usage on schema sm to anon, authenticated, service_role;
create or replace function sm.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function sm.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function sm.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function sm.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function sm.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema sm to anon, authenticated, service_role;
create table sm.box (k text primary key, v text); grant all on sm.box to anon, authenticated, service_role;
create or replace function sm.v(k text) returns text language sql stable as $$ select v from sm.box where box.k = $1 $$;
grant execute on function sm.v(text) to anon, authenticated, service_role;
-- the database itself finishes a step (like the owner in the SQL editor): no JWT
create or replace function sm.as_db() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claims', '', false); end $$;

-- people: owner (seeded, ...0a), a Catalog admin, a Users admin, a Payouts admin, a seller, a second seller, a buyer,
-- a host-team booster, an unconfirmed account
insert into auth.users(id, email, email_confirmed_at) values (sm.u('301'), 'smcat@x.test', now()), (sm.u('302'), 'smusers@x.test', now()),
  (sm.u('303'), 'smpay@x.test', now()), (sm.u('304'), 'seller.one@x.test', now()), (sm.u('305'), 'seller.two@x.test', now()),
  (sm.u('306'), 'buyer@x.test', now()), (sm.u('307'), 'smboost@x.test', now()), (sm.u('308'), 'unconfirmed@x.test', null);
insert into public.platform_roles(user_id, role, perms, preset) values (sm.u('301'), 'admin', array['catalog'], null),
  (sm.u('302'), 'admin', array['users'], null), (sm.u('303'), 'admin', array['payouts'], null);
insert into public.team_members(team_id, user_id, role, display_name) select id, sm.u('307'), 'booster', 'Host Booster' from public.teams where is_host;

-- 1. games and categories: Catalog permission only
select sm.as_user(sm.u('304'));
select sm.expect_error($q$select public.market_save_game('aion-2', 'Aion 2')$q$, 'Catalog permission');
reset role;
select sm.as_user(sm.u('301'));
select public.market_save_game('aion-2', 'Aion 2', true, 1);
select public.market_save_game('old-game', 'Old Game', false, 2);
insert into sm.box values ('cat', public.market_save_category(null, 'aion-2', 'Kinah', 'currency', '1M Kinah')::text);
insert into sm.box values ('cat_off', public.market_save_category(null, 'old-game', 'Gold', 'currency', null)::text);
select sm.expect_error($q$select public.market_save_category(null, 'nope', 'X', 'item')$q$, 'Add the game first');
select sm.expect_error($q$select public.market_settings_save(5, 3)$q$, 'Settings permission');
reset role;
select sm.as_anon();
select sm.ok((select count(*) from public.market_games) = 1, 'visitors see active games only');
select sm.ok((select count(*) from public.market_categories) = 1, 'visitors see active categories only');
select sm.expect_error($q$insert into public.market_games(slug, name) values ('x', 'X')$q$, 'permission denied');
reset role;
select sm.as_user(sm.u('a'));
select public.market_settings_save(10, 3, 24);
reset role;

-- 2. applying to sell
select sm.as_user(sm.u('308'));
select sm.expect_error($q$select public.apply_as_seller(array['Aion 2'], 'Kinah', null, 'u#1')$q$, 'Confirm your e-mail');
reset role;
select sm.as_user(sm.u('304'));
select sm.expect_error($q$select public.apply_as_seller('{}', 'Kinah', null, 'u#1')$q$, 'Pick the games');
insert into sm.box values ('app1', public.apply_as_seller(array['Aion 2'], 'Kinah and items', '3 years', 'seller1#1')::text);
select sm.expect_error($q$select public.apply_as_seller(array['Aion 2'], 'Kinah', null, 'u#1')$q$, 'already have an application');
select sm.expect_error($q$select public.seller_save_listing(null, sm.v('cat')::uuid, 'Kinah fast', null, 1.5, 100)$q$, 'Only active sellers');
select sm.expect_error($q$select public.seller_applications_list()$q$, 'Users permission');
reset role;
select sm.as_user(sm.u('305'));
insert into sm.box values ('app2', public.apply_as_seller(array['Aion 2'], 'Accounts', null, 'seller2#2')::text);
reset role;
select sm.as_user(sm.u('302'));
select sm.ok(jsonb_array_length(public.seller_applications_list()) = 2, 'Users admin sees both applications');
select sm.ok(public.review_seller_application(sm.v('app1')::uuid, 'approve', 'welcome') ->> 'status' = 'approved', 'approved');
select sm.ok(public.review_seller_application(sm.v('app2')::uuid, 'approve') ->> 'status' = 'approved', 'second approved');
select sm.expect_error(format($q$select public.review_seller_application(%L, 'reject')$q$, sm.v('app1')), 'already approved');
reset role;

-- 3. the seller lists offers and sets the price
select sm.as_user(sm.u('304'));
select sm.expect_error($q$select public.seller_save_listing(null, sm.v('cat_off')::uuid, 'Gold', null, 1, 10)$q$, 'Pick a game and category');
select sm.expect_error($q$select public.seller_save_listing(null, sm.v('cat')::uuid, 'Kinah', null, 0, 10)$q$, 'price above 0');
insert into sm.box values ('l1', public.seller_save_listing(null, sm.v('cat')::uuid, 'Kinah, fast delivery', 'Face to face trade', 2.50, 100, 10, 50, 30, 'EU')::text);
insert into sm.box values ('l2', public.seller_save_listing(null, sm.v('cat')::uuid, 'Kinah paused', null, 2.00, 100, 1, null, null, null, 'paused')::text);
select sm.ok((public.my_seller() -> 'seller' ->> 'commission_percent')::numeric = 8.99, 'seller sees the commission of a new seller (53: Bronze)');
select sm.ok(jsonb_array_length(public.my_seller() -> 'listings') = 2, 'seller sees own offers');
select sm.expect_error($q$update public.market_listings set price = 0.01$q$, 'permission denied');
reset role;
select sm.as_user(sm.u('305'));
select sm.expect_error(format($q$select public.seller_save_listing(%L, %L, 'Mine now', null, 1, 1)$q$, sm.v('l1'), sm.v('cat')), 'Offer not found');
select sm.expect_error(format($q$select public.seller_remove_listing(%L)$q$, sm.v('l1')), 'Offer not found');
reset role;
select sm.as_anon();
select sm.ok(jsonb_array_length(public.market_offers('aion-2')) = 1, 'only the active offer is public');
select sm.ok(not (public.market_offers('aion-2') -> 0 -> 'seller' ? 'email'), 'no seller contact details in public offers');
select sm.expect_error(format($q$select public.market_buy(null, %L, 10, 'Guest', null, null)$q$, sm.v('l1')), 'permission denied|Sign in to buy');
select sm.expect_error($q$select count(*) from public.sellers$q$, 'permission denied');
reset role;

-- 4. buying: limits, own offer, stock held
select sm.as_user(sm.u('304'));
select sm.expect_error(format($q$select public.market_buy(null, %L, 10, 'Me', null, null)$q$, sm.v('l1')), 'your own offer');
reset role;
select sm.as_user(sm.u('306'));
select sm.expect_error(format($q$select public.market_buy(null, %L, 5, 'Buyer', null, null)$q$, sm.v('l1')), 'minimum for this offer is 10');
select sm.expect_error(format($q$select public.market_buy(null, %L, 60, 'Buyer', null, null)$q$, sm.v('l1')), 'maximum for this offer is 50');
select sm.expect_error(format($q$select public.market_buy(null, %L, 1, 'Buyer', null, null)$q$, sm.v('l2')), 'no longer available');
insert into sm.box values ('o1', public.market_buy(null, sm.v('l1')::uuid, 20, 'Buyer One', 'buyer#1', 'Character: Hero, server EU-1'));
insert into sm.box values ('o2', public.market_buy(null, sm.v('l1')::uuid, 10, 'Buyer One', null, null));
insert into sm.box values ('o3', public.market_buy(null, sm.v('l1')::uuid, 10, 'Buyer One', null, null));
reset role;
insert into sm.box select 'id' || right(k, 1), (select id::text from public.orders where code = v) from sm.box where k in ('o1', 'o2', 'o3');
select sm.ok((select total = 50 and kind = 'market' and payment_plan = 'upfront' and client_id = sm.u('306') from public.orders where code = sm.v('o1')), 'order total 20 × 2.50, pay first');
select sm.ok((select commission = 4.50 and seller_amount = 45.50 and state = 'awaiting_payment' from public.market_deals where order_id = sm.v('id1')::uuid), 'commission 8.99% kept by the site');
select sm.ok((select stock = 60 from public.market_listings where id = sm.v('l1')::uuid), 'stock held for unpaid orders');

-- the seller cannot see unpaid orders or deliver before payment; boosters never see marketplace orders
select sm.as_user(sm.u('304'));
select sm.ok(jsonb_array_length(public.seller_orders('all')) = 0, 'unpaid orders are not shown to the seller');
select sm.expect_error(format($q$select public.seller_deliver(%L)$q$, sm.v('id1')), 'Only paid orders');
reset role;
select sm.as_user(sm.u('307'));
select sm.ok(not exists (select 1 from public.orders where kind = 'market'), 'a booster does not see marketplace orders');
select sm.expect_error(format($q$select public.start_job(%L)$q$, sm.v('id1')), 'delivered by their seller');
reset role;

-- 5. the buyer cancels an unpaid order: stock goes back
select sm.as_user(sm.u('305'));
select sm.expect_error(format($q$select public.market_cancel_unpaid(%L)$q$, sm.v('o3')), 'Order not found');
reset role;
select sm.as_user(sm.u('306'));
select public.market_cancel_unpaid(sm.v('o3'));
reset role;
select sm.ok((select status = 'cancelled' from public.orders where code = sm.v('o3')), 'order cancelled');
select sm.ok((select state = 'cancelled' from public.market_deals where order_id = sm.v('id3')::uuid), 'deal cancelled');
select sm.ok((select stock = 70 from public.market_listings where id = sm.v('l1')::uuid), 'stock back');

-- 6. payment comes in (the webhook / an admin), the seller delivers, the buyer confirms
select sm.as_db();
update public.orders set payment_status = 'paid' where code in (sm.v('o1'), sm.v('o2'));
select sm.ok((select count(*) = 2 from public.market_deals where state = 'paid'), 'paid orders are paid deals');
select sm.as_user(sm.u('304'));
select sm.ok(jsonb_array_length(public.seller_orders()) = 2, 'seller sees the paid orders');
select sm.ok(not (public.seller_orders() -> 0 ? 'email') and not (public.seller_orders() -> 0 ? 'discord'), 'no buyer contact details for the seller');
select public.seller_message(sm.v('id1')::uuid, 'Hi! Online now, meet at the market');
select public.seller_deliver(sm.v('id1')::uuid, 'Traded in game');
select sm.expect_error(format($q$select public.market_confirm(%L)$q$, sm.v('o1')), 'Order not found');
reset role;
select sm.ok((select status = 'in_progress' from public.orders where code = sm.v('o1')), 'delivered → order in progress');
select sm.ok((select sender = 'seller' from public.order_messages where order_id = sm.v('id1')::uuid limit 1), 'seller message on the order');
select sm.as_user(sm.u('306'));
select sm.ok(public.market_order(sm.v('o1')) ->> 'state' = 'delivered', 'buyer sees delivered');
select public.market_confirm(sm.v('o1'));
reset role;
select sm.ok((select status = 'completed' and client_confirmed_at is not null from public.orders where code = sm.v('o1')), 'confirmed → order completed');
select sm.ok((select state = 'completed' and completed_how = 'buyer' from public.market_deals where order_id = sm.v('id1')::uuid), 'deal completed by the buyer');

-- 7. protection period: delivered and not confirmed → completes by itself, unless there is an open dispute
select sm.as_user(sm.u('304'));
select public.seller_deliver(sm.v('id2')::uuid);
reset role;
update public.market_deals set release_after = now() - interval '1 minute' where order_id = sm.v('id2')::uuid;
insert into public.disputes(order_id, client_id, reason, details) values (sm.v('id2')::uuid, sm.u('306'), 'not_as_described', 'Got less than ordered');
select sm.as_user(sm.u('304'));
select sm.ok((public.my_seller() -> 'balance' ->> 'pending')::numeric = 22.75, 'disputed order stays pending');
reset role;
update public.disputes set status = 'resolved' where order_id = sm.v('id2')::uuid;
select sm.as_user(sm.u('304'));
select sm.ok((public.my_seller() -> 'balance' ->> 'available')::numeric = 68.25, 'after the period: both sales available (45.50 + 22.75)');
reset role;
select sm.ok((select status = 'completed' from public.orders where code = sm.v('o2')), 'auto-completed order');

-- 8. payouts
select sm.as_user(sm.u('302'));
select sm.ok((public.market_sellers_admin() -> 0 -> 'payout_details') = 'null'::jsonb, 'Users admin does not see payout details');
select sm.expect_error(format($q$select public.market_record_payout(%L, 'paypal', 'TX1')$q$, sm.u('304')), 'Payouts permission');
reset role;
select sm.as_user(sm.u('304'));
select public.seller_save_profile('Kinah King', 'PayPal', 'seller1@paypal.test');
reset role;
select sm.as_user(sm.u('303'));
select sm.ok(public.market_sellers_admin() @> '[{"name": "Kinah King", "payout_details": "seller1@paypal.test", "available": 68.25}]', 'Payouts admin sees what is owed');
select sm.ok((public.market_record_payout(sm.u('304'), 'PayPal', 'TX-1') ->> 'amount')::numeric = 65.88, 'paid everything available minus 2% + $1 (53)');
select sm.expect_error(format($q$select public.market_record_payout(%L, 'PayPal', 'TX-2')$q$, sm.u('304')), 'Nothing to pay');
reset role;
select sm.as_db();
select sm.expect_error(format($q$update public.orders set payment_status = 'refunded' where code = %L$q$, sm.v('o1')), 'already paid');

-- 9. unpaid orders expire; hidden and suspended
select sm.as_user(sm.u('306'));
insert into sm.box values ('o4', public.market_buy(null, sm.v('l1')::uuid, 10, 'Buyer One', null, null));
reset role;
select sm.ok((select stock = 60 from public.market_listings where id = sm.v('l1')::uuid), 'stock held again');
update public.market_deals set created_at = now() - interval '25 hours' where order_id = (select id from public.orders where code = sm.v('o4'));
select sm.as_anon();
select sm.ok(jsonb_array_length(public.market_offers()) = 1, 'offer still public');
reset role;
select sm.as_user(sm.u('304'));
select public.my_seller();
reset role;
select sm.ok((select status = 'cancelled' from public.orders where code = sm.v('o4')), 'unpaid order expired');
select sm.ok((select stock = 70 from public.market_listings where id = sm.v('l1')::uuid), 'stock back after expiry');

select sm.as_user(sm.u('301'));
select public.market_hide_listing(sm.v('l1')::uuid, true, 'Misleading title');
reset role;
select sm.as_user(sm.u('304'));
select public.seller_save_listing(sm.v('l1')::uuid, sm.v('cat')::uuid, 'Kinah, fast delivery', null, 2.50, 50, 10, 50, 30, 'EU', 'active');
reset role;
select sm.ok((select status = 'hidden' from public.market_listings where id = sm.v('l1')::uuid), 'a seller cannot un-hide an offer an admin hid');
select sm.as_user(sm.u('301'));
select public.market_hide_listing(sm.v('l1')::uuid, false);
reset role;
select sm.as_user(sm.u('304'));
select public.seller_save_listing(sm.v('l1')::uuid, sm.v('cat')::uuid, 'Kinah, fast delivery', null, 2.50, 50, 10, 50, 30, 'EU', 'active');
reset role;
select sm.as_anon();
select sm.ok(jsonb_array_length(public.market_offers()) = 1, 'shown again');
reset role;
select sm.as_user(sm.u('302'));
select public.market_set_seller(sm.u('304'), 'suspended', 'Chargebacks');
reset role;
select sm.as_anon();
select sm.ok(jsonb_array_length(public.market_offers()) = 0, 'a suspended seller''s offers disappear');
reset role;
select sm.as_user(sm.u('304'));
select sm.expect_error(format($q$select public.seller_save_listing(null, %L, 'New one', null, 1, 1)$q$, sm.v('cat')), 'Only active sellers');
reset role;

-- 10. boosting orders are unchanged: a booster still starts a normal paid job
select sm.as_anon();
insert into sm.box values ('b1', public.create_order('gamers-house', 'wow', 'Boost Client', 'bc#1', null, '[]', 'normal boost order', 'after'));
reset role;
update public.orders set payment_status = 'paid' where code = sm.v('b1');
-- (27_job_board.sql: in 'apply' mode an admin picks the booster; open jobs are read through job_board(), not the table)
select sm.as_user(sm.u('0a')); select public.admin_assign((select id from public.orders where code = sm.v('b1')), sm.u('307'), 'picked'); reset role;
select sm.as_user(sm.u('307'));
select public.start_job((public.my_jobs()->0->>'id')::uuid);
reset role;
select sm.ok((select status = 'in_progress' and kind = 'boost' from public.orders where code = sm.v('b1')), 'boost order works as before');

rollback;

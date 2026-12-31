-- Who may do what (roles and routing). Grows phase by phase. Phase 1: 46_roles_money_and_permissions.sql.
-- Phase 2: 47_buyer_key_and_booster_privacy.sql (section 6). Phase 4: 48_team_desk_and_pay_place.sql (section 7).
-- Phase 5: 49_order_fields.sql: every stage (section 8), the rest of the "must never happen" list (section 9).
-- Every "must not" is tried by calling the function or the table directly, never through a button.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists rm; grant usage on schema rm to anon, authenticated, service_role;
create table rm.box (k text primary key, v text); grant all on rm.box to anon, authenticated, service_role;
create or replace function rm.id(k text) returns uuid language sql stable as $$ select v::uuid from rm.box where box.k = $1 $$;
create or replace function rm.v(k text) returns text language sql stable as $$ select v from rm.box where box.k = $1 $$;
create or replace function rm.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function rm.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function rm.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function rm.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function rm.fails(what text, q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception '[%] expected /%/ got: %', what, want, sqlerrm; end; raise exception '[%] expected /%/ but it worked', what, want; end $$;
create or replace function rm.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = rm.id(k) $$;
create or replace function rm.log(k text, knd text) returns bigint language sql stable security definer set search_path = public as $$ select count(*) from public.order_events where order_id = rm.id(k) and kind = knd $$;
create or replace function rm.audits(act text) returns bigint language sql stable security definer set search_path = public as $$ select count(*) from public.audit_log where action = act $$;
create or replace function rm.acts(k text) returns text[] language sql stable security definer set search_path = public as $$ select public.order_staff_actions(o) from public.orders o where o.id = rm.id(k) $$;
create or replace function rm.app(k text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.order_applications where order_id = rm.id(k) order by created_at desc limit 1 $$;
grant execute on all functions in schema rm to anon, authenticated, service_role;

-- c01 client · c02 another client · b01 booster · b02 other booster · d01 team leader · a02 Orders · a03 Payments · a04 Payouts
-- a05 full admin who is also a booster · a06 support · e01 owner · 501 seller
insert into auth.users(id, email, email_confirmed_at) select rm.u(x), x || '@rm.test', now() from unnest(array['c01', 'c02', 'b01', 'b02', 'd01', 'a02', 'a03', 'a04', 'a05', 'a06', 'a07', 'e01', '501']) x;
insert into rm.box select 'host', id::text from public.teams where is_host;
insert into public.platform_roles(user_id, role, perms, preset) values (rm.u('a02'), 'admin', array['orders'], null), (rm.u('a03'), 'admin', array['payments'], null),
  (rm.u('a04'), 'admin', array['payouts'], null), (rm.u('a05'), 'admin', public.perm_list(), null), (rm.u('a07'), 'admin', public.perm_list(), null), (rm.u('a06'), 'support', array['chat'], null), (rm.u('e01'), 'owner', '{}', null);
insert into public.team_members(team_id, user_id, role, display_name) values (rm.id('host'), rm.u('b01'), 'booster', 'Bo'), (rm.id('host'), rm.u('b02'), 'booster', 'Other'),
  (rm.id('host'), rm.u('d01'), 'admin', 'Leader'), (rm.id('host'), rm.u('a05'), 'booster', 'Admin Booster'), (rm.id('host'), rm.u('e01'), 'booster', 'Owner Booster');
insert into public.booster_profiles(user_id, slug, display_name, games) values (rm.u('b01'), 'rm-bo', 'Bo', array['wow']), (rm.u('b02'), 'rm-other', 'Other', array['wow']), (rm.u('a05'), 'rm-adm', 'Adm', array['wow'])
  on conflict (user_id) do update set games = excluded.games;
insert into public.boosters(team_id, name, user_id) values (rm.id('host'), 'RM Leader', rm.u('d01')) on conflict do nothing;
insert into public.boosters(team_id, name, user_id) values (rm.id('host'), 'RM Admin', rm.u('a05')) on conflict do nothing;
insert into rm.box select 'bl', id::text from public.boosters where user_id = rm.u('d01') limit 1;
insert into rm.box select 'ba', id::text from public.boosters where user_id = rm.u('a05') limit 1;
insert into rm.box select 'bb', id::text from public.boosters where user_id = rm.u('b01') limit 1;
update public.job_settings set gate_start = now() - interval '30 days', assignment_mode = 'apply';
insert into public.profiles(user_id, display_name) select rm.u(x), x from unnest(array['d01', 'a02', 'a03', 'a05']) x on conflict (user_id) do nothing;
update public.profiles set discord_id = case user_id when rm.u('d01') then '460000000000000001' when rm.u('a02') then '460000000000000002' when rm.u('a03') then '460000000000000003' else '460000000000000005' end
 where user_id in (rm.u('d01'), rm.u('a02'), rm.u('a03'), rm.u('a05'));

-- an order. state: unpaid | open | assigned | proof | checked (completed, waiting for the client) | confirmed
create or replace function rm.new(k text, state text, who text default 'b01', client text default 'c01') returns void language plpgsql as $$
begin
  perform rm.as_db();
  insert into public.orders(code, team_id, game, game_name, customer_name, email, client_id, items, total, payment_status)
    values ('RM-' || upper(k) || '00', rm.id('host'), 'wow', 'World of Warcraft', 'Client', 'c@rm.test', rm.u(client), '[{"title":"Raid","qty":1,"price":100}]', 100, case when state = 'unpaid' then 'unpaid' else 'paid' end);
  insert into rm.box select k, id::text from public.orders where code = 'RM-' || upper(k) || '00';
  if state in ('unpaid', 'open') then return; end if;
  update public.orders set assigned_to = rm.u(who), assigned_name = who where id = rm.id(k);
  if state = 'assigned' then return; end if;
  update public.orders set status = 'in_progress' where id = rm.id(k);
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at) values (rm.id(k), rm.u(who), who, 'submitted', now());
  insert into storage.objects(bucket_id, name) values ('order-proofs', rm.v(k) || '/payout/sent.png');
  if state = 'proof' then return; end if;
  update public.order_closeout set work_state = 'checked', checked = true, checked_at = now() where order_id = rm.id(k);
  update public.orders set status = 'completed' where id = rm.id(k);
  if state = 'checked' then return; end if;
  perform set_config('app.confirm', '1', true); update public.orders set client_confirmed_at = now() where id = rm.id(k); perform set_config('app.confirm', '', true);
end $$;
create or replace function rm.pay(k text, note text default null) returns text language sql as $$
  select format('select public.record_payout(%L, array[%L], 60, ''PayPal'', %L)', rm.id(k), rm.v(k) || '/payout/sent.png', note) $$;

-- ═══ 1. money needs the money permission (gap 2) ═══════════════════════
select rm.new('m1', 'confirmed');
select rm.as_user(rm.u('d01'));
select rm.fails('leader: split', format('select public.set_order_split(%L, 1, 0, null, null, 0, null, null)', rm.id('m1')), 'Payouts permission');
select rm.fails('leader: shares', format('select public.save_shares(%L, %L)', rm.id('m1'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('bl'), 'done', 1))), 'Payouts permission');
select rm.fails('leader: bulk shares', format('select public.bulk_assign(array[%L::uuid], array[%L::uuid])', rm.id('m1'), rm.id('bl')), 'Payouts permission');
select rm.fails('leader: finalize', format('select public.lock_split(%L, true)', rm.id('m1')), 'Payouts permission');
select rm.fails('leader: batch', format('select public.make_payout_batch(%L, null, 50, 0, null)', rm.id('host')), 'Payouts permission');
select rm.fails('leader: import', format('select public.import_ledger(%L, ''wow'', ''[]'')', rm.id('host')), 'Payouts permission');
select rm.fails('leader: house share', format('select public.set_team_house(%L, 0)', rm.id('host')), 'Payouts permission');
select rm.fails('leader: own share', format('select public.booster_share_set(%L, 99)', rm.u('d01')), 'Payouts or Teams');
select rm.fails('leader: mark paid', format('select public.admin_mark_paid(%L, ''cash today'')', rm.id('m1')), 'Payments permission');
select rm.fails('leader: check proof', format('select public.review_order_proof(%L, true)', rm.id('m1')), 'Only an admin');
select rm.fails('leader: record payout', rm.pay('m1'), 'Payouts permission');
update public.orders set house_percent = 0, total = 1 where id = rm.id('m1');
select rm.ok((rm.o('m1')).total = 100 and (rm.o('m1')).house_percent is distinct from 0, 'leader: writing the money fields directly changes nothing');
update public.orders set payment_status = 'unpaid' where id = rm.id('m1');
select rm.ok((rm.o('m1')).payment_status = 'paid', 'leader: payment status by hand changes nothing');   -- 48: no row to change
select rm.ok(jsonb_array_length(public.team_ledger(rm.id('host'))) > 0 and jsonb_array_length(public.team_balances(rm.id('host'))) > 0 and public.team_batches(rm.id('host')) is not null, 'leader: still reads the hub');
select rm.as_db();
-- Discord buttons
select rm.new('m2', 'unpaid');
select rm.ok((public.discord_order_action(rm.id('m2'), 'paid', '460000000000000001')->>'error') ~ 'Payments permission', 'Discord: a leader cannot mark paid'); select rm.as_db();
select rm.ok((rm.o('m2')).payment_status = 'unpaid', 'nothing changed');
select rm.ok((public.discord_order_action(rm.id('m1'), 'unpaid', '460000000000000001')->>'error') ~ 'Payments permission', 'Discord: nor unpaid'); select rm.as_db();
select rm.ok((public.discord_order_action(rm.id('m2'), 'paid', '460000000000000005')->>'ok')::boolean, 'Discord: a full admin can'); select rm.as_db();
select rm.ok((rm.o('m2')).payment_status = 'paid', 'and it is paid');

-- ═══ 5. Payouts reads what it pays and uses the hub (gap 7) ════════════
select rm.as_user(rm.u('a04'));
select rm.ok((select count(*) from public.orders where id = rm.id('m1')) = 1, 'Payouts reads the order');
select rm.ok(rm.acts('m1') @> array['record_payout'], 'and is offered Pay booster');
select rm.ok(jsonb_array_length(public.team_ledger(rm.id('host'))) > 0 and public.team_batches(rm.id('host')) is not null, 'Payouts opens the hub');
select public.save_shares(rm.id('m1'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('bb'), 'done', 1)));
select public.lock_split(rm.id('m1'), true);
select rm.ok(jsonb_array_length(public.make_payout_batch(rm.id('host'), array[rm.id('bb')], 50, 0, null)->'skipped') = 0, 'and pays a batch');
select rm.fails('Payouts: cannot assign', format('select public.admin_assign(%L, null)', rm.id('m1')), 'Orders permission');
select rm.as_user(rm.u('a06'));
select rm.fails('support: hub', format('select public.team_ledger(%L)', rm.id('host')), 'Not allowed');
select rm.fails('support: assign', format('select public.admin_assign(%L, null)', rm.id('m1')), 'Orders permission');
select rm.as_user(rm.u('c01'));
select rm.fails('client: hub', format('select public.team_ledger(%L)', rm.id('host')), 'Not allowed');

-- ═══ 2. nobody acts on their own job (gap 3) ═══════════════════════════
-- a full admin who is also a booster
select rm.new('s1', 'open');
select rm.as_user(rm.u('a05'));
select rm.fails('admin assigns themselves', format('select public.admin_assign(%L, %L, ''I will do it'')', rm.id('s1'), rm.u('a05')), 'another admin has to assign');
select rm.ok(not (rm.acts('s1') && array['start_job']), 'admin: no Start button on a job nobody has');
select rm.fails('or writes it directly', format('update public.orders set assigned_to = %L where id = %L', rm.u('a05'), rm.id('s1')), 'give a job to yourself');
select public.apply_for_job(rm.id('s1'));
select rm.fails('accepts their own application', format('select public.accept_application(%L)', rm.app('s1')), 'another admin has to assign');
select rm.as_db();
update public.job_settings set assignment_mode = 'first_come';
select rm.ok((public.discord_order_action(rm.id('s1'), 'start', '460000000000000005')->>'ok')::boolean is false, 'nor takes it in Discord'); select rm.as_db();
update public.job_settings set assignment_mode = 'apply';
select rm.new('s2', 'proof', 'a05'); select rm.new('s3', 'checked', 'a05'); select rm.new('s4', 'confirmed', 'a05');
select rm.as_user(rm.u('a05'));
select rm.fails('checks their own proof', format('select public.review_order_proof(%L, true, ''looks good'')', rm.id('s2')), 'another admin has to check');
select rm.fails('sends back their own proof', format('select public.send_back_proof(%L, ''more please'')', rm.id('s2')), 'another admin has to send back');
select rm.fails('confirms for the buyer', format('select public.admin_confirm_for_buyer(%L, ''client said ok'')', rm.id('s3')), 'another admin has to confirm');
select rm.fails('also in bulk', format('select public.admin_confirm_for_buyer_bulk(array[%L::uuid], ''client said ok'')', rm.id('s3')), 'another admin has to confirm');
select rm.fails('pays themselves', rm.pay('s4', 'my pay'), 'another admin has to pay');
select rm.ok(not (rm.acts('s2') && array['check_proof', 'send_back_proof', 'assign']) and not (rm.acts('s3') && array['confirm_for_buyer']) and not (rm.acts('s4') && array['record_payout']), 'and is offered none of these buttons');
select public.save_shares(rm.id('s4'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('ba'), 'done', 1))); select public.lock_split(rm.id('s4'), true);
select rm.fails('pays themselves in a batch', format('select public.make_payout_batch(%L, array[%L::uuid], 50, 0, ''weekly pay'')', rm.id('host'), rm.id('ba')), 'your own work');
-- another admin may
select rm.as_user(rm.u('a07'));
select public.review_order_proof(rm.id('s2'), true, 'fine'); select public.admin_confirm_for_buyer(rm.id('s3'), 'client said ok');
select rm.ok((rm.o('s2')).status = 'completed' and (rm.o('s3')).client_confirmed_at is not null, 'another admin checks and confirms');
select public.make_payout_batch(rm.id('host'), array[rm.id('ba')], 50, 0, null);
-- a client who is an admin: also refused on their own order
select rm.new('s5', 'proof', 'b01', 'a07');
select rm.as_user(rm.u('a07'));
select rm.fails('admin client checks', format('select public.review_order_proof(%L, true, ''looks good'')', rm.id('s5')), 'You are the client');
select rm.fails('admin client assigns', format('select public.admin_assign(%L, %L, ''please'')', rm.id('s5'), rm.u('b02')), 'You are the client');

-- a booster and the order they placed before they became a booster
select rm.as_db(); insert into public.team_members(team_id, user_id, role, display_name) select id, rm.u('c02'), 'admin', 'x' from public.teams where false;
select rm.new('s6', 'open', 'b01', 'c02');
insert into public.team_members(team_id, user_id, role, display_name) values (rm.id('host'), rm.u('c02'), 'booster', 'Was client');
insert into public.booster_profiles(user_id, slug, display_name, games) values (rm.u('c02'), 'rm-was', 'Was', array['wow']) on conflict (user_id) do update set games = excluded.games;
select rm.as_user(rm.u('c02'));
select rm.fails('applies for the order they placed', format('select public.apply_for_job(%L)', rm.id('s6')), 'You placed this order');
select rm.ok(not exists (select 1 from public.orders where id = rm.id('s6')) and public.my_orders()::text ~ 'RM-S600', 'but still has it in My orders');   -- 49, changed on purpose: not the whole row, it holds staff notes
select rm.as_db(); insert into public.order_applications(order_id, booster_id) values (rm.id('s6'), rm.u('c02'));   -- an application from before this rule
select rm.as_user(rm.u('a02'));
select rm.fails('is accepted for it', format('select public.accept_application(%L)', rm.app('s6')), 'client of an order');
select rm.fails('is assigned to it', format('select public.admin_assign(%L, %L, ''test it'')', rm.id('s6'), rm.u('c02')), 'client of an order');
select rm.as_db(); insert into public.boosters(team_id, name, user_id) values (rm.id('host'), 'RM Was', rm.u('c02')) on conflict do nothing;
insert into rm.box select 'bw', id::text from public.boosters where user_id = rm.u('c02') limit 1;
select rm.as_user(rm.u('a04'));
select rm.fails('gets a share of it', format('select public.save_shares(%L, %L)', rm.id('s6'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('bw'), 'done', 1))), 'client of an order');

-- the owner: only with a written reason, and it is on record
select rm.new('w1', 'open'); select rm.new('w2', 'proof', 'e01'); select rm.new('w3', 'checked', 'e01');
select rm.as_user(rm.u('e01'));
select rm.fails('owner without a reason', format('select public.admin_assign(%L, %L)', rm.id('w1'), rm.u('e01')), 'write the reason');
select public.admin_assign(rm.id('w1'), rm.u('e01'), 'Nobody else is free today');
select rm.ok((rm.o('w1')).assigned_to = rm.u('e01') and rm.log('w1', 'own_job') = 1, 'owner with a reason: done, and in the order history');
select rm.fails('owner checks without a note', format('select public.review_order_proof(%L, true)', rm.id('w2')), 'write the reason');
select public.review_order_proof(rm.id('w2'), true, 'I did it and checked it');
select rm.fails('owner confirms, reason too short', format('select public.admin_confirm_for_buyer(%L, ''yes'')', rm.id('w3')), 'write the reason');
select public.admin_confirm_for_buyer(rm.id('w3'), 'The client confirmed on Discord');
select rm.fails('owner pays without a note', rm.pay('w3'), 'write the reason');
do $$ begin execute rm.pay('w3', 'Paying my own job'); end $$;
select rm.ok(rm.audits('order.own_job') = 4 and rm.log('w3', 'own_job') = 2, 'every step of the owner is in the audit log');
select rm.new('w4', 'open'); select rm.as_user(rm.u('e01'));
select rm.fails('the reason counts for one order only', format('select public.admin_assign(%L, %L)', rm.id('w4'), rm.u('e01')), 'write the reason');

-- ═══ 3. boosters don't buy (gap 9) ═════════════════════════════════════
select rm.as_db();
insert into public.items(team_id, kind, data, visible) values (rm.id('host'), 'service', '{"title":"RM Raid","category":"Raids","price":"25","unit":"run"}', true);
insert into rm.box select 'svc', id::text from public.items where data->>'title' = 'RM Raid';
insert into rm.box select 'slug', slug from public.teams where is_host;
create or replace function rm.buy(fn text default 'create_order') returns text language sql as $$
  select format('select public.%I(%s p_team => %L, p_game => null, p_name => ''Buyer'', p_discord => ''buyer'', p_email => null, p_items => %L, p_notes => null, p_plan => ''after'')',
    fn, case when fn = 'create_order' then '' else 'p_captcha => null,' end, rm.v('slug'), jsonb_build_array(jsonb_build_object('id', rm.v('svc'), 'qty', 1))) $$;
grant execute on function rm.buy(text), rm.pay(text, text) to authenticated, anon;
select rm.as_user(rm.u('b01'));
select rm.fails('booster: create_order', rm.buy(), 'Booster accounts can.t buy');
select rm.fails('booster: create_order_checked', rm.buy('create_order_checked'), 'Booster accounts can.t buy');
insert into rm.box select 'tok', public.custom_offer_create('RM two raids', 'wow', 'normal', 20)->>'token';
select rm.as_user(rm.u('b02'));
select rm.fails('booster: custom offer', format('select public.custom_offer_accept(%L, ''B'', ''b'', null)', rm.v('tok')), 'Booster accounts can.t buy');
select rm.as_user(rm.u('b01'));
select rm.fails('booster: their own custom offer', format('select public.custom_offer_accept(%L, ''B'', ''b'', null)', rm.v('tok')), 'Booster accounts can.t buy');
select rm.as_user(rm.u('c01')); do $$ begin execute rm.buy(); end $$;
insert into rm.box select 'offcode', public.custom_offer_accept(rm.v('tok'), 'Client', 'c', null);
select rm.as_user(rm.u('e01')); do $$ begin execute rm.buy(); end $$;
select rm.as_user(rm.u('a05')); do $$ begin execute rm.buy(); end $$;
select rm.as_db(); set role anon; select set_config('request.jwt.claims', '{"role":"anon"}', false); do $$ begin execute rm.buy(); end $$;
select rm.as_db();
select rm.ok((select count(*) from public.orders where client_id in (rm.u('c01'), rm.u('e01'), rm.u('a05')) and items->0->>'title' = 'RM Raid') = 3, 'client, owner and admin (even when they are boosters too) can order');
-- staff make an order for a real client from a support chat; a leader (not a booster) may buy
insert into public.chat_threads(client_id, guest_name, guest_email, token_hash) values (rm.u('c01'), 'Client', 'c01@rm.test', 'rm-hash');
insert into rm.box select 'th', id::text from public.chat_threads where client_id = rm.u('c01') order by created_at desc limit 1;
select rm.as_user(rm.u('a07'));
select rm.ok(public.chat_quote_order(rm.id('th'), jsonb_build_array(jsonb_build_object('id', rm.v('svc'), 'qty', 1)), 30) is not null, 'a chat quote for a client still works');

-- the marketplace
select rm.as_db();
insert into public.market_games(slug, name) values ('rm-game', 'RM Game');
insert into public.market_categories(game, name, kind) values ('rm-game', 'Gold', 'currency');
insert into public.sellers(user_id, display_name, slug) values (rm.u('501'), 'RM Seller', 'rm-seller'), (rm.u('a04'), 'Pay Seller', 'rm-pay-seller');
select rm.as_user(rm.u('501'));
insert into rm.box select 'l1', public.seller_save_listing(null, (select id from public.market_categories where game = 'rm-game'), 'Gold here', null, 10, 100)::text;
select rm.fails('seller buys their own offer', format('select public.market_buy(null, %L, 1, ''Me'', null, null)', rm.v('l1')), 'your own offer');
select rm.as_user(rm.u('b01'));
select rm.fails('booster buys on the marketplace', format('select public.market_buy(null, %L, 1, ''Me'', null, null)', rm.v('l1')), 'Booster accounts can.t buy');

-- ═══ 4. a marketplace refund leaves a refund record (gap 5) ════════════
select rm.as_db();
create or replace function rm.sale(k text) returns void language plpgsql as $$
begin
  perform rm.as_user(rm.u('c01'));
  insert into rm.box select 'c' || k, public.market_buy(null, rm.id('l1'), 1, 'Buyer', null, null);
  perform rm.as_db();
  insert into rm.box select k, id::text from public.orders where code = rm.v('c' || k);
  update public.orders set payment_status = 'paid' where id = rm.id(k);
end $$;
create or replace function rm.report(k text) returns void language plpgsql as $$
begin
  perform rm.as_user(rm.u('c01')); perform public.open_dispute(rm.v('c' || k), 'other', 'It never arrived, please help'); perform rm.as_db();
  insert into rm.box select 'd' || k, id::text from public.disputes where order_id = rm.id(k);
end $$;
create or replace function rm.deal(k text) returns text language sql stable security definer set search_path = public as $$ select state from public.market_deals where order_id = rm.id(k) $$;
create or replace function rm.ref(k text, st text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.refunds where order_id = rm.id(k) and status = st $$;
grant execute on function rm.deal(text), rm.ref(text, text) to authenticated;
select rm.sale('k1');
select rm.as_user(rm.u('501')); select public.seller_deliver(rm.id('k1'));
select rm.report('k1');
select rm.as_user(rm.u('a03')); select public.resolve_dispute(rm.id('dk1'), 'full_refund', null, 'It did not arrive');
select rm.ok((select amount from public.refunds where id = rm.ref('k1', 'pending')) = 10 and (rm.o('k1')).payment_status = 'paid', 'a waiting refund, the order is not refunded yet');
select rm.as_user(rm.u('a07'));
select rm.fails('admin completes it meanwhile', format('select public.market_admin_complete(%L, ''close it'')', rm.id('k1')), 'refund is waiting');
select rm.as_db(); update public.market_deals set release_after = now() - interval '1 day' where order_id = rm.id('k1'); select public.market_tick();
select rm.ok(rm.deal('k1') = 'delivered', 'the timer does not release it');
select rm.as_user(rm.u('c01')); select public.market_confirm(rm.v('ck1'));
select rm.as_user(rm.u('a04'));
select rm.fails('the seller is not payable', format('select public.market_record_payout(%L, ''PayPal'', ''r1'')', rm.u('501')), 'Nothing to pay');
select rm.ok((select (x->>'available')::numeric = 0 from jsonb_array_elements(public.market_sellers_admin()) x where x->>'user_id' = rm.u('501')::text), 'and shown as 0');
select rm.as_user(rm.u('501')); select rm.ok((public.my_seller()->'balance'->>'available')::numeric = 0, 'also to the seller');
select rm.as_user(rm.u('a03')); select public.refund_complete(rm.ref('k1', 'pending'), 'sent by PayPal');
select rm.ok((rm.o('k1')).payment_status = 'refunded' and rm.deal('k1') = 'refunded' and rm.ref('k1', 'done') is not null, 'money sent: now it is refunded');
-- part of the money: the sale stays, the seller waits until it is recorded
select rm.sale('k2'); select rm.report('k2');
select rm.as_user(rm.u('a03')); select public.resolve_dispute(rm.id('dk2'), 'partial_refund', 4, 'Part of it came');
select public.refund_complete_partial(rm.ref('k2', 'pending'), 4, 'sent by hand');
select rm.as_user(rm.u('c01')); select public.market_confirm(rm.v('ck2'));
-- seller payouts: never your own
select rm.as_db(); update public.market_deals set seller_id = rm.u('a04') where order_id = rm.id('k2');
select rm.as_user(rm.u('a04'));
select rm.fails('Payouts admin pays their own sales', format('select public.market_record_payout(%L, ''PayPal'', ''r1'', ''my sales'')', rm.u('a04')), 'your own payout');
select rm.as_user(rm.u('a07')); select rm.ok((public.market_record_payout(rm.u('a04'), 'PayPal', 'r2')->>'amount')::numeric = 4.35, 'another admin pays them: $10 minus $4 refunded (54), minus 8.99%, minus the withdrawal fee 2% + $1 (53)');
select rm.sale('k3'); select rm.report('k3'); select rm.as_db(); update public.market_deals set payout_id = (select id from public.seller_payouts limit 1) where order_id = rm.id('k3');
select rm.as_user(rm.u('a03'));
select rm.fails('refund after the seller was paid', format('select public.resolve_dispute(%L, ''full_refund'')', rm.id('dk3')), 'already paid');

-- ═══ the whole path still works, each step by the right person ═════════
select rm.new('p1', 'unpaid');
select rm.as_user(rm.u('b01')); select rm.fails('unpaid: no applying', format('select public.apply_for_job(%L)', rm.id('p1')), 'no longer open|not paid');
select rm.as_user(rm.u('a03')); select public.admin_mark_paid(rm.id('p1'), 'InstaPay received');
select rm.as_user(rm.u('b01')); select public.apply_for_job(rm.id('p1'));
select rm.as_user(rm.u('a02')); select public.accept_application(rm.app('p1'));
select rm.as_db(); insert into storage.objects(bucket_id, name, owner) values ('order-proofs', rm.v('p1') || '/work/done.png', rm.u('b01')), ('order-proofs', rm.v('p1') || '/payout/sent.png', rm.u('a04'));
select rm.as_user(rm.u('b01')); select public.start_job(rm.id('p1')); select public.submit_job_proof(rm.id('p1'), array[rm.v('p1') || '/work/done.png'], 'done');
select rm.as_user(rm.u('a02')); select public.review_order_proof(rm.id('p1'), true); select public.admin_confirm_for_buyer(rm.id('p1'), 'client said ok');
select rm.as_user(rm.u('a04')); do $$ begin execute rm.pay('p1'); end $$;
select rm.as_db();
select rm.ok((rm.o('p1')).stage = 'paid_out', 'order, pay, apply, accept, start, proof, check, confirm, payout');

-- ═══════════════════════════════════════════════════════════════════════
-- 6. Phase 2 (47): the buyer key of guest orders, and what a booster receives
-- ═══════════════════════════════════════════════════════════════════════
create or replace function rm.key(k text) returns void language sql as $$ select set_config('request.headers', case when k is null then '' else json_build_object('x-order-key', rpad(k, 43, 'x'))::text end, false) $$;
create or replace function rm.guest(k text) returns void language plpgsql as $$
begin reset role; perform rm.key(k); perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function rm.me(uid uuid, k text default null) returns void language plpgsql as $$ begin perform rm.as_user(uid); perform rm.key(k); end $$;
create or replace function rm.code(k text) returns text language sql stable security definer set search_path = public as $$ select code from public.orders where id = rm.id(k) $$;
create or replace function rm.keys(k text) returns text language sql stable security definer set search_path = public as $$ select key_hash from public.order_keys where order_id = rm.id(k) $$;
create or replace function rm.set_id(k text, c text) returns void language sql security definer set search_path = public as $$ insert into rm.box select k, id::text from public.orders where code = c $$;
create or replace function rm.finish(k text, who text) returns void language plpgsql as $$
begin
  perform rm.as_db(); perform rm.key(null);
  update public.orders set payment_status = 'paid' where id = rm.id(k);
  update public.orders set assigned_to = rm.u(who), assigned_name = 'Bo Smith' where id = rm.id(k);
  update public.orders set status = 'in_progress' where id = rm.id(k);
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (rm.id(k), rm.u(who), 'Bo Smith', 'checked', now(), true, now());
  update public.orders set status = 'completed' where id = rm.id(k);
end $$;
grant execute on all functions in schema rm to anon, authenticated, service_role;
grant select on rm.box to anon, authenticated;

insert into auth.users(id, email, email_confirmed_at) values (rm.u('c03'), 'c03@rm.test', now());
-- a guest orders with a key; only its hash is kept
select rm.guest('buyer1');
insert into rm.box select 'cg1', public.create_order((select slug from public.teams where is_host), 'wow', 'Gina Guest', 'gina#1', 'gina@rm.test', '[]', 'boost my character please', 'upfront');
select rm.set_id('g1', rm.v('cg1'));
select rm.as_db();
select rm.ok(rm.keys('g1') = public.chat_hash(rpad('buyer1', 43, 'x')) and length(rm.keys('g1')) = 64, 'the hash of the key is stored, not the key');
alter table public.orders disable trigger user; update public.orders set total = 50, items = '[{"title":"Raid","qty":1,"price":50}]' where id = rm.id('g1'); alter table public.orders enable trigger user;
select rm.guest('buyer1');
select rm.fails('nobody reads the keys', 'select * from public.order_keys', 'permission denied');
select rm.fails('nor calls the helpers', format('select public.order_key_ok(%L)', rm.id('g1')), 'permission denied');
select public.post_order_message(rm.v('cg1'), 'hello team');
select rm.ok(public.order_view_code(rm.v('cg1'))->>'total' = '50' and (public.order_view_code(rm.v('cg1'))->>'can_act')::boolean and jsonb_array_length(public.order_chat(rm.v('cg1'))) = 1, 'guest with the key: the whole order and the chat');
select public.set_order_login(rm.v('cg1'), 'gina.login', 'pw1');
select rm.ok((public.order_login_state(rm.v('cg1'))->>'has')::boolean, 'guest with the key: game login');
select rm.ok(public.order_payments(rm.v('cg1')) ? 'can_pay', 'guest with the key: payments');

-- the code alone (a visitor, a wrong key, a short key): game, stage and dates
do $$ declare k text; v jsonb; begin
  foreach k in array array[null, 'other'] loop
    perform rm.guest(k); v := public.order_view_code(rm.v('cg1'));
    perform rm.ok((v->>'limited')::boolean and v->>'stage' = 'awaiting_payment' and v ? 'created_at' and not (v ?| array['items', 'total', 'assigned_name', 'notes', 'category', 'team', 'payment_status', 'discount_code']), 'code alone: the small view');
    perform rm.ok(v->'actions' = '[]'::jsonb and v->'timeline' = 'null'::jsonb and v::text !~* 'gina', 'code alone: no action, no name');
    perform rm.ok(not (public.track_order(rm.v('cg1')) ?| array['items', 'total']) and public.order_chat(rm.v('cg1')) = '[]'::jsonb, 'code alone: no chat, no price');
    perform rm.fails('code alone: write in the chat', format('select public.post_order_message(%L, ''hi'')', rm.v('cg1')), 'private link');
    perform rm.fails('code alone: login', format('select public.set_order_login(%L, ''a'', ''b'')', rm.v('cg1')), 'private link');
    perform rm.fails('code alone: login state', format('select public.order_login_state(%L)', rm.v('cg1')), 'private link');
    perform rm.fails('code alone: delete login', format('select public.delete_order_login(%L)', rm.v('cg1')), 'private link');
    perform rm.fails('code alone: payments', format('select public.order_payments(%L)', rm.v('cg1')), 'not found');
    perform rm.fails('code alone: pay', format('select public.payment_start(%L, ''paypal'')', rm.v('cg1')), 'not found');
    perform rm.fails('code alone: report', format('select public.open_dispute(%L, ''other'', ''something went wrong here'')', rm.v('cg1')), 'not found');
  end loop; end $$;
select rm.as_db(); select rm.key(null); select set_config('request.headers', '{"x-order-key":"short"}', false);
select rm.ok(public.order_key_sent() is null, 'a short key is no key');

-- the booster of the job, even with the code, and even with the key
select rm.finish('g1', 'b01');
select rm.me(rm.u('b01'));
select rm.fails('booster confirms their own job', format('select public.confirm_order(%L)', rm.v('cg1')), 'private link');
select rm.fails('booster reviews it', format('select public.submit_review(%L, 5, ''great'')', rm.v('cg1')), 'not found');
select rm.fails('booster claims it', format('select public.claim_order(%L)', rm.v('cg1')), 'work on this order');
select rm.me(rm.u('b01'), 'buyer1');
select rm.fails('booster with the key: confirm', format('select public.confirm_order(%L)', rm.v('cg1')), 'private link');
select rm.fails('booster with the key: claim', format('select public.claim_order(%L)', rm.v('cg1')), 'work on this order');
select rm.ok((public.order_view_code(rm.v('cg1'))->>'limited')::boolean, 'booster with the key: the small view');
select rm.me(rm.u('b02'), 'buyer1');
select rm.fails('any booster: claim', format('select public.claim_order(%L)', rm.v('cg1')), 'can.t buy');
-- a visitor with the code, another client
select rm.guest(null); select rm.fails('visitor confirms', format('select public.confirm_order(%L)', rm.v('cg1')), 'private link');
select rm.me(rm.u('c03')); select rm.fails('another client claims with the code', format('select public.claim_order(%L)', rm.v('cg1')), 'private link');
select rm.ok(not (public.order_view_code(rm.v('cg1'))->>'can_claim')::boolean, 'and is not offered to');
-- the guest with the key
select rm.guest('buyer1');
select rm.ok(public.order_view_code(rm.v('cg1'))->'actions' ?& array['confirm', 'review', 'open_dispute'], 'guest with the key: confirm, review, report');
select public.confirm_order(rm.v('cg1')); select public.submit_review(rm.v('cg1'), 5, 'very good work');
select rm.as_db(); select rm.ok((rm.o('g1')).client_confirmed_at is not null, 'the guest confirmed it');

-- an order without a key: the confirmed e-mail opens it, a key sent later does not
select rm.key(null);
insert into public.orders(code, team_id, game, game_name, customer_name, email, items, total, payment_status) values ('RM-OLD00', rm.id('host'), 'wow', 'World of Warcraft', 'Old Guest', ' C03@rm.test ', '[{"title":"Raid","qty":1,"price":10}]', 10, 'paid'),
  ('RM-OLD01', rm.id('host'), 'wow', 'World of Warcraft', 'Lost Guest', 'typo@rm.test', '[{"title":"Raid","qty":1,"price":10}]', 10, 'paid');
select rm.set_id('old0', 'RM-OLD00'); select rm.set_id('old1', 'RM-OLD01');
select rm.guest('buyer1'); select rm.fails('old order: a key does not help', 'select public.set_order_login(''RM-OLD00'', ''a'', ''b'')', 'private link');
select rm.me(rm.u('c01')); select rm.fails('somebody else claims it', 'select public.claim_order(''RM-OLD00'')', 'private link');
select rm.me(rm.u('c03')); select rm.ok((public.order_view_code('RM-OLD00')->>'can_claim')::boolean, 'the e-mail of the order: offered');
select public.claim_order('RM-OLD00'); select rm.ok((public.order_view_code('RM-OLD00')->>'mine')::boolean, 'and it is in their account');
-- an admin attaches an order after checking
select rm.me(rm.u('c03')); select rm.fails('a client attaches', format('select public.admin_attach_order(%L, ''c03@rm.test'', ''it is mine'')', rm.id('old1')), 'Orders permission');
select rm.me(rm.u('a06')); select rm.fails('support attaches', format('select public.admin_attach_order(%L, ''c03@rm.test'', ''checked it'')', rm.id('old1')), 'Orders permission');
select rm.me(rm.u('d01')); select rm.fails('a leader attaches', format('select public.admin_attach_order(%L, ''c03@rm.test'', ''checked it'')', rm.id('old1')), 'Orders permission');
select rm.me(rm.u('a02'));
select rm.fails('no reason', format('select public.admin_attach_order(%L, ''c03@rm.test'', '''')', rm.id('old1')), 'how you checked');
select rm.fails('to themselves', format('select public.admin_attach_order(%L, ''a02@rm.test'', ''checked it'')', rm.id('old1')), 'yourself');
select rm.fails('to a booster', format('select public.admin_attach_order(%L, ''b02@rm.test'', ''checked it'')', rm.id('old1')), 'booster account');
select rm.fails('unknown e-mail', format('select public.admin_attach_order(%L, ''no@rm.test'', ''checked it'')', rm.id('old1')), 'No confirmed account');
select public.admin_attach_order(rm.id('old1'), 'C03@rm.test', 'sent the payment screenshot');
select rm.as_db(); select rm.ok((rm.o('old1')).client_id = rm.u('c03') and rm.log('old1', 'attached') = 1 and rm.audits('order.attach') = 1, 'attached, in the history and the audit log');
select rm.me(rm.u('a02')); select rm.fails('twice', format('select public.admin_attach_order(%L, ''c01@rm.test'', ''checked it'')', rm.id('old1')), 'already belongs');

-- an order of an account: the code or a key gives others the small view; staff who read orders see it, without acting
select rm.new('s9', 'open');
select rm.guest('buyer1'); select rm.ok((public.order_view_code(rm.code('s9'))->>'limited')::boolean, 'account order: visitor');
select rm.me(rm.u('c03')); select rm.ok((public.order_view_code(rm.code('s9'))->>'limited')::boolean, 'account order: another client');
select rm.me(rm.u('c01')); select rm.ok(public.order_view_code(rm.code('s9'))->>'total' = '100', 'account order: its client');
select rm.me(rm.u('a02')); select rm.ok(public.order_view_code(rm.code('s9'))->>'total' = '100' and not (public.order_view_code(rm.code('s9'))->>'can_act')::boolean, 'account order: Orders admin reads only');

-- a custom link keeps the key of the guest who took it
select rm.me(rm.u('b01')); insert into rm.box select 'tokq', public.custom_offer_create('Two raids', null, null, 20)->>'token';
select rm.guest('buyer2'); insert into rm.box select 'cq1', public.custom_offer_accept(rm.v('tokq'), 'Quinn', 'q#1', null); select rm.set_id('q1', rm.v('cq1'));
select rm.ok((public.order_view_code(rm.v('cq1'))->>'can_act')::boolean, 'custom link: the guest has the key');
select rm.me(rm.u('b01')); select rm.ok(position(rm.v('cq1') in public.custom_offers_mine()::text) = 0, 'custom link: the booster does not get the order code');
select rm.ok((select j->'client' = 'null'::jsonb from jsonb_array_elements(public.my_jobs()) j where j->>'id' = rm.id('q1')::text), 'unpaid: no client name yet');

-- an order staff made in a guest's chat: that chat gets the key, once
select rm.as_db(); select rm.key(null);
insert into public.chat_threads(guest_name, guest_email, token_hash) values ('Chat Guest', 'cg@rm.test', public.chat_hash('tokentoken')); insert into rm.box select 'ct', id::text from public.chat_threads where guest_email = 'cg@rm.test';
insert into public.orders(code, team_id, game_name, customer_name, items, total) values ('RM-CHT00', rm.id('host'), 'WoW', 'Chat Guest', '[{"title":"Raid","qty":1,"price":10}]', 10); select rm.set_id('ch', 'RM-CHT00');
select rm.guest('buyer3'); select rm.ok(not public.chat_order_key(rm.id('ct'), 'tokentoken', 'RM-CHT00'), 'not made in this chat: no key');
select rm.as_db(); insert into public.chat_events(thread_id, kind, detail) values (rm.id('ct'), 'order_created', '{"code":"RM-CHT00"}');
select rm.guest('buyer3'); select rm.fails('wrong chat token', format('select public.chat_order_key(%L, ''nope'', ''RM-CHT00'')', rm.id('ct')), 'not found');
select rm.ok(public.chat_order_key(rm.id('ct'), 'tokentoken', 'RM-CHT00'), 'the chat that got the order');
select rm.ok((public.order_view_code('RM-CHT00')->>'can_act')::boolean, 'and now the key opens it');
select rm.guest('thief'); select rm.ok(not public.chat_order_key(rm.id('ct'), 'tokentoken', 'RM-CHT00'), 'a second key is refused');

-- ═══ what a booster receives ═══
select rm.new('j1', 'assigned'); select rm.as_db();
alter table public.orders disable trigger user; update public.orders set customer_name = 'Carla Client', discord = 'carla#9', notes = 'EU server' where id = rm.id('j1'); alter table public.orders enable trigger user;
insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (rm.id('j1'), rm.id('host'), 'client', 'Carla Client', 'are you there?');
select rm.me(rm.u('b01'));
create temp table t_job as select j from jsonb_array_elements(public.my_jobs()) j where j->>'id' = rm.id('j1')::text;
select rm.ok((select array_agg(k order by k) from t_job, jsonb_object_keys(j) k) = array['actions', 'category', 'chat', 'client', 'completed_at', 'created_at', 'earnings', 'game', 'game_name', 'hold', 'id', 'lines', 'notes', 'payout', 'ref', 'release_request', 'runs', 'seats', 'stage', 'status'], 'my_jobs: a fixed list of fields');
select rm.ok((select j->>'client' = 'Carla' and j->>'notes' = 'EU server' and not (j->'lines'->0 ? 'price') from t_job), 'first name, notes, lines without prices');
select rm.ok(public.my_jobs()::text !~* 'c@rm.test|carla#9|Carla Client|RM-J1', 'no e-mail, Discord, full name or code');
select rm.ok(not exists (select 1 from public.orders where client_id is distinct from rm.u('b01')), 'no order rows');
select rm.ok(not exists (select 1 from public.order_messages) and not exists (select 1 from public.order_events), 'no message or event rows');
select rm.ok(public.order_view(rm.id('j1')) is null and public.order_views(array[rm.id('j1')]) = '[]'::jsonb, 'nothing from order_view(s)');
select rm.fails('inner helper: read an order', format('select public.admin_order_lock(%L)', rm.id('j1')), 'permission denied');
select rm.ok(not has_function_privilege('authenticated', 'public.admin_order_event(public.orders,text,text)', 'execute'), 'inner helper: write history');
select rm.fails('booster: hub ledger', format('select public.team_ledger(%L)', rm.id('host')), 'Not allowed');
select rm.ok(public.job_chat(rm.id('j1'))->'messages'->0->>'name' = 'Carla' and (public.job_chat(rm.id('j1'))->>'open')::boolean, 'the chat of their job, first name only');
select public.job_chat_post(rm.id('j1'), 'yes, starting now');
select rm.ok(jsonb_array_length(public.job_history(rm.id('j1'))) = 1 and public.job_history(rm.id('j1'))::text !~* 'paid|carla|\$', 'history: since the job is theirs, no payment');
select public.start_job(rm.id('j1'));
select rm.as_db(); select rm.key(null); select rm.guest(null); select rm.me(rm.u('c01'));
select rm.ok(jsonb_array_length(public.order_chat(rm.code('j1'))) = 2, 'the client reads the answer');
select public.set_order_login(rm.code('j1'), 'carla.login', 'pw2');
select rm.me(rm.u('b01')); select rm.ok(public.view_order_login(rm.id('j1'))->>'login' = 'carla.login', 'game login while in progress');
select rm.ok(jsonb_array_length(public.order_login_status(rm.id('j1'))->'views') = 1, 'and the view is logged');
-- another booster, a leader, a client
do $$ declare w text; begin foreach w in array array['b02', 'c03', 'd01'] loop perform rm.me(rm.u(w));
  perform rm.fails(w || ': job chat', format('select public.job_chat(%L)', rm.id('j1')), 'not yours');
  perform rm.fails(w || ': job chat write', format('select public.job_chat_post(%L, ''x'')', rm.id('j1')), 'not yours');
  perform rm.fails(w || ': job history', format('select public.job_history(%L)', rm.id('j1')), 'not yours');
  perform rm.fails(w || ': game login', format('select public.view_order_login(%L)', rm.id('j1')), 'Only the booster'); end loop; end $$;
select rm.guest(null); select rm.fails('visitor: my_jobs', 'select public.my_jobs()', 'permission denied');
-- suspended: no client data at all
select rm.as_db(); insert into public.account_status(user_id, reason) values (rm.u('b01'), 'test');
select rm.me(rm.u('b01'));
select rm.ok(public.my_jobs() = '[]'::jsonb, 'suspended: no jobs');
select rm.fails('suspended: chat', format('select public.job_chat(%L)', rm.id('j1')), 'suspended');
select rm.fails('suspended: login', format('select public.view_order_login(%L)', rm.id('j1')), 'suspended');
select rm.fails('suspended: login status', format('select public.order_login_status(%L)', rm.id('j1')), 'Not allowed');
select rm.as_db(); delete from public.account_status where user_id = rm.u('b01');
-- finished: the chat closes; after 30 days the job is gone
select rm.new('j2', 'confirmed'); select rm.me(rm.u('b01'));
select rm.ok(not (public.job_chat(rm.id('j2'))->>'open')::boolean, 'finished: the chat is closed');
select rm.fails('finished: no writing', format('select public.job_chat_post(%L, ''hi'')', rm.id('j2')), 'while you work');
select rm.ok((public.my_earnings()->>'ready')::numeric > 0 and public.my_earnings() ? 'waiting', 'earnings: ready and waiting');
select rm.as_db(); update public.orders set completed_at = now() - interval '31 days' where id = rm.id('j2');
select rm.me(rm.u('b01')); select rm.ok(not exists (select 1 from jsonb_array_elements(public.my_jobs()) j where j->>'id' = rm.id('j2')::text), '30 days later: gone from my_jobs');
select rm.fails('30 days later: history', format('select public.job_history(%L)', rm.id('j2')), 'not yours');
-- orders they placed as a client before they became a booster
select rm.as_db(); insert into public.orders(code, team_id, game_name, customer_name, client_id, items, total, imported) values ('RM-BUY00', rm.id('host'), 'WoW', 'Bo', rm.u('b01'), '[]', 10, true);
select rm.me(rm.u('b01')); select rm.ok(not exists (select 1 from public.orders) and jsonb_array_length(public.my_orders()) = 1, 'their own old order stays readable, through My orders');   -- 49, changed on purpose
-- the team leader still has the hub and the board (48: through functions, no order rows)
select rm.me(rm.u('d01')); select rm.ok(jsonb_array_length(public.team_ledger(rm.id('host'))) > 0 and jsonb_array_length(public.team_orders()) > 0, 'team leader: hub and orders');

-- Discord: the job reference, never the order code
select rm.as_db();
select rm.ok(public.discord_order_payload(rm.id('j1'))->'message' is not null and position(rm.code('j1') in (public.discord_order_payload(rm.id('j1'))->'message')::text) = 0
  and position(public.job_ref(rm.id('j1')) in (public.discord_order_payload(rm.id('j1'))->'message')::text) > 0 and public.discord_order_payload(rm.id('j1'))->>'order_id' = rm.id('j1')::text, 'Discord: J-reference in the text, the id for the bot');

-- ═══════════════════════════════════════════════════════════════════════
-- 7. Phase 4 (48): the team leader's desk, and one place to pay a booster
-- ═══════════════════════════════════════════════════════════════════════
select rm.as_db(); select rm.key(null);
insert into auth.users(id, email, email_confirmed_at) values (rm.u('d02'), 'd02@rm.test', now());
insert into public.teams(slug, name) values ('rm-second', 'RM Second'); insert into rm.box select 'second', id::text from public.teams where slug = 'rm-second';
insert into public.team_members(team_id, user_id, role, display_name) values (rm.id('second'), rm.u('d02'), 'owner', 'Second Leader');
select rm.new('t1', 'open'); select rm.new('t2', 'proof'); select rm.new('t3', 'open'); select rm.new('t4', 'unpaid');
alter table public.orders disable trigger user;
update public.orders set customer_name = 'Lena Client', discord = 'lena#7', email = 'lena@rm.test', notes = 'call me on +2010', staff_notes = 'vip' where code like 'RM-T_00';
update public.orders set fulfil_team = rm.id('second') where id = rm.id('t2'); update public.orders set requested_team = rm.id('second') where id = rm.id('t3');
alter table public.orders enable trigger user;
insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (rm.id('t1'), rm.id('host'), 'client', 'Lena Client', 'my number is +2010');
insert into public.payments(order_id, client_id, provider, mode, amount, status) values (rm.id('t1'), rm.u('c01'), 'paypal', 'sandbox', 100, 'paid');
create or replace function rm.desk(k text) returns jsonb language sql stable as $$ select x from jsonb_array_elements(public.team_orders()) x where x->>'id' = rm.v(k) $$;
grant execute on function rm.desk(text) to authenticated, anon;

select rm.me(rm.u('d01'));
select rm.ok((select array_agg(k order by k) from jsonb_object_keys(rm.desk('t1')) k) = array['accepted', 'actions', 'archived', 'booster', 'category', 'completed_at', 'created_at', 'game', 'game_name', 'id', 'lines', 'ref', 'stage', 'team_id'], 'leader: a fixed list of fields');
select rm.ok(public.team_orders()::text !~* 'lena|\+2010|c@rm.test|RM-T|vip|"price"|"total"' and rm.desk('t1')->'lines'->0->>'title' = 'Raid', 'leader: the service, no contact, price or code');
select rm.ok(rm.desk('t1')->>'stage' = 'open' and rm.desk('t4')->>'stage' = 'awaiting_payment', 'leader: the stage');
select rm.ok(rm.desk('t2') is null and rm.desk('t3') is null, 'leader: not the orders of another team');
select rm.ok(not exists (select 1 from jsonb_array_elements(public.team_orders()) x, jsonb_array_elements_text(x->'actions') a where a not in ('take', 'pass', 'accept', 'decline')), 'leader: only team buttons');
select rm.ok(not exists (select 1 from jsonb_array_elements(public.team_orders()) x join public.orders o on o.id::text = x->>'id'), 'leader: no order rows');
select rm.ok(not exists (select 1 from public.orders) and not exists (select 1 from public.order_messages) and not exists (select 1 from public.order_events)
 and not exists (select 1 from public.order_login_views), 'leader: no rows of orders, chat, history, payments, reports or login views');
select rm.fails('leader: payment records', 'select * from public.payments', 'permission denied');
select rm.fails('leader: problem reports', 'select * from public.disputes', 'permission denied');
select rm.ok(public.order_view(rm.id('t1')) is null and public.order_views(array[rm.id('t1')]) = '[]'::jsonb, 'leader: nothing from order_view(s)');
select rm.ok(not exists (select 1 from public.order_closeout) and not public.proof_can_read(rm.v('t2') || '/work/a.png') and not public.proof_can_read(rm.v('t2') || '/payout/a.png'), 'leader: no proof, no payout');
select rm.fails('leader: game login', format('select public.order_login_status(%L)', rm.id('t1')), 'Not allowed');
select rm.fails('leader: writes in the order chat', format('insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (%L, %L, ''team'', ''x'', ''y'')', rm.id('t1'), rm.id('host')), 'row-level security');
select rm.ok((select bool_and(x->'total' = 'null'::jsonb and x->'customer' = 'null'::jsonb and x->'notes' = 'null'::jsonb and x->'house' = 'null'::jsonb and x->'house_percent' = 'null'::jsonb and x->>'code' like 'J-%') from jsonb_array_elements(public.team_ledger(rm.id('host'))) x), 'leader: the hub without client, price and house share');
select rm.fails('leader: the hub of another team', format('select public.team_ledger(%L)', rm.id('second')), 'Not allowed');
-- the leader of the other team: their orders, accept or pass back
select rm.me(rm.u('d02'));
select rm.ok(rm.desk('t2')->>'stage' = 'proof_review' and rm.desk('t2')->>'booster' = 'b01' and rm.desk('t1') is null, 'second leader: their team only');
select rm.ok(rm.desk('t3')->'actions' = '["accept", "decline"]'::jsonb, 'second leader: may accept or decline a request');
select public.route_order(rm.id('t3'), 'accept'); select rm.ok((rm.desk('t3')->>'accepted')::boolean, 'and accepts it');
-- nobody else has this list
do $$ declare w text; begin foreach w in array array['b01', 'c01', 'a06', 'a02', '501'] loop perform rm.me(rm.u(w)); perform rm.fails(w || ': team desk', 'select public.team_orders()', 'Not allowed'); end loop; end $$;
select rm.guest(null); select rm.fails('visitor: team desk', 'select public.team_orders()', 'permission denied');
select rm.as_db(); insert into public.account_status(user_id, reason) values (rm.u('d02'), 'test');
select rm.me(rm.u('d02')); select rm.fails('suspended leader', 'select public.team_orders()', 'Not allowed');
-- a leader who has an order permission works with that permission, and people with one read what they read before
select rm.as_db(); insert into public.platform_roles(user_id, role, perms) values (rm.u('d01'), 'admin', array['orders']);
select rm.me(rm.u('d01')); select rm.ok(exists (select 1 from public.orders where id = rm.id('t1')), 'leader with the Orders permission: order rows');
select rm.as_db(); delete from public.platform_roles where user_id = rm.u('d01');
do $$ declare w text; begin foreach w in array array['a02', 'a03', 'a04', 'a06', 'a07', 'e01'] loop perform rm.me(rm.u(w)); perform rm.ok(exists (select 1 from public.orders where id = rm.id('t1')), w || ': still reads the order'); end loop; end $$;
select rm.me(rm.u('a04')); select rm.ok(exists (select 1 from jsonb_array_elements(public.team_ledger(rm.id('host'))) x where x->>'total' = '100' and x->>'customer' is not null), 'Payouts: the hub with prices');
-- support reads, and changes nothing
select rm.me(rm.u('a06')); select rm.ok(public.order_views(array[rm.id('t1')])->0->'actions' = '[]'::jsonb, 'support: no buttons');
select rm.fails('support: the ledger', format('select public.team_ledger(%L)', rm.id('host')), 'Not allowed');

-- one place to pay: a split moves the order to the hub, no split keeps it on the Orders desk
select rm.new('pp', 'confirmed');
select rm.me(rm.u('a04'));
select rm.ok(rm.acts('pp') @> array['record_payout'], 'no split: Pay booster');
select public.save_shares(rm.id('pp'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('bb'), 'done', 1)));
select rm.ok(not (rm.acts('pp') && array['record_payout']) and public.order_views(array[rm.id('pp')])->0->>'payout_wait' ~ 'Team hub', 'a split: no Pay booster, and the reason');
select rm.fails('a split: paying on the order', rm.pay('pp'), 'paid in the Team hub');
select public.save_shares(rm.id('pp'), '[]'); select rm.ok(rm.acts('pp') @> array['record_payout'], 'the split is emptied: Pay booster is back');
do $$ begin execute rm.pay('pp'); end $$;
select public.save_shares(rm.id('pp'), jsonb_build_array(jsonb_build_object('booster_id', rm.v('bb'), 'done', 1)));
select rm.fails('paid on the order: not again in the hub', format('select public.lock_split(%L, true)', rm.id('pp')), 'Already paid');

-- ═══════════════════════════════════════════════════════════════════════
-- 8. Phase 5: every stage of a boosting order, and what each role reads and may press (section 5.1)
-- ═══════════════════════════════════════════════════════════════════════
select rm.as_db(); select rm.key(null);
create table rm.seen (stage text, who text, sees boolean, acts text); grant all on rm.seen to anon, authenticated;
-- the client and strangers look with the code, boosters in /jobs/, the leader on the team list, staff at the order row
create or replace function rm.snap(k text, st text) returns void language plpgsql as $$
declare w text; v jsonb;
begin
  perform rm.as_db(); perform rm.ok((rm.o(k)).stage = st, format('the order is at %s, not %s', st, (rm.o(k)).stage));
  foreach w in array array['guest', 'c01', 'c03', 'b01', 'b02', 'd01', '501', 'a06', 'a02', 'a03', 'a04', 'a07', 'e01'] loop
    if w = 'guest' then perform rm.guest(null); else perform rm.me(rm.u(w)); end if;
    if w in ('guest', 'c01', 'c03', '501') then
      v := public.order_view_code(rm.code(k)); v := case when v ? 'limited' then jsonb_build_object('no', true, 'actions', v->'actions') else v end;
      if w <> 'guest' then perform rm.ok(exists (select 1 from public.orders where id = rm.id(k)) = false, w || ' reads the row at ' || st); end if;
    elsif w in ('b01', 'b02') then
      select x into v from jsonb_array_elements(public.my_jobs()) x where x->>'id' = rm.v(k);
      if v is null then select x || '{"board": true}' into v from jsonb_array_elements(case when jsonb_typeof(public.job_board()) = 'array' then public.job_board() else public.job_board()->'jobs' end) x where x->>'id' = rm.v(k); end if;
      perform rm.ok(not exists (select 1 from public.orders where id = rm.id(k)), w || ' reads the row at ' || st);
      perform rm.ok(v is null or v::text !~* 'zed client|zed#1|c@rm.test|RM-Z|"total"', w || ': client data at ' || st);
    elsif w = 'd01' then v := rm.desk(k);
      perform rm.ok(v is null or v::text !~* 'zed|c@rm.test|RM-Z|"total"', w || ': client data at ' || st);
    else v := public.order_views(array[rm.id(k)])->0; end if;
    insert into rm.seen values (st, w, v is not null and not v ? 'no', coalesce((select string_agg(a, ' ' order by a) from jsonb_array_elements_text(v->'actions') a), ''));
    v := null;
  end loop;
  perform rm.as_db();
end $$;
grant execute on all functions in schema rm to anon, authenticated, service_role;
create or replace function rm.press(who text, q text) returns void language plpgsql as $$ begin perform rm.me(rm.u(who)); execute q; perform rm.as_db(); end $$;

update public.job_settings set max_active_jobs = 50;
select rm.new('z1', 'unpaid'); select rm.as_db();
alter table public.orders disable trigger user; update public.orders set customer_name = 'Zed Client', discord = 'zed#1' where id = rm.id('z1'); alter table public.orders enable trigger user;
insert into storage.objects(bucket_id, name, owner) values ('order-proofs', rm.v('z1') || '/work/done.png', rm.u('b01')), ('order-proofs', rm.v('z1') || '/payout/sent.png', rm.u('a04')), ('order-proofs', rm.v('z1') || '/work/again.png', rm.u('b01'));
select rm.snap('z1', 'awaiting_payment');
select rm.press('a03', format('select public.admin_mark_paid(%L, ''InstaPay received'')', rm.id('z1'))); select rm.snap('z1', 'open');
select rm.press('b01', format('select public.apply_for_job(%L)', rm.id('z1'))); select rm.snap('z1', 'applied');
select rm.press('a02', format('select public.accept_application(%L)', rm.app('z1'))); select rm.as_db(); update public.orders set status = 'pending' where id = rm.id('z1'); select rm.snap('z1', 'assigned');   -- 51: accepted jobs run at once; this is an order that waited before the update
select rm.press('b01', format('select public.start_job(%L)', rm.id('z1'))); select rm.snap('z1', 'in_progress');
select rm.press('b01', format('select public.submit_job_proof(%L, array[%L], ''done'')', rm.id('z1'), rm.v('z1') || '/work/done.png')); select rm.snap('z1', 'proof_review');
select rm.press('a02', format('select public.send_back_proof(%L, ''show the whole screen'')', rm.id('z1'))); select rm.snap('z1', 'changes_requested');
select rm.press('b01', format('select public.submit_job_proof(%L, array[%L], ''again'')', rm.id('z1'), rm.v('z1') || '/work/again.png'));
select rm.press('a02', format('select public.review_order_proof(%L, true)', rm.id('z1'))); select rm.snap('z1', 'awaiting_customer');
select rm.press('c01', format('select public.open_dispute(%L, ''other'', ''something went wrong here'')', rm.code('z1'))); select rm.snap('z1', 'disputed');
select rm.press('a02', format('select public.resolve_dispute(%L, ''reject'', null, ''the work was fine'')', (select id from public.disputes where order_id = rm.id('z1')))); select rm.as_db();
select rm.press('c01', format('select public.confirm_order(%L)', rm.code('z1'))); select rm.snap('z1', 'completed');
select rm.press('a04', rm.pay('z1')); select rm.snap('z1', 'paid_out');
-- a full refund, and a cancelled order
select rm.new('z2', 'confirmed'); select rm.press('c01', format('select public.open_dispute(%L, ''other'', ''something went wrong here'')', rm.code('z2')));
select rm.press('a03', format('select public.resolve_dispute(%L, ''full_refund'', null, ''not delivered'')', (select id from public.disputes where order_id = rm.id('z2'))));
select rm.press('a03', format('select public.refund_complete(%L, ''sent by hand'')', rm.ref('z2', 'pending'))); select rm.snap('z2', 'refunded');
select rm.new('z3', 'assigned'); select rm.press('a02', format('select public.admin_cancel(%L, ''the client asked'')', rm.id('z3'))); select rm.snap('z3', 'cancelled');

-- What section 5.1 says, reviewed line by line. Support sees every stage and has no button; a visitor, another client and a
-- seller see only the small view; the client never gets a staff button. Everybody who is not listed sees nothing.
create table rm.want (stage text, who text, acts text);
insert into rm.want
select s, x.who, x.acts from unnest(array['awaiting_payment', 'open', 'applied', 'assigned', 'in_progress', 'proof_review', 'changes_requested', 'awaiting_customer', 'disputed', 'completed', 'paid_out', 'refunded', 'cancelled']) s,
  lateral (select 'a06' as who, '' as acts union all select 'd01', case when s in ('awaiting_customer', 'disputed', 'completed', 'paid_out', 'refunded', 'cancelled') then '' else 'pass take' end) x;
insert into rm.want values
  ('awaiting_payment', 'c01', 'chat open_dispute'), ('awaiting_payment', 'a02', 'assign cancel'), ('awaiting_payment', 'a03', 'mark_paid'),
  ('awaiting_payment', 'a04', ''), ('awaiting_payment', 'a07', 'assign cancel mark_paid pass take'), ('awaiting_payment', 'e01', 'assign cancel mark_paid pass take'),
  ('open', 'c01', 'chat open_dispute'), ('open', 'b01', ''), ('open', 'b02', ''),
  ('open', 'a02', 'assign cancel'), ('open', 'a03', ''), ('open', 'a04', ''),
  ('open', 'a07', 'assign cancel pass take'), ('open', 'e01', 'assign cancel pass start_job take'), ('applied', 'c01', 'chat open_dispute'),
  ('applied', 'b01', ''), ('applied', 'b02', ''), ('applied', 'a02', 'accept_application assign cancel decline_application'),
  ('applied', 'a03', ''), ('applied', 'a04', ''), ('applied', 'a07', 'accept_application assign cancel decline_application pass take'),
  ('applied', 'e01', 'accept_application assign cancel decline_application pass start_job take'), ('assigned', 'c01', 'chat open_dispute'), ('assigned', 'b01', 'release_job start_job'),
  ('assigned', 'a02', 'assign cancel'), ('assigned', 'a03', ''), ('assigned', 'a04', ''),
  ('assigned', 'a07', 'assign cancel pass start_job take'), ('assigned', 'e01', 'assign cancel pass start_job take'), ('in_progress', 'c01', 'chat open_dispute'),
  ('in_progress', 'b01', 'request_release send_proof set_hold'), ('in_progress', 'a02', 'assign cancel send_proof'), ('in_progress', 'a03', ''),
  ('in_progress', 'a04', ''), ('in_progress', 'a07', 'assign cancel pass send_proof take'), ('in_progress', 'e01', 'assign cancel pass send_proof take'),
  ('proof_review', 'c01', 'chat open_dispute'), ('proof_review', 'b01', 'request_release send_proof view_proof'), ('proof_review', 'a02', 'assign cancel check_proof send_back_proof send_proof view_proof'),
  ('proof_review', 'a03', 'view_proof'), ('proof_review', 'a04', 'view_proof'), ('proof_review', 'a07', 'assign cancel check_proof pass send_back_proof send_proof take view_proof'),
  ('proof_review', 'e01', 'assign cancel check_proof pass send_back_proof send_proof take view_proof'), ('changes_requested', 'c01', 'chat open_dispute'), ('changes_requested', 'b01', 'request_release send_proof set_hold view_proof'),
  ('changes_requested', 'a02', 'assign cancel send_proof view_proof'), ('changes_requested', 'a03', 'view_proof'), ('changes_requested', 'a04', 'view_proof'),
  ('changes_requested', 'a07', 'assign cancel pass send_proof take view_proof'), ('changes_requested', 'e01', 'assign cancel pass send_proof take view_proof'), ('awaiting_customer', 'c01', 'chat confirm open_dispute review'),
  ('awaiting_customer', 'b01', 'view_proof'), ('awaiting_customer', 'a02', 'archive confirm_for_buyer reopen uncheck_proof view_proof'), ('awaiting_customer', 'a03', 'view_proof'),
  ('awaiting_customer', 'a04', 'view_proof'), ('awaiting_customer', 'a07', 'archive confirm_for_buyer reopen uncheck_proof view_proof'), ('awaiting_customer', 'e01', 'archive confirm_for_buyer reopen uncheck_proof view_proof'),
  ('disputed', 'c01', 'chat confirm review'), ('disputed', 'b01', 'view_proof'), ('disputed', 'a02', 'archive reopen uncheck_proof view_proof'),
  ('disputed', 'a03', 'view_proof'), ('disputed', 'a04', 'view_proof'), ('disputed', 'a07', 'archive reopen uncheck_proof view_proof'),
  ('disputed', 'e01', 'archive reopen uncheck_proof view_proof'), ('completed', 'c01', 'chat open_dispute review'), ('completed', 'b01', 'view_proof'),
  ('completed', 'a02', 'archive reopen uncheck_proof view_proof'), ('completed', 'a03', 'view_proof'), ('completed', 'a04', 'record_payout view_proof'),
  ('completed', 'a07', 'archive record_payout reopen uncheck_proof view_proof'), ('completed', 'e01', 'archive record_payout reopen uncheck_proof view_proof'), ('paid_out', 'c01', 'chat open_dispute review'),
  ('paid_out', 'b01', 'view_proof'), ('paid_out', 'a02', 'archive reopen view_proof'), ('paid_out', 'a03', 'view_proof'),
  ('paid_out', 'a04', 'view_proof'), ('paid_out', 'a07', 'archive reopen view_proof'), ('paid_out', 'e01', 'archive reopen view_proof'),
  ('refunded', 'c01', 'chat open_dispute review'), ('refunded', 'b01', 'view_proof'), ('refunded', 'a02', 'archive uncheck_proof view_proof'),
  ('refunded', 'a03', 'view_proof'), ('refunded', 'a04', 'view_proof'), ('refunded', 'a07', 'archive uncheck_proof view_proof'),
  ('refunded', 'e01', 'archive uncheck_proof view_proof'), ('cancelled', 'c01', 'chat'), ('cancelled', 'b01', ''),
  ('cancelled', 'a02', 'archive reopen'), ('cancelled', 'a03', ''), ('cancelled', 'a04', ''),
  ('cancelled', 'a07', 'archive reopen'), ('cancelled', 'e01', 'archive reopen');
do $$ declare bad text; begin
  select string_agg(format('%s %s: %s', stage, who, acts), '; ') into bad from (
    (select stage, who, acts from rm.seen where sees except select stage, who, acts from rm.want)
    union all (select stage, who, 'MISSING ' || acts from (select stage, who, acts from rm.want except select stage, who, acts from rm.seen where sees) m)) d;
  perform rm.ok(bad is null, 'what each role sees at each stage: ' || coalesce(bad, ''));
  perform rm.ok(not exists (select 1 from rm.seen where not sees and acts <> ''), 'no button without the order');
  perform rm.ok((select count(*) from rm.seen) = 13 * 13, '13 people at 13 stages');
end $$;

-- ═══════════════════════════════════════════════════════════════════════
-- 9. Phase 5: the rest of "what must never happen" (section 6), each line called directly
-- ═══════════════════════════════════════════════════════════════════════
create or replace function rm.each(whos text, q text, want text) returns void language plpgsql as $$
declare w text; begin
  foreach w in array string_to_array(whos, ' ') loop
    if w = 'guest' then perform rm.guest(null); else perform rm.me(rm.u(w)); end if;
    perform rm.fails(w, q, want || '|permission denied|row-level security');
  end loop; perform rm.as_db(); end $$;
-- a write or a read that finds no row, or is refused
create or replace function rm.none(whos text, q text) returns void language plpgsql as $$
declare w text; n bigint; begin
  foreach w in array string_to_array(whos, ' ') loop
    if w = 'guest' then perform rm.guest(null); else perform rm.me(rm.u(w)); end if;
    begin execute q; get diagnostics n = row_count; exception when insufficient_privilege then n := 0; end;
    if n <> 0 then raise exception '[%] % rows from: %', w, n, q; end if;
  end loop; perform rm.as_db(); end $$;
grant execute on function rm.each(text, text, text), rm.none(text, text) to anon, authenticated;
select rm.new('y1', 'unpaid'); select rm.new('y2', 'proof'); select rm.new('y3', 'confirmed'); select rm.as_db();
update public.orders set staff_notes = 'SECRETNOTE' where id = rm.id('y3');

-- guest, client, seller
select rm.none('guest c01 c03 b01 b02 501 a06', format('update public.orders set payment_status = ''paid'', total = 1, status = ''completed'' where id = %L', rm.id('y1')));
select rm.each('guest c03 b01 501', format('insert into public.orders(code, team_id, customer_name, items, total, payment_status) values (''HACK01'', %L, ''x'', ''[]'', 1, ''paid'')', rm.id('host')), 'Booster accounts|captcha|price');
select rm.none('guest c01 c03 501', 'select 1 from public.orders');
do $$ declare t text; begin foreach t in array array['order_closeout', 'order_shares', 'payout_batches', 'payout_lines', 'ledger_entries', 'order_applications', 'order_events', 'audit_log', 'platform_roles', 'refunds', 'order_keys', 'market_deals'] loop
  perform rm.none('guest c01 c03 501', 'select 1 from public.' || t); end loop; end $$;
select rm.me(rm.u('c01'));
select rm.ok((public.order_view_code('RM-Y300')::text || public.my_orders()::text) !~* 'SECRETNOTE|staff_notes|house_percent|share_percent|share_base|payout|proof_|sent.png|assigned_to|earnings', 'client: no staff notes, house share, pay or proof');
select rm.ok(not public.proof_can_read(rm.v('y3') || '/payout/sent.png') and not public.proof_can_read(rm.v('y3') || '/work/a.png'), 'client: no screenshots');
select rm.each('guest c01 b01 b02 501 d01', 'select public.platform_overview()', 'Reports permission');

-- booster: only their own jobs, and never the end of the order
select rm.none('b01 b02', format('update public.orders set status = ''completed'' where id = %L', rm.id('y2')));
select rm.each('b01 b02', format('select public.review_order_proof(%L, true)', rm.id('y2')), 'Only an admin');
select rm.none('b01 b02', 'select 1 from public.order_applications where booster_id <> auth.uid()');
select rm.none('b01 b02', 'select 1 from public.ledger_entries where user_id is distinct from auth.uid()');
select rm.none('b01 b02', 'select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id where b.user_id is distinct from auth.uid()');
select rm.each('b01 b02', format('select public.team_balances(%L)', rm.id('host')), 'Not allowed');
select rm.each('b02', format('select public.start_job(%L)', rm.id('s6')), 'assign|apply|not|first');
select rm.me(rm.u('c02'));   -- a booster now, and the client of this order before (49)
select rm.ok(public.my_orders()::text ~ 'RM-S600' and public.my_orders()::text !~* 'staff_notes|house_percent', 'an order from before they were a booster: without the staff side'); select rm.as_db();
select rm.none('c02 b01', 'select 1 from public.orders');

-- support reads orders and answers; nothing else
select rm.each('a06 a02 c01 b01 501', format('select public.admin_mark_paid(%L, ''cash today'')', rm.id('y1')), 'Payments permission');
select rm.each('a06 a03 a04 c01 b02', format('select public.admin_cancel(%L, ''because'')', rm.id('y1')), 'Orders permission');
select rm.each('a06 a03 a04', format('select public.admin_assign(%L, %L, ''x'')', rm.id('y1'), rm.u('b01')), 'Orders permission');
select rm.each('a06 a03 a04 c01', format('select public.review_order_proof(%L, true)', rm.id('y2')), 'Only an admin');
select rm.each('a06 a03 a04 b01', format('select public.admin_confirm_for_buyer(%L, ''client said ok'')', rm.id('y3')), 'Orders permission');
select rm.each('a06 a02 a03 c01 b01', rm.pay('y3'), 'Payouts permission');
select rm.each('a06 a02 a04 b01', format('select public.refund_request(%L, ''please'')', rm.id('y3')), 'Payments permission');
select rm.each('a06 a02 a03 a04 a07 c01 b02', format('select public.view_order_login(%L)', rm.id('y2')), 'Only the booster');
select rm.each('a06', format('select public.team_balances(%L)', rm.id('host')), 'Not allowed'); select rm.each('a06', format('select public.team_batches(%L)', rm.id('host')), 'Not allowed');
select rm.each('a06 a02 a03', 'select public.platform_overview()', 'Reports permission');
select rm.each('a06 a02 a04', 'select public.payments_admin()', 'Payments permission'); select rm.each('a06 a02 a04', 'select public.refunds_admin()', 'Payments permission');
select rm.none('a06', 'select 1 from public.ledger_entries'); select rm.none('a06', 'select 1 from public.refunds'); select rm.none('a06', 'select 1 from public.payout_batches');
select rm.each('a06', 'select public.market_sellers_admin()', 'permission');

-- admins stay inside their permissions, also when they write to the table themselves (49)
select rm.each('a06 a02 a03', format('select public.save_shares(%L, ''[]'')', rm.id('y3')), 'Payouts permission');
select rm.each('a06 a02 a03 a04', format('select public.set_suspended(%L, true, ''x'')', rm.u('c03')), 'Users permission');
select rm.each('a06 a02 a03 a04', format('insert into public.items(team_id, kind, data) values (%L, ''service'', ''{}'')', rm.id('host')), 'permission');
select rm.each('a02', format('update public.orders set payment_status = ''unpaid'' where id = %L', rm.id('y3')), 'Payments permission');
select rm.each('a03', format('update public.orders set staff_notes = ''x'' where id = %L', rm.id('y3')), 'Orders permission');
insert into rm.box select 'before', (to_jsonb(rm.o('y3')) - 'updated_at')::text;
do $$ declare w text; begin foreach w in array array['a02', 'a03', 'a07', 'e01'] loop
  perform rm.me(rm.u(w));
  update public.orders set total = 1, house_percent = 0, share_percent = 99, share_base = 999, runs = 9, seats = 9, split_mode = 'manual', split_locked_at = now(), currency = 'EGP', orig_price = 1,
    fx_rate = 9, imported = true, completed_at = now() - interval '90 days', paid_at = now() - interval '90 days', fulfil_team = rm.id('second'), requested_team = rm.id('second') where id = rm.id('y3');
  perform rm.as_db(); perform rm.ok((to_jsonb(rm.o('y3')) - 'updated_at') = rm.v('before')::jsonb, w || ': money, dates and teams written directly change nothing');
end loop; end $$;
select rm.press('a02', format('update public.orders set staff_notes = ''call first'' where id = %L', rm.id('y3'))); select rm.ok((rm.o('y3')).staff_notes = 'call first', 'the staff notes are still saved');
select rm.press('a04', format('select public.set_order_split(%L, 2, 1, null, null, 30, null, null)', rm.id('y3'))); select rm.ok((rm.o('y3')).house_percent = 30 and (rm.o('y3')).runs = 2, 'and the hub still sets the split');

-- only the owner makes and removes admins, moves the ownership and reads the audit log; there is always an owner
select rm.each('guest c01 b01 d01 501 a06 a02 a03 a04 a07', format('select public.set_platform_role(%L, ''admin'', array[''orders''])', rm.u('c03')), 'Only the Owner');
select rm.each('a07', format('select public.set_platform_role(%L, ''client'')', rm.u('a02')), 'Only the Owner'); select rm.each('a07', format('select public.set_platform_role(%L, ''client'')', rm.u('e01')), 'Owner');
select rm.each('a07', 'select public.invite_platform_role(''new@rm.test'', ''admin'', array[''orders''])', 'Only the Owner');
select rm.each('a07 a02', format('select public.transfer_ownership(%L, ''a02@rm.test'')', rm.u('a02')), 'Only the Owner');
select rm.each('a07', format('insert into public.platform_roles(user_id, role, perms) values (%L, ''owner'', ''{}'')', rm.u('c03')), 'permission');
select rm.each('a07', format('select public.set_suspended(%L, true, ''x'')', rm.u('e01')), 'Owner cannot be suspended');
select rm.each('e01', format('select public.set_platform_role(%L, ''client'')', rm.u('e01')), 'your own role|Owner');
select rm.none('c01 b01 d01 501 a06 a02 a03 a04 a07', 'select 1 from public.audit_log');
select rm.me(rm.u('e01')); select rm.ok(exists (select 1 from public.audit_log), 'the owner reads the audit log'); select rm.as_db();

-- ═══ a marketplace sale from start to end (section 5.2) ═══
select rm.me(rm.u('c03')); insert into rm.box select 'cky', public.market_buy(null, rm.id('l1'), 1, 'Mark Buyer', 'mark#5', 'to character X');
select rm.as_db(); insert into rm.box select 'ky', id::text from public.orders where code = rm.v('cky'); update public.orders set email = 'mark@rm.test' where id = rm.id('ky');
create or replace function rm.sold(k text) returns jsonb language sql volatile as $$ select x from jsonb_array_elements(public.seller_orders('all')) x where x->>'order' = rm.v(k) $$;
grant execute on function rm.sold(text) to authenticated;
select rm.me(rm.u('501')); select rm.ok(rm.sold('ky') is null, 'seller: an unpaid sale is not there');
select rm.fails('seller delivers an unpaid sale', format('select public.seller_deliver(%L)', rm.id('ky')), 'paid|not found');
select rm.press('a02', 'select 1'); update public.orders set payment_status = 'paid' where id = rm.id('ky');
select rm.me(rm.u('501')); select rm.ok(rm.sold('ky')->>'state' = 'paid' and rm.sold('ky')->>'buyer' = 'Mark Buyer' and rm.sold('ky')->>'notes' = 'to character X' and (rm.sold('ky')->>'seller_amount')::numeric = 9.10, 'seller: the paid sale with name, notes and their amount');
select rm.ok(rm.sold('ky')::text !~* 'mark#5|mark@rm.test|"email"|"discord"|client_id', 'seller: no e-mail or Discord');
select rm.me(rm.u('a04')); select rm.ok(rm.sold('ky') is null, 'another seller does not see it');
select rm.each('b01 d01 a06 c03', format('select public.seller_deliver(%L)', rm.id('ky')), 'Only active sellers'); select rm.each('a04', format('select public.seller_deliver(%L)', rm.id('ky')), 'not found|not yours|your own|sale');
select rm.none('b01 b02 d01 501', format('select 1 from public.orders where id = %L', rm.id('ky')));
select rm.me(rm.u('d01')); select rm.ok(rm.desk('ky') is null and position(rm.v('ky') in public.team_ledger(rm.id('host'))::text) = 0, 'team leader: no marketplace orders');
select rm.each('501 b01 c01', format('select public.market_confirm(%L)', rm.v('cky')), 'not found');
select rm.each('a06 a03 a04 501', format('select public.market_admin_complete(%L, ''xxxx'')', rm.id('ky')), 'Orders permission');
select rm.press('501', format('select public.seller_deliver(%L)', rm.id('ky'))); select rm.ok(rm.deal('ky') = 'delivered', 'delivered');
select rm.press('c03', format('select public.market_confirm(%L)', rm.v('cky'))); select rm.ok(rm.deal('ky') = 'completed', 'the buyer confirms');
select rm.each('501 a06 a02 a03 c03', format('select public.market_record_payout(%L, ''PayPal'', ''r3'')', rm.u('501')), 'Payouts permission');
select rm.press('a04', format('select public.market_record_payout(%L, ''PayPal'', ''r3'')', rm.u('501')));
select rm.me(rm.u('501')); select rm.ok((rm.sold('ky')->>'paid_out')::boolean, 'and the seller is paid'); select rm.as_db();
rollback;

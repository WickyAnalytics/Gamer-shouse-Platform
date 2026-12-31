-- Phase 6 (31_notifications.sql): who gets which notification, and who does not. Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists nt; grant usage on schema nt to anon, authenticated, service_role;
create table nt.box (k text primary key, v text); grant all on nt.box to anon, authenticated, service_role;
create or replace function nt.v(k text) returns text language sql stable as $$ select v from nt.box where box.k = $1 $$;
create or replace function nt.id(k text) returns uuid language sql stable as $$ select v::uuid from nt.box where box.k = $1 $$;
create or replace function nt.put(k text, v text) returns void language sql as $$ insert into nt.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function nt.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function nt.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function nt.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function nt.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function nt.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function nt.try(q text) returns text language plpgsql as $$
begin begin execute q; raise exception 'nt_rollback'; exception when others then if sqlerrm = 'nt_rollback' then return 'ok'; end if; return sqlerrm; end; end $$;
create or replace function nt.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := nt.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
-- how many messages of a kind a person has (read as the database, so it counts exactly)
create or replace function nt.n(who uuid, kind text default null) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.notifications where user_id = who and (kind is null or notifications.kind = $2) $$;
grant execute on all functions in schema nt to anon, authenticated, service_role;

-- b01 wow booster · b02 aion-only booster · b03 wow booster, suspended · b04 wow booster NOT on the team · a01 admin Orders ·
-- a02 admin Payments + Payouts only · o01 owner · c01 client with an account
insert into auth.users(id, email, email_confirmed_at) values
  (nt.u('b01'), 'n1@x.test', now()), (nt.u('b02'), 'n2@x.test', now()), (nt.u('b03'), 'n3@x.test', now()), (nt.u('b04'), 'n4@x.test', now()),
  (nt.u('a01'), 'n5@x.test', now()), (nt.u('a02'), 'n6@x.test', now()), (nt.u('a03'), 'n8@x.test', now()), (nt.u('c01'), 'n7@x.test', now());
select nt.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values
  (nt.id('host'), nt.u('b01'), 'booster', 'Note One'), (nt.id('host'), nt.u('b02'), 'booster', 'Note Two'), (nt.id('host'), nt.u('b03'), 'booster', 'Note Three');
insert into public.booster_profiles(user_id, slug, display_name, games) values
  (nt.u('b01'), 'nt-one', 'Note One', array['wow']), (nt.u('b02'), 'nt-two', 'Note Two', array['aion-2']),
  (nt.u('b03'), 'nt-three', 'Note Three', array['wow']), (nt.u('b04'), 'nt-four', 'Note Four', array['wow']);
insert into public.account_status(user_id, reason) values (nt.u('b03'), 'test');
insert into public.platform_roles(user_id, role, perms, preset) values
  (nt.u('a01'), 'admin', array['orders', 'payments'], null), (nt.u('a02'), 'admin', array['payments', 'payouts'], null), (nt.u('a03'), 'owner', '{}', null);
select nt.ok((select count(*) from public.notifications) = 0, 'a fresh table');

-- ═══ A. a new open job reaches the right boosters ═══════════════════════════════════════════
-- an unpaid order, then paid (the usual road: a payment arrives)
insert into public.orders(code, team_id, game, game_name, customer_name, discord, email, client_id, items, total, payment_status)
  values ('NT-A0000001', nt.id('host'), 'wow', 'World of Warcraft', 'Secret Client', 'secret#1', 'secret@x.test', nt.u('c01'),
          '[{"title":"Mythic dungeon","qty":1,"price":20}]', 20, 'unpaid');
select nt.put('a', (select id::text from public.orders where code = 'NT-A0000001'));
select nt.ok(nt.n(nt.u('a01'), 'order_unpaid') = 1 and nt.n(nt.u('a03'), 'order_unpaid') = 1 and nt.n(nt.u('a02')) = 0 and nt.n(nt.u('b01')) = 0 and nt.n(nt.u('c01')) = 0, 'an unpaid order tells the owner and the Orders admins only (50, changed on purpose)');
update public.orders set payment_status = 'paid' where id = nt.id('a');
select nt.ok(nt.n(nt.u('b01'), 'job_open') = 1, 'the wow booster hears about the new job');
select nt.ok(nt.n(nt.u('b02')) = 0, 'a booster of another game does not');
select nt.ok(nt.n(nt.u('b03')) = 0, 'a suspended booster does not');
select nt.ok(nt.n(nt.u('b04')) = 0, 'a booster who is not on the team does not');
select nt.ok(nt.n(nt.u('a01'), 'job_open') = 0 and nt.n(nt.u('c01')) = 0, 'admins and the buyer are not told about an open job');
select nt.ok((select body not ilike '%secret%' and body not ilike '%NT-A0000001%' and body ilike '%J-%' and title ilike '%World of Warcraft%' and link = '/jobs/'
                from public.notifications where user_id = nt.u('b01')), 'the booster''s message names the job number and game only: no customer, contacts or order code');
-- a second change of the same stage does not repeat it
update public.orders set notes = 'x' where id = nt.id('a');
select nt.ok(nt.n(nt.u('b01'), 'job_open') = 1, 'no repeat');
-- marketplace orders tell nobody
insert into public.orders(code, team_id, game, customer_name, items, total, kind, payment_status)
  values ('MK-NT0001', nt.id('host'), 'wow', 'Market Buyer', '[{"title":"Gold","qty":1,"price":5}]', 5, 'market', 'unpaid');
update public.orders set payment_status = 'paid' where code = 'MK-NT0001';
select nt.ok(nt.n(nt.u('b01'), 'job_open') = 1, 'a marketplace order tells nobody');

insert into storage.objects(bucket_id, name) select 'order-proofs', nt.v('a') || '/work/' || f from unnest(array['one.png', 'two.png']) f;
-- ═══ B. the whole journey ═══════════════════════════════════════════════════════════════════
select nt.as_user(nt.u('b01')); select public.apply_for_job(nt.id('a'), 'tonight'); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'job_accepted') = 0, 'applying is not yet an answer');
select nt.as_user(nt.u('a01')); select public.accept_application((select id from public.order_applications where order_id = nt.id('a') and booster_id = nt.u('b01'))); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'job_accepted') = 1, 'accepted: the booster is told');
select nt.as_user(nt.u('b01')); select public.start_job(nt.id('a'));
select public.submit_job_proof(nt.id('a'), array[nt.v('a') || '/work/one.png'], 'done'); select nt.as_db();
select nt.ok(nt.n(nt.u('a01'), 'proof_sent') = 1 and nt.n(nt.u('a03'), 'proof_sent') = 1, 'proof sent: the Orders admin and the owner are told');
select nt.ok(nt.n(nt.u('a02'), 'proof_sent') = 0, 'an admin without the Orders permission is not');
select nt.ok(nt.n(nt.u('b01'), 'proof_sent') = 0, 'the booster is not told about their own proof');
-- the admin sends it back
select nt.as_user(nt.u('a01')); select public.send_back_proof(nt.id('a'), 'Please resend'); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'proof_back') = 1, 'proof sent back: the booster is told');
select nt.as_user(nt.u('b01')); select public.submit_job_proof(nt.id('a'), array[nt.v('a') || '/work/two.png']); select nt.as_db();
select nt.ok(nt.n(nt.u('a01'), 'proof_sent') = 2, 'proof sent again: told again');
select nt.as_user(nt.u('a01')); select public.review_order_proof(nt.id('a'), true); select nt.as_db();
select nt.ok(nt.n(nt.u('c01'), 'confirm_now') = 1, 'done: the buyer is asked to confirm');
select nt.ok((select link = '/track/?code=NT-A0000001' from public.notifications where user_id = nt.u('c01') and kind = 'confirm_now'), 'and the link opens their own order');
select nt.as_user(nt.u('c01')); select public.confirm_order('NT-A0000001'); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'paid_out') = 0, 'not paid yet');
insert into storage.objects(bucket_id, name) values ('order-proofs', nt.v('a') || '/payout/sent.png');
select nt.as_user(nt.u('a02')); select public.record_payout(nt.id('a'), array[nt.v('a') || '/payout/sent.png'], 20, 'PayPal'); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'paid_out') = 1, 'payout recorded: the booster is told');

-- ═══ C. declined and disputed ═══════════════════════════════════════════════════════════════
insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status)
  values ('NT-B0000001', nt.id('host'), 'wow', 'World of Warcraft', 'Other Client', nt.u('c01'), '[{"title":"Raid","qty":1,"price":20}]', 20, 'paid');
select nt.put('b', (select id::text from public.orders where code = 'NT-B0000001'));
select nt.as_user(nt.u('b01')); select public.apply_for_job(nt.id('b')); select nt.as_db();
select nt.as_user(nt.u('a01')); select public.decline_application((select id from public.order_applications where order_id = nt.id('b') and booster_id = nt.u('b01'))); select nt.as_db();
select nt.ok(nt.n(nt.u('b01'), 'job_declined') = 1, 'declined: the booster is told');
select nt.as_user(nt.u('c01')); select public.open_dispute('NT-A0000001', 'other', 'Something is not right with this order'); select nt.as_db();
select nt.ok(nt.n(nt.u('a01'), 'dispute') = 1 and nt.n(nt.u('a03'), 'dispute') = 1 and nt.n(nt.u('a02'), 'dispute') = 0, 'a reported problem: the Orders admins and the owner are told');

-- ═══ D. the bell: read, mark read, privacy ══════════════════════════════════════════════════
select nt.as_anon();
select nt.expect('a visitor has no bell', 'select public.my_notifications()', 'permission denied');
select nt.expect('a visitor cannot read the table', 'select count(*) from public.notifications', 'permission denied');
select nt.expect('a visitor cannot mark', 'select public.notifications_read()', 'permission denied');
select nt.as_user(nt.u('b01'));
select nt.ok((public.my_notifications()->>'unread')::int = (select count(*) from public.notifications where user_id = nt.u('b01') and read_at is null), 'unread count');
select nt.ok(jsonb_array_length(public.my_notifications(2)->'items') = 2, 'the limit works');
select nt.ok((select count(*) from public.notifications) = (select count(*) from public.notifications where user_id = nt.u('b01')), 'I can read only my own rows');
select nt.expect('no direct insert', $q$insert into public.notifications(user_id, kind, title) values (auth.uid(), 'x', 'x')$q$, 'permission denied');
select nt.expect('no direct update', $q$update public.notifications set read_at = null$q$, 'permission denied');
select nt.expect('no direct delete', 'delete from public.notifications', 'permission denied');
select nt.expect('notify is internal', $q$select public.notify(auth.uid(), 'x', 'x', null, null, null)$q$, 'permission denied');
select nt.put('first', public.my_notifications()->'items'->0->>'id');
select nt.ok(public.notifications_read(array[nt.id('first')]) = 1, 'mark one read');
select nt.ok(public.notifications_read(array[nt.id('first')]) = 0, 'again: nothing left to mark');
select nt.ok(public.notifications_read() >= 1, 'mark all read');
select nt.ok((public.my_notifications()->>'unread')::int = 0, 'nothing unread');
select nt.as_user(nt.u('c01'));
select nt.ok(public.notifications_read(array[(select id from public.notifications where user_id = nt.u('b01') limit 1)]) = 0, 'cannot mark someone else''s');
select nt.as_db();
select nt.ok((select count(*) from public.notifications where user_id = nt.u('b01') and read_at is null) = 0 and (select count(*) from public.notifications where user_id = nt.u('c01') and read_at is null) >= 1, 'only my own were marked (the buyer''s are still unread)');

-- ═══ E. a notification can never block an order action ══════════════════════════════════════
alter table public.notifications add constraint nt_break check (false) not valid;
insert into public.orders(code, team_id, game, game_name, customer_name, items, total, payment_status)
  values ('NT-C0000001', nt.id('host'), 'wow', 'World of Warcraft', 'Third Client', '[{"title":"Raid","qty":1,"price":20}]', 20, 'unpaid');
select nt.expect('a failing notification does not block the payment', $q$update public.orders set payment_status = 'paid' where code = 'NT-C0000001'$q$, 'ok');
alter table public.notifications drop constraint nt_break;
rollback;
select 'test_notifications: all checks passed' as result;

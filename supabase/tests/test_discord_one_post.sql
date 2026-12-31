-- 50: one Discord post per paid order, the bell for unpaid orders, and who may take a job. Local test database only; rolled back.
\set ON_ERROR_STOP 1
begin;
create schema if not exists dq; grant usage on schema dq to anon, authenticated, service_role;
create table dq.box (k text primary key, v text); grant all on dq.box to anon, authenticated, service_role;
create or replace function dq.id(k text) returns uuid language sql stable as $$ select v::uuid from dq.box where box.k = $1 $$;
create or replace function dq.put(k text, v text) returns void language sql as $$ insert into dq.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function dq.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0050-' || lpad(n, 12, '0'))::uuid $$;
create or replace function dq.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function dq.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); perform set_config('app.discord_skip', '', false); end $$;
create or replace function dq.as_user(uid uuid) returns void language plpgsql as $$
begin perform dq.as_db(); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function dq.fails(what text, q text, want text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception '% : wanted /%/ but got: %', what, want, sqlerrm; end;
  raise exception 'should have failed: %', what;
end $$;
create or replace function dq.new(k text, pay text default 'unpaid') returns void language plpgsql security definer set search_path = public as $$
declare i uuid;
begin
  insert into public.orders(code, team_id, game, game_name, category, customer_name, discord, email, client_id, items, total, payment_status)
    values ('DQ-' || upper(k), dq.id('host'), 'aion-2', 'Aion 2', 'Bundles', 'Secret Client', 'secret#1', 'secret@x.test', dq.u('c1'),
      '[{"title":"Starter Package","qty":1,"price":35}]', 35, pay) returning id into i;
  perform dq.put(k, i::text);
end $$;
create or replace function dq.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = dq.id(k) $$;
create or replace function dq.calls(want text default '') returns bigint language sql stable security definer set search_path = public, net as $$ select count(*) from net.calls where body::text ~ want $$;
create or replace function dq.title(k text) returns text language sql stable security definer set search_path = public as $$ select public.discord_order_payload(dq.id(k))->'message'->'embeds'->0->>'title' $$;
create or replace function dq.bell(who uuid, want text) returns bigint language sql stable security definer set search_path = public as $$ select count(*) from public.notifications n where n.user_id = who and n.kind = want $$;
grant execute on all functions in schema dq to authenticated;

-- b1 pro · b2 elite · b3 legendary · d1 team leader · a1 Orders admin · o1 owner · a4 Payouts admin · c1 client
insert into auth.users(id, email, email_confirmed_at) select dq.u(x), x || '@dq.test', now() from unnest(array['b1', 'b2', 'b3', 'd1', 'a1', 'a4', 'c1', '01']) x;
select dq.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values (dq.id('host'), dq.u('b1'), 'booster', 'Pro'), (dq.id('host'), dq.u('b2'), 'booster', 'Eli'),
  (dq.id('host'), dq.u('b3'), 'booster', 'Leg'), (dq.id('host'), dq.u('d1'), 'admin', 'Lead');
insert into public.booster_profiles(user_id, slug, display_name, games) select dq.u(x), 'dq-' || x, x, array['aion-2'] from unnest(array['b1', 'b2', 'b3', 'd1']) x;
insert into public.platform_roles(user_id, role, perms) values (dq.u('a1'), 'admin', array['orders', 'payments']), (dq.u('a4'), 'admin', array['payouts']), (dq.u('01'), 'owner', '{}');
insert into public.team_secrets(team_id, discord_webhook, discord_channel_id) values (dq.id('host'), 'https://discord.test/hook', '123456789012345678')
  on conflict (team_id) do update set discord_webhook = excluded.discord_webhook, discord_channel_id = excluded.discord_channel_id;
update public.job_settings set assignment_mode = 'apply';
delete from public.platform_secrets where key in ('functions_url', 'sync_secret'); delete from net.calls;

-- ═══ 1. no bot: the webhook ═══
select dq.new('w1');
select dq.ok(dq.calls() = 0, 'an unpaid order is not in Discord');
select dq.ok(dq.bell(dq.u('a1'), 'order_unpaid') = 1 and dq.bell(dq.u('01'), 'order_unpaid') = 1 and dq.bell(dq.u('a4'), 'order_unpaid') = 0 and dq.bell(dq.u('d1'), 'order_unpaid') = 0, 'the owner and the Orders admin get the bell');
select dq.new('w0'); update public.orders set status = 'cancelled' where id = dq.id('w0');
select dq.ok(dq.calls() = 0, 'cancelled before payment: still nothing');
update public.orders set payment_status = 'paid' where id = dq.id('w1');
select dq.ok(dq.calls() = 1 and dq.calls('Paid · needs a booster') = 1, 'paid: one post');
select dq.ok(dq.calls('secret|\$|DQ-W1|Total') = 0, 'without the client, prices or the order code');
select dq.as_user(dq.u('a1')); select public.admin_assign(dq.id('w1'), dq.u('b1'), 'picked');
select dq.as_user(dq.u('b1')); select public.start_job(dq.id('w1')); select dq.as_db();
insert into storage.objects(bucket_id, name) select 'order-proofs', dq.id('w1')::text || '/work/' || x from unnest(array['1.png', '2.png']) x;
select dq.as_user(dq.u('b1')); select public.submit_job_proof(dq.id('w1'), array[dq.id('w1')::text || '/work/1.png']);
select dq.as_user(dq.u('a1')); select public.send_back_proof(dq.id('w1'), 'bigger picture'); select dq.as_db();
insert into public.order_applications(order_id, booster_id, status) values (dq.id('w1'), dq.u('b2'), 'withdrawn');
select dq.ok(dq.calls() = 1, 'the work itself makes no more posts');
update public.orders set status = 'cancelled' where id = dq.id('w1');
select dq.ok(dq.calls() = 2 and dq.calls('Cancelled') = 1, 'cancelled after it was posted: said once');
select dq.new('w2', 'paid'); select dq.ok(dq.calls() = 3, 'an order that is paid from the start: one post');
update public.orders set payment_status = 'unpaid' where id = dq.id('w2');
select dq.ok(dq.calls() = 4 and dq.calls('Waiting for payment') = 1, 'marked unpaid again: said once');

-- ═══ 2. the bot: the same post, edited ═══
insert into public.platform_secrets(key, value) values ('functions_url', 'https://fn.test/discord'), ('sync_secret', 'test-secret-123') on conflict (key) do update set value = excluded.value;
delete from net.calls;
select dq.new('x1');
select dq.ok(dq.calls() = 0 and public.discord_order_payload(dq.id('x1'))->>'channel_id' is null, 'bot: unpaid is not sent, and the bot is told to skip it');
update public.orders set payment_status = 'paid' where id = dq.id('x1');
select dq.ok(dq.calls('"op": "upsert"') >= 1 and dq.calls('embeds') = 0, 'paid: the bot draws the post, the webhook stays quiet');
select dq.ok(public.discord_order_payload(dq.id('x1'))->>'channel_id' = '123456789012345678' and (public.discord_order_payload(dq.id('x1'))->>'has_team')::boolean, 'in the team channel, without a "Take order" step');
select public.discord_store_message(dq.id('x1'), '123456789012345678', '999'); select dq.as_db();
select dq.ok(dq.title('x1') ~ 'needs a booster', 'title: needs a booster');
create or replace function dq.step(k text, want text) returns void language plpgsql as $$ begin
  if dq.title(k) !~ want then raise exception 'title of %: % (wanted %)', k, dq.title(k), want; end if;
  if dq.calls('"op": "upsert"') = 0 then raise exception 'step % did not update the post', want; end if;
  if dq.calls('"op": "chat"|embeds') > 0 then raise exception 'step % made an extra post', want; end if;
  if public.discord_order_payload(dq.id(k))->>'message_id' <> '999' then raise exception 'another post'; end if;
  delete from net.calls; end $$;
select dq.step('x1', 'needs a booster');
select dq.as_user(dq.u('b1')); select public.apply_for_job(dq.id('x1')); select dq.as_db(); select dq.step('x1', 'applied');
select dq.as_user(dq.u('a1')); select public.accept_application((select id from public.order_applications where order_id = dq.id('x1'))); select dq.as_db(); select dq.step('x1', 'In progress');   -- 51, changed on purpose: no "booster found" step
select dq.as_user(dq.u('b1')); select public.set_job_hold(dq.id('x1'), 'paused', 'the client is offline'); select dq.as_db(); select dq.step('x1', 'Paused by the booster');
select dq.as_user(dq.u('b1')); select public.set_job_hold(dq.id('x1'), 'not_started', 'waiting for the login'); select dq.as_db(); select dq.step('x1', 'not started yet');
select dq.as_user(dq.u('b1')); select public.set_job_hold(dq.id('x1'), 'in_progress'); select dq.as_db(); select dq.step('x1', 'In progress');
insert into storage.objects(bucket_id, name) select 'order-proofs', dq.id('x1')::text || '/work/' || x from unnest(array['1.png', '2.png']) x;
select dq.as_user(dq.u('b1')); select public.submit_job_proof(dq.id('x1'), array[dq.id('x1')::text || '/work/1.png']); select dq.as_db(); select dq.step('x1', 'needs a check');
select dq.as_user(dq.u('a1')); select public.send_back_proof(dq.id('x1'), 'bigger picture'); select dq.as_db(); select dq.step('x1', 'sent back');
select dq.as_user(dq.u('b1')); select public.submit_job_proof(dq.id('x1'), array[dq.id('x1')::text || '/work/2.png']);
select dq.as_user(dq.u('a1')); select public.review_order_proof(dq.id('x1'), true); select dq.as_db(); select dq.step('x1', 'waiting for the client');
select dq.as_user(dq.u('a1')); select public.admin_confirm_for_buyer_bulk(array[dq.id('x1')], 'client said ok'); select dq.as_db(); select dq.step('x1', '✅ Done');
-- payment goes back and forth: the same post follows
select dq.new('x2', 'paid'); select public.discord_store_message(dq.id('x2'), '123456789012345678', '999'); select dq.as_db(); delete from net.calls;
update public.orders set payment_status = 'unpaid' where id = dq.id('x2'); select dq.step('x2', 'Waiting for payment');
update public.orders set payment_status = 'paid' where id = dq.id('x2'); select dq.step('x2', 'needs a booster');
select dq.as_user(dq.u('01')); select public.refund_request(dq.id('x2'), 'the client asked'); select dq.as_db(); select dq.step('x2', 'Refund in progress');
-- an old order that never had a post does not get one now
select dq.new('x3', 'paid'); alter table public.orders disable trigger user; update public.orders set status = 'completed' where id = dq.id('x3'); alter table public.orders enable trigger user; delete from net.calls;
update public.orders set archived = true where id = dq.id('x3'); select dq.ok(dq.calls() = 0, 'old orders stay out of Discord');
-- the client writes: the bell, not a post
delete from net.calls; select dq.new('x4', 'paid'); select dq.as_user(dq.u('a1')); select public.admin_assign(dq.id('x4'), dq.u('b1'), 'picked');
select dq.as_db(); delete from net.calls;
select dq.as_user(dq.u('c1')); select public.post_order_message('DQ-X4', 'hello'); select public.post_order_message('DQ-X4', 'are you there'); select dq.as_db();
select dq.ok(dq.calls() = 0 and dq.bell(dq.u('b1'), 'client_message') = 1 and dq.bell(dq.u('a1'), 'client_message') = 0, 'the booster gets one bell alert');
select dq.ok((select bool_and(body !~* 'hello|DQ-X4|Secret') from public.notifications where user_id = dq.u('b1') and kind = 'client_message'), 'without the text, the client or the order code');
select dq.new('x5', 'paid'); select dq.as_user(dq.u('c1')); select public.post_order_message('DQ-X5', 'hello'); select dq.as_db();
select dq.ok(dq.bell(dq.u('a1'), 'client_message') = 1 and dq.bell(dq.u('01'), 'client_message') = 1, 'nobody has the job: the admins');

-- ═══ 3. who may take a job ═══
select dq.as_user(dq.u('a4')); select public.booster_rank_set(dq.u('b2'), 'elite'); select public.booster_rank_set(dq.u('b3'), 'legendary');
select dq.as_db(); select dq.new('j1', 'paid'); select dq.new('j2', 'paid'); select dq.new('j3', 'paid'); select dq.new('j4');
select dq.as_user(dq.u('b1'));
select dq.ok(public.job_board()->>'mode' = 'apply' and not (public.apply_for_job(dq.id('j1'))->>'assigned')::boolean, 'Pro applies');
select dq.fails('Pro cannot start a free job', format('select public.start_job(%L)', dq.id('j1')), 'Apply for this job');
select dq.as_user(dq.u('b2'));
select dq.ok(public.job_board()->>'mode' = 'first_come' and (public.apply_for_job(dq.id('j1'))->>'assigned')::boolean, 'Elite takes it at once, also when a Pro applied');
select dq.fails('Elite cannot take an unpaid job', format('select public.apply_for_job(%L)', dq.id('j4')), 'no longer open');
select dq.as_user(dq.u('b3')); select dq.ok((public.apply_for_job(dq.id('j2'))->>'assigned')::boolean, 'Legendary too');
select dq.fails('but not somebody else''s', format('select public.apply_for_job(%L)', dq.id('j1')), 'no longer open');
select dq.as_db();
select dq.ok((dq.o('j1')).assigned_to = dq.u('b2') and (select status from public.order_applications where order_id = dq.id('j1') and booster_id = dq.u('b1')) = 'declined', 'the Pro is told it went to somebody else');
select dq.as_user(dq.u('d1'));
select dq.fails('leader: a free job', format('select public.start_job(%L)', dq.id('j3')), 'Apply for this job');
select dq.fails('leader: somebody else''s job', format('select public.start_job(%L)', dq.id('j1')), 'not waiting');
select dq.as_user(dq.u('a1')); select public.admin_assign(dq.id('j3'), dq.u('d1'), 'the leader does it');
select dq.as_user(dq.u('d1')); select public.start_job(dq.id('j3')); select dq.as_db();
select dq.ok((dq.o('j3')).status = 'in_progress' and (dq.o('j3')).assigned_to = dq.u('d1'), 'leader: their own job starts');
rollback;
select 'One post per order and ranks tests passed' as result;

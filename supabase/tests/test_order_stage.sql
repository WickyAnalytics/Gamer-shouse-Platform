-- Phase 2 (26_order_stage.sql): orders.stage, its quiet refresh, order_events.actor_id, assert_stage and order_view.
-- Local test database only (run.sh / run-pglite.mjs); everything is rolled back at the end.
--   A. every stage from today's columns (fixtures written as the database itself, like the SQL Editor)
--   B. the stage follows every real transition (the real functions, as the real people)
--   C. a refresh is quiet: no order_events, no Discord call, updated_at unchanged; nobody can write the stage
--   D. back-fill: right and safe to run twice
--   E. actor_id, assert_stage
--   F. order_view for 5 people: never more than today, and every listed action really works (unlisted ones fail)
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
-- this test places many orders in one instant; the per-customer limit (36) has its own test
alter table public.orders disable trigger orders_rate_limit;
create schema if not exists os; grant usage on schema os to anon, authenticated, service_role;
create table os.box (k text primary key, v text); grant all on os.box to anon, authenticated, service_role;
create or replace function os.v(k text) returns text language sql stable as $$ select v from os.box where box.k = $1 $$;
create or replace function os.id(k text) returns uuid language sql stable as $$ select v::uuid from os.box where box.k = $1 $$;
create or replace function os.put(k text, v text) returns void language sql as $$ insert into os.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function os.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function os.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function os.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function os.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function os.as_service() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"service_role"}', false); set role service_role; end $$;
create or replace function os.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); end $$;
-- run q as the current role; 'ok' or the error message. Always rolled back (the probe changes nothing).
create or replace function os.try(q text) returns text language plpgsql as $$
begin
  begin
    execute q;
    raise exception 'os_rollback';
  exception when others then
    if sqlerrm = 'os_rollback' then return 'ok'; end if;
    return sqlerrm;
  end;
end $$;
create or replace function os.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := os.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
create or replace function os.stage(k text) returns text language sql stable security definer set search_path = public as $$
  select stage from public.orders where id = os.id(k) $$;
create or replace function os.events(k text) returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.order_events where order_id = os.id(k) $$;
create or replace function os.calls() returns bigint language sql stable security definer set search_path = public, net as $$ select count(*) from net.calls $$;
create or replace function os.touched(k text) returns timestamptz language sql stable security definer set search_path = public as $$
  select updated_at from public.orders where id = os.id(k) $$;
-- stored stage = computed stage = want
create or replace function os.is(k text, want text, what text) returns void language plpgsql security definer set search_path = public as $$
declare s text; c text;
begin
  select o.stage, public.order_stage_of(o) into s, c from public.orders o where o.id = os.id(k);
  if s is distinct from want or c is distinct from want then
    raise exception 'stage of % (%): stored %, computed %, wanted %', k, what, coalesce(s, 'NULL'), coalesce(c, 'NULL'), coalesce(want, 'NULL');
  end if;
end $$;

-- the SQL each action button runs (same functions as the site)
create or replace function os.q(a text, oid uuid, code text) returns text language sql stable as $$
  select case a
    when 'start_job'       then format('select public.start_job(%L)', oid)
    when 'set_hold'        then format('select public.set_job_hold(%L, ''paused'', ''probe reason'')', oid)
    when 'resume'          then format('select public.set_job_hold(%L, ''in_progress'')', oid)
    when 'release_job'     then format('select public.release_job(%L)', oid)
    when 'send_proof'      then format('select public.submit_job_proof(%L, array[%L])', oid, oid || '/work/probe.png')
    when 'check_proof'     then format('select public.review_order_proof(%L, true)', oid)
    when 'uncheck_proof'   then format('select public.review_order_proof(%L, false)', oid)
    when 'send_back_proof' then format('select public.send_back_proof(%L, %L)', oid, 'please fix the screenshot')
    when 'record_payout'   then format('select public.record_payout(%L, array[%L], 10, %L)', oid, oid || '/payout/probe.png', 'PayPal')
    when 'view_proof'      then format('select 1 / (case when jsonb_typeof(public.order_closeout_get(%L)->''closeout'') = ''object'' then 1 else 0 end)', oid)
    when 'mark_paid'       then format('select public.admin_mark_paid(%L, %L)', oid, 'bank transfer seen')
    when 'assign'          then format('select public.admin_assign(%L, %L, %L)', oid, os.u('b01'), 'probe')
    when 'cancel'          then format('select public.admin_cancel(%L, %L)', oid, 'client asked')
    when 'reopen'          then format('select public.admin_reopen(%L, %L)', oid, 'client asked')
    when 'archive'         then format('select public.admin_archive(%L)', oid)
    when 'unarchive'       then format('select public.admin_unarchive(%L)', oid)
    when 'take'            then format('select public.route_order(%L, ''take'')', oid)
    when 'pass'            then format('select public.route_order(%L, ''pass'', %L)', oid, os.v('team2'))
    when 'accept'          then format('select public.route_order(%L, ''accept'')', oid)
    when 'decline'         then format('select public.route_order(%L, ''decline'')', oid)
    when 'confirm_for_buyer' then format('select public.admin_confirm_for_buyer(%L, %L)', oid, 'buyer said it on Discord')
    when 'pay'             then format('select public.payment_start(%L, ''paypal'')', code)
    when 'confirm'         then format('select public.confirm_order(%L)', code)
    when 'review'          then format('select public.submit_review(%L, 5, %L)', code, 'Great work, thanks')
    when 'open_dispute'    then format('select public.open_dispute(%L, ''other'', %L)', code, 'Something is not right with this order')
    when 'chat'            then format('select public.post_order_message(%L, %L)', code, 'hello there')
  end $$;
-- Every listed action must work. Every unlisted one must fail, except where the button was narrower than its function
-- (the function would accept a call that does nothing useful, so there was never a button): take/pass on finished or
-- already-taken orders, accept/decline for routers, release_job for leaders, confirm on an already confirmed order.
create or replace function os.check(lbl text, k text, who text) returns text[] language plpgsql as $$
declare v jsonb; acts text[]; a text; r text; code text := os.v('code_' || k); oid uuid := os.id(k);
        vocab text[] := case who when 'buyer' then array['pay', 'confirm', 'review', 'open_dispute', 'chat']
          else array['start_job', 'set_hold', 'resume', 'release_job', 'send_proof', 'check_proof', 'uncheck_proof', 'send_back_proof', 'record_payout',
                     'view_proof', 'mark_paid', 'assign', 'cancel', 'reopen', 'archive', 'unarchive', 'take', 'pass', 'accept', 'decline', 'confirm_for_buyer'] end;
begin
  -- two statements: Postgres checks the right to call every function in an expression, even a branch not taken
  if who = 'buyer' then v := public.order_view_code(code); else v := public.order_view(oid);
    -- 47: a booster gets the job from my_jobs
    if v is null then select j into v from jsonb_array_elements(public.my_jobs()) j where j->>'id' = oid::text; end if; end if;
  if v is null then raise exception '[%] % sees no order', lbl, k; end if;
  acts := array(select jsonb_array_elements_text(v->'actions'));
  foreach a in array vocab loop
    r := os.try(os.q(a, oid, code));
    if a = any(acts) and r <> 'ok' then raise exception '[%] % lists "%" but it fails: %', lbl, k, a, r; end if;
    -- 51: Start on a job that runs already is accepted and changes nothing (a page that was open before the update)
    if a = 'start_job' and v->>'stage' in ('in_progress', 'proof_review', 'changes_requested') then continue; end if;
    if not (a = any(acts)) and r = 'ok' and a not in ('take', 'pass', 'accept', 'decline', 'release_job', 'confirm') then
      raise exception '[%] % does not list "%" but it works', lbl, k, a; end if;
  end loop;
  return acts;
end $$;
create or replace function os.eq(got text[], want text[], what text) returns void language plpgsql as $$
begin if got is distinct from want then raise exception 'check failed: % (got %, wanted %)', what, got, want; end if; end $$;
grant execute on all functions in schema os to anon, authenticated, service_role;

-- ── people ── 0a owner (seeded). b01 booster, b02 second booster, c01 client, c02 other client,
-- a01 admin with Orders only, a02 admin with Payments + Payouts, l01 team admin (leader) of the host team
insert into auth.users(id, email, email_confirmed_at) values
  (os.u('b01'), 'stb1@x.test', now()), (os.u('b02'), 'stb2@x.test', now()), (os.u('c01'), 'stc1@x.test', now()),
  (os.u('c02'), 'stc2@x.test', now()), (os.u('a01'), 'sta1@x.test', now()), (os.u('a02'), 'sta2@x.test', now()), (os.u('101'), 'stl1@x.test', now());
select os.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values
  (os.id('host'), os.u('b01'), 'booster', 'Stage Booster'), (os.id('host'), os.u('b02'), 'booster', 'Other Booster'),
  (os.id('host'), os.u('101'), 'admin', 'Stage Lead');
insert into public.platform_roles(user_id, role, perms, preset) values (os.u('a01'), 'admin', array['orders'], null), (os.u('a02'), 'admin', array['payments', 'payouts'], null);
insert into public.teams(name, slug) values ('Second Team', 'second-team-stage');
select os.put('team2', (select id::text from public.teams where slug = 'second-team-stage'));
-- Discord on: a refresh must not post (the order triggers would call net.http_post through discord_post)
insert into public.team_secrets(team_id, discord_webhook) values (os.id('host'), 'https://discord.test/hook')
  on conflict (team_id) do update set discord_webhook = excluded.discord_webhook;
update public.trust_settings set review_hold = false, review_days = 90, dispute_days = 14;
update public.payment_settings set site_url = 'https://shop.test', paypal_on = true, paypal_mode = 'live', crypto_on = false;   -- 55: test mode is for admins only

-- orders: n = 1..20 placed by c01 (signed in), g1 by a guest
create or replace function os.new_order(k text, who uuid) returns void language plpgsql as $$
declare c text;
begin
  if who is null then perform os.as_anon(); else perform os.as_user(who); end if;
  c := public.create_order('gamers-house', null, 'Stage Client', 'sc#1', 'stc1@x.test', '[]'::jsonb, 'order ' || k, 'upfront');
  perform os.as_db();
  perform os.put('code_' || k, c);
  perform os.put(k, (select id::text from public.orders where code = c));
  -- older than a minute, so the next ones pass create_order's 30-a-minute limit (only the owner can do this, behind the triggers)
  execute 'set session_replication_role = replica';
  update public.orders set created_at = now() - interval '1 hour', total = 20, subtotal = 20 where code = c;   -- and a price (create_order made a $0 quote)
  execute 'set session_replication_role = origin';
  insert into storage.objects(bucket_id, name) values ('order-proofs', os.v(k) || '/work/probe.png'), ('order-proofs', os.v(k) || '/payout/probe.png'),
    ('order-proofs', os.v(k) || '/work/one.png'), ('order-proofs', os.v(k) || '/work/two.png'), ('order-proofs', os.v(k) || '/payout/one.png');
end $$;
select os.new_order('o' || n, os.u('c01')) from generate_series(1, 20) n;
select os.new_order('g1', null);
select os.as_db();

-- ═══ A. every stage from today's columns ════════════════════════════════════════════════════════════════════════
select os.is('o1', 'awaiting_payment', 'new upfront order');
update public.orders set payment_status = 'paid' where id = os.id('o2');
select os.is('o2', 'open', 'paid, nobody on it');
update public.orders set payment_status = 'paid', assigned_to = os.u('b01'), assigned_name = 'Stage Booster' where id = os.id('o3');
select os.is('o3', 'assigned', 'paid and assigned');
update public.orders set assigned_to = os.u('b01'), assigned_name = 'Stage Booster' where id = os.id('o4');
select os.is('o4', 'awaiting_payment', 'assigned but not paid: payment comes first');
update public.orders set payment_status = 'paid', status = 'in_progress', assigned_to = os.u('b01'), assigned_name = 'Stage Booster' where id in (os.id('o5'), os.id('o6'), os.id('o7'), os.id('o8'), os.id('o9'), os.id('o10'), os.id('o11'));
select os.is('o5', 'in_progress', 'running');
insert into public.order_closeout(order_id, payee_user, payee_name, work_state) values (os.id('o6'), os.u('b01'), 'Stage Booster', 'submitted');
select os.is('o6', 'proof_review', 'proof sent');
insert into public.order_closeout(order_id, payee_user, payee_name, work_state) values (os.id('o7'), os.u('b01'), 'Stage Booster', 'sent_back');
select os.is('o7', 'changes_requested', 'proof sent back');
insert into public.order_closeout(order_id, payee_user, payee_name, work_state, checked) values
  (os.id('o8'), os.u('b01'), 'Stage Booster', 'checked', true), (os.id('o9'), os.u('b01'), 'Stage Booster', 'checked', true),
  (os.id('o10'), os.u('b01'), 'Stage Booster', 'checked', true);
select os.is('o8', 'proof_review', 'checked but the order is not completed yet (a moment inside review_order_proof)');
update public.orders set status = 'completed' where id in (os.id('o8'), os.id('o9'), os.id('o10'));
select os.is('o8', 'awaiting_customer', 'admin checked, client not confirmed');
select set_config('app.confirm', '1', false);   -- orders_guard keeps client_confirmed_at unless this flag is on (as confirm_order does)
update public.orders set client_confirmed_at = now() where id = os.id('o9');
select set_config('app.confirm', '', false);
select os.is('o9', 'completed', 'client confirmed');
update public.order_closeout set payout_sent = true where order_id in (os.id('o9'), os.id('o10'));
select os.is('o9', 'paid_out', 'booster paid after the client confirmed');
select os.is('o10', 'paid_out', 'booster paid before the client confirmed (allowed today)');
-- an older completed order without any closeout row
update public.orders set payment_status = 'paid', status = 'completed' where id = os.id('o12');
select os.is('o12', 'awaiting_customer', 'old completed order, no closeout');
-- reopened after the payout: the work is running again
update public.orders set status = 'in_progress' where id = os.id('o10');
select os.is('o10', 'proof_review', 'reopened after payout (finish guard put the proof back to submitted)');
-- disputes beat everything but cancelled / refunded
insert into public.disputes(order_id, client_id, reason, details) values (os.id('o9'), os.u('c01'), 'other', 'paid out but disputed');
select os.is('o9', 'disputed', 'open dispute beats paid_out');
update public.disputes set status = 'resolved', resolution = 'reject' where order_id = os.id('o9');
select os.is('o9', 'paid_out', 'dispute closed: back to paid_out');
update public.orders set status = 'cancelled' where id = os.id('o13');
select os.is('o13', 'cancelled', 'cancelled');
insert into public.disputes(order_id, client_id, reason, details) values (os.id('o11'), os.u('c01'), 'other', 'running and disputed');
select os.is('o11', 'disputed', 'running order with an open dispute');
update public.orders set status = 'cancelled' where id = os.id('o11');
select os.is('o11', 'cancelled', 'cancelled beats an open dispute');
update public.orders set payment_status = 'paid' where id = os.id('o14');
update public.orders set status = 'cancelled', payment_status = 'refunded' where id = os.id('o14');
select os.is('o14', 'refunded', 'refunded beats cancelled');
-- an older "pay after" order can start unpaid: never awaiting_payment
insert into public.orders(code, team_id, customer_name, items, total, payment_plan, imported)
  values ('GH-STAGEAFT', os.id('host'), 'Old Client', '[]', 25, 'after', true);
select os.put('aft', (select id::text from public.orders where code = 'GH-STAGEAFT'));
select os.is('aft', 'open', 'pay-after order, unpaid, nobody on it');
-- marketplace orders keep NULL
insert into public.orders(code, team_id, customer_name, items, total, kind, payment_plan)
  values ('MK-STAGE001', os.id('host'), 'Market Buyer', '[{"title":"Kinah","qty":1,"price":5}]', 5, 'market', 'upfront');
select os.put('mk', (select id::text from public.orders where code = 'MK-STAGE001'));
select os.is('mk', null, 'market order');
update public.orders set payment_status = 'paid' where id = os.id('mk');
select os.is('mk', null, 'market order stays NULL when paid');
select os.ok((select count(*) from public.orders where kind <> 'market' and stage is null) = 0, 'every boost order has a stage');
select os.expect('the check refuses an unknown stage', $q$update public.orders set stage = 'paid' where false$q$, 'ok');

-- ═══ B. the stage follows the real transitions ══════════════════════════════════════════════════════════════════
-- o15: pay online → assign → start → proof → send back → proof → check → payout → confirm
insert into public.payments(id, order_id, client_id, provider, mode, amount) select os.u('f15'), id, client_id, 'paypal', 'live', 20 from public.orders where id = os.id('o15');
select os.as_service();
select public.payment_record('paypal', os.u('f15'), null, 'paid', 'TX-15', 20, 'USD', '{}');
select os.as_db();
select os.is('o15', 'open', 'paid online (payment_record)');
select os.as_user(os.u('a01')); select public.admin_assign(os.id('o15'), os.u('b01'), 'first'); select os.as_db();
select os.is('o15', 'in_progress', 'admin_assign starts the job');   -- 51, changed on purpose
update public.orders set status = 'pending' where id = os.id('o15'); select os.is('o15', 'assigned', 'waiting, as before 51');
select os.as_user(os.u('b01')); select public.start_job(os.id('o15')); select os.as_db();
select os.is('o15', 'in_progress', 'start_job');
select os.put('t15', os.touched('o15')::text);
select os.put('e15', os.events('o15')::text);
select os.put('n15', os.calls()::text);
select os.as_user(os.u('b01')); select public.submit_job_proof(os.id('o15'), array[os.v('o15') || '/work/one.png'], 'done'); select os.as_db();
select os.is('o15', 'proof_review', 'submit_job_proof (a plain booster: the guards did not block the refresh)');
select os.ok(os.touched('o15')::text = os.v('t15'), 'the refresh did not change updated_at');
select os.ok(os.events('o15') = os.v('e15')::bigint + 1, 'only submit_job_proof''s own event was written (no event for the stage)');
select os.ok(os.calls() = os.v('n15')::bigint, 'the proof makes no new Discord post (50, changed on purpose)');
select os.as_user(os.u('a01')); select public.send_back_proof(os.id('o15'), 'screenshot cut off'); select os.as_db();
select os.is('o15', 'changes_requested', 'send_back_proof');
select os.as_user(os.u('b01')); select public.submit_job_proof(os.id('o15'), array[os.v('o15') || '/work/two.png']); select os.as_db();
select os.is('o15', 'proof_review', 'new proof');
select os.as_user(os.u('a01')); select public.review_order_proof(os.id('o15'), true, 'fine'); select os.as_db();
select os.is('o15', 'awaiting_customer', 'review_order_proof (Checked)');
-- 29 (payout gate, D9): the client confirms first, then the booster is paid
select os.as_user(os.u('c01')); select public.confirm_order(os.v('code_o15')); select os.as_db();
select os.is('o15', 'completed', 'confirm_order');
select os.as_user(os.u('a02')); select public.record_payout(os.id('o15'), array[os.v('o15') || '/payout/one.png'], 20, 'PayPal'); select os.as_db();
select os.is('o15', 'paid_out', 'record_payout after the confirmation');
-- o16: mark paid → booster starts → proof → check → client confirms → dispute → redo (reopen with a nested closeout reset)
select os.as_user(os.u('a02')); select public.admin_mark_paid(os.id('o16'), 'bank transfer seen'); select os.as_db();
select os.is('o16', 'open', 'admin_mark_paid');
-- (27_job_board.sql: in 'apply' mode an admin picks the booster before they start)
select os.as_user(os.u('a01')); select public.admin_assign(os.id('o16'), os.u('b01'), 'picked'); select os.as_db();
select os.as_user(os.u('b01')); select public.start_job(os.id('o16'));
select public.submit_job_proof(os.id('o16'), array[os.v('o16') || '/work/one.png']); select os.as_db();
select os.as_user(os.u('a01')); select public.review_order_proof(os.id('o16'), true); select os.as_db();
select os.as_user(os.u('c01')); select public.confirm_order(os.v('code_o16')); select os.as_db();
select os.is('o16', 'completed', 'confirm_order');
select os.put('t16', os.touched('o16')::text);
select os.as_user(os.u('c01')); select public.open_dispute(os.v('code_o16'), 'not_finished', 'Two bosses were not done, please check'); select os.as_db();
select os.is('o16', 'disputed', 'open_dispute (a buyer: orders_guard did not block the refresh)');
select os.ok(os.touched('o16')::text = os.v('t16'), 'opening a dispute did not change the order''s updated_at');
select os.put('d_o16', (select id::text from public.disputes where order_id = os.id('o16') and status = 'open'));
select os.as_user(os.u('a01')); select public.resolve_dispute(os.id('d_o16'), 'redo', null, 'again'); select os.as_db();
select os.is('o16', 'proof_review', 'resolve_dispute redo: reopened, Checked removed inside the same order update');
-- o17: release / unassign / cancel / reopen / archive
update public.orders set payment_status = 'paid' where id = os.id('o17');
-- (27: release_job gives a job back at once only before it starts; after the start it is a request, see test_job_board.sql)
select os.as_user(os.u('a01')); select public.admin_assign(os.id('o17'), os.u('b01'), 'picked'); select os.as_db();
update public.orders set status = 'pending' where id = os.id('o17');   -- 51: an order that waited with a booster before the update
select os.as_user(os.u('b01')); select public.release_job(os.id('o17')); select os.as_db();
select os.is('o17', 'open', 'release_job');
select os.as_user(os.u('a01')); select public.admin_assign(os.id('o17'), os.u('b02')); select public.admin_assign(os.id('o17'), null); select os.as_db();
select os.is('o17', 'open', 'unassigned');
select os.as_user(os.u('a01')); select public.admin_cancel(os.id('o17'), 'client asked'); select os.as_db();
select os.is('o17', 'cancelled', 'admin_cancel');
select os.as_user(os.u('a01')); select public.admin_reopen(os.id('o17'), 'client came back'); select os.as_db();
select os.is('o17', 'open', 'admin_reopen');
-- o18: refund from the payment provider; o19: full refund from a dispute
insert into public.payments(id, order_id, client_id, provider, mode, amount) select os.u('f18'), id, client_id, 'paypal', 'live', 20 from public.orders where id = os.id('o18');
select os.as_service();
select public.payment_record('paypal', os.u('f18'), null, 'paid', 'TX-18', 20, 'USD', '{}');
select public.payment_record('paypal', os.u('f18'), null, 'refunded', 'TX-18', 20, 'USD', '{}');
select os.as_db();
select os.is('o18', 'refunded', 'refunded by the payment provider');
update public.orders set payment_status = 'paid' where id = os.id('o19');
select os.as_user(os.u('c01')); select public.open_dispute(os.v('code_o19'), 'not_started', 'Nobody started my order yet, refund please'); select os.as_db();
select os.is('o19', 'disputed', 'dispute on a paid order');
select os.put('d_o19', (select id::text from public.disputes where order_id = os.id('o19') and status = 'open'));
select os.as_user(os.u('a02')); select public.resolve_dispute(os.id('d_o19'), 'full_refund'); select os.as_db();
select os.is('o19', 'open', 'resolve_dispute full refund: still paid until the money is sent (39)');
select os.as_user(os.u('a02')); select public.refund_complete((select id from public.refunds where order_id = os.id('o19') and status = 'pending'), 'sent'); select os.as_db();
select os.is('o19', 'refunded', 'refund recorded');
-- marketplace flow untouched: test_seller_market.sql still passes; here, the buyer's own steps keep NULL
select os.is('mk', null, 'market order after everything');

-- ═══ C. nobody writes the stage ══════════════════════════════════════════════════════════════════════════════════
select os.as_user(os.u('a01'));
select os.expect('an Orders admin cannot write stage', format($q$update public.orders set stage = 'paid_out' where id = %L$q$, os.id('o2')), 'set by the database');
select os.as_user(os.u('b01'));
select os.expect('a booster cannot write stage on their job', format($q$update public.orders set stage = 'paid_out' where id = %L$q$, os.id('o3')), 'ok');   -- 47: the row is not readable for them, 0 rows
select os.as_db();
select os.ok((select stage <> 'paid_out' from public.orders where id = os.id('o3')), 'and it is unchanged');
select os.as_user(os.u('101'));
select os.expect('a team leader cannot write stage', format($q$update public.orders set stage = 'completed' where id = %L$q$, os.id('o2')), 'ok');   -- 48: the row is not readable for them, 0 rows
select os.as_db();
select os.ok((select stage <> 'completed' from public.orders where id = os.id('o2')), 'and it is unchanged');
select os.as_user(os.u('c01'));
select os.expect('a client cannot write stage', format($q$update public.orders set stage = 'completed' where id = %L$q$, os.id('o2')), 'ok');   -- no update right at all: 0 rows
select os.as_anon();
select os.expect('a visitor cannot call the refresh', format($q$select public.order_stage_sync(%L)$q$, os.id('o2')), 'permission denied');
select os.expect('a visitor cannot compute stages', format($q$select public.order_stage_of(o) from public.orders o$q$), 'permission denied');
select os.as_user(os.u('a01'));
select os.expect('staff cannot call the refresh', format($q$select public.order_stage_sync(null)$q$), 'permission denied');
select os.expect('staff cannot call assert_stage', format($q$select public.assert_stage(%L, '{open}')$q$, os.id('o2')), 'permission denied');
select os.as_db();
select os.is('o2', 'open', 'still open after the refused writes');
select os.expect('even the SQL Editor cannot write it by hand', format($q$update public.orders set stage = 'completed' where id = %L$q$, os.id('o2')), 'set by the database');
select os.expect('a new order gets its stage whatever is sent', $q$insert into public.orders(code, team_id, customer_name, total, imported, stage) select 'GH-STAGEINS', id, 'X', 5, true, 'paid_out' from public.teams where is_host$q$, 'ok');

-- ═══ D. back-fill ═══════════════════════════════════════════════════════════════════════════════════════════════
-- make some stages wrong behind the triggers' back (only possible as the database owner), then run the back-fill
select os.put('before_events', (select count(*) from public.order_events)::text);
select os.put('before_calls', os.calls()::text);
select os.put('before_audit', (select count(*) from public.audit_log)::text);
create temp table stage_touch as select id, updated_at from public.orders;
set session_replication_role = replica;
update public.orders set stage = 'open' where id in (os.id('o5'), os.id('o9'), os.id('o15'), os.id('o1'));
set session_replication_role = origin;
select os.ok(public.order_stage_sync(null) = 4, 'the back-fill fixes exactly the 4 wrong rows');
select os.ok(public.order_stage_sync(null) = 0, 'running it again changes nothing');
select os.is('o5', 'in_progress', 'back-filled'); select os.is('o9', 'paid_out', 'back-filled');
select os.is('o15', 'paid_out', 'back-filled'); select os.is('o1', 'awaiting_payment', 'back-filled');
select os.ok((select count(*) from public.order_events)::text = os.v('before_events'), 'the back-fill wrote no order events');
select os.ok(os.calls()::text = os.v('before_calls'), 'the back-fill posted nothing to Discord');
select os.ok((select count(*) from public.audit_log)::text = os.v('before_audit'), 'the back-fill wrote no audit rows');
select os.ok(not exists (select 1 from public.orders o join stage_touch t using (id) where o.updated_at is distinct from t.updated_at), 'the back-fill kept every updated_at');
select os.ok((select count(*) from public.orders o where o.stage is distinct from public.order_stage_of(o)) = 0, 'every stored stage matches');

-- ═══ E. actor_id and assert_stage ════════════════════════════════════════════════════════════════════════════════
select os.ok((select actor_id from public.order_events where order_id = os.id('o16') and kind = 'payment' and detail like 'Marked paid%') = os.u('a02'), 'admin_mark_paid event: actor_id');
select os.ok((select actor_id from public.order_events where order_id = os.id('o15') and kind = 'status' and detail like '%In Progress' order by id desc limit 1) = os.u('b01'), 'start_job (order trigger) event: actor_id');
select os.ok((select actor_id from public.order_events where order_id = os.id('o15') and kind = 'assign' limit 1) = os.u('a01'), 'admin_assign event: actor_id');
select os.ok((select actor_id from public.order_events where order_id = os.id('o16') and kind = 'dispute' and actor_name = 'Customer') = os.u('c01'), 'open_dispute event: the buyer');
select os.ok((select bool_and(actor_id is null) from public.order_events where order_id = os.id('g1')), 'a guest''s order events have no actor');
select os.ok((select actor_id from public.order_events where order_id = os.id('o15') and kind = 'payment' and actor_name = 'Payments') is null, 'the payment provider has no actor');
select os.ok(public.assert_stage(os.id('o2'), array['open', 'assigned']) = 'open', 'assert_stage passes');
select os.expect('assert_stage explains', format($q$select public.assert_stage(%L, array['in_progress', 'proof_review'])$q$, os.id('o2')), 'is "open \(no booster yet\)" right now.*in progress or proof waiting for a check');
select os.expect('assert_stage on a market order', format($q$select public.assert_stage(%L, array['open'])$q$, os.id('mk')), 'Marketplace');

-- ═══ F. order_view for 5 people ═════════════════════════════════════════════════════════════════════════════════
-- fresh orders in the states that matter for buttons
select os.new_order('p' || n, os.u('c01')) from generate_series(1, 8) n;
select os.as_db();
update public.orders set payment_status = 'paid' where id in (os.id('p2'), os.id('p3'), os.id('p4'), os.id('p5'), os.id('p6'), os.id('p7'));
update public.orders set assigned_to = os.u('b01'), assigned_name = 'Stage Booster' where id = os.id('p3');
update public.orders set assigned_to = os.u('b02'), assigned_name = 'Other Booster' where id = os.id('p8');
update public.orders set status = 'in_progress', assigned_to = os.u('b01'), assigned_name = 'Stage Booster' where id in (os.id('p4'), os.id('p5'), os.id('p6'), os.id('p7'));
insert into public.order_closeout(order_id, payee_user, payee_name, work_state) values (os.id('p5'), os.u('b01'), 'Stage Booster', 'submitted');
insert into public.order_closeout(order_id, payee_user, payee_name, work_state, checked) values (os.id('p6'), os.u('b01'), 'Stage Booster', 'checked', true), (os.id('p7'), os.u('b01'), 'Stage Booster', 'checked', true);
update public.orders set status = 'completed' where id in (os.id('p6'), os.id('p7'));
update public.order_closeout set payout_sent = true where order_id = os.id('p7');
update public.orders set archived = true where id = os.id('p7');

-- who sees which order through order_view = who reads it through the table policies today
create or replace function os.same_visibility(lbl text) returns void language plpgsql as $$
declare k text;
begin
  foreach k in array array['o1','o2','o3','o5','o6','o9','o13','o16','p1','p2','p3','p4','p5','p6','p7','p8','g1','mk','aft'] loop
    if (public.order_view(os.id(k)) is not null) is distinct from exists (select 1 from public.orders where id = os.id(k)) then
      raise exception '[%] order_view and the table policies disagree on %: view %, table %', lbl, k, public.order_view(os.id(k)) is not null, exists (select 1 from public.orders where id = os.id(k)); end if;
    -- never more than the row they can read today
    if public.order_view(os.id(k)) is not null and
       (public.order_view(os.id(k)) - 'actions') <> (select to_jsonb(o) from public.orders o where o.id = os.id(k)) then
      raise exception '[%] order_view shows more than the row for %', lbl, k; end if;
  end loop;
end $$;
grant execute on function os.same_visibility(text) to authenticated;

-- 1. a guest buyer with the code (and a visitor without it learns nothing new)
select os.as_anon();
select os.ok((public.order_view_code(os.v('code_g1')) - 'stage' - 'actions' - 'timeline' - 'confirm_due') = public.track_order(os.v('code_g1')), 'guest: the same fields as track_order');
select os.ok(public.order_view_code(os.v('code_g1'))->>'stage' = 'awaiting_payment', 'guest: sees the stage of their order');
select os.eq(os.check('guest', 'g1', 'buyer'), array['pay', 'open_dispute', 'chat'], 'guest: pay, report a problem, chat');
select os.ok(public.order_view_code(os.v('code_p1'))->>'stage' = 'awaiting_payment' and (public.order_view_code(os.v('code_p1'))->>'limited')::boolean and public.order_view_code(os.v('code_p1'))->'actions' = '[]', 'a visitor with a signed-in client''s code: the small view (47: game, stage, dates), no buttons');
select os.ok((public.order_view_code(os.v('code_p1')) - 'actions' - 'timeline' - 'confirm_due') = public.track_order(os.v('code_p1')), 'and no more than track_order');
select os.ok(public.order_view_code('GH-NOPE0000') is null, 'unknown code: nothing');
select os.expect('visitors cannot use the staff view', format($q$select public.order_view(%L)$q$, os.id('p1')), 'permission denied');
-- 2. the signed-in client
select os.as_user(os.u('c01'));
select os.ok((public.order_view_code(os.v('code_p1')) - 'stage' - 'actions' - 'timeline' - 'confirm_due') = public.track_order(os.v('code_p1')), 'client: the same fields as track_order');
select os.eq(os.check('client p1', 'p1', 'buyer'), array['pay', 'open_dispute', 'chat'], 'client, unpaid: pay, report a problem, chat');
select os.eq(os.check('client p2', 'p2', 'buyer'), array['open_dispute', 'chat'], 'client, paid: no pay button');
select os.eq(os.check('client p6', 'p6', 'buyer'), array['confirm', 'review', 'open_dispute', 'chat'], 'client, done: confirm, review, report, chat');
select os.eq(os.check('client o16', 'o16', 'buyer'), array['open_dispute', 'chat'], 'client, redo running: report, chat');
select os.eq(os.check('client o13', 'o13', 'buyer'), array['chat'], 'client, cancelled: chat only');
select os.ok(public.order_view_code(os.v('code_p6'))->>'stage' = 'awaiting_customer', 'client: the stage');
select os.ok(public.order_view(os.id('p1')) is null, 'client: the staff view shows nothing');
select os.as_user(os.u('c02'));
select os.ok(public.order_view_code(os.v('code_p6'))->'actions' = '[]' and (public.order_view_code(os.v('code_p6'))->>'limited')::boolean, 'another account with the code: nothing to do, the small view');
-- 3. a plain booster
select os.as_user(os.u('b01'));
select os.same_visibility('booster');
select os.ok(public.order_view(os.id('p1')) is null, 'booster: an unpaid order is not on their list');
select os.ok(public.order_view(os.id('p8')) is null, 'booster: someone else''s job is not on their list');
select os.ok(public.order_view(os.id('mk')) is null, 'booster: market orders are hidden');
-- (27, SEC-5: an open job is on the job board, not readable as an order; after the start "Release" is a request to an admin)
select os.ok(public.order_view(os.id('p2')) is null, 'booster: an open job is not on their order list (job board only)');
select os.eq(os.check('booster p3', 'p3', 'staff'), array['start_job', 'release_job'], 'booster, assigned to them: Start, Release');
select os.eq(os.check('booster p4', 'p4', 'staff'), array['request_release', 'set_hold', 'send_proof'], 'booster, running: ask to release, Send proof');
select os.eq(os.check('booster p5', 'p5', 'staff'), array['request_release', 'send_proof', 'view_proof'], 'booster, proof sent: ask to release, more proof, see it');
select os.eq(os.check('booster p6', 'p6', 'staff'), array['view_proof'], 'booster, checked: only see the proof');
-- 4. an admin with Orders only
select os.as_user(os.u('a01'));
select os.same_visibility('orders admin');
select os.eq(os.check('orders p1', 'p1', 'staff'), array['assign', 'cancel'], 'orders admin, unpaid: no Mark paid (needs Payments), no Start (not on the team), no Take/Pass (needs Routing)');
select os.eq(os.check('orders p5', 'p5', 'staff'), array['send_proof', 'check_proof', 'send_back_proof', 'view_proof', 'assign', 'cancel'], 'orders admin, proof waiting: check / send back');
select os.eq(os.check('orders p6', 'p6', 'staff'), array['uncheck_proof', 'view_proof', 'reopen', 'archive', 'confirm_for_buyer'], 'orders admin, checked: no payout (needs Payouts)');
select os.eq(os.check('orders p7', 'p7', 'staff'), array['view_proof', 'reopen', 'unarchive'], 'orders admin, archived and paid out');
select os.eq(os.check('orders o13', 'o13', 'staff'), array['reopen', 'archive'], 'orders admin, cancelled');
select os.eq(os.check('orders mk', 'mk', 'staff'), '{}', 'orders admin, market order: the order buttons refuse it');
-- 5. an admin with Payments + Payouts
select os.as_user(os.u('a02'));
select os.same_visibility('payments admin');
select os.eq(os.check('pay p1', 'p1', 'staff'), array['mark_paid'], 'payments admin, unpaid: Mark paid');
select os.eq(os.check('pay p6', 'p6', 'staff'), array['view_proof'], 'payouts admin, checked but the client has not confirmed: no Pay booster yet (29)');
select os.eq(os.check('pay p2', 'p2', 'staff'), '{}', 'payments admin, paid and open: nothing');
-- (also) a team leader of the host team
select os.as_user(os.u('101'));
select os.same_visibility('leader');
-- 48 (changed on purpose): a leader has the team list, which offers only the buttons that move an order between teams
select os.ok(public.order_view(os.id('p2')) is null, 'team leader: no order row');
select os.eq(array(select jsonb_array_elements_text(x->'actions') from jsonb_array_elements(public.team_orders()) x where x->>'id' = os.id('p2')::text), array['take', 'pass'], 'team leader: routing only');
select os.as_db();

rollback;
select 'Order stage tests passed' as result;

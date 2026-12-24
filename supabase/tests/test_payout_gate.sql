-- The protection period is 4 days since 40.
-- Phase 4 (29_confirm_and_payout_gate.sql): buyer confirmation, protection period, payout gate (decision D9).
-- Local test database only (run.sh / run-pglite.mjs); everything is rolled back at the end.
--   A. people, orders that are done and checked
--   B. the gate: no payout while the client hasn't confirmed; the client confirms → payout works
--   C. the protection period: before it ends nothing happens; "moved clock" (dates set back) → order_tick confirms it,
--      as System, with its own history line; record_payout confirms a due order by itself
--   D. orders that were waiting when 29 first ran: the period counts from 29's first run, not from the check
--   E. an open dispute: no auto-confirm, no payout (also after the client confirmed); the dispute closes → it confirms
--   F. refunded, cancelled and marketplace orders are never auto-confirmed
--   G. the buttons and the dashboard: record_payout only when the gate is open; order_views says why it waits
--   H. the track page: timeline steps and the confirmation date, only for the client; booster first name only
--   I. settings: protection days (Settings permission, 1–30) move the date; anyone may call order_tick (it only
--      applies what is due) — also a plain booster and a visitor, whom the order guards would otherwise stop
-- "Moving the clock": now() is fixed inside a test transaction, so the test sets completed_at and job_settings.gate_start
-- back in time instead (the same thing for the rule: due = greatest(completed_at, gate_start) + protection_days).
\set ON_ERROR_STOP 1
begin;
create schema if not exists pg4; grant usage on schema pg4 to anon, authenticated, service_role;
create table pg4.box (k text primary key, v text); grant all on pg4.box to anon, authenticated, service_role;
create or replace function pg4.v(k text) returns text language sql stable as $$ select v from pg4.box where box.k = $1 $$;
create or replace function pg4.id(k text) returns uuid language sql stable as $$ select v::uuid from pg4.box where box.k = $1 $$;
create or replace function pg4.put(k text, v text) returns void language sql as $$ insert into pg4.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function pg4.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function pg4.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function pg4.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function pg4.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function pg4.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function pg4.try(q text) returns text language plpgsql as $$
begin
  begin execute q; raise exception 'pg4_rollback';
  exception when others then if sqlerrm = 'pg4_rollback' then return 'ok'; end if; return sqlerrm; end;
end $$;
create or replace function pg4.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := pg4.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
create or replace function pg4.is(k text, want text, what text) returns void language plpgsql security definer set search_path = public as $$
declare s text; c text;
begin
  select o.stage, public.order_stage_of(o) into s, c from public.orders o where o.id = pg4.id(k);
  if s is distinct from want or c is distinct from want then
    raise exception 'stage of % (%): stored %, computed %, wanted %', k, what, coalesce(s, 'NULL'), coalesce(c, 'NULL'), coalesce(want, 'NULL'); end if;
end $$;
create or replace function pg4.o(k text) returns public.orders language sql stable security definer set search_path = public as $$
  select * from public.orders where id = pg4.id(k) $$;
create or replace function pg4.confirmed(k text) returns boolean language sql stable security definer set search_path = public as $$
  select client_confirmed_at is not null from public.orders where id = pg4.id(k) $$;
create or replace function pg4.acts(k text) returns text[] language sql stable as $$
  select array(select jsonb_array_elements_text(public.order_view(pg4.id(k))->'actions')) $$;
-- set the order's completion back in time (the "moved clock")
create or replace function pg4.age(k text, d int) returns void language sql security definer set search_path = public as $$
  update public.orders set completed_at = completed_at - make_interval(days => d) where id = pg4.id(k) $$;
create or replace function pg4.pay(k text) returns text language sql as $$
  select format('select public.record_payout(%L, array[%L], 20, %L)', pg4.v(k), pg4.v(k) || '/payout/sent.png', 'PayPal') $$;
grant execute on all functions in schema pg4 to anon, authenticated, service_role;

-- ═══ A. people and orders ════════════════════════════════════════════════════════════════════════════════════════
-- b01 booster · a91 admin with Payments + Payouts (Payouts alone can't read orders, as in test_order_stage) · s01 admin with Settings · c01 client of every order
insert into auth.users(id, email, email_confirmed_at) values
  (pg4.u('b01'), 'g4b1@x.test', now()), (pg4.u('a91'), 'g4p1@x.test', now()), (pg4.u('501'), 'g4s1@x.test', now()),
  (pg4.u('c01'), 'g4c1@x.test', now());
select pg4.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values (pg4.id('host'), pg4.u('b01'), 'booster', 'Gate Booster Smith');
insert into public.platform_roles(user_id, role, perms, preset) values
  (pg4.u('a91'), 'admin', array['payments', 'payouts'], null), (pg4.u('501'), 'admin', array['settings'], null);
update public.trust_settings set dispute_days = 14;
select pg4.ok((select protection_days from public.job_settings) = 4, 'default protection period is 4 days (40)');
select pg4.ok((select gate_start is not null and gate_start <= now() from public.job_settings), '29 recorded when it first ran');
-- the gate started a month ago, so only completed_at counts (section D moves it to test the orders that were waiting)
update public.job_settings set gate_start = now() - interval '30 days';

-- an order that is done: paid, assigned, started, proof checked, completed (as the database, like the SQL Editor)
create or replace function pg4.done_order(k text, kind text default 'boost') returns void language plpgsql as $$
declare c text := 'G4-' || upper(k) || '000';
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status, kind)
  values (c, pg4.id('host'), 'wow', 'World of Warcraft', 'Gate Client', pg4.u('c01'),
          '[{"title":"Raid","qty":1,"price":20}]', 20, 'paid', kind);
  perform pg4.put(k, (select id::text from public.orders where code = c));
  perform pg4.put('code_' || k, c);
  if kind = 'market' then return; end if;
  update public.orders set assigned_to = pg4.u('b01'), assigned_name = 'Gate Booster Smith' where code = c;
  update public.orders set status = 'in_progress' where code = c;
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at)
    values (pg4.id(k), pg4.u('b01'), 'Gate Booster Smith', 'checked', now(), true, now());
  update public.orders set status = 'completed' where code = c;
  insert into storage.objects(bucket_id, name) values ('order-proofs', pg4.id(k)::text || '/payout/sent.png');
end $$;
select pg4.done_order(k) from unnest(array['d1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7', 'd8', 'd9']) k;
select pg4.is('d1', 'awaiting_customer', 'done and checked: waiting for the client');

-- ═══ B. the gate ═════════════════════════════════════════════════════════════════════════════════════════════════
select pg4.ok(public.order_confirm_due(pg4.o('d1')) = now() + interval '4 days', 'confirms itself 4 days after completion');
select pg4.as_user(pg4.u('a91'));
select pg4.expect('payout before the client confirms', pg4.pay('d1'), 'Waiting for the client to confirm.*confirms itself on');
select pg4.as_db();
select pg4.ok(not (select payout_sent from public.order_closeout where order_id = pg4.id('d1')), 'no payout recorded');
-- the client confirms on the track page → the booster can be paid
select pg4.as_user(pg4.u('c01')); select public.confirm_order(pg4.v('code_d1')); select pg4.as_db();
select pg4.is('d1', 'completed', 'client confirmed');
select pg4.ok(exists (select 1 from public.order_events where order_id = pg4.id('d1') and kind = 'confirmed' and actor_name = 'Client'
                       and detail = 'Client confirmed the job is done'), 'the client''s confirmation in the history (as before)');
select pg4.ok(public.order_confirm_due(pg4.o('d1')) is null, 'no date once confirmed');
select pg4.as_user(pg4.u('a91'));
select pg4.expect('payout after the confirmation', pg4.pay('d1'), 'ok');
select public.record_payout(pg4.id('d1'), array[pg4.v('d1') || '/payout/sent.png'], 20, 'PayPal');
select pg4.as_db();
select pg4.is('d1', 'paid_out', 'paid');

-- ═══ C. the protection period ════════════════════════════════════════════════════════════════════════════════════
select pg4.ok(public.order_tick() = 0, 'nothing is due yet');
select pg4.ok(not pg4.confirmed('d2'), 'd2 still waits');
select pg4.age('d2', 2);
select pg4.ok(public.order_tick() = 0, '2 days later: still nothing');
select pg4.age('d2', 2);                                        -- 4 days after completion
select pg4.ok(public.order_tick() = 1, '4 days later: d2 confirms itself');
select pg4.ok(public.order_tick() = 0, 'a second tick changes nothing');
select pg4.is('d2', 'completed', 'auto-confirmed');
select pg4.ok(exists (select 1 from public.order_events where order_id = pg4.id('d2') and kind = 'confirmed' and actor_name = 'System'
                       and detail like 'Confirmed automatically%'), 'history: confirmed automatically, by System');
select pg4.ok(not exists (select 1 from public.order_events where order_id = pg4.id('d2') and detail = 'Client confirmed the job is done'),
              'the history does not say the client confirmed');
select pg4.as_user(pg4.u('a91')); select pg4.expect('payout after auto-confirm', pg4.pay('d2'), 'ok'); select pg4.as_db();
-- record_payout itself confirms an order whose period ended (no tick from the app needed)
select pg4.age('d3', 4);
select pg4.ok(not pg4.confirmed('d3'), 'd3 is due but nobody ticked yet');
select pg4.as_user(pg4.u('a91')); select public.record_payout(pg4.id('d3'), array[pg4.v('d3') || '/payout/sent.png'], 20, 'PayPal'); select pg4.as_db();
select pg4.ok(pg4.confirmed('d3'), 'record_payout confirmed the due order first');
select pg4.is('d3', 'paid_out', 'and paid it');

-- ═══ D. orders that were waiting when 29 first ran ═══════════════════════════════════════════════════════════════
-- d4 was completed 10 days ago, long before the gate started (1 hour ago): its period counts from the gate start
update public.job_settings set gate_start = now() - interval '1 hour';
select pg4.age('d4', 10);
select pg4.ok(public.order_confirm_due(pg4.o('d4')) = (select gate_start from public.job_settings) + interval '4 days', 'old order: 4 days from 29''s first run');
select pg4.ok(public.order_tick(pg4.id('d4')) = 0, 'old order: not confirmed at once');
select pg4.as_user(pg4.u('a91')); select pg4.expect('old order: no payout yet', pg4.pay('d4'), 'Waiting for the client'); select pg4.as_db();
update public.job_settings set gate_start = now() - interval '4 days 1 hour';
select pg4.ok(public.order_tick(pg4.id('d4')) = 1, 'old order: confirmed 4 days after the gate start');
update public.job_settings set gate_start = now() - interval '30 days';

-- ═══ E. disputes ═════════════════════════════════════════════════════════════════════════════════════════════════
select pg4.as_user(pg4.u('c01'));
select pg4.put('dsp5', (public.open_dispute(pg4.v('code_d5'), 'not_finished', 'Only half of the raid was done, please check.')->>'dispute'));
select pg4.as_db();
select pg4.is('d5', 'disputed', 'an open dispute puts the order in "disputed" (26)');
select pg4.age('d5', 5);
select pg4.ok(public.order_tick() = 0, 'no auto-confirm while a dispute is open');
select pg4.ok(not pg4.confirmed('d5'), 'd5 still not confirmed');
select pg4.as_user(pg4.u('a91')); select pg4.expect('payout during a dispute', pg4.pay('d5'), 'open dispute'); select pg4.as_db();
-- the admin closes the dispute (rejected): the period is over, so the next tick confirms it
update public.disputes set status = 'rejected' where order_id = pg4.id('d5');
select pg4.ok(public.order_tick() = 1, 'dispute closed: confirmed');
select pg4.is('d5', 'completed', 'after the dispute');
-- the client confirmed, then reported a problem before the payout: no payout
select pg4.as_user(pg4.u('c01')); select public.confirm_order(pg4.v('code_d6'));
select public.open_dispute(pg4.v('code_d6'), 'not_as_described', 'Wrong difficulty, I ordered mythic.');
select pg4.as_db();
select pg4.as_user(pg4.u('a91')); select pg4.expect('confirmed, then disputed', pg4.pay('d6'), 'open dispute'); select pg4.as_db();

-- ═══ F. never auto-confirmed ═════════════════════════════════════════════════════════════════════════════════════
update public.orders set payment_status = 'refunded' where id = pg4.id('d7');
select pg4.age('d7', 9);
select pg4.done_order('m1', 'market');
update public.orders set status = 'completed' where id = pg4.id('m1');
update public.orders set completed_at = now() - interval '9 days' where id = pg4.id('m1');
select public.order_tick();
select pg4.ok(not pg4.confirmed('d7'), 'refunded: not confirmed');
select pg4.ok(not pg4.confirmed('m1'), 'marketplace: not confirmed by 29 (22 has its own timer)');
select pg4.ok(public.order_confirm_due(pg4.o('m1')) is null and public.order_payout_problem(pg4.o('m1')) is null, 'marketplace: no date, not gated here');
-- old orders keep today's behaviour, so the first run on live confirms, logs and posts nothing for them:
--   o1 completed before 20 (no closeout) · o2 completed and the booster already paid, client never confirmed
insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status)
  values ('G4-OLD1000', pg4.id('host'), 'wow', 'World of Warcraft', 'Old Client', pg4.u('c01'), '[{"title":"Raid","qty":1,"price":20}]', 20, 'paid');
select pg4.put('o1', (select id::text from public.orders where code = 'G4-OLD1000'));
update public.orders set status = 'completed' where id = pg4.id('o1');
update public.orders set completed_at = now() - interval '200 days' where id = pg4.id('o1');
select pg4.done_order('o2');
update public.order_closeout set payout_sent = true where order_id = pg4.id('o2');
select pg4.age('o2', 60);
select pg4.put('ev_before', (select count(*)::text from public.order_events where order_id in (pg4.id('o1'), pg4.id('o2'))));
select public.order_tick();
select pg4.ok(not pg4.confirmed('o1') and not pg4.confirmed('o2'), 'old orders: not confirmed by themselves');
select pg4.ok((select count(*)::text from public.order_events where order_id in (pg4.id('o1'), pg4.id('o2'))) = pg4.v('ev_before'), 'old orders: no history line');
select pg4.ok(public.order_confirm_due(pg4.o('o1')) is null and public.order_confirm_due(pg4.o('o2')) is null, 'old orders: no countdown');
select pg4.as_user(pg4.u('c01'));
select pg4.ok(public.order_view_code('G4-OLD1000')->'actions' ? 'confirm', 'old order: the client can still confirm, as before');
select pg4.as_db();

-- ═══ G. buttons and dashboard ════════════════════════════════════════════════════════════════════════════════════
select pg4.as_user(pg4.u('a91'));
select pg4.ok(not ('record_payout' = any(pg4.acts('d8'))), 'waiting for the client: no Pay booster button');
select pg4.ok((select (r->>'payout_wait') like 'Waiting for the client to confirm%' and (r->>'confirm_due')::timestamptz = now() + interval '4 days'
                 from jsonb_array_elements(public.order_views(array[pg4.id('d8')])) r), 'order_views: why it waits and until when');
select pg4.ok('record_payout' = any(pg4.acts('d2')), 'confirmed: Pay booster');
select pg4.ok((select r->>'payout_wait' is null from jsonb_array_elements(public.order_views(array[pg4.id('d2')])) r), 'confirmed: nothing to wait for');
select pg4.as_db();
select pg4.as_user(pg4.u('b01'));
select pg4.ok((select r->>'payout_wait' is null from jsonb_array_elements(public.order_views(array[pg4.id('d8')])) r), 'the booster does not get the payout note');
select pg4.as_db();

-- ═══ H. the track page ═══════════════════════════════════════════════════════════════════════════════════════════
select pg4.as_user(pg4.u('c01'));
select pg4.put('v8', public.order_view_code(pg4.v('code_d8'))::text);
select pg4.as_db();
select pg4.ok((pg4.v('v8')::jsonb->>'confirm_due')::timestamptz = now() + interval '4 days', 'client: the confirmation date');
select pg4.ok((select array_agg(s->>'key' order by n) from jsonb_array_elements(pg4.v('v8')::jsonb->'timeline') with ordinality t(s, n))
              = array['paid', 'assigned', 'in_progress', 'proof', 'confirm', 'completed'], 'timeline: the six steps');
select pg4.ok((select array_agg(s->>'state' order by n) from jsonb_array_elements(pg4.v('v8')::jsonb->'timeline') with ordinality t(s, n))
              = array['done', 'done', 'done', 'done', 'now', 'todo'], 'timeline: waiting for the client is "now"');
select pg4.ok((pg4.v('v8')::jsonb->'timeline'->1->>'label') = 'Booster assigned: Gate', 'timeline: the booster''s first name only');
select pg4.ok((pg4.v('v8')::jsonb->'timeline'->4->>'label') = 'Done, please confirm', 'timeline: please confirm');
select pg4.ok(position('Smith' in (pg4.v('v8')::jsonb->'timeline')::text) = 0, 'timeline has no last name');
select pg4.as_user(pg4.u('c01'));
select pg4.ok((select array_agg(s->>'state' order by n) from jsonb_array_elements(public.order_view_code(pg4.v('code_d2'))->'timeline') with ordinality t(s, n))
              = array['done', 'done', 'done', 'done', 'done', 'done'], 'auto-confirmed order: all done');
select pg4.ok(public.order_view_code(pg4.v('code_d2'))->'timeline'->5->>'label' = 'Completed (confirmed automatically)', 'timeline: confirmed automatically');
select pg4.as_db();
-- someone else holding the code of a signed-in client's order: no timeline, no date
insert into auth.users(id, email, email_confirmed_at) values (pg4.u('c02'), 'g4c2@x.test', now());
select pg4.as_user(pg4.u('c02'));
select pg4.ok(public.order_view_code(pg4.v('code_d8'))->'timeline' = 'null'::jsonb and public.order_view_code(pg4.v('code_d8'))->'confirm_due' = 'null'::jsonb,
              'not the client: no timeline, no date');
select pg4.as_db();
-- an order waiting for payment: the first step is "now"
insert into public.orders(code, team_id, game, game_name, customer_name, client_id, items, total, payment_status, payment_plan)
  values ('G4-UNP0000', pg4.id('host'), 'wow', 'World of Warcraft', 'Gate Client', pg4.u('c01'), '[{"title":"Raid","qty":1,"price":20}]', 20, 'unpaid', 'upfront');
select pg4.as_user(pg4.u('c01'));
select pg4.ok((select array_agg(s->>'state' order by n) from jsonb_array_elements(public.order_view_code('G4-UNP0000')->'timeline') with ordinality t(s, n))
              = array['now', 'todo', 'todo', 'todo', 'todo', 'todo'], 'unpaid: Paid is "now"');
select pg4.as_db();

-- ═══ I. settings and who may tick ════════════════════════════════════════════════════════════════════════════════
select pg4.as_user(pg4.u('a91'));
select pg4.expect('save without Settings', 'select public.job_protection_save(5)', 'Settings permission');
select pg4.as_db();
select pg4.as_user(pg4.u('501'));
select pg4.expect('0 days', 'select public.job_protection_save(0)', '1 to 30');
select pg4.expect('31 days', 'select public.job_protection_save(31)', '1 to 30');
select pg4.ok((public.job_protection_save(5)->>'protection_days')::int = 5, 'saved: 5 days');
select pg4.ok((public.job_settings_get()->>'protection_days')::int = 5, 'job_settings_get shows it');
select pg4.as_db();
select pg4.ok(exists (select 1 from public.audit_log where action = 'job_settings' and after->>'protection_days' = '5'), 'audited');
select pg4.ok(public.order_confirm_due(pg4.o('d8')) = now() + interval '5 days', 'the date follows the setting');
select pg4.as_user(pg4.u('501'));
select pg4.expect('no direct writes to the settings', 'update public.job_settings set protection_days = 1', 'permission denied');
select pg4.as_db();
-- a plain booster and a visitor can run the tick; it confirms only what is due
select pg4.age('d8', 6);
select pg4.age('d9', 6);
select pg4.as_user(pg4.u('b01'));
select pg4.ok(public.order_tick(pg4.id('d8')) = 1, 'a booster''s app run confirms the due order (the guards don''t stop it)');
select pg4.as_db();
select pg4.as_anon();
select pg4.ok(public.order_tick() = 1, 'a visitor''s page load confirms the other due order');
select pg4.as_db();
select pg4.ok(pg4.confirmed('d8') and pg4.confirmed('d9'), 'both confirmed');
select pg4.ok((select count(*) from public.order_events where order_id = pg4.id('d9') and kind = 'confirmed' and actor_name = 'System') = 1, 'one history line');
-- every non-market order's stored stage matches the computed one
select pg4.ok(not exists (select 1 from public.orders o where o.kind <> 'market' and o.stage is distinct from public.order_stage_of(o)), 'all stages in sync');

rollback;
select 'Payout gate tests passed' as result;

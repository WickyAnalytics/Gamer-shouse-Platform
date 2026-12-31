-- Phase 3 (27_job_board.sql): job board, applications, assignment mode, release requests, SEC-5.
-- Local test database only (run.sh / run-pglite.mjs); everything is rolled back at the end.
--   A. people, settings, orders
--   B. the board: only open, paid boosting jobs for the booster's games; no customer, contacts, notes or order code;
--      a plain booster can't read open orders (or their events / messages) any other way
--   C. who may apply: wrong game, no games, suspended, not approved, at the job limit, closed orders
--   D. apply → stage "applied" → accept: exactly one booster, the others declined; a second accept fails
--   E. decline, withdraw; the buttons (order_view / order_views actions) for each case
--   F. first_come mode: apply_for_job assigns at once, Start on an open job works like before (for eligible boosters)
--   G. release: before the start → open; after the start → a request the admin approves or rejects
--   H. applications expire when the order is assigned another way, cancelled or refunded
--   I. settings and limits; nobody writes the tables directly
-- About "two admins accept at the same time": the test runner has one session, so a true race can't run here. What makes it
-- safe: accept_application locks the order row (admin_order_lock, SELECT ... FOR UPDATE) before reading it, and refuses
-- when the order already has a booster. Section D proves the refusal with a sequential second accept, and with an order
-- that got a booster behind the applications' back (the state the second admin would see after waiting for the lock).
\set ON_ERROR_STOP 1
begin;
-- this file checks other rules: the booster gets the whole amount (the 60% share of 40 is tested in test_booster_money.sql)
update public.job_settings set booster_share_percent = 100;
create schema if not exists jb; grant usage on schema jb to anon, authenticated, service_role;
create table jb.box (k text primary key, v text); grant all on jb.box to anon, authenticated, service_role;
create or replace function jb.v(k text) returns text language sql stable as $$ select v from jb.box where box.k = $1 $$;
create or replace function jb.id(k text) returns uuid language sql stable as $$ select v::uuid from jb.box where box.k = $1 $$;
create or replace function jb.put(k text, v text) returns void language sql as $$ insert into jb.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function jb.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function jb.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function jb.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function jb.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function jb.try(q text) returns text language plpgsql as $$
begin
  begin execute q; raise exception 'jb_rollback';
  exception when others then if sqlerrm = 'jb_rollback' then return 'ok'; end if; return sqlerrm; end;
end $$;
create or replace function jb.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare r text := jb.try(q);
begin
  if want = 'ok' and r <> 'ok' then raise exception 'EXPECTED success [%] but got: %', lbl, r; end if;
  if want <> 'ok' and (r = 'ok' or r !~* want) then raise exception 'EXPECTED error /%/ [%] but got: %', want, lbl, r; end if;
end $$;
-- run for real (not rolled back) and keep the result
create or replace function jb.run(q text) returns jsonb language plpgsql as $$ declare r jsonb; begin execute q into r; return r; end $$;
create or replace function jb.stage(k text) returns text language sql stable security definer set search_path = public as $$
  select stage from public.orders where id = jb.id(k) $$;
-- stored stage = computed stage = want
create or replace function jb.is(k text, want text, what text) returns void language plpgsql security definer set search_path = public as $$
declare s text; c text;
begin
  select o.stage, public.order_stage_of(o) into s, c from public.orders o where o.id = jb.id(k);
  if s is distinct from want or c is distinct from want then
    raise exception 'stage of % (%): stored %, computed %, wanted %', k, what, coalesce(s, 'NULL'), coalesce(c, 'NULL'), coalesce(want, 'NULL'); end if;
end $$;
create or replace function jb.app(k text, who uuid) returns uuid language sql stable security definer set search_path = public as $$
  select id from public.order_applications where order_id = jb.id(k) and booster_id = who
   order by case status when 'applied' then 0 when 'accepted' then 1 else 2 end, created_at desc limit 1 $$;
create or replace function jb.app_status(k text, who uuid) returns text language sql stable security definer set search_path = public as $$
  select status from public.order_applications where order_id = jb.id(k) and booster_id = who
   order by case status when 'applied' then 0 when 'accepted' then 1 else 2 end, created_at desc limit 1 $$;
create or replace function jb.order(k text) returns public.orders language sql stable security definer set search_path = public as $$
  select * from public.orders where id = jb.id(k) $$;
create or replace function jb.acts(k text) returns text[] language sql stable as $$
  -- 47: a booster gets the buttons with my_jobs, everybody else with order_view
  select array(select jsonb_array_elements_text(coalesce(public.order_view(jb.id(k))->'actions', (select j->'actions' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = jb.id(k)::text)))) $$;
create or replace function jb.board_ids() returns text[] language sql stable as $$
  select array(select j->>'id' from jsonb_array_elements(public.job_board()->'jobs') j) $$;
create or replace function jb.has(a text[], x text) returns boolean language sql immutable as $$ select x = any(a) $$;
grant execute on all functions in schema jb to anon, authenticated, service_role;

-- ═══ A. people, settings, orders ═════════════════════════════════════════════════════════════════════════════════
-- b01 plays wow · b02 "World of Warcraft" (matches the game name) · b03 no games · b04 another game · b05 suspended ·
-- b06 not approved (no team) · b07 at the job limit · a01 / a02 admins with Orders · s01 admin with Settings · c01 client
insert into auth.users(id, email, email_confirmed_at) values
  (jb.u('b01'), 'jbb1@x.test', now()), (jb.u('b02'), 'jbb2@x.test', now()), (jb.u('b03'), 'jbb3@x.test', now()),
  (jb.u('b04'), 'jbb4@x.test', now()), (jb.u('b05'), 'jbb5@x.test', now()), (jb.u('b06'), 'jbb6@x.test', now()),
  (jb.u('b07'), 'jbb7@x.test', now()), (jb.u('a01'), 'jba1@x.test', now()), (jb.u('a02'), 'jba2@x.test', now()),
  (jb.u('501'), 'jbs1@x.test', now()), (jb.u('c01'), 'jbc1@x.test', now());
select jb.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values
  (jb.id('host'), jb.u('b01'), 'booster', 'Board One'), (jb.id('host'), jb.u('b02'), 'booster', 'Board Two'),
  (jb.id('host'), jb.u('b03'), 'booster', 'Board Three'), (jb.id('host'), jb.u('b04'), 'booster', 'Board Four'),
  (jb.id('host'), jb.u('b05'), 'booster', 'Board Five'), (jb.id('host'), jb.u('b07'), 'booster', 'Board Seven');
insert into public.booster_profiles(user_id, slug, display_name, games, rank) values
  (jb.u('b01'), 'board-one', 'Board One', array['wow'], 'Gladiator'), (jb.u('b02'), 'board-two', 'Board Two', array['World of Warcraft'], ''),
  (jb.u('b04'), 'board-four', 'Board Four', array['aion-2'], ''), (jb.u('b05'), 'board-five', 'Board Five', array['wow'], ''),
  (jb.u('b06'), 'board-six', 'Board Six', array['wow'], ''), (jb.u('b07'), 'board-seven', 'Board Seven', array['wow'], '');
insert into public.account_status(user_id, reason) values (jb.u('b05'), 'test');
insert into public.platform_roles(user_id, role, perms, preset) values
  (jb.u('a01'), 'admin', array['orders'], null), (jb.u('a02'), 'admin', array['orders'], null), (jb.u('501'), 'admin', array['settings'], null);
select jb.ok(public.job_mode() = 'apply', 'default mode is apply');
select jb.ok((select max_active_jobs from public.job_settings) = 3, 'default job limit is 3');

-- orders, written as the database itself (like the SQL Editor). A service with an ETA so the board can show it.
select jb.put('svc', (select id::text from public.items where kind = 'service' and coalesce(data->>'eta', '') <> '' order by id limit 1));
create or replace function jb.new_order(k text, pay text default 'paid', game text default 'wow') returns void language plpgsql as $$
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, discord, email, notes, client_id, items, total, payment_status)
  values ('JB-' || upper(k) || '0000', jb.id('host'), game, case when game = 'wow' then 'World of Warcraft' else 'Aion 2' end,
          'Secret Client', 'secret#1', 'secret@x.test', 'call me on 555-0100', jb.u('c01'),
          jsonb_build_array(jsonb_build_object('id', jb.v('svc'), 'title', 'Mythic dungeon', 'category', 'Dungeons', 'qty', 2, 'price', 15, 'opts', 'Keys: 10')),
          30, pay);
  perform jb.put(k, (select id::text from public.orders where code = 'JB-' || upper(k) || '0000'));
  perform jb.put('code_' || k, 'JB-' || upper(k) || '0000');
end $$;
select jb.new_order('j' || n) from generate_series(1, 16) n;
select jb.new_order('u1', 'unpaid');                                         -- not paid
select jb.new_order('ai', 'paid', 'aion-2');                                 -- another game
update public.orders set status = 'cancelled' where id = jb.id('j3');        -- cancelled
update public.orders set archived = true where id = jb.id('j4');             -- archived (by hand)
update public.orders set assigned_to = jb.u('b02'), assigned_name = 'Board Two' where id = jb.id('j5');   -- assigned
update public.orders set assigned_to = jb.u('b07'), assigned_name = 'Board Seven' where id = jb.id('j6'); -- b07's one job
update public.booster_profiles set max_active_jobs = 1 where user_id = jb.u('b07');                       -- b07: limit 1
update public.booster_profiles set max_active_jobs = 10 where user_id = jb.u('b02');                      -- b02: room for the later sections
insert into public.orders(code, team_id, game, customer_name, items, total, kind, payment_status)
  values ('MK-JB0001', jb.id('host'), 'wow', 'Market Buyer', '[{"title":"Gold","qty":1,"price":5}]', 5, 'market', 'paid');
select jb.put('mk', (select id::text from public.orders where code = 'MK-JB0001'));
insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (jb.id('j1'), jb.id('host'), 'client', 'Secret Client', 'my discord is secret#1');
select jb.is('j1', 'open', 'paid, nobody on it');
select jb.is('u1', 'awaiting_payment', 'unpaid');

-- ═══ B. the board and what it hides ══════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b01'));
select jb.put('board', public.job_board()::text);
select jb.as_db();
select jb.ok(jb.v('board')::jsonb->>'mode' = 'apply' and (jb.v('board')::jsonb->>'max')::int = 3 and jb.v('board')::jsonb->'games' = '["wow"]', 'board: mode, limit, games');
select jb.ok((select count(*) from jsonb_array_elements(jb.v('board')::jsonb->'jobs') j where j->>'id' = jb.v('j1')) = 1, 'board: the open paid wow job is there');
select jb.ok(not exists (select 1 from jsonb_array_elements(jb.v('board')::jsonb->'jobs') j
                          where j->>'id' in (jb.v('j3'), jb.v('j4'), jb.v('j5'), jb.v('j6'), jb.v('u1'), jb.v('ai'), jb.v('mk'))),
             'board: no cancelled, archived, assigned, unpaid, other-game or market orders');
select jb.ok(not exists (select 1 from jsonb_array_elements(jb.v('board')::jsonb->'jobs') j, jsonb_object_keys(j) k
                          where k in ('customer_name', 'email', 'discord', 'notes', 'client_id', 'code', 'staff_notes', 'total')), 'board: no contact, note, client or code field');
select jb.ok(jb.v('board') !~* 'secret|555-0100|JB-J', 'board: no customer name, contact, note text or order code anywhere');
select jb.ok((select j->>'ref' ~ '^J-[0-9A-F]{6}$' and (j->>'earnings')::numeric = 30 and j->'lines'->0->>'title' = 'Mythic dungeon'
                     and (j->'lines'->0->>'qty')::int = 2 and j->'lines'->0->>'opts' = 'Keys: 10' and j->>'eta' is not null
                     and (j->>'applicants')::int = 0 and j->>'problem' is null and j->>'application_id' is null
                from jsonb_array_elements(jb.v('board')::jsonb->'jobs') j where j->>'id' = jb.v('j1')),
             'board: short reference, earnings (= total while the commission is 0%), lines, qty, options, ETA, applicants');
select jb.as_user(jb.u('b01'));
select jb.ok((select count(*) from public.orders where id = jb.id('j1')) = 0, 'SEC-5: a booster cannot read an open order');
select jb.ok((select count(*) from public.order_events where order_id = jb.id('j1')) = 0, 'SEC-5: nor its history');
select jb.ok((select count(*) from public.order_messages where order_id = jb.id('j1')) = 0, 'SEC-5: nor its chat');
select jb.ok(public.order_view(jb.id('j1')) is null, 'SEC-5: nor through order_view');
select jb.expect('SEC-5: nor post in its chat', format($q$insert into public.order_messages(order_id, team_id, sender, body) values (%L, %L, 'team', 'hi')$q$, jb.id('j1'), jb.id('host')), 'row-level security|permission denied');
select jb.ok(public.order_views(array[jb.id('j1')]) = '[]', 'SEC-5: nor through order_views');
select jb.as_db();
select jb.as_user(jb.u('b02'));
select jb.ok(jb.has(jb.board_ids(), jb.v('j1')), 'b02: "World of Warcraft" on the profile matches the game name');
select jb.as_db();

-- ═══ C. who may apply ════════════════════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b03'));
select jb.ok(jsonb_array_length(public.job_board()->'jobs') = 0 and public.job_board()->'games' = '[]', 'no games: an empty board');
select jb.expect('no games', format('select public.apply_for_job(%L)', jb.id('j1')), 'Add the games you play');
select jb.as_user(jb.u('b04'));
select jb.ok(not jb.has(jb.board_ids(), jb.v('j1')) and jb.has(jb.board_ids(), jb.v('ai')), 'wrong game: only their game''s jobs');
select jb.expect('wrong game', format('select public.apply_for_job(%L)', jb.id('j1')), 'This job is for World of Warcraft');
select jb.as_user(jb.u('b05'));
select jb.expect('suspended: no board', 'select public.job_board()', 'suspended');
select jb.expect('suspended: no apply', format('select public.apply_for_job(%L)', jb.id('j1')), 'suspended');
select jb.as_user(jb.u('b06'));
select jb.expect('not approved: no board', 'select public.job_board()', 'Only approved boosters');
select jb.expect('not approved: no apply', format('select public.apply_for_job(%L)', jb.id('j1')), 'Only approved boosters');
select jb.as_user(jb.u('b07'));
select jb.ok((public.job_board()->>'active')::int = 1 and (public.job_board()->>'max')::int = 1, 'b07: 1 active job of 1');
select jb.ok((select j->>'problem' from jsonb_array_elements(public.job_board()->'jobs') j where j->>'id' = jb.v('j1')) ~* '1 active jobs', 'b07: the board says why');
select jb.expect('at the job limit', format('select public.apply_for_job(%L)', jb.id('j1')), 'active jobs and the most is 1');
select jb.as_user(jb.u('b01'));
select jb.expect('unpaid', format('select public.apply_for_job(%L)', jb.id('u1')), 'no longer open');
select jb.expect('cancelled', format('select public.apply_for_job(%L)', jb.id('j3')), 'no longer open');
select jb.expect('archived', format('select public.apply_for_job(%L)', jb.id('j4')), 'no longer open');
select jb.expect('assigned', format('select public.apply_for_job(%L)', jb.id('j5')), 'no longer open');
select jb.expect('market', format('select public.apply_for_job(%L)', jb.id('mk')), 'delivered by their seller');
select jb.expect('apply mode: no Start on an open job', format('select public.start_job(%L)', jb.id('j1')), 'Apply for this job');
select jb.as_db();
select jb.ok(not exists (select 1 from public.order_applications where order_id in (jb.id('u1'), jb.id('j3'), jb.id('j4'), jb.id('j5'), jb.id('mk'))), 'nothing was written for refused applications');

-- ═══ D. apply → applied → accept ═════════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b01'));
select jb.ok(public.apply_for_job(jb.id('j1'), 'I can do it tonight')->>'status' = 'applied', 'b01 applies');
select jb.expect('apply twice', format('select public.apply_for_job(%L)', jb.id('j1')), 'already applied');
select jb.ok((select (j->>'applicants')::int = 1 and j->>'application_id' is not null and j->>'problem' ~* 'already applied'
                from jsonb_array_elements(public.job_board()->'jobs') j where j->>'id' = jb.v('j1')), 'board: 1 applicant, mine');
select jb.ok(public.order_view(jb.id('j1')) is null and (select count(*) from public.orders where id = jb.id('j1')) = 0, 'applying shows no contacts yet');
select jb.ok((select a->>'status' = 'applied' and a->>'note' = 'I can do it tonight' and not (a ? 'customer_name') and not (a ? 'code') and a::text !~* 'secret'
                from jsonb_array_elements(public.my_job_applications()) a where a->>'id' = jb.v('j1')), 'my applications: status, note, no contacts');
select jb.as_db();
select jb.is('j1', 'applied', 'one booster applied');
select jb.ok((select count(*) from public.order_events where order_id = jb.id('j1') and kind = 'application' and actor_id = jb.u('b01')) = 1, 'event row with actor_id');
select jb.as_user(jb.u('b02'));
select public.apply_for_job(jb.id('j1'));
select jb.as_user(jb.u('b01'));
select public.withdraw_application(jb.app('j1', jb.u('b01')));
select jb.expect('withdraw twice', format('select public.withdraw_application(%L)', jb.app('j1', jb.u('b01'))), 'already withdrawn');
select jb.expect('withdraw someone else''s', format('select public.withdraw_application(%L)', jb.app('j1', jb.u('b02'))), 'not found');
select jb.expect('a booster cannot accept', format('select public.accept_application(%L)', jb.app('j1', jb.u('b02'))), 'Orders permission');
select jb.as_db();
select jb.is('j1', 'applied', 'b02 still applied after b01 withdrew');
select jb.as_user(jb.u('b01'));
select public.apply_for_job(jb.id('j1'), 'back again');   -- allowed again after withdrawing (one ACTIVE application)
select jb.ok(jb.has(jb.acts('j1'), 'withdraw_application') is not true, 'no order_view for an open job, so no buttons there');
select jb.as_user(jb.u('a01'));
select jb.ok(jb.acts('j1') @> array['accept_application', 'decline_application', 'assign', 'cancel'] and not jb.has(jb.acts('j1'), 'apply'), 'admin: accept / decline (not apply: not on the team)');
select jb.ok((select (v->>'applicants')::int = 2 from jsonb_array_elements(public.order_views(array[jb.id('j1')])) v), 'admin: order_views has the applicant count');
select jb.ok((select count(*) from jsonb_array_elements(public.order_applicants(jb.id('j1'))->'applications') a where a->>'status' = 'applied') = 2
             and (select a->>'name' = 'Board One' and a->>'rank' = 'Gladiator' and a->'games' = '["wow"]' and (a->>'active_jobs')::int = 0 and (a->>'completed_jobs')::int = 0
                    from jsonb_array_elements(public.order_applicants(jb.id('j1'))->'applications') a where a->>'user_id' = jb.u('b01')::text and a->>'status' = 'applied'),
             'admin: applicants with name, rank, games, workload');
select public.accept_application(jb.app('j1', jb.u('b01')));
select jb.as_db();
select jb.ok((jb.order('j1')).assigned_to = jb.u('b01') and (jb.order('j1')).assigned_name = 'Board One' and (jb.order('j1')).status = 'in_progress', 'accepted: b01 is assigned and the job runs');   -- 51, changed on purpose: no Start step
select jb.is('j1', 'in_progress', 'accepted');
select jb.ok(jb.app_status('j1', jb.u('b01')) = 'accepted' and jb.app_status('j1', jb.u('b02')) = 'declined', 'the others were declined');
select jb.ok((select count(*) from public.order_applications where order_id = jb.id('j1') and status = 'accepted') = 1, 'exactly one accepted application');
select jb.ok((select count(*) from public.order_applications where order_id = jb.id('j1') and status = 'applied') = 0, 'no active application left');
select jb.ok((select count(*) from public.order_events where order_id = jb.id('j1') and kind = 'assign' and detail like 'Assigned to Board One%' and actor_id = jb.u('a01')) = 1, 'assign event (shared with admin_assign) with actor_id');
select jb.as_user(jb.u('a02'));
select jb.expect('second accept (sequential)', format('select public.accept_application(%L)', jb.app('j1', jb.u('b02'))), 'already declined');
select jb.as_db();
-- the order got a booster while an application was still active (what the second admin finds after the lock)
select jb.as_user(jb.u('b01')); select public.apply_for_job(jb.id('j2')); select jb.as_db();
select jb.as_user(jb.u('b02')); select public.apply_for_job(jb.id('j2')); select jb.as_db();
set session_replication_role = replica;   -- behind every trigger: the applications stay active
update public.orders set assigned_to = jb.u('b02'), assigned_name = 'Board Two' where id = jb.id('j2');
set session_replication_role = origin;
select jb.as_user(jb.u('a01'));
select jb.expect('accept when the order already has a booster', format('select public.accept_application(%L)', jb.app('j2', jb.u('b01'))), 'already has a booster');
select jb.as_db();
select jb.ok((jb.order('j2')).assigned_to = jb.u('b02'), 'still the one booster');
select jb.ok((select count(*) from pg_indexes where indexname = 'order_applications_one_active' and indexdef ~* 'unique.*where.*applied') = 1, 'unique partial index: one active application per booster per order');
update public.orders set assigned_to = null, assigned_name = null where id = jb.id('j2');   -- put it back: open again
select jb.ok(jb.app_status('j2', jb.u('b01')) = 'applied', 'open again: the applications are still active');
select jb.is('j2', 'applied', 'open again with applicants');

-- after acceptance: contacts and Start (only if paid)
update public.orders set status = 'pending' where id = jb.id('j1');   -- 51: an order that waited with a booster before the update (nothing starts by hand)
select jb.is('j1', 'assigned', 'waiting, as before 51');
select jb.as_user(jb.u('b01'));
-- 47 (changed on purpose): the first name and the notes, never the contacts, and not through the order row
select jb.ok((select j->>'client' = 'Secret' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = jb.v('j1')) and public.my_jobs()::text !~ 'secret@x.test|Secret Client', 'accepted: the booster sees the first name only');
select jb.ok(not exists (select 1 from public.orders where id = jb.id('j1')), 'and not the order row');
select jb.ok(jb.acts('j1') @> array['start_job', 'release_job'] and not jb.has(jb.acts('j1'), 'request_release'), 'assigned: Start, Release');
select jb.ok((select (j->>'id') = jb.v('j1') and j->'actions' ? 'start_job' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = jb.v('j1')), 'my jobs: the job with its buttons');
select public.start_job(jb.id('j1'));
select jb.as_db();
select jb.is('j1', 'in_progress', 'started');
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('u1'), jb.u('b01'), 'in advance'); select jb.as_db();
select jb.as_user(jb.u('b01'));
select jb.expect('assigned but unpaid: no Start', format('select public.start_job(%L)', jb.id('u1')), 'not paid yet');
select jb.ok(not jb.has(jb.acts('u1'), 'start_job'), 'unpaid: no Start button');
select jb.as_db();

-- ═══ E. decline ══════════════════════════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b02')); select public.apply_for_job(jb.id('j7')); select jb.as_db();
select jb.is('j7', 'applied', 'b02 applied');
select jb.as_user(jb.u('a01')); select public.decline_application(jb.app('j7', jb.u('b02')), 'need a higher rank'); select jb.as_db();
select jb.ok(jb.app_status('j7', jb.u('b02')) = 'declined', 'declined');
select jb.is('j7', 'open', 'back to open after the only applicant was declined');
select jb.as_user(jb.u('b02'));
select jb.ok((select a->>'decision_note' = 'need a higher rank' from jsonb_array_elements(public.my_job_applications()) a where a->>'id' = jb.v('j7')), 'the booster sees why');
select jb.as_user(jb.u('a01'));
select jb.expect('decline twice', format('select public.decline_application(%L)', jb.app('j7', jb.u('b02'))), 'already declined');
select jb.ok(not jb.has(jb.acts('j7'), 'accept_application'), 'no applicants: no accept button');
select jb.as_db();

-- ═══ F. first come, first served ═════════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('a01'));
select jb.expect('Orders admin cannot change the mode', $q$select public.job_settings_save('first_come', 3)$q$, 'Settings permission');
select jb.as_user(jb.u('501'));
select jb.expect('bad mode', $q$select public.job_settings_save('random', 3)$q$, 'Choose');
select jb.expect('bad limit', $q$select public.job_settings_save('apply', 0)$q$, 'between 1 and 50');
select public.job_settings_save('first_come', 3);
select jb.as_db();
select jb.ok(public.job_mode() = 'first_come', 'mode saved');
select jb.ok((select count(*) from public.audit_log where action = 'job_settings') >= 1, 'the change is in the audit log');
select jb.as_user(jb.u('b02'));
select jb.ok((public.apply_for_job(jb.id('j9'))->>'assigned')::boolean, 'first_come: apply assigns at once');
select jb.as_db();
select jb.ok((jb.order('j9')).assigned_to = jb.u('b02') and jb.app_status('j9', jb.u('b02')) = 'accepted', 'first_come: assigned and accepted');
select jb.is('j9', 'in_progress', 'first_come: runs at once');   -- 51, changed on purpose
select jb.as_user(jb.u('b02')); select public.start_job(jb.id('j9')); select jb.as_db();
select jb.is('j9', 'in_progress', 'first_come: an old page that still sends Start changes nothing');
select jb.as_user(jb.u('b03'));
select jb.expect('first_come: Start still needs the game on the profile', format('select public.start_job(%L)', jb.id('j10')), 'Add the games');
select jb.as_user(jb.u('b07'));
select jb.expect('first_come: Start still respects the job limit', format('select public.start_job(%L)', jb.id('j10')), 'the most is 1');
select jb.as_user(jb.u('b02'));
select public.start_job(jb.id('j10'));   -- today's Start on an open job, for an eligible booster
select jb.as_db();
select jb.ok((jb.order('j10')).assigned_to = jb.u('b02') and (jb.order('j10')).status = 'in_progress', 'first_come: Start takes an open job like before');
select jb.as_user(jb.u('501')); select public.job_settings_save('apply', 3); select jb.as_db();

-- ═══ G. giving a job back ════════════════════════════════════════════════════════════════════════════════════════
-- before the start: back to open at once
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j11'), jb.u('b01'), 'picked'); select jb.as_db();
update public.orders set status = 'pending' where id = jb.id('j11');   -- 51: an order that waited with a booster before the update (nothing starts by hand)
select jb.as_user(jb.u('b01'));
select jb.expect('request on a job that has not started', format($q$select public.request_release(%L, 'busy')$q$, jb.id('j11')), 'not started yet');
select public.release_job(jb.id('j11'));
select jb.ok(jb.has(jb.board_ids(), jb.v('j11')), 'released before the start: back on the board');
select jb.ok((select count(*) from public.orders where id = jb.id('j11')) = 0, 'and no longer readable by the booster');
select jb.as_db();
select jb.is('j11', 'open', 'release from assigned');
select jb.ok((select count(*) from public.order_events where order_id = jb.id('j11') and kind = 'release' and actor_id = jb.u('b01')) = 1, 'release event');
-- after the start: a request
select jb.as_user(jb.u('b01'));
select jb.ok(jb.acts('j1') @> array['request_release', 'send_proof'] and not jb.has(jb.acts('j1'), 'release_job'), 'running: ask to release (no instant release)');
select public.release_job(jb.id('j1'));   -- the old button: now files a request
select jb.expect('a second request', format($q$select public.request_release(%L, 'again')$q$, jb.id('j1')), 'already asked');
select jb.ok(not jb.has(jb.acts('j1'), 'request_release'), 'request pending: no second request button');
select jb.ok((select j->'release_request' is not null and j->'release_request' <> 'null' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = jb.v('j1')), 'my jobs: shows the pending request');
select jb.as_db();
select jb.ok((jb.order('j1')).status = 'in_progress' and (jb.order('j1')).assigned_to = jb.u('b01'), 'the order did not move');
select jb.is('j1', 'in_progress', 'release request does not change the stage');
select jb.as_user(jb.u('a01'));
select jb.ok(jb.acts('j1') @> array['approve_release', 'reject_release'], 'admin: approve / reject');
select jb.ok((select (v->>'release_requested')::boolean from jsonb_array_elements(public.order_views(array[jb.id('j1')])) v), 'admin: order_views flags the request');
select jb.put('rq1', (select r->>'id' from jsonb_array_elements(public.order_applicants(jb.id('j1'))->'release_requests') r where r->>'status' = 'pending'));
select public.reject_release(jb.id('rq1'), 'please finish it');
select jb.expect('reject twice', format('select public.reject_release(%L)', jb.id('rq1')), 'already rejected');
select jb.as_db();
select jb.ok((jb.order('j1')).assigned_to = jb.u('b01') and (jb.order('j1')).status = 'in_progress', 'rejected: the booster keeps the job');
select jb.as_user(jb.u('b02'));
select jb.expect('another booster cannot ask', format($q$select public.request_release(%L, 'x')$q$, jb.id('j1')), 'only release your own');
select jb.as_user(jb.u('b01'));
select jb.put('rq2', public.request_release(jb.id('j1'), 'family emergency')::text);
select jb.as_user(jb.u('b02'));
select jb.expect('a booster cannot approve', format('select public.approve_release(%L)', jb.id('rq2')), 'Orders permission');
select jb.as_user(jb.u('a01'));
select public.approve_release(jb.id('rq2'), 'ok, get well');
select jb.as_db();
select jb.ok((jb.order('j1')).status = 'pending' and (jb.order('j1')).assigned_to is null, 'approved: back to open, nobody assigned');
select jb.is('j1', 'open', 'release approved');
select jb.ok((select status from public.order_release_requests where id = jb.id('rq2')) = 'approved', 'request approved');
select jb.as_user(jb.u('b01'));
select jb.ok((select count(*) from public.orders where id = jb.id('j1')) = 0, 'approved: the booster no longer sees the contacts');
select jb.ok(jb.has(jb.board_ids(), jb.v('j1')), 'and the job is back on the board');
select jb.as_db();
-- an approved release clears a sent proof's "waiting" step (the proof stays as evidence)
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j12'), jb.u('b01'), 'picked'); select jb.as_db();
insert into storage.objects(bucket_id, name) values ('order-proofs', jb.v('j12') || '/work/one.png');
select jb.as_user(jb.u('b01')); select public.start_job(jb.id('j12')); select public.submit_job_proof(jb.id('j12'), array[jb.v('j12') || '/work/one.png']);
select jb.put('rq3', public.request_release(jb.id('j12'), 'cannot finish')::text);
select jb.as_db();
select jb.is('j12', 'proof_review', 'proof sent, release asked');
select jb.as_user(jb.u('a01')); select public.approve_release(jb.id('rq3')); select jb.as_db();
select jb.is('j12', 'open', 'released from proof_review: open again');
select jb.ok((select work_state = 'none' from public.order_closeout where order_id = jb.id('j12')), 'the next booster starts with a clean work step');
select jb.ok((select count(*) from public.order_proofs where order_id = jb.id('j12')) = 1, 'the old proof is kept');
-- a pending request closes itself when the admin moves the order
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j13'), jb.u('b01'), 'picked'); select jb.as_db();
select jb.as_user(jb.u('b01')); select public.start_job(jb.id('j13')); select jb.put('rq4', public.request_release(jb.id('j13'), 'x')::text); select jb.as_db();
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j13'), jb.u('b02'), 'switch'); select jb.as_db();
select jb.ok((select status from public.order_release_requests where id = jb.id('rq4')) = 'cancelled', 'reassigned: the pending request is closed');

-- ═══ H. applications expire ══════════════════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b01')); select public.apply_for_job(jb.id('j14')); select public.apply_for_job(jb.id('j15')); select public.apply_for_job(jb.id('j16')); select jb.as_db();
select jb.as_user(jb.u('b02')); select public.apply_for_job(jb.id('j14')); select jb.as_db();
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j14'), jb.u('b02'), 'by hand'); select jb.as_db();
select jb.ok(jb.app_status('j14', jb.u('b01')) = 'expired' and jb.app_status('j14', jb.u('b02')) = 'expired', 'admin_assign: active applications expire');
select jb.is('j14', 'in_progress', 'assigned by an admin: runs at once');   -- 51
select jb.as_user(jb.u('a01')); select public.admin_cancel(jb.id('j15'), 'client asked'); select jb.as_db();
select jb.ok(jb.app_status('j15', jb.u('b01')) = 'expired', 'admin_cancel: applications expire');
select jb.is('j15', 'cancelled', 'cancelled');
update public.orders set payment_status = 'refunded' where id = jb.id('j16');   -- refund (the provider / a dispute; here the database)
select jb.ok(jb.app_status('j16', jb.u('b01')) = 'expired', 'refund: applications expire');
select jb.is('j16', 'refunded', 'refunded');
select jb.ok((select decision_note from public.order_applications where id = jb.app('j15', jb.u('b01'))) = 'The order was cancelled', 'with a reason');

-- ═══ I. settings, limits, direct writes ══════════════════════════════════════════════════════════════════════════
select jb.as_user(jb.u('b01'));
select jb.ok(public.job_settings_get()->>'assignment_mode' = 'apply' and not (public.job_settings_get()->>'can_edit')::boolean, 'a booster reads the settings, cannot edit');
select jb.expect('a booster cannot save settings', $q$select public.job_settings_save('first_come', 9)$q$, 'Settings permission');
select jb.expect('no direct insert', format($q$insert into public.order_applications(order_id, booster_id) values (%L, %L)$q$, jb.id('j7'), jb.u('b01')), 'permission denied');
select jb.expect('no direct update', $q$update public.order_applications set status = 'accepted'$q$, 'permission denied');
select jb.expect('no direct release request', format($q$insert into public.order_release_requests(order_id, booster_id) values (%L, %L)$q$, jb.id('j7'), jb.u('b01')), 'permission denied');
select jb.ok((select count(*) from public.order_applications where booster_id <> jb.u('b01')) = 0, 'a booster reads only their own applications');
select jb.expect('a booster cannot list applicants', format('select public.order_applicants(%L)', jb.id('j7')), 'Orders permission');
select jb.as_user(jb.u('501'));
select public.set_booster_max_jobs(jb.u('b07'), 2);
select jb.ok((select (b->>'max_jobs')::int = 2 and (b->>'max_override')::int = 2 from jsonb_array_elements(public.job_boosters_admin()) b where b->>'user_id' = jb.u('b07')::text), 'per-booster limit saved');
select jb.ok((select b->'games' = '[]' from jsonb_array_elements(public.job_boosters_admin()) b where b->>'user_id' = jb.u('b03')::text), 'the admin list shows who has no games');
select jb.as_user(jb.u('b07'));
select jb.ok(public.apply_for_job(jb.id('j7'))->>'status' = 'applied', 'b07 under the new limit can apply');
select jb.as_user(jb.u('b01'));
select jb.expect('a booster cannot change limits', format('select public.set_booster_max_jobs(%L, 9)', jb.u('b01')), 'Settings or Teams');
select jb.as_db();

-- ═══ J. Discord "Start" (28, restored by 37_discord_start_mode.sql): leaders and admins only, follows the mode ════════════
insert into auth.users(id, email, email_confirmed_at) values (jb.u('101'), 'jbl1@x.test', now());
insert into public.team_members(team_id, user_id, role, display_name) values (jb.id('host'), jb.u('101'), 'admin', 'Board Lead');
insert into public.profiles(user_id, display_name) values (jb.u('101'), 'Board Lead') on conflict (user_id) do nothing;
update public.profiles set discord_id = '101101101101101101' where user_id = jb.u('101');
select jb.ok((select (r->>'ok')::boolean = false and r->>'error' ~* 'apply on the website' from (select public.discord_order_action(jb.id('j8'), 'start', '101101101101101101') r) x), 'apply mode: Discord Start refuses an open order');
select jb.as_db();
select jb.ok((jb.order('j8')).status = 'pending' and (jb.order('j8')).assigned_to is null, 'nothing changed');
select jb.as_user(jb.u('a01')); select public.admin_assign(jb.id('j8'), jb.u('b01'), 'picked'); select jb.as_db();
update public.orders set status = 'pending' where id = jb.id('j8');   -- 51: an order that waited with a booster before the update
-- 50, changed on purpose: a leader starts only a job that is theirs; the owner and Orders admins still can
select jb.ok((select r->>'error' ~* 'Only the booster who has this job' from (select public.discord_order_action(jb.id('j8'), 'start', '101101101101101101') r) x), 'Discord Start: not on somebody else''s job'); select jb.as_db();
select jb.ok((jb.order('j8')).status = 'pending', 'nothing started');
insert into public.profiles(user_id, display_name) values (jb.u('a01'), 'Orders') on conflict (user_id) do nothing;
update public.profiles set discord_id = '102102102102102102' where user_id = jb.u('a01');
insert into public.team_members(team_id, user_id, role, display_name) values (jb.id('host'), jb.u('a01'), 'admin', 'Orders') on conflict do nothing;
select jb.ok((select (r->>'ok')::boolean from (select public.discord_order_action(jb.id('j8'), 'start', '102102102102102102') r) x), 'an Orders admin can');
select jb.as_db();
select jb.ok((jb.order('j8')).status = 'in_progress' and (jb.order('j8')).assigned_to = jb.u('b01'), 'and keeps the assigned booster');
select jb.new_order('j17');
update public.job_settings set assignment_mode = 'first_come';
select jb.ok((select r->>'error' ~* 'no booster yet' from (select public.discord_order_action(jb.id('j17'), 'start', '101101101101101101') r) x), 'first_come: a free job is taken on the website, not in Discord (50, changed on purpose)');
select jb.as_db();
select jb.ok((jb.order('j17')).assigned_to is null, 'nobody got it');
update public.job_settings set assignment_mode = 'apply';

-- every order's stored stage still equals the computed one
select jb.ok(not exists (select 1 from public.orders o where o.stage is distinct from public.order_stage_of(o)), 'all stages in sync');

rollback;
select 'Job board tests passed' as result;

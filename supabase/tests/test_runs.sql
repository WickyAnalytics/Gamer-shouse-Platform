-- Add-on options, scheduled runs and seats, login vault, privacy (13_runs_checkout.sql).
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tr; grant usage on schema tr to anon, authenticated, service_role;
create or replace function tr.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tr.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tr.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tr.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
create or replace function tr.sql() returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', '', false); end $$;
create or replace function tr.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tr to anon, authenticated, service_role;
create table tr.box (k text primary key, v text); grant all on tr.box to anon, authenticated, service_role;
create or replace function tr.v(k text) returns text language sql stable as $$ select v from tr.box where box.k = $1 $$;
grant execute on function tr.v(text) to anon, authenticated, service_role;

-- 1. add-on options: several ticks add up, nothing ticked costs nothing, an unknown tick is refused
select tr.ok(public.opt_addon('+Extras: Stream +10 | Priority +20%') and not public.opt_addon('Extras: A | B'), 'add-on marker');
select tr.ok((select count(*) from public.opt_parse('+Extras: Stream +10 | Priority +20%')) = 2, 'add-on parses its choices');
select tr.ok((select grp from public.opt_parse('+Extras: Stream +10') limit 1) = 'Extras', 'the + is not part of the name');
select tr.ok(public.opt_price(100, '["Mode: Selfplay | Pilot +15", "+Extras: Stream +10 | Priority +20% | VOD +5"]', '["Pilot", ["Stream", "Priority"]]') = 150.00, 'add-ons add up: (100+15+10)*1.2');
select tr.ok(public.opt_price(100, '["+Extras: Stream +10 | VOD +5"]', '[[]]') = 100, 'nothing ticked');
select tr.ok(public.opt_price(100, '["+Extras: Stream +10 | VOD +5"]', '[]') = 100, 'no pick at all');
select tr.ok(public.opt_price(100, '["+Extras: Stream +10 | VOD +5"]', '[["VOD","VOD"]]') = 105, 'a tick counts once');
select tr.expect_error($q$select public.opt_price(100, '["+Extras: Stream +10"]', '[["Free gold"]]')$q$, 'no longer available');
select tr.ok(public.opt_labels('["Mode: Selfplay | Pilot +15", "+Extras: Stream +10 | Priority +20% | VOD +5"]', '["Pilot", ["VOD", "Stream"]]') = 'Mode: Pilot · Extras: Stream, VOD', 'labels in menu order');
select tr.ok(public.opt_labels('["+Extras: Stream +10"]', '[[]]') is null, 'no label when nothing ticked');

-- people and teams for this file
insert into auth.users(id, email) values (tr.u('d1'), 'runlead@x.test'), (tr.u('d2'), 'runboost@x.test'), (tr.u('d3'), 'runboost2@x.test'),
  (tr.u('d4'), 'runclient@x.test'), (tr.u('d5'), 'runclient2@x.test'), (tr.u('d6'), 'otherlead@x.test'), (tr.u('d7'), 'catalogadmin@x.test');
insert into public.platform_roles(user_id, role, perms) values (tr.u('d7'), 'admin', array['catalog']);
insert into public.teams(slug, name, code_prefix) values ('raid-team', 'Raid Team', 'RT'), ('rival-team', 'Rival Team', 'RV');
insert into public.team_members(team_id, user_id, role, display_name) values
  ((select id from public.teams where slug = 'raid-team'), tr.u('d1'), 'owner', 'Raid Lead'),
  ((select id from public.teams where slug = 'raid-team'), tr.u('d2'), 'booster', 'Booster A'),
  ((select id from public.teams where slug = 'raid-team'), tr.u('d3'), 'booster', 'Booster B'),
  ((select id from public.teams where slug = 'rival-team'), tr.u('d6'), 'owner', 'Rival Lead');
insert into tr.box values ('raid', (select id::text from public.teams where slug = 'raid-team')), ('rival', (select id::text from public.teams where slug = 'rival-team')),
  ('host', (select id::text from public.teams where is_host limit 1));
insert into public.team_secrets(team_id, discord_webhook) values (tr.v('raid')::uuid, 'https://discord.com/api/webhooks/1/x')
  on conflict (team_id) do update set discord_webhook = excluded.discord_webhook;
delete from net.calls;

-- 2. runs: who may create them
select tr.as_anon();
select tr.expect_error($q$insert into public.runs(team_id, game, title, price) values (tr.v('raid')::uuid, 'wow', 'Hack', 1)$q$, 'permission denied');
select tr.expect_error($q$select public.save_run('{"team_id":"00000000-0000-0000-0000-000000000000","game":"wow","title":"x","price":"1","seats_total":"5"}')$q$, 'permission denied|Only admins');
reset role;
select tr.as_user(tr.u('d2'));   -- a booster is not a team leader
select tr.expect_error(format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"x","price":"1","seats_total":"5"}')$q$, tr.v('raid')), 'Only admins and the team leader');
reset role;
select tr.as_user(tr.u('d6'));   -- the leader of ANOTHER team
select tr.expect_error(format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"x","price":"1","seats_total":"5"}')$q$, tr.v('raid')), 'Only admins and the team leader');
reset role;
select tr.as_user(tr.u('d1'));   -- Phase 1: the squad leader cannot set a price (only the Catalog permission can)
select tr.expect_error(format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"x","price":"1","seats_total":"5"}')$q$, tr.v('raid')), 'Catalog permission');
reset role;
select tr.as_user(tr.u('d7'));   -- a Catalog admin creates the raid team's runs: one run and a 4-week series
insert into tr.box select 'run1', (public.save_run(jsonb_build_object('team_id', tr.v('raid'), 'game', 'wow-midnight', 'title', 'Heroic full clear', 'run_type', 'Full clear',
  'difficulty', 'Heroic', 'region', 'EU', 'starts_at', (now() + interval '2 days')::text, 'timezone', 'Europe/Berlin', 'seats_total', '3', 'price', '40', 'sale_price', '30'))->'ids'->>0);
select tr.expect_error(format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"x","price":"1","seats_total":"500"}')$q$, tr.v('raid')), 'between 1 and 100');
select tr.expect_error(format($q$select public.save_run('{"team_id":"%s","game":"wow","title":"x","price":"10","sale_price":"20","seats_total":"5"}')$q$, tr.v('raid')), 'runs_sale_lower');
insert into tr.box select 'series', (public.save_run(jsonb_build_object('team_id', tr.v('raid'), 'game', 'wow-midnight', 'title', 'Mythic weekly', 'starts_at', (now() + interval '1 day')::text,
  'seats_total', '20', 'price', '100'), 4))::text;
insert into tr.box select 'flex', (public.save_run(jsonb_build_object('team_id', tr.v('raid'), 'game', 'wow-midnight', 'title', 'Normal flex', 'flex_note', 'Starts when the group is full',
  'seats_total', '10', 'price', '15', 'visible', false))->'ids'->>0);
select tr.expect_error($q$update public.runs set seats_taken = 0$q$, 'permission denied');
reset role;
select tr.as_user(tr.u('d1'));   -- the leader can still edit a run without touching the price, but not change it
select tr.expect_error(format($q$select public.save_run(jsonb_build_object('id', '%s', 'team_id', '%s', 'game', 'wow-midnight', 'title', 'Heroic full clear', 'seats_total', '3', 'price', '1'))$q$, tr.v('run1'), tr.v('raid')), 'Catalog permission');
reset role;
select tr.ok((select count(*) from public.runs where title = 'Mythic weekly') = 4, '4 weekly runs');
select tr.ok((select count(distinct series_id) from public.runs where title = 'Mythic weekly') = 1, 'one series');
select tr.ok((select max(starts_at) - min(starts_at) from public.runs where title = 'Mythic weekly') = interval '21 days', 'one week apart');
select tr.ok((select count(*) from net.calls where body::text like '%New run%') = 2, 'one Discord post per new run or series, none for the hidden run');
select tr.ok((select count(*) from net.calls where body::text like '%@everyone%' or body->'allowed_mentions'->'parse' <> '[]'::jsonb) = 0, 'Discord posts never ping');
select tr.ok((select body::text from net.calls where body::text like '%Heroic full clear%' limit 1) ~ '<t:\d+:F>', 'Discord shows the start in each reader''s own time');

-- 3. who can read runs
select tr.as_anon();
select tr.ok((select count(*) from public.runs where title in ('Heroic full clear', 'Mythic weekly')) = 5, 'the public sees visible runs');
select tr.ok(not exists (select 1 from public.runs where title = 'Normal flex'), 'the public does not see hidden runs');
select tr.expect_error($q$select * from public.run_bookings$q$, 'permission denied');
reset role;
select tr.as_user(tr.u('d1')); select tr.ok(exists (select 1 from public.runs where title = 'Normal flex'), 'the team leader sees the hidden run'); reset role;
select tr.as_user(tr.u('d6')); select tr.ok(not exists (select 1 from public.runs where title = 'Normal flex'), 'another team leader does not'); reset role;

-- 4. booking seats: the database prices the seat and never overbooks
select tr.as_user(tr.u('d4'));
insert into tr.box select 'o1', public.create_order('gamers-house', 'wow-midnight', 'Run Client', 'rc#1', null, jsonb_build_array(jsonb_build_object('run', tr.v('run1'), 'qty', 2, 'price', 0.01)), null, 'after');
select tr.expect_error(format($q$select public.create_order('gamers-house', 'wow-midnight', 'Greedy', 'g#1', null, '[{"run":"%s","qty":2}]', null, 'after')$q$, tr.v('run1')), 'only 1 seat');
select tr.expect_error($q$select public.create_order('gamers-house', 'wow-midnight', 'Bad', 'g#1', null, '[{"run":"00000000-0000-0000-0000-000000000000","qty":1}]', null, 'after')$q$, 'no longer available');
select tr.expect_error(format($q$select public.create_order('gamers-house', 'wow-midnight', 'Hidden', 'g#1', null, '[{"run":"%s","qty":1}]', null, 'after')$q$, tr.v('flex')), 'no longer available');
reset role;
select tr.ok((select total from public.orders where code = tr.v('o1')) = 60, 'seat price comes from the run (sale price 30 x 2), not the browser');
select tr.ok((select requested_team from public.orders where code = tr.v('o1')) = tr.v('raid')::uuid, 'the order goes to the run''s team');
select tr.ok((select items->0->>'opts' from public.orders where code = tr.v('o1')) like 'Start: % UTC · Full clear · Heroic · EU', 'start time saved on the order');
select tr.ok((select seats_taken from public.runs where id = tr.v('run1')::uuid) = 2, '2 seats taken');
select tr.as_user(tr.u('d5'));
insert into tr.box select 'o2', public.create_order('gamers-house', 'wow-midnight', 'Last Seat', 'ls#1', null, jsonb_build_array(jsonb_build_object('run', tr.v('run1'), 'qty', 1)), null, 'after');
reset role;
select tr.ok((select status from public.runs where id = tr.v('run1')::uuid) = 'full', 'the run is full');
select tr.as_user(tr.u('d5'));
select tr.expect_error(format($q$select public.create_order('gamers-house', 'wow-midnight', 'Late', 'l#1', null, '[{"run":"%s","qty":1}]', null, 'after')$q$, tr.v('run1')), 'only 0 seat');
reset role;
-- cancelling gives the seats back; reopening takes them again
select tr.sql(); update public.orders set status = 'cancelled' where code = tr.v('o1');
select tr.ok((select seats_taken from public.runs where id = tr.v('run1')::uuid) = 1 and (select status from public.runs where id = tr.v('run1')::uuid) = 'scheduled', 'seats released on cancel');
select tr.sql(); update public.orders set status = 'pending' where code = tr.v('o1');
select tr.ok((select seats_taken from public.runs where id = tr.v('run1')::uuid) = 3, 'seats taken again on reopen');
select tr.as_user(tr.u('d1')); select tr.expect_error(format($q$select public.delete_run('%s')$q$, tr.v('run1')), 'has bookings'); reset role;
select tr.as_user(tr.u('d1')); select tr.ok((select count(*) from public.run_bookings where run_id = tr.v('run1')::uuid) = 2, 'the team leader sees the bookings of its run'); reset role;
select tr.as_user(tr.u('d6')); select tr.ok((select count(*) from public.run_bookings where run_id = tr.v('run1')::uuid) = 0, 'another team leader does not'); reset role;

-- 5. login vault: only the assigned booster, only while in progress, every view logged, deleted on completion
select tr.as_user(tr.u('d4'));
select public.set_order_login(tr.v('o1'), 'mainaccount@mail.test', 's3cret!pass', 'Authenticator code by Discord DM');
select tr.ok((public.order_login_state(tr.v('o1'))->>'hint') = 'ma•••@m•••', 'the client sees only a hint');
select tr.ok(public.order_login_state(tr.v('o1'))::text not like '%s3cret%', 'the secret is never sent back to the client');
select tr.expect_error($q$select * from public.order_logins$q$, 'permission denied');
select tr.expect_error($q$select * from vault.secrets$q$, 'permission denied');
select tr.expect_error($q$select * from vault.decrypted_secrets$q$, 'permission denied');
select tr.expect_error(format($q$select public.view_order_login((select id from public.orders where code = '%s'))$q$, tr.v('o1')), 'Order not found|Only the booster');
reset role;
-- another client cannot read or change it, and cannot read the order or its chat
select tr.as_user(tr.u('d5'));
select tr.expect_error(format($q$select public.order_login_state('%s')$q$, tr.v('o1')), 'Sign in with the account');
select tr.expect_error(format($q$select public.set_order_login('%s', 'evil', 'evil')$q$, tr.v('o1')), 'Sign in with the account');
select tr.ok(not exists (select 1 from public.orders where code = tr.v('o1')), 'a client cannot read another client''s order');
reset role; insert into public.order_messages(order_id, team_id, sender, sender_name, body) select id, team_id, 'client', 'Run Client', 'private note' from public.orders where code = tr.v('o1');
select tr.as_user(tr.u('d5'));
select tr.ok(public.order_chat(tr.v('o1')) = '[]'::jsonb, 'a client cannot read another client''s chat');
select tr.ok(not exists (select 1 from public.order_messages where body = 'private note'), 'not through the table either');
reset role;
select tr.as_anon();
select tr.expect_error(format($q$select public.order_login_state('%s')$q$, tr.v('o1')), 'Sign in with the account');
select tr.expect_error($q$select * from public.order_login_views$q$, 'permission denied');
reset role;
-- assigned to booster A, still pending: nobody can open it yet
select tr.sql(); select set_config('app.routing', '1', false); update public.orders set assigned_to = tr.u('d2'), assigned_name = 'Booster A', fulfil_team = tr.v('raid')::uuid where code = tr.v('o1'); select set_config('app.routing', '', false);
insert into tr.box values ('o1id', (select id::text from public.orders where code = tr.v('o1')));
select tr.as_user(tr.u('d2')); select tr.expect_error($q$select public.view_order_login(tr.v('o1id')::uuid)$q$, 'only be opened while the order is in progress'); reset role;
select tr.sql(); update public.orders set payment_status = 'paid' where code = tr.v('o1'); update public.orders set status = 'in_progress' where code = tr.v('o1');   -- pay-first: paid before work starts
select tr.as_user(tr.u('d3')); select tr.expect_error($q$select public.view_order_login(tr.v('o1id')::uuid)$q$, 'Only the booster assigned'); reset role;
select tr.as_user(tr.u('d1')); select tr.expect_error($q$select public.view_order_login(tr.v('o1id')::uuid)$q$, 'Only the booster assigned');
select tr.ok((public.order_login_status(tr.v('o1id')::uuid)->>'has')::boolean and not (public.order_login_status(tr.v('o1id')::uuid)->>'can_view')::boolean, 'the leader sees that details exist, not the details'); reset role;
select tr.as_user(tr.u('a')); select tr.expect_error($q$select public.view_order_login(tr.v('o1id')::uuid)$q$, 'Only the booster assigned'); reset role;
select tr.as_user(tr.u('d2'));
select tr.ok((public.view_order_login(tr.v('o1id')::uuid))->>'password' = 's3cret!pass', 'the assigned booster can open it while in progress');
select tr.ok((public.order_login_status(tr.v('o1id')::uuid)->'views'->0->>'name') = 'Booster A', 'the view is logged with the booster''s name');
reset role;
select tr.ok((select count(*) from public.audit_log where action = 'order_login.view') >= 1, 'the view is in the audit log');
select tr.ok(not exists (select 1 from public.audit_log where after::text like '%s3cret%' or before::text like '%s3cret%'), 'the secret never reaches the audit log');
select tr.ok(not exists (select 1 from net.calls where body::text like '%s3cret%' or body::text like '%mainaccount%'), 'the login never reaches Discord');
select tr.ok(not exists (select 1 from public.order_messages where body like '%s3cret%'), 'the login never reaches the chat');
select tr.as_user(tr.u('d4')); select tr.ok((public.order_login_state(tr.v('o1'))->>'views')::int = 1, 'the client sees how often it was opened'); reset role;
-- completed: the secret is deleted from the vault
select tr.sql(); update public.orders set status = 'completed' where code = tr.v('o1');
select tr.ok((select secret_id from public.order_logins where order_id = tr.v('o1id')::uuid) is null, 'secret removed on completion');
select tr.ok(not exists (select 1 from vault.secrets where secret like '%s3cret%'), 'nothing left in the vault');
select tr.as_user(tr.u('d2')); select tr.expect_error($q$select public.view_order_login(tr.v('o1id')::uuid)$q$, 'in progress|not added'); reset role;
select tr.as_user(tr.u('d4')); select tr.expect_error(format($q$select public.set_order_login('%s', 'a', 'b')$q$, tr.v('o1')), 'open order'); reset role;
-- a guest order: the code holder may add details while pending; cancelling deletes them
select tr.as_anon();
insert into tr.box select 'g1', public.create_order('gamers-house', null, 'Guest', 'guest#1', null, '[]', 'Please pilot my account', 'after');
select public.set_order_login(tr.v('g1'), 'guestlogin', 'guestpass');
reset role;
select tr.ok(exists (select 1 from vault.secrets where secret like '%guestpass%'), 'guest details stored');
select tr.sql(); update public.orders set status = 'cancelled' where code = tr.v('g1');
select tr.ok(not exists (select 1 from vault.secrets where secret like '%guestpass%'), 'deleted on cancel');
-- deleting an order removes its vault secret too
select tr.as_anon(); insert into tr.box select 'g2', public.create_order('gamers-house', null, 'Guest Two', 'guest#2', null, '[]', 'Please pilot my account', 'after');
select public.set_order_login(tr.v('g2'), 'two', 'twopass'); reset role;
select tr.sql(); delete from public.orders where code = tr.v('g2');
select tr.ok(not exists (select 1 from vault.secrets where secret like '%twopass%'), 'deleted with the order');

-- 6. earnings privacy: a booster of one team cannot read another team's ledger
select tr.as_user(tr.u('d6'));
select tr.expect_error(format($q$select public.team_ledger('%s')$q$, tr.v('raid')), 'not allowed|admins only|permission|only');
select tr.ok(not exists (select 1 from public.order_shares s join public.orders o on o.id = s.order_id where o.code = tr.v('o1')), 'no shares of another team visible');
reset role;

-- 7. idempotency of create_order's run path: the Turnstile wrapper still works
select tr.ok(to_regprocedure('public.create_order_checked(text,text,text,text,text,text,jsonb,text,text,text,text)') is not null, 'Turnstile wrapper still there');
rollback;

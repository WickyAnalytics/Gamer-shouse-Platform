-- 52_identity_check_first_access.sql: ID + selfie before the first job or offer, and Legendary boosters first.
-- Local test database only. Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists iv; grant usage on schema iv to anon, authenticated, service_role;
create or replace function iv.ok(c boolean, what text) returns void language plpgsql as $$ begin if c is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function iv.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0052-' || lpad(n, 12, '0'))::uuid $$;
create or replace function iv.me(n text) returns void language plpgsql as $$ begin perform set_config('role', 'none', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', iv.u(n), 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function iv.db() returns void language plpgsql as $$ begin perform set_config('role', 'none', false); perform set_config('request.jwt.claims', '', false); end $$;
create or replace function iv.id(k text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.orders where code = 'IV-' || k $$;
create or replace function iv.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select o from public.orders o where code = 'IV-' || k $$;
create or replace function iv.st(n text) returns text language sql stable security definer set search_path = public as $$ select public.identity_state(iv.u(n)) $$;
create or replace function iv.bell(who text, k text) returns integer language sql stable security definer set search_path = public as $$ select count(*)::int from public.notifications where user_id = iv.u(who) and kind = k $$;
create or replace function iv.fails(what text, q text, want text) returns void language plpgsql as $$ begin
  begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception '%: wanted /%/ but got: %', what, want, sqlerrm; end;
  raise exception '%: it worked, wanted /%/', what, want; end $$;
-- an order that is paid now (or some minutes ago)
create or replace function iv.new(k text, ago int default 0) returns void language plpgsql security definer set search_path = public as $$ begin
  insert into public.orders(code, team_id, game, game_name, customer_name, email, items, total, payment_status)
    select 'IV-' || k, id, 'wow', 'World of Warcraft', 'Client', 'c@iv.test', '[{"title":"Raid","qty":1,"price":100}]', 100, 'unpaid' from public.teams where is_host;
  update public.orders set payment_status = 'paid' where code = 'IV-' || k;
  if ago > 0 then alter table public.orders disable trigger user; update public.orders set paid_at = now() - make_interval(mins => ago) where code = 'IV-' || k; alter table public.orders enable trigger user; end if;
end $$;
create or replace function iv.sees(k text) returns boolean language sql as $$ select exists (select 1 from jsonb_array_elements(public.job_board()->'jobs') j where j->>'id' = iv.id(k)::text) $$;
-- upload through the real storage rules
create or replace function iv.up(p text) returns text language sql as $$ insert into storage.objects(bucket_id, name) values ('id-checks', p) returning name $$;
create or replace function iv.send(who text, nm text default 'Bora Booster', adult text default 'true') returns text language sql immutable as $$
  select format('select public.identity_submit(%L, ''Egypt'', ''passport'', array[%L], %L, %s)', nm, iv.u(who) || '/doc/a.jpg', iv.u(who) || '/selfie/b.jpg', adult) $$;
grant execute on all functions in schema iv to anon, authenticated, service_role;
grant usage on schema storage to authenticated; grant insert, select, delete on storage.objects to authenticated;

-- b1 old booster (here before) · b2 new Pro · b3 Legendary · b4 Elite · a1 Orders + Payments admin · a2 Members admin · a3 Members admin who boosts · c1 client · 5e seller
insert into auth.users(id, email, email_confirmed_at) select iv.u(x), x || '@iv.test', now() from unnest(array['b1', 'b2', 'b3', 'b4', 'a1', 'a2', 'a3', 'c1', '5e']) x;
insert into public.platform_roles(user_id, role, perms) values (iv.u('a1'), 'admin', array['orders', 'payments', 'settings']), (iv.u('a2'), 'admin', array['users']), (iv.u('a3'), 'admin', array['users']);
insert into public.team_members(team_id, user_id, role, display_name) select t.id, iv.u('b1'), 'booster', 'Booster b1' from public.teams t where t.is_host;

-- ═══ 1. the first run exempts the people of today, a second run nobody ═══
delete from public.identity_checks; delete from public.identity_settings;
\ir ../52_identity_check_first_access.sql
select iv.ok(iv.st('b1') = 'exempt' and iv.st('a1') = 'exempt', 'old booster and admins are exempt');
delete from public.notifications;
insert into public.team_members(team_id, user_id, role, display_name) select t.id, iv.u(x), 'booster', 'Booster ' || x from public.teams t, unnest(array['b2', 'b3', 'b4', 'a3']) x where t.is_host;
delete from public.identity_checks where user_id = iv.u('a3');
\ir ../52_identity_check_first_access.sql
select iv.ok(iv.st('b2') = 'none', 'a new booster is not exempt, also after a second run');
select iv.ok(iv.bell('b2', 'identity_needed') = 1 and iv.bell('b1', 'identity_needed') = 0, 'the new booster is told');
insert into public.booster_profiles(user_id, slug, display_name, games) select iv.u(x), 'iv-' || x, 'Booster ' || x, array['wow'] from unnest(array['b1', 'b2', 'b3', 'b4']) x;
update public.job_settings set assignment_mode = 'apply', max_active_jobs = 20, first_access_minutes = 0;

-- ═══ 2. no job without it, whoever gives it ═══
select iv.new('A');
select iv.me('b2'); select iv.ok(public.job_board()->>'identity' = 'none' and iv.sees('A'), 'sees the job');
select iv.fails('apply', format('select public.apply_for_job(%L)', iv.id('A')), 'Verify your identity');
select iv.fails('custom link', 'select public.custom_offer_create(''My service'', null, ''wow'', 20)', 'Verify your identity');
select iv.me('a1'); select iv.fails('an admin assigns', format('select public.admin_assign(%L, %L, ''please'')', iv.id('A'), iv.u('b2')), 'not verified');
select iv.fails('by hand', format('update public.orders set assigned_to = %L where id = %L', iv.u('b2'), iv.id('A')), 'not verified');
select public.admin_assign(iv.id('A'), iv.u('b1'), 'exempt');
select iv.db(); select iv.ok((iv.o('A')).status = 'in_progress', 'an exempt booster works as before');

-- ═══ 3. the photos ═══
select iv.me('c1'); select iv.fails('a client uploads', format('select iv.up(%L)', iv.u('c1') || '/doc/a.jpg'), 'row-level security'); select iv.fails('a client sends', iv.send('c1'), 'Only boosters and sellers');
select iv.me('b1'); select iv.fails('exempt: no upload', format('select iv.up(%L)', iv.u('b1') || '/doc/a.jpg'), 'row-level security'); select iv.fails('exempt: nothing to send', iv.send('b1'), 'don.t need');
select iv.me('b2');
select iv.fails('folder of somebody else', format('select iv.up(%L)', iv.u('b3') || '/doc/a.jpg'), 'row-level security');
select iv.fails('another folder', format('select iv.up(%L)', iv.u('b2') || '/x/a.jpg'), 'row-level security');
select iv.fails('nothing uploaded', iv.send('b2'), 'upload not found');
insert into storage.objects(bucket_id, name) values ('id-checks', iv.u('b2') || '/doc/a.jpg'), ('id-checks', iv.u('b2') || '/selfie/b.jpg'), ('id-checks', iv.u('b2') || '/doc/extra.jpg');
select iv.ok((select count(*) from storage.objects where bucket_id = 'id-checks') = 0, 'nobody reads back what they sent');
select iv.fails('under 18', iv.send('b2', 'Bora Booster', 'false'), '18 or older'); select iv.fails('one word', iv.send('b2', 'Bora'), 'full name');
select iv.fails('photos of somebody else', format('select public.identity_submit(''Bora Booster'', ''Egypt'', ''passport'', array[%L], %L, true)', iv.u('b3') || '/doc/a.jpg', iv.u('b2') || '/selfie/b.jpg'), 'not yours');
select iv.fails('no selfie', format('select public.identity_submit(''Bora Booster'', ''Egypt'', ''passport'', array[%L], null, true)', iv.u('b2') || '/doc/a.jpg'), 'selfie');
select iv.db(); delete from public.notifications; select iv.me('b2');
do $$ begin execute iv.send('b2'); end $$;
select iv.ok(public.my_identity()->>'state' = 'pending', 'waiting'); select iv.fails('twice', iv.send('b2'), 'already sent');
select iv.fails('no more uploads while it waits', format('select iv.up(%L)', iv.u('b2') || '/doc/late.jpg'), 'row-level security');
select iv.fails('still no job', format('select public.apply_for_job(%L)', iv.id('A')), 'Verify your identity');
select iv.db(); select iv.ok(iv.bell('a2', 'identity_sent') = 1 and iv.bell('a1', 'identity_sent') = 0, 'the Members admin is told, an Orders admin is not');
select iv.ok(not exists (select 1 from public.notifications where kind = 'identity_sent' and body ~* 'bora|egypt|b2@'), 'the message holds no personal data');

-- ═══ 4. who may look and decide ═══
do $$ declare w text; begin foreach w in array array['a1', 'b1', 'b2', 'c1'] loop
  perform iv.me(w);
  perform iv.ok((select count(*) from storage.objects where bucket_id = 'id-checks') = 0, w || ' reads photos');
  delete from storage.objects where bucket_id = 'id-checks';
  perform iv.fails(w || ' list', 'select public.identity_list()', 'Members permission'); perform iv.fails(w || ' open', format('select public.identity_open(%L)', iv.u('b2')), 'Members permission');
  perform iv.fails(w || ' decide', format('select public.identity_decide(%L, true)', iv.u('b2')), 'Members permission'); perform iv.fails(w || ' ask', format('select public.identity_ask(%L, ''because so'')', iv.u('b1')), 'Members permission');
  perform iv.fails(w || ' switch', 'select public.identity_require(false)', 'Only the owner'); perform iv.fails(w || ' table', 'select * from public.identity_checks', 'permission denied');
end loop; end $$;
select iv.db(); select iv.ok((select count(*) from storage.objects where bucket_id = 'id-checks') = 3, 'nothing was deleted');
set role anon; select iv.fails('visitor', 'select public.my_identity()', 'permission denied'); reset role;
select iv.me('a2'); select iv.fails('a Members admin cannot switch it off', 'select public.identity_require(false)', 'Only the owner');
select iv.ok(jsonb_array_length(public.identity_list()->'pending') = 1 and public.identity_list()->'pending'->0->>'real_name' = 'Bora Booster' and not (public.identity_list()->'pending'->0 ? 'doc_paths'), 'the list: name, no photo paths');
select iv.ok(jsonb_array_length(public.identity_open(iv.u('b2'))->'docs') = 1, 'opens the photos');
delete from storage.objects where bucket_id = 'id-checks' and name = iv.u('b2') || '/doc/a.jpg';
select iv.ok((select count(*) from storage.objects where bucket_id = 'id-checks' and name like '%/doc/a.jpg') = 1, 'photos of a waiting check can not be deleted');
select iv.fails('refuse without a reason', format('select public.identity_decide(%L, false)', iv.u('b2')), 'Write why');
select iv.ok(cardinality(public.identity_decide(iv.u('b2'), false, 'the photo is too dark')) = 2, 'refused: two photos to delete');
select iv.ok(jsonb_array_length(public.identity_list()->'files_left') = 3, 'the page finds all three files, also the one that was never sent');
delete from storage.objects where bucket_id = 'id-checks'; select iv.ok((select count(*) from storage.objects where bucket_id = 'id-checks') = 0, 'and deletes them');
select iv.db(); select iv.ok((select doc_paths is null and selfie_path is null and status = 'refused' from public.identity_checks where user_id = iv.u('b2')), 'no paths are kept');
select iv.ok((select count(*) from public.audit_log where action = 'identity.opened' and target_id = iv.u('b2')::text) = 1, 'the look is in the audit log');
-- again, approved
select iv.me('b2'); select iv.ok(public.my_identity()->>'note' = 'the photo is too dark', 'reads why');
insert into storage.objects(bucket_id, name) values ('id-checks', iv.u('b2') || '/doc/a.jpg'), ('id-checks', iv.u('b2') || '/selfie/b.jpg');
do $$ begin execute iv.send('b2'); end $$;
select iv.me('a2'); select public.identity_decide(iv.u('b2'), true); select iv.fails('decide twice', format('select public.identity_decide(%L, true)', iv.u('b2')), 'not waiting');
select iv.db(); select iv.new('B'); select iv.me('b2'); select public.apply_for_job(iv.id('B')); select public.custom_offer_create('My service', null, 'wow', 20);
select iv.ok(public.my_identity()->>'state' = 'verified', 'verified: applies and makes links');
-- nobody decides about themselves
select iv.me('a3'); insert into storage.objects(bucket_id, name) values ('id-checks', iv.u('a3') || '/doc/a.jpg'), ('id-checks', iv.u('a3') || '/selfie/b.jpg'); do $$ begin execute iv.send('a3', 'Ada Admin'); end $$;
select iv.fails('own check', format('select public.identity_decide(%L, true)', iv.u('a3')), 'Another admin'); select iv.fails('own photos', format('select public.identity_open(%L)', iv.u('a3')), 'Another admin');
-- ask an exempt booster
select iv.me('a2'); select public.identity_ask(iv.u('b1'), 'a client complained'); select iv.db(); select iv.new('C');
select iv.me('b1'); select iv.fails('asked: no new job', format('select public.apply_for_job(%L)', iv.id('C')), 'Verify your identity');
select iv.db(); select iv.ok((iv.o('A')).assigned_to = iv.u('b1') and (iv.o('A')).status = 'in_progress', 'the running job stays theirs');

-- ═══ 5. sellers ═══
insert into public.market_games(slug, name, active) values ('iv-game', 'IV Game', true) on conflict do nothing;
insert into public.market_categories(id, game, name, kind, active) select iv.u('ca'), 'iv-game', 'Coins', kind, true from (select coalesce((select kind from public.market_categories limit 1), 'currency') as kind) k;
insert into public.sellers(user_id, display_name, slug) values (iv.u('5e'), 'Sam Seller', 'iv-sam');
create or replace function iv.offer(st text) returns text language sql as $$ select format('select public.seller_save_listing(null, %L, ''Gold coins'', null, 5, 10, 1, null, null, null, %L)', iv.u('ca'), st) $$; grant execute on function iv.offer(text) to authenticated;
select iv.me('5e'); select iv.fails('a live offer', iv.offer('active'), 'Verify your identity');
do $$ begin execute iv.offer('paused'); end $$;
select iv.db(); update public.market_listings set status = 'active' where seller_id = iv.u('5e');
select iv.ok(not (select public.market_listing_live(l) from public.market_listings l where seller_id = iv.u('5e')), 'an offer of an unverified seller does not show');
insert into public.identity_checks(user_id, status) values (iv.u('5e'), 'verified'); select iv.ok((select public.market_listing_live(l) from public.market_listings l where seller_id = iv.u('5e')), 'verified: it shows');

-- ═══ 6. Legendary first ═══
insert into public.identity_checks(user_id, status) values (iv.u('b4'), 'verified');
insert into public.booster_ranks(user_id, rank) values (iv.u('b3'), 'legendary'), (iv.u('b4'), 'elite');
select iv.me('a1'); select iv.fails('minutes', 'select public.job_first_access_save(500)', '0 to 120'); select iv.ok((public.job_first_access_save(10)->>'first_access_minutes')::int = 10, 'saved');
select iv.me('b2'); select iv.fails('a booster changes it', 'select public.job_first_access_save(0)', 'Settings permission');
-- the only Legendary booster is not verified: nobody waits
select iv.db(); select iv.new('L0'); select iv.me('b4'); select iv.ok(iv.sees('L0'), 'no Legendary booster can take it: open at once');
select iv.db(); insert into public.identity_checks(user_id, status) values (iv.u('b3'), 'verified'); delete from public.notifications;
select iv.new('L1');
select iv.me('b3'); select iv.ok(iv.sees('L1'), 'Legendary sees it'); select iv.ok((public.my_notifications()->>'unread')::int = 1, 'and hears about it');
select iv.me('b4'); select iv.ok(not iv.sees('L1'), 'Elite does not yet'); select iv.ok((public.my_notifications()->>'unread')::int = 0 and public.my_notifications()->'items' = '[]'::jsonb, 'and hears nothing yet');
select iv.fails('Elite takes it early', format('select public.apply_for_job(%L)', iv.id('L1')), 'Legendary boosters get'); select iv.fails('with Start', format('select public.start_job(%L)', iv.id('L1')), 'Legendary boosters get');
select public.notifications_read(null); select iv.me('b2'); select iv.ok(not iv.sees('L1'), 'nor Pro');
select iv.db(); select iv.ok((select read_at is null and created_at = now() + interval '10 minutes' from public.notifications where user_id = iv.u('b4') and kind = 'job_open'), 'the bell for the others is set for 10 minutes later, and "mark all read" leaves it');
-- after 10 minutes
select iv.new('L2', 11); select iv.me('b4'); select iv.ok(iv.sees('L2'), 'after 10 minutes everybody sees it'); select public.apply_for_job(iv.id('L2'));
-- taken early: the others are not told
select iv.me('b3'); select public.apply_for_job(iv.id('L1')); select iv.db();
select iv.ok((iv.o('L1')).assigned_to = iv.u('b3') and not exists (select 1 from public.notifications where order_id = iv.id('L1') and kind = 'job_open' and created_at > now()), 'taken: the later bells are gone');
-- Legendary has no room: open for everybody
update public.booster_profiles set max_active_jobs = 1 where user_id = iv.u('b3'); select iv.new('L3'); select iv.me('b4'); select iv.ok(iv.sees('L3'), 'no Legendary booster has room: open at once');
-- off
select iv.db(); update public.booster_profiles set max_active_jobs = null where user_id = iv.u('b3'); update public.job_settings set first_access_minutes = 0; select iv.new('L4'); select iv.me('b4'); select iv.ok(iv.sees('L4'), '0 = off');
select iv.db();
rollback;
select 'identity ok' as result;

-- 43_ranks_and_custom_links.sql: Pro, Elite and Legendary ranks, and custom service links with a fixed 70/30 split.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists bm; grant usage on schema bm to anon, authenticated, service_role;
create table bm.box (k text primary key, v text); grant all on bm.box to anon, authenticated, service_role;
create or replace function bm.id(k text) returns uuid language sql stable as $$ select v::uuid from bm.box where box.k = $1 $$;
create or replace function bm.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function bm.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function bm.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function bm.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function bm.fails(q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception 'expected /%/ got: %', want, sqlerrm; end; raise exception 'expected /%/ but it worked: %', want, q; end $$;
create or replace function bm.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select * from public.orders where id = bm.id(k) $$;
-- job_earnings is internal (the job board calls it): read it as the signed-in person
create or replace function bm.see(k text) returns numeric language sql stable security definer set search_path = public as $q$ select public.job_earnings(o) from public.orders o where o.id = bm.id(k) $q$;
create or replace function bm.earn(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'booster' and kind <> 'payout' $$;
create or replace function bm.house(k text) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.ledger_entries where order_id = bm.id(k) and account = 'house' $$;
grant execute on all functions in schema bm to anon, authenticated, service_role;


create or replace function bm.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, false); set local role anon; end $$;
create or replace function bm.tok(k text) returns text language sql stable as $$ select v from bm.box where box.k = $1 $$;
create or replace function bm.oid(t text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.custom_offers where token = $1 $$;
grant execute on function bm.oid(text) to anon, authenticated, service_role;
grant execute on function bm.as_anon(), bm.tok(text) to anon, authenticated, service_role;

-- b01 booster · b02 booster who becomes Legendary · c01 not a booster · a01 owner · a93 Orders only
insert into auth.users(id, email, email_confirmed_at) select bm.u(x), x || '@bm.test', now() from unnest(array['b01', 'b02', 'c01', 'a01', 'a93']) x;
insert into public.platform_roles(user_id, role, perms, preset) values (bm.u('a01'), 'owner', '{}', null), (bm.u('a93'), 'admin', array['orders'], null);
insert into bm.box select 'host', id::text from public.teams where is_host;
insert into public.team_members(team_id, user_id, role, display_name) values (bm.id('host'), bm.u('b01'), 'booster', 'Normal'), (bm.id('host'), bm.u('b02'), 'booster', 'Top');
update public.job_settings set gate_start = now() - interval '30 days';
create or replace function bm.order(k text, pay text default 'paid', total numeric default 100) returns void language plpgsql as $$
begin
  insert into public.orders(code, team_id, game, game_name, customer_name, items, total, payment_status)
  values ('RK-' || upper(k) || '000', bm.id('host'), 'wow', 'World of Warcraft', 'Client', '[{"title":"Raid","qty":1,"price":100}]', total, pay);
  insert into bm.box select k, id::text from public.orders where code = 'RK-' || upper(k) || '000';
end $$;

-- ═══ A. ranks ═══
select bm.ok(public.booster_rank_of(bm.u('b01')) = 'pro', 'everyone starts as Pro');
select bm.as_user(bm.u('b01'));
select bm.ok((public.my_booster_rank()->>'rank') = 'pro' and (public.my_booster_rank()->>'percent')::numeric = 60, 'Pro sees 60');
select bm.fails($q$select public.booster_rank_set(bm.u('b01'), 'legendary')$q$, 'Payouts or Teams');
select bm.as_user(bm.u('a93'));
select bm.fails($q$select public.booster_rank_set(bm.u('b02'), 'legendary')$q$, 'Payouts or Teams');
select bm.as_user(bm.u('a01'));
select bm.fails($q$select public.booster_rank_set(bm.u('c01'), 'elite')$q$, 'not a booster');
select bm.fails($q$select public.booster_rank_set(bm.u('b02'), 'gold')$q$, 'Pro, Elite or Legendary');
select public.booster_rank_set(bm.u('b02'), 'elite');
select bm.as_db();
select bm.ok(public.booster_rank_of(bm.u('b02')) = 'elite', 'Elite saved');
select bm.ok((select count(*) from public.notifications where user_id = bm.u('b02') and kind = 'rank') = 1, 'the booster is told');
select bm.order('e'); update public.orders set assigned_to = bm.u('b02') where id = bm.id('e');
select bm.ok((bm.o('e')).share_percent = 60 and (bm.o('e')).house_percent = 40, 'Elite is 60');
select bm.as_user(bm.u('a01')); select public.booster_rank_set(bm.u('b02'), 'legendary'); select bm.as_db();
select bm.order('l'); update public.orders set assigned_to = bm.u('b02') where id = bm.id('l');
select bm.ok((bm.o('l')).share_percent = 65 and (bm.o('l')).house_percent = 35, 'Legendary is 65');
select bm.ok((bm.o('e')).share_percent = 60, 'an order paid earlier keeps its share');
-- the Legendary percent is a setting (Settings), and an own share still beats the rank
select bm.as_user(bm.u('a93'));
select bm.fails($q$select public.booster_legendary_share_save(70)$q$, 'Settings');
select bm.as_user(bm.u('a01'));
select public.booster_legendary_share_save(66);
select public.booster_share_set(bm.u('b02'), 50);
select bm.as_db();
select bm.order('o'); update public.orders set assigned_to = bm.u('b02') where id = bm.id('o');
select bm.ok((bm.o('o')).share_percent = 50, 'an own share beats the rank');
select bm.as_user(bm.u('a01')); select public.booster_share_set(bm.u('b02'), null); select bm.as_db();
select bm.order('o2'); update public.orders set assigned_to = bm.u('b02') where id = bm.id('o2');
select bm.ok((bm.o('o2')).share_percent = 66, 'back to the rank share, with the new Legendary percent');
select bm.as_user(bm.u('a01'));
select bm.ok((public.booster_shares_admin()->>'legendary_percent') = '66', 'the Legendary percent shows');
select bm.ok((select (b->>'rank') = 'legendary' from jsonb_array_elements(public.booster_shares_admin()->'boosters') b where b->>'name' = 'Top'), 'the admin list shows ranks');
select bm.as_db();

-- ═══ B. custom links ═══
select bm.as_user(bm.u('c01'));
select bm.fails($q$select public.custom_offer_create('Hello', null, null, 20)$q$, 'Only boosters');
select bm.as_user(bm.u('b01'));
select bm.fails($q$select public.custom_offer_create('Hi', null, null, 20)$q$, 'title');
select bm.fails($q$select public.custom_offer_create('Two raids', null, null, 0.5)$q$, 'price');
select bm.fails($q$select public.custom_offer_create('Two raids', null, null, 6000)$q$, 'price');
select bm.fails($q$select public.custom_offer_create('Two raids', null, null, null)$q$, 'price');
insert into bm.box select 'tok1', public.custom_offer_create('Two raids and a mount', 'Dragon isles, one evening', 'World of Warcraft', 50)->>'token';
select bm.as_db();
select bm.ok(char_length(bm.tok('tok1')) = 32, 'a 32 letter token');

-- the client (not signed in) looks at the link and says yes
select bm.as_anon();
select bm.ok((public.custom_offer_public(bm.tok('tok1'))->>'state') = 'open' and (public.custom_offer_public(bm.tok('tok1'))->>'price')::numeric = 50
  and (public.custom_offer_public(bm.tok('tok1'))->>'booster') = 'Normal' and public.custom_offer_public('short') is null, 'the page data, and nothing for a made-up token');
select bm.fails($q$select public.custom_offer_accept('nothexnothexnothexnothexnothex12', 'Sam', 'sam#1', null)$q$, 'not valid');
select bm.fails($q$select public.custom_offer_accept(bm.tok('tok1'), '', 'sam#1', null)$q$, 'name');
select bm.fails($q$select public.custom_offer_accept(bm.tok('tok1'), 'Sam', '', '')$q$, 'Discord username or an email');
select bm.fails($q$select public.custom_offers_mine()$q$, 'permission denied');
insert into bm.box select 'code1', public.custom_offer_accept(bm.tok('tok1'), 'Sam', 'sam#1', null);
select bm.fails($q$select public.custom_offer_accept(bm.tok('tok1'), 'Sam', 'sam#1', null)$q$, 'already used');
select bm.as_db();
insert into bm.box select 'c1', id::text from public.orders where code = bm.tok('code1');
select bm.ok((bm.o('c1')).total = 50 and (bm.o('c1')).payment_status = 'unpaid' and (bm.o('c1')).assigned_to = bm.u('b01')
  and (bm.o('c1')).house_percent = 30 and (bm.o('c1')).share_percent = 70 and (bm.o('c1')).source = 'Custom link', 'order: 50, unpaid, assigned, 70/30');
select bm.ok((bm.o('c1')).items->0->>'title' = 'Two raids and a mount', 'the title is on the order');
select bm.ok((select count(*) from public.notifications where user_id = bm.u('b01') and kind = 'custom_link') = 1, 'the booster is told');
select bm.ok((select status from public.custom_offers where token = bm.tok('tok1')) = 'taken', 'the link is used up');
-- paying does not change the fixed split
update public.orders set payment_status = 'paid' where id = bm.id('c1');
select bm.ok((bm.o('c1')).house_percent = 30 and (bm.o('c1')).share_percent = 70, 'still 70/30 after payment');
-- a Legendary booster gets 70 on a custom link too, not 66
select bm.as_user(bm.u('b02'));
insert into bm.box select 'tok2', public.custom_offer_create('Legendary job', null, null, 200)->>'token';
select bm.as_anon();
insert into bm.box select 'code2', public.custom_offer_accept(bm.tok('tok2'), 'Kim', null, 'kim@example.com');
select bm.as_db();
insert into bm.box select 'c2', id::text from public.orders where code = bm.tok('code2');
update public.orders set payment_status = 'paid' where id = bm.id('c2');
select bm.ok((bm.o('c2')).share_percent = 70 and (bm.o('c2')).house_percent = 30, 'Legendary booster: custom links are still 70');
-- an admin moving the order to another booster keeps 70/30
update public.orders set assigned_to = bm.u('b01') where id = bm.id('c2');
select bm.ok((bm.o('c2')).share_percent = 70 and (bm.o('c2')).house_percent = 30, 'reassigned: still 70/30');
-- finished: the ledger follows the split
update public.orders set status = 'in_progress' where id = bm.id('c2');
insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, checked, checked_at) values (bm.id('c2'), bm.u('b01'), 'b01', 'checked', now(), true, now());
update public.orders set status = 'completed' where id = bm.id('c2');
select bm.ok(bm.earn('c2') = 140 and bm.house('c2') = 60, 'ledger: 140 to the booster, 60 to the site');

-- the booster's own list, cancel, expiry
select bm.as_user(bm.u('b01'));
select bm.ok((select count(*) from jsonb_array_elements(public.custom_offers_mine())) = 1 and (public.custom_offers_mine()->0->>'status') = 'taken'
  and (public.custom_offers_mine()->0->>'order_ref') like 'J-%' and position(bm.tok('code1') in public.custom_offers_mine()::text) = 0, 'my links');
insert into bm.box select 'tok3', public.custom_offer_create('Cancel me', null, null, 10)->>'token';
select bm.ok((select count(*) from jsonb_array_elements(public.custom_offers_mine())) = 2, 'a new link is listed');
select bm.as_user(bm.u('b02'));
select bm.fails($q$select public.custom_offer_cancel(bm.oid(bm.tok('tok3')))$q$, 'no longer be cancelled');
select bm.as_user(bm.u('b01'));
select public.custom_offer_cancel(bm.oid(bm.tok('tok3')));
select bm.fails($q$select public.custom_offer_cancel(bm.oid(bm.tok('tok3')))$q$, 'no longer be cancelled');
insert into bm.box select 'tok5', public.custom_offer_create('Old link', null, null, 10)->>'token';
select bm.as_db();
update public.custom_offers set expires_at = now() - interval '1 minute' where token = bm.tok('tok5');
select bm.as_anon();
select bm.ok((public.custom_offer_public(bm.tok('tok3'))->>'state') = 'cancelled', 'cancelled shows as cancelled');
select bm.fails($q$select public.custom_offer_accept(bm.tok('tok3'), 'Sam', 'sam#1', null)$q$, 'no longer open');
select bm.ok((public.custom_offer_public(bm.tok('tok5'))->>'state') = 'expired', 'expired');
select bm.fails($q$select public.custom_offer_accept(bm.tok('tok5'), 'Sam', 'sam#1', null)$q$, 'no longer open');
select bm.as_db();
rollback;

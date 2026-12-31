-- Phase 9 (34_privacy.sql): a plain booster sees only their own orders and shares in the Team hub, and can add
-- themselves only to their own orders. Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists pv; grant usage on schema pv to anon, authenticated, service_role;
create table pv.box (k text primary key, v text); grant all on pv.box to anon, authenticated, service_role;
create or replace function pv.id(k text) returns uuid language sql stable as $$ select v::uuid from pv.box where box.k = $1 $$;
create or replace function pv.put(k text, v text) returns void language sql as $$ insert into pv.box values (k, v) on conflict (k) do update set v = excluded.v $$;
create or replace function pv.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function pv.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function pv.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function pv.as_db() returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false); end $$;
create or replace function pv.fails(q text, want text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm !~* want then raise exception 'expected /%/ but got: %', want, sqlerrm; end if; return;
  end;
  raise exception 'expected /%/ but it worked: %', want, q;
end $$;
-- the ledger row of one order as the signed-in person sees it (null = hidden)
create or replace function pv.row(k text) returns jsonb language sql stable as $$
  select x from jsonb_array_elements(public.team_ledger(pv.id('host'))) x where x->>'id' = pv.id(k)::text $$;
grant execute on all functions in schema pv to anon, authenticated, service_role;

-- c11, c12 boosters · c13 team admin
insert into auth.users(id, email, email_confirmed_at) values (pv.u('c11'), 'p1@x.test', now()), (pv.u('c12'), 'p2@x.test', now()), (pv.u('c13'), 'p3@x.test', now());
select pv.put('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values
  (pv.id('host'), pv.u('c11'), 'booster', 'Priv One'), (pv.id('host'), pv.u('c12'), 'booster', 'Priv Two'), (pv.id('host'), pv.u('c13'), 'admin', 'Priv Admin');
insert into public.boosters(team_id, user_id, name, active)
  select pv.id('host'), u, n, true from (values (pv.u('c11'), 'Priv One'), (pv.u('c12'), 'Priv Two')) v(u, n)
  where not exists (select 1 from public.boosters b where b.team_id = pv.id('host') and b.user_id = v.u);
select pv.put('b1', (select id::text from public.boosters where user_id = pv.u('c11') and team_id = pv.id('host')));
select pv.put('b2', (select id::text from public.boosters where user_id = pv.u('c12') and team_id = pv.id('host')));

insert into public.orders(code, team_id, game, game_name, customer_name, notes, items, total, payment_status, status, assigned_to)
values ('PV-ONE00000', pv.id('host'), 'wow', 'World of Warcraft', 'Client One', 'note one', '[{"title":"Raid","qty":1,"price":50}]', 50, 'paid', 'in_progress', pv.u('c11')),
       ('PV-TWO00000', pv.id('host'), 'wow', 'World of Warcraft', 'Client Two', 'note two', '[{"title":"Raid","qty":1,"price":60}]', 60, 'paid', 'in_progress', pv.u('c12'));
select pv.put('o1', (select id::text from public.orders where code = 'PV-ONE00000'));
select pv.put('o2', (select id::text from public.orders where code = 'PV-TWO00000'));
insert into public.order_shares(order_id, booster_id, done) values (pv.id('o2'), pv.id('b2'), 1);

-- A. 47 (changed on purpose): the Team hub is closed for boosters; My jobs shows their own job, without the client's data
select pv.as_user(pv.u('c11'));
select pv.fails(format('select public.team_ledger(%L)', pv.id('host')), 'Not allowed');
select pv.fails(format('select public.team_balances(%L)', pv.id('host')), 'Not allowed');
select pv.fails(format('select public.team_batches(%L)', pv.id('host')), 'Not allowed');
select pv.ok(jsonb_array_length(public.my_jobs()) = 1 and (public.my_jobs()->0->>'id')::uuid = pv.id('o1'), 'only their own job');
select pv.ok(public.my_jobs()::text !~ 'Client One|Client Two|PV-ONE|"total"|"email"', 'no full name, code or total');
select pv.ok(not exists (select 1 from public.orders) and not exists (select 1 from public.order_shares where booster_id = pv.id('b2')), 'no order rows, no other share rows');

-- B. cannot add themselves to someone else's order
select pv.fails(format('select public.join_order(%L, 1)', pv.id('o2')), 'not assigned to you');
select public.join_order(pv.id('o1'), 1);

-- C. an admin adds a helper: the helper may report runs, and still reads no order row
select pv.as_db();
insert into public.order_shares(order_id, booster_id, done) values (pv.id('o2'), pv.id('b1'), 0);
select pv.as_user(pv.u('c11'));
select public.join_order(pv.id('o2'), 2);
select pv.ok(not exists (select 1 from public.orders where id = pv.id('o2')), 'a helper reads no order row');

-- D. 48 (changed on purpose): the team leader sees every order and share in the hub, but no order row, client or price
select pv.as_user(pv.u('c13'));
select pv.ok(pv.row('o1') is not null and pv.row('o2') is not null, 'admin sees all orders');
select pv.ok(jsonb_array_length(pv.row('o2')->'shares') = 2, 'admin sees all shares');
select pv.ok(not exists (select 1 from public.orders) and not exists (select 1 from public.order_shares), 'no order rows and no share rows');
select pv.ok(public.team_ledger(pv.id('host'))::text !~ 'Client One|Client Two|PV-ONE' and jsonb_typeof(pv.row('o2')->'total') = 'null', 'no client name, code or price');
select pv.as_db();
rollback;

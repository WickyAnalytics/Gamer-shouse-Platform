-- Phase 1 (23_archive_only.sql, 25_admin_order_rpcs.sql): archive instead of delete, a team with history is kept, and every admin
-- change to an order goes through a checked function. `ok` = it works and changes at least one row, `ok0` = no error but no row
-- changed, anything else = a regex the error message must match. Local test database only (see run.sh); rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists ao; grant usage on schema ao to anon, authenticated, service_role;
create table ao.box (k text primary key, v text); grant all on ao.box to anon, authenticated, service_role;
create or replace function ao.v(k text) returns text language sql stable as $$ select v from ao.box where box.k = $1 $$;
create or replace function ao.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
create or replace function ao.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function ao.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function ao.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; end $$;
-- run q as the current role and compare with want (see the top of the file)
create or replace function ao.expect(lbl text, q text, want text) returns void language plpgsql as $$
declare n bigint; msg text;
begin
  begin execute q; get diagnostics n = row_count;
  exception when others then
    msg := sqlerrm;
    if want in ('ok', 'ok0') then raise exception 'EXPECTED success but got an error [%]: %', lbl, msg; end if;
    if msg ~* want then return; end if;
    raise exception 'EXPECTED error /%/ but got [%]: %', want, lbl, msg;
  end;
  if want = 'ok' and n < 1 then raise exception 'EXPECTED a changed row but nothing changed [%]', lbl; end if;
  if want = 'ok0' and n <> 0 then raise exception 'EXPECTED no row to change but % did [%]', n, lbl; end if;
  if want not in ('ok', 'ok0') then raise exception 'EXPECTED error /%/ but it worked [%]', want, lbl; end if;
end $$;
grant execute on all functions in schema ao to anon, authenticated, service_role;

-- ── people ── 0a = platform owner (run.sh), 1 = booster of the host team, 2 = client, 3 = outsider (member of no team),
-- 4 = admin with Orders only, 5 = admin with Payments only, 6 = admin with Chat only
insert into auth.users(id, email, email_confirmed_at) values
  (ao.u('a61'), 'b@x.test', now()), (ao.u('a62'), 'c@x.test', now()), (ao.u('a63'), 'o@x.test', now()),
  (ao.u('a64'), 'ordersadmin@x.test', now()), (ao.u('a65'), 'paysadmin@x.test', now()), (ao.u('a66'), 'chatadmin@x.test', now());
insert into ao.box values ('host', (select id::text from public.teams where is_host));
insert into public.team_members(team_id, user_id, role, display_name) values (ao.v('host')::uuid, ao.u('a61'), 'booster', 'Booster One');
select ao.as_user(ao.u('0a'));
select public.set_platform_role(ao.u('a64'), 'admin', array['orders'], null);
select public.set_platform_role(ao.u('a65'), 'admin', array['payments'], null);
select public.set_platform_role(ao.u('a66'), 'admin', array['chat'], null);
reset role;

-- a client's order (upfront: starts unpaid)
select ao.as_user(ao.u('a62'));
insert into ao.box values ('o1', public.create_order('gamers-house', null, 'Client', 'cl#1', 'c@x.test', '[]'::jsonb, 'order one please', 'upfront'));
insert into ao.box values ('o2', public.create_order('gamers-house', null, 'Client', 'cl#2', 'c@x.test', '[]'::jsonb, 'order two please', 'upfront'));
reset role;
insert into ao.box select 'id1', id::text from public.orders where code = ao.v('o1');
insert into ao.box select 'id2', id::text from public.orders where code = ao.v('o2');

-- ═══ mark paid: Payments permission and a note ═══
select ao.as_user(ao.u('a64'));
select ao.expect('orders admin cannot mark paid', format($q$select public.admin_mark_paid(%L, 'bank transfer seen')$q$, ao.v('id1')), 'Payments permission');
select ao.expect('orders admin cannot write payment_status directly', format($q$update public.orders set payment_status = 'paid' where id = %L$q$, ao.v('id1')), 'Mark paid|Payments permission');
select ao.expect('orders admin can still write staff notes directly', format($q$update public.orders set staff_notes = 'called the client' where id = %L$q$, ao.v('id1')), 'ok');
reset role;
select ao.as_user(ao.u('a66'));
select ao.expect('chat admin cannot mark paid', format($q$select public.admin_mark_paid(%L, 'bank transfer seen')$q$, ao.v('id1')), 'Payments permission');
reset role;
select ao.as_user(ao.u('a65'));
select ao.expect('payments admin needs a note', format($q$select public.admin_mark_paid(%L, '')$q$, ao.v('id1')), 'note|reason|at least');
select ao.expect('payments admin marks paid with a note', format($q$select public.admin_mark_paid(%L, 'bank transfer seen')$q$, ao.v('id1')), 'ok');
select ao.expect('marking paid twice is refused', format($q$select public.admin_mark_paid(%L, 'again')$q$, ao.v('id1')), 'already');
reset role;
select ao.ok((select payment_status from public.orders where id = ao.v('id1')::uuid) = 'paid', 'the order is paid');
select ao.ok(exists (select 1 from public.order_events where order_id = ao.v('id1')::uuid and detail ilike '%bank transfer seen%'), 'an order event records who marked it paid and why');

-- ═══ assign: Orders permission, and only a member of the order's team ═══
select ao.as_user(ao.u('a65'));
select ao.expect('payments admin cannot assign', format($q$select public.admin_assign(%L, %L, 'x')$q$, ao.v('id1'), ao.u('a61')), 'Orders permission');
reset role;
select ao.as_user(ao.u('a64'));
select ao.expect('cannot assign someone outside the team', format($q$select public.admin_assign(%L, %L, 'x')$q$, ao.v('id1'), ao.u('a63')), 'not a member');
select ao.expect('orders admin assigns a team booster', format($q$select public.admin_assign(%L, %L, 'first in line')$q$, ao.v('id1'), ao.u('a61')), 'ok');
select ao.expect('an admin with the Orders permission may still touch the order columns directly', format($q$update public.orders set assigned_name = assigned_name where id = %L$q$, ao.v('id1')), 'ok');
reset role;
select ao.ok((select assigned_to from public.orders where id = ao.v('id1')::uuid) = ao.u('a61'), 'the order is assigned to the booster');
select ao.as_user(ao.u('a61'));
select ao.expect('the booster cannot assign directly', format($q$update public.orders set assigned_to = null where id = %L$q$, ao.v('id1')), 'ok0');   -- 47: the row is not theirs to read, so nothing is found
reset role;
select ao.ok((select assigned_to from public.orders where id = ao.v('id1')::uuid) = ao.u('a61'), 'and nothing changed');

-- ═══ cancel, archive, restore, reopen ═══
select ao.as_user(ao.u('a64'));
select ao.expect('archiving a running order is refused', format($q$select public.admin_archive(%L, 'x')$q$, ao.v('id1')), 'completed or cancelled');
select ao.expect('cancel needs a reason', format($q$select public.admin_cancel(%L, '')$q$, ao.v('id1')), 'reason|at least');
select ao.expect('cancel', format($q$select public.admin_cancel(%L, 'client asked to stop')$q$, ao.v('id1')), 'ok');
select ao.expect('archive a cancelled order', format($q$select public.admin_archive(%L, 'tidy up')$q$, ao.v('id1')), 'ok');
select ao.expect('archiving twice is refused', format($q$select public.admin_archive(%L, 'again')$q$, ao.v('id1')), 'already archived');
reset role;
select ao.ok((select archived and status = 'cancelled' from public.orders where id = ao.v('id1')::uuid), 'archived and cancelled');
select ao.ok(exists (select 1 from public.order_events where order_id = ao.v('id1')::uuid and kind = 'archive'), 'the archive is in the order history');
select ao.as_user(ao.u('a65'));
select ao.expect('payments admin cannot restore', format($q$select public.admin_unarchive(%L, 'x')$q$, ao.v('id1')), 'Orders permission');
reset role;
select ao.as_user(ao.u('a64'));
select ao.expect('restore from the archive', format($q$select public.admin_unarchive(%L, 'oops')$q$, ao.v('id1')), 'ok');
select ao.expect('reopen', format($q$select public.admin_reopen(%L, 'client came back')$q$, ao.v('id1')), 'ok');
reset role;
select ao.ok((select not archived and status in ('pending', 'in_progress') from public.orders where id = ao.v('id1')::uuid), 'restored and reopened');

-- ═══ nothing is hard-deleted ═══
select ao.as_user(ao.u('a64'));
select ao.expect('an orders admin deletes nothing', format($q$delete from public.orders where id = %L$q$, ao.v('id1')), 'ok0');
reset role;
select ao.as_user(ao.u('0a'));
select ao.expect('the owner deletes nothing either', format($q$delete from public.orders where id = %L$q$, ao.v('id1')), 'ok0');
reset role;
select ao.ok(exists (select 1 from public.orders where id = ao.v('id1')::uuid), 'the order is still there');
-- the service key skips row-level security, so the trigger is the second lock
set role service_role;
select ao.expect('the service key cannot delete an order', format($q$delete from public.orders where id = %L$q$, ao.v('id1')), 'never deleted');
reset role;

-- ═══ a team with orders cannot be deleted (SEC-12) ═══
select set_config('request.jwt.claims', '', false);
select ao.expect('a team with orders cannot be deleted, even by the database owner', format($q$delete from public.teams where id = %L$q$, ao.v('host')), 'has orders');

-- ═══ marketplace orders are not touched by these functions ═══
select set_config('request.jwt.claims', '', false);
alter table public.orders disable trigger user;
update public.orders set kind = 'market' where id = ao.v('id2')::uuid;
select ao.ok((select kind from public.orders where id = ao.v('id2')::uuid) = 'market', 'order 2 is now a market order');
select ao.as_user(ao.u('0a'));
select ao.expect('assign refuses a market order', format($q$select public.admin_assign(%L, %L, 'x')$q$, ao.v('id2'), ao.u('a61')), 'Marketplace');
select ao.expect('mark paid refuses a market order', format($q$select public.admin_mark_paid(%L, 'x note')$q$, ao.v('id2')), 'Marketplace');
select ao.expect('cancel refuses a market order', format($q$select public.admin_cancel(%L, 'x reason')$q$, ao.v('id2')), 'Marketplace');
select ao.expect('reopen refuses a market order', format($q$select public.admin_reopen(%L, 'x reason')$q$, ao.v('id2')), 'Marketplace');
reset role;

-- ═══ the payment provider (service key) still marks orders paid ═══
select set_config('request.jwt.claims', '', false);
update public.orders set kind = 'boost' where id = ao.v('id2')::uuid;
alter table public.orders enable trigger user;
set role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select ao.expect('the service key can still write payment_status', format($q$update public.orders set payment_status = 'paid' where id = %L$q$, ao.v('id2')), 'ok');
reset role;
select set_config('request.jwt.claims', '', false);
rollback;
select 'admin order functions test: ok' as result;

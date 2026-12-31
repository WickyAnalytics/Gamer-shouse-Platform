-- 51_auto_start_pause_paylist.sql: jobs start by themselves, Paused / Not started yet, proof links, the payment list.
-- Local test database only. Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists ap; grant usage on schema ap to anon, authenticated, service_role;
create or replace function ap.ok(c boolean, what text) returns void language plpgsql as $$ begin if c is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function ap.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad('9' || n, 12, '0'))::uuid $$;
create or replace function ap.me(n text) returns void language plpgsql as $$ begin perform set_config('role', 'none', false); perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', ap.u(n), 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function ap.db() returns void language plpgsql as $$ begin perform set_config('role', 'none', false); perform set_config('request.jwt.claims', '', false); end $$;
create or replace function ap.id(k text) returns uuid language sql stable security definer set search_path = public as $$ select id from public.orders where code = 'AP-' || k $$;
create or replace function ap.o(k text) returns public.orders language sql stable security definer set search_path = public as $$ select o from public.orders o where code = 'AP-' || k $$;
create or replace function ap.fails(what text, q text, want text) returns void language plpgsql as $$ begin
  begin execute q; exception when others then if sqlerrm ~* want then return; end if; raise exception '%: wanted /%/ but got: %', what, want, sqlerrm; end;
  raise exception '%: it worked, wanted /%/', what, want; end $$;
create or replace function ap.bell(who text, k text) returns integer language sql stable security definer set search_path = public as $$ select count(*)::int from public.notifications where user_id = ap.u(who) and kind = k $$;
create or replace function ap.new(k text, pay text default 'paid', tot numeric default 100) returns void language sql security definer set search_path = public as $$
  insert into public.orders(code, team_id, game, game_name, customer_name, email, items, total, payment_status)
  select 'AP-' || k, id, 'wow', 'World of Warcraft', 'Client', 'c@ap.test', '[{"title":"Raid","qty":1,"price":100}]', tot, pay from public.teams where is_host $$;
create or replace function ap.file(p text) returns void language sql security definer set search_path = public as $$ insert into storage.objects(bucket_id, name) values ('order-proofs', p) $$;

create or replace function ap.links(k text, l text[]) returns text language sql as $$ select format('select public.send_job_proof(%L, null, %L)', ap.id(k), l) $$;
create or replace function ap.pay(who text, ks text[], tot numeric, f text default 'pay.png', note text default null) returns text language sql stable security definer set search_path = public as $$
  select format('select public.pay_booster(%L, %L, %s, array[%L], ''InstaPay'', %L)', ap.u(who), (select array_agg(ap.id(x)) from unnest(ks) x), coalesce(tot::text, 'null'), ap.id(ks[1]) || '/payout/' || f, note) $$;
-- the row of one booster on the payment list
create or replace function ap.row(who text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.payout_list()->'boosters') x where x->>'user_id' = ap.u(who)::text $$;
grant execute on all functions in schema ap to anon, authenticated, service_role;

-- b1, b2 Pro · b3 Legendary · a1 Orders admin · a2 Payouts admin · a3 Payouts admin who also boosts · a4 content admin · c1 client · d1 leader
insert into auth.users(id, email, email_confirmed_at) select ap.u(x), x || '@ap.test', now() from unnest(array['b1', 'b2', 'b3', 'a1', 'a2', 'a3', 'a4', 'c1', 'd1']) x;
insert into public.team_members(team_id, user_id, role, display_name) select t.id, ap.u(x), case x when 'd1' then 'admin' else 'booster' end, 'Booster ' || x from public.teams t, unnest(array['b1', 'b2', 'b3', 'a3', 'd1']) x where t.is_host;
insert into public.booster_profiles(user_id, slug, display_name, games) select ap.u(x), 'ap-' || x, 'Booster ' || x, array['wow'] from unnest(array['b1', 'b2', 'b3', 'a3']) x;
insert into public.platform_roles(user_id, role, perms) values (ap.u('a1'), 'admin', array['orders']), (ap.u('a2'), 'admin', array['payouts']), (ap.u('a3'), 'admin', array['payouts']), (ap.u('a4'), 'admin', array['content']);
update public.job_settings set assignment_mode = 'apply', max_active_jobs = 50, gate_start = now() - interval '30 days';

-- ═══ 1. auto start ═══
select ap.new('A1'); select ap.me('b1'); select public.apply_for_job(ap.id('A1')); select ap.db();
select ap.ok((ap.o('A1')).status = 'pending', 'applying starts nothing');
select ap.me('a1'); select public.accept_application((select id from public.order_applications where order_id = ap.id('A1'))); select ap.db();
select ap.ok((ap.o('A1')).status = 'in_progress' and (ap.o('A1')).stage = 'in_progress', 'accepted: runs at once');
select ap.ok((select body from public.notifications where user_id = ap.u('b1') and kind = 'job_accepted') ~ 'in progress', 'the bell says so');
select ap.new('A2'); select ap.me('a1'); select public.admin_assign(ap.id('A2'), ap.u('b1'), 'picked'); select ap.db();
select ap.ok((ap.o('A2')).status = 'in_progress', 'assigned by an admin: runs at once');
-- not before the payment, then by itself when the payment arrives
select ap.new('A3', 'unpaid'); select ap.me('a1'); select public.admin_assign(ap.id('A3'), ap.u('b1'), 'early'); select ap.db();
select ap.ok((ap.o('A3')).status = 'pending' and (ap.o('A3')).stage = 'awaiting_payment', 'not paid: does not start');
select set_config('request.jwt.claims', '{"role":"service_role"}', false); update public.orders set payment_status = 'paid' where id = ap.id('A3'); select ap.db();
select ap.ok((ap.o('A3')).status = 'in_progress', 'paid by the provider: starts');
-- waiting refund: no start. A repair by hand: no start
select ap.new('A4'); update public.platform_roles set perms = array['orders', 'payments'] where user_id = ap.u('a1');
select ap.me('a1'); select public.refund_request(ap.id('A4'), 'the client left'); select public.admin_assign(ap.id('A4'), ap.u('b1'), 'x'); select ap.db();
select ap.ok((ap.o('A4')).status = 'pending', 'a refund is waiting: does not start');
select ap.new('A5'); update public.orders set assigned_to = ap.u('b1'), assigned_name = 'x' where id = ap.id('A5');
select ap.ok((ap.o('A5')).stage = 'assigned', 'a change by hand in the SQL Editor starts nothing');
select ap.me('b1'); select public.start_job(ap.id('A5')); select public.start_job(ap.id('A5')); select ap.db();
select ap.ok((ap.o('A5')).status = 'in_progress' and (select count(*) from public.order_events where order_id = ap.id('A5') and kind = 'status') = 1, 'the old Start button still works, twice changes nothing');
select ap.me('b2'); select ap.fails('Start on a running job of another booster', format('select public.start_job(%L)', ap.id('A5')), 'not waiting');

-- ═══ 2. paused, not started yet ═══
select ap.db(); delete from public.notifications;
select ap.me('b1');
select ap.fails('no reason', format('select public.set_job_hold(%L, ''paused'')', ap.id('A1')), 'Write why');
select ap.fails('unknown state', format('select public.set_job_hold(%L, ''done'', ''because so'')', ap.id('A1')), 'Pick In progress');
select ap.fails('nothing to resume', format('select public.set_job_hold(%L, ''in_progress'')', ap.id('A1')), 'already has');
select public.set_job_hold(ap.id('A1'), 'paused', 'the client does not answer');
select ap.fails('twice', format('select public.set_job_hold(%L, ''paused'', ''the same again'')', ap.id('A1')), 'already has');
select ap.ok((select j->'hold'->>'state' = 'paused' and j->'actions' ? 'resume' and j->'actions' ? 'set_hold' from jsonb_array_elements(public.my_jobs()) j where j->>'id' = ap.id('A1')::text), 'my jobs shows it');
select ap.ok(public.job_history(ap.id('A1'))::text ~ 'Paused · the client does not answer', 'and the history');
select ap.db();
select ap.ok((ap.o('A1')).stage = 'in_progress' and (ap.o('A1')).work_hold = 'paused', 'still in progress for everybody else');
select ap.ok(ap.bell('a1', 'job_hold') = 1 and ap.bell('00', 'job_hold') = 0 and ap.bell('a2', 'job_hold') = 0 and ap.bell('b2', 'job_hold') = 0, 'the Orders admin is told, nobody else');
select ap.ok((select body from public.notifications where user_id = ap.u('a1') and kind = 'job_hold') ~ 'AP-A1.*does not answer.*Contact the booster', 'with the order and the reason');
select ap.ok((select count(*) from public.notifications n join public.platform_roles p on p.user_id = n.user_id where n.kind = 'job_hold' and p.role = 'owner') >= 1, 'the owner too');
-- who may not
select ap.me('b2'); select ap.fails('another booster', format('select public.set_job_hold(%L, ''paused'', ''not my job'')', ap.id('A1')), 'not yours');
select ap.me('d1'); select ap.fails('a leader', format('select public.set_job_hold(%L, ''in_progress'')', ap.id('A1')), 'not yours');
select ap.me('a4'); select ap.fails('another admin', format('select public.set_job_hold(%L, ''in_progress'')', ap.id('A1')), 'not yours');
select ap.me('a1'); select ap.fails('an admin can only set it back', format('select public.set_job_hold(%L, ''not_started'', ''admin says so'')', ap.id('A1')), 'not yours');
update public.orders set work_hold = null where id = ap.id('A1'); select ap.db();
select ap.ok((ap.o('A1')).work_hold = 'paused', 'a direct edit changes nothing');
select ap.me('a1'); select ap.ok(public.order_view(ap.id('A1'))->'actions' ? 'resume', 'the admin has the button'); select public.set_job_hold(ap.id('A1'), 'in_progress'); select ap.db();
select ap.ok((ap.o('A1')).work_hold is null, 'set back by an admin');
-- it ends with the proof, and when the job goes to somebody else
select ap.me('b1'); select public.set_job_hold(ap.id('A1'), 'not_started', 'no login yet'); select public.set_job_hold(ap.id('A2'), 'paused', 'server is down'); select ap.db();
select ap.me('a1'); select public.admin_assign(ap.id('A2'), ap.u('b2'), 'faster'); select ap.db();
select ap.ok((ap.o('A2')).work_hold is null and (ap.o('A2')).assigned_to = ap.u('b2') and (ap.o('A2')).status = 'in_progress', 'a new booster starts clean');

-- ═══ 3. proof: screenshots, links or both ═══
select ap.me('b1');
select ap.fails('nothing', ap.links('A1', null), 'at least one screenshot or one link');
select ap.fails('http', ap.links('A1', array['http://imgur.com/a/abc']), 'full https');
select ap.fails('another site', ap.links('A1', array['https://evil.test/imgur.com/a']), 'full https');
select ap.fails('a look-alike', ap.links('A1', array['https://imgur.com.evil.test/a']), 'full https');
select ap.fails('user part', ap.links('A1', array['https://imgur.com@evil.test/a']), 'full https');
select ap.fails('script', ap.links('A1', array['javascript:alert(1)//imgur.com/a']), 'full https');
select ap.fails('html', ap.links('A1', array['https://imgur.com/a"><b>']), 'full https');
select ap.fails('eleven', ap.links('A1', (select array_agg('https://imgur.com/a/' || i) from generate_series(1, 11) i)), 'Up to 10');
select public.send_job_proof(ap.id('A1'), null, array[' https://imgur.com/a/AbC123 ', 'https://i.imgur.com/x.png', 'https://imgur.com/a/AbC123'], 'all bosses');
select ap.fails('not while an admin checks it', format('select public.set_job_hold(%L, ''paused'', ''too late now'')', ap.id('A1')), 'already sent proof');
select ap.db();
select ap.ok((ap.o('A1')).stage = 'proof_review' and (ap.o('A1')).work_hold is null, 'links alone are a proof, and the pause ends');
select ap.ok((select count(*) from public.order_proofs where order_id = ap.id('A1') and url is not null and path is null) = 2, 'two links, one repeated');
select ap.ok((select detail from public.order_events where order_id = ap.id('A1') and kind = 'proof') ~ '2 proof links', 'history');
select ap.me('a1'); select ap.ok(public.order_closeout_get(ap.id('A1'))->'proofs'->0->>'url' ~ '^https://', 'the admin gets the link'); select public.review_order_proof(ap.id('A1'), true); select ap.db();
select ap.file(ap.id('A2') || '/work/1.png'); select ap.me('b2');
select public.send_job_proof(ap.id('A2'), array[ap.id('A2') || '/work/1.png'], array['https://ibb.co/abc'], null); select ap.db();
select ap.ok((select count(*) from public.order_proofs where order_id = ap.id('A2')) = 2, 'both kinds together');
select ap.me('b1'); select ap.fails('not on the job of another booster', ap.links('A2', array['https://imgur.com/a/1']), 'Only the booster');
select ap.db(); select ap.fails('neither file nor link', format('insert into public.order_proofs(order_id, kind) values (%L, ''work'')', ap.id('A2')), 'order_proofs_file_or_link');

-- ═══ 4. the payment list ═══
create or replace function ap.done(k text, who text, confirmed boolean default true, tot numeric default 100) returns void language plpgsql as $$ begin
  perform ap.new(k, 'paid', tot); perform ap.me('a1'); perform public.admin_assign(ap.id(k), ap.u(who), 'x'); perform ap.db(); perform ap.file(ap.id(k) || '/payout/pay.png');
  perform ap.me(who); perform public.send_job_proof(ap.id(k), null, array['https://imgur.com/a/' || k]); perform ap.me('a1'); perform public.review_order_proof(ap.id(k), true);
  if confirmed then perform public.admin_confirm_for_buyer_bulk(array[ap.id(k)], 'the client said ok'); end if; perform ap.db(); end $$;
select ap.done('P1', 'b1'); select ap.done('P2', 'b1', true, 50); select ap.done('P3', 'b1'); select ap.done('P4', 'b1', false); select ap.done('Q1', 'b3'); select ap.done('S1', 'a3'); select ap.done('R1', 'b1');
select ap.me('a1'); select public.refund_request(ap.id('R1'), 'half of it was missing'); select ap.db(); delete from public.notifications;

select ap.me('b1'); select ap.fails('booster: list', 'select public.payout_list()', 'Payouts permission'); select ap.fails('booster: pay', ap.pay('b1', array['P1'], 60), 'Payouts permission');
select ap.me('a1'); select ap.fails('Orders admin: list', 'select public.payout_list()', 'Payouts permission'); select ap.fails('Orders admin: pay', ap.pay('b1', array['P1'], 60), 'Payouts permission');
select ap.me('d1'); select ap.fails('leader: pay', ap.pay('b1', array['P1'], 60), 'Payouts permission');
select ap.db(); select set_config('request.jwt.claims', '{"role":"anon"}', false); set role anon; select ap.fails('visitor', 'select public.payout_list()', 'permission denied'); reset role;

select ap.me('a2');
-- A1 (checked, not confirmed), P4 and R1 (a refund waits) can't be paid yet
select ap.ok((ap.row('b1')->>'total')::numeric = 150 and jsonb_array_length(ap.row('b1')->'orders') = 3 and (ap.row('b1')->>'waiting')::int = 3, 'b1: three orders of 60% (60 + 30 + 60), three wait: ' || ap.row('b1')::text);
select ap.ok(ap.row('b3') is not null and ap.row('b2') is null, 'only boosters with finished work');
select ap.fails('unticked everything', format('select public.pay_booster(%L, ''{}'', 0, null)', ap.u('b1')), 'Tick at least one');
select ap.fails('the total changed', ap.pay('b1', array['P1', 'P2'], 100), 'amount changed');
select ap.fails('no total', ap.pay('b1', array['P1'], null), 'amount changed');
select ap.fails('no screenshot', format('select public.pay_booster(%L, array[%L]::uuid[], 60, null)', ap.u('b1'), ap.id('P1')), 'screenshot of the payment');
select ap.fails('a screenshot that was not uploaded', ap.pay('b1', array['P1'], 60, 'nope.png'), 'not found');
select ap.fails('not confirmed', ap.pay('b1', array['P1', 'P4'], 120), 'AP-P4');
select ap.fails('a refund waits', ap.pay('b1', array['P1', 'R1'], 120), 'AP-R1');
select ap.fails('order of another booster', ap.pay('b1', array['P1', 'Q1'], 125), 'another booster');
select ap.db(); select ap.ok(not exists (select 1 from public.order_closeout where payout_sent and order_id in (ap.id('P1'), ap.id('P2'))) and not exists (select 1 from public.booster_payments), 'nothing was paid by a refused try');
select ap.me('a3'); select ap.ok((ap.row('a3')->'orders'->0->>'own')::boolean, 'own work is marked'); select ap.fails('nobody pays their own work', ap.pay('a3', array['S1'], 60), 'your own|another admin|own');
-- two at once (the same order twice in the list counts once)
select ap.me('a2'); select public.pay_booster(ap.u('b1'), array[ap.id('P2'), ap.id('P1'), ap.id('P1')], 90, array[ap.id('P1') || '/payout/pay.png'], 'InstaPay', 'december'); select ap.db();
select ap.ok((select amount = 90 and orders = 2 and code ~ '^BP-\d{8}-\d{3}$' and paid_by = ap.u('a2') from public.booster_payments), 'one payment of 90 for two orders');
select ap.ok((ap.o('P1')).stage = 'paid_out' and (ap.o('P2')).stage = 'paid_out' and (ap.o('P3')).stage = 'completed', 'the two are paid, the third is not');
select ap.ok((select sum(amount) from public.ledger_entries where kind = 'payout' and order_id in (ap.id('P1'), ap.id('P2'))) = -90 and (select sum(amount) from public.ledger_entries where account = 'booster' and order_id in (ap.id('P1'), ap.id('P2'))) = 0, 'the ledger is even');
select ap.ok(ap.bell('b1', 'paid_out') = 1 and (select title from public.notifications where user_id = ap.u('b1') and kind = 'paid_out') ~ '\$90', 'one message for the booster');
select ap.ok((select count(*) from public.audit_log where action = 'money.booster_payment') = 1, 'audit log');
select ap.me('a2'); select ap.fails('paid twice', ap.pay('b1', array['P1'], 60), 'already paid');
select ap.ok((ap.row('b1')->>'total')::numeric = 60 and public.payout_list()->'recent'->0->>'orders' = '2', 'the list went down, the payment is in the history');
select ap.fails('the table itself', 'select * from public.booster_payments', 'permission denied');
-- the booster sees the one screenshot on both orders, another booster on none
select ap.me('b1'); select ap.ok((select count(*) from jsonb_array_elements(public.order_closeout_get(ap.id('P2'))->'proofs') p where p->>'kind' = 'payout') = 1 and (select count(*) from jsonb_array_elements(public.order_closeout_get(ap.id('P1'))->'proofs') p where p->>'kind' = 'payout') = 1, 'the payment screenshot on each paid order');
select ap.me('b2'); select ap.ok(public.payment_proof_order(ap.id('P1')) is null and public.order_closeout_get(ap.id('P1'))->>'closeout' is null, 'not for another booster');
-- the single payment of one order still sends its message
select ap.db(); select ap.me('a2'); select public.record_payout(ap.id('P3'), array[ap.id('P3') || '/payout/pay.png'], 60, 'PayPal'); select ap.db();
select ap.ok(ap.bell('b1', 'paid_out') = 2, 'record_payout: its own message');
-- a split is paid in the Team hub
insert into public.boosters(team_id, name, user_id) select id, 'Booster b3', ap.u('b3') from public.teams where is_host and not exists (select 1 from public.boosters where user_id = ap.u('b3'));
insert into public.order_shares(order_id, booster_id, done) select ap.id('Q1'), id, 1 from public.boosters where user_id = ap.u('b3') limit 1;
select ap.me('a2'); select ap.ok(ap.row('b3') is null, 'split: not on this list'); select ap.fails('split: not payable here', ap.pay('b3', array['Q1'], 65), 'Team hub');
select ap.db();
select ap.ok(not has_function_privilege('authenticated', 'public.order_payout_amount(public.orders)', 'execute') and not has_function_privilege('authenticated', 'public.proof_links(uuid,text[])', 'execute') and not has_function_privilege('anon', 'public.pay_booster(uuid,uuid[],numeric,text[],text,text)', 'execute'), 'inner helpers are closed');
rollback;
select 'autostart and payment list ok' as result;

-- Support chat (14_support_chat.sql): privacy, handoff, tickets, tools, budget, staff actions.
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists tc; grant usage on schema tc to anon, authenticated, service_role;
create or replace function tc.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tc.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tc.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tc.as_anon(ip text default '10.0.0.1') returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); perform set_config('request.headers', json_build_object('x-forwarded-for', ip)::text, false); set role anon; end $$;
create or replace function tc.as_service() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"service_role"}', false); set role service_role; end $$;
create or replace function tc.sql() returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', '', false); perform set_config('request.headers', '', false); end $$;
create or replace function tc.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tc to anon, authenticated, service_role;
create table tc.box (k text primary key, v text); grant all on tc.box to anon, authenticated, service_role;
create or replace function tc.v(k text) returns text language sql stable as $$ select v from tc.box where box.k = $1 $$;
create or replace function tc.put(k text, v text) returns void language sql as $$ insert into tc.box values (k, v) on conflict (k) do update set v = excluded.v $$;
grant execute on function tc.v(text), tc.put(text, text) to anon, authenticated, service_role;

-- people: c1/c2 clients, s1 support agent, a1 admin with chat only, a2 admin with ai_agent only, a3 admin with users, b1 a booster
insert into auth.users(id, email) values (tc.u('ec1'), 'client1@x.test'), (tc.u('ec2'), 'client2@x.test'), (tc.u('e51'), 'support@x.test'),
  (tc.u('ea1'), 'chatadmin@x.test'), (tc.u('ea2'), 'aiadmin@x.test'), (tc.u('ea3'), 'useradmin@x.test'), (tc.u('eb1'), 'booster@x.test');
insert into public.platform_roles(user_id, role, perms) values (tc.u('e51'), 'support', '{}'), (tc.u('ea1'), 'admin', '{chat}'),
  (tc.u('ea2'), 'admin', '{ai_agent}'), (tc.u('ea3'), 'admin', '{users}');
insert into public.team_members(team_id, user_id, role, display_name) values ((select id from public.teams where is_host limit 1), tc.u('eb1'), 'booster', 'Booster');
-- a game and a priced service with options in the shop's catalog
insert into public.items(team_id, kind, data, visible) values
  ((select id from public.teams where is_host limit 1), 'game', '{"slug":"chatgame","name":"Chat Game"}', true),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"chatgame","category":"Raids","title":"Dragon Raid Clear","price":"40","options":["Mode: Selfplay | Piloted +15","+Extras: Stream +10"],"summary":"Full clear"}', true),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"chatgame","category":"Raids","title":"Secret Hidden Thing","price":"5"}', false);
select tc.put('svc', (select id::text from public.items where data->>'title' = 'Dragon Raid Clear'));
select tc.put('hidden', (select id::text from public.items where data->>'title' = 'Secret Hidden Thing'));
delete from net.calls;
update public.chat_settings set bot = 'off';   -- 15_chat_menu_bot.sql: these checks are about the AI and the team, not the menu bot
insert into public.platform_secrets(key, value) values ('support_webhook', 'https://discord.com/api/webhooks/9/support') on conflict (key) do update set value = excluded.value;

-- 1. helpers
select tc.ok(public.chat_topic_hit('I want a REFUND now', array['refund']) = 'refund', 'topic hit');
select tc.ok(public.chat_topic_hit('my band is great', array['ban']) is null, 'whole words only');
select tc.ok(public.chat_topic_hit('أريد استرداد المبلغ', array['استرداد']) = 'استرداد', 'arabic topic');
select tc.ok(public.chat_in_hours('', 'UTC'), 'empty hours = always');
select tc.ok(public.chat_in_hours('Mon-Fri 10:00-22:00', 'UTC', '2026-12-07 12:00+00') and not public.chat_in_hours('Mon-Fri 10:00-22:00', 'UTC', '2026-12-06 12:00+00'), 'weekday hours');
select tc.ok(public.chat_in_hours('Fri 20:00-02:00', 'UTC', '2026-12-12 01:00+00') and not public.chat_in_hours('Fri 20:00-02:00', 'UTC', '2026-12-13 01:00+00'), 'overnight shift');

-- 2. guests start a chat: name, e-mail; get a token. Wrong tokens see nothing.
select tc.as_anon();
select tc.ok((public.chat_config()->>'ai')::boolean = false, 'AI is off by default');
select tc.expect_error($q$select public.chat_start(null, '', 'g@x.test')$q$, 'enter your name');
select tc.expect_error($q$select public.chat_start(null, 'Gina', 'nope')$q$, 'valid e-mail');
select tc.put('g', public.chat_start(null, 'Gina', 'Guest@X.test', null, '{"game":"chatgame"}')::text);
select tc.ok(length(tc.v('g')::jsonb->>'token') = 64, 'guest token');
select tc.ok((public.chat_thread((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token')->>'status') = 'ai', 'guest reads own thread');
select tc.expect_error(format($q$select public.chat_thread('%s', 'wrong-token')$q$, tc.v('g')::jsonb->>'thread'), 'not found');
select tc.expect_error(format($q$select public.chat_post('%s', '', 'hi')$q$, tc.v('g')::jsonb->>'thread'), 'not found');
select tc.expect_error($q$select * from public.chat_threads$q$, 'permission denied');
select tc.expect_error($q$select * from public.chat_messages$q$, 'permission denied');
select tc.expect_error($q$insert into public.chat_threads(token_hash) values ('x')$q$, 'permission denied');
select tc.expect_error(format($q$select public.chat_ai_begin('%s', gen_random_uuid())$q$, tc.v('g')::jsonb->>'thread'), 'permission denied');
select tc.expect_error(format($q$select public.chat_tool('%s', gen_random_uuid(), 'track_orders', '{}')$q$, tc.v('g')::jsonb->>'thread'), 'permission denied');
select tc.expect_error($q$select public.chat_inbox()$q$, 'permission denied');

-- 3. AI off: the first message goes to a human (system message, Discord ping without the client's text)
select tc.put('p1', public.chat_post((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token', 'Hello, my secret password is hunter2', jsonb_build_object('cart', jsonb_build_array(jsonb_build_object('id', tc.v('svc'), 'qty', 2, 'opts', '["Piloted"]'::jsonb))))::text);
reset role; select tc.sql();
select tc.ok((tc.v('p1')::jsonb->>'ai')::boolean = false, 'no AI while it is off');
select tc.ok((select status from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid) = 'waiting', 'waiting for a human');
select tc.ok((select cart_value from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid) = 110, 'cart value priced by the database (40+15)*2');
select tc.ok((select count(*) from net.calls where url like '%/webhooks/9/support') = 1, 'support ping sent');
select tc.ok((select bool_and(body::text not like '%hunter2%' and body::text not like '%Gina%' and body::text not like '%guest@x.test%') from net.calls), 'ping has no client text, name or e-mail');
select tc.ok(public.chat_hash('a') = public.chat_hash('a') and (select ip_hash from public.chat_threads limit 1) <> '10.0.0.1', 'IP stored hashed only');

-- 4. turn the AI on: only the ai_agent permission may
select tc.as_user(tc.u('ea1'));
select tc.expect_error($q$select public.chat_settings_save('{"ai_on":true}')$q$, 'AI agent permission');
reset role; select tc.as_user(tc.u('ea2'));
select tc.expect_error($q$select public.chat_settings_save('{"timezone":"Mars/Base"}')$q$, 'time zone');
select public.chat_settings_save('{"ai_on":true,"budget_usd":5,"agent_name":"Housey"}');
select tc.ok((select ai_on from public.chat_settings), 'AI on');
select tc.expect_error($q$select public.chat_inbox()$q$, 'Chat permission');   -- ai_agent alone cannot read chats
insert into public.chat_kb(question, answer) values ('Do you stream?', 'Yes, on request.');
reset role; select tc.as_user(tc.u('ea1'));
select tc.expect_error($q$insert into public.chat_kb(question, answer) values ('x', 'y')$q$, 'row-level|permission');
insert into public.chat_canned(title, body) values ('Hello', 'Hi, how can I help?');
reset role; select tc.sql();

-- 5. a signed-in client: AI answers with a one-time ticket; the tools act only for this client
insert into public.orders(code, team_id, customer_name, email, client_id, items, total) values
  ('GH-C1ORDER1', (select id from public.teams where is_host limit 1), 'Client One', 'client1@x.test', tc.u('ec1'), '[]', 50),
  ('GH-C2ORDER2', (select id from public.teams where is_host limit 1), 'Client Two', 'client2@x.test', tc.u('ec2'), '[]', 70),
  ('GH-GUEST001', (select id from public.teams where is_host limit 1), 'Gina', 'guest@x.test', null, '[]', 30);
select tc.as_user(tc.u('ec1'));
select tc.put('c', public.chat_start(null, '', '', 'GH-C2ORDER2')::text);   -- someone else's order code is not linked
select tc.ok((select order_id from public.chat_threads where id = (tc.v('c')::jsonb->>'thread')::uuid) is null, 'other client''s order not linked');
select tc.ok((public.chat_start(null, '', '')->>'thread') = tc.v('c')::jsonb->>'thread', 'signed-in client gets the open chat back');
select tc.put('c', public.chat_start(null, '', '')::text);   -- (new token for this browser)
select tc.put('p2', public.chat_post((tc.v('c')::jsonb->>'thread')::uuid, null, 'How much is the dragon raid piloted?')::text);
select tc.ok((tc.v('p2')::jsonb->>'ai')::boolean and tc.v('p2')::jsonb->>'ticket' is not null, 'AI ticket issued');
select tc.expect_error(format($q$select public.chat_post('%s', null, 'again?')$q$, tc.v('c')::jsonb->>'thread'), 'still coming');
select tc.ok((select count(*) from public.chat_threads) = 1, 'a client sees only their own thread');
reset role; select tc.as_user(tc.u('ec2'));
select tc.ok((select count(*) from public.chat_threads) = 0 and (select count(*) from public.chat_messages) = 0, 'another client sees no chats or messages');
select tc.expect_error(format($q$select public.chat_thread('%s', null)$q$, tc.v('c')::jsonb->>'thread'), 'not found');
reset role; select tc.as_user(tc.u('eb1'));
select tc.ok((select count(*) from public.chat_threads) = 0, 'a booster sees no chats');
reset role; select tc.as_service();
select tc.expect_error(format($q$select public.chat_ai_begin('%s', gen_random_uuid())$q$, tc.v('c')::jsonb->>'thread'), 'ticket');
select tc.put('ctx', public.chat_ai_begin((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid)::text);
select tc.ok((tc.v('ctx')::jsonb->'thread'->>'signed_in')::boolean and tc.v('ctx')::jsonb->'shop'->'kb'->0->>'q' = 'Do you stream?', 'context has the knowledge base');
select tc.ok(tc.v('ctx')::jsonb::text not like '%hunter2%', 'context has no other client''s messages');
select tc.ok(jsonb_array_length(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'search_services', '{"query":"dragon"}')) = 1, 'search finds the service');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'search_services', '{"query":"secret hidden"}') = '[]', 'hidden services are not found');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'service_details', format('{"service_id":"%s"}', tc.v('hidden'))::jsonb) ? 'error', 'hidden service details refused');
select tc.put('q', public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'price_quote', format('{"service_id":"%s","picks":["Piloted",["Stream"]],"qty":2}', tc.v('svc'))::jsonb)::text);
select tc.ok((tc.v('q')::jsonb->>'unit_price')::numeric = public.opt_price(40, '["Mode: Selfplay | Piloted +15","+Extras: Stream +10"]', '["Piloted",["Stream"]]')
         and (tc.v('q')::jsonb->>'total')::numeric = 130, 'quote = the checkout price function');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'price_quote', format('{"service_id":"%s","picks":["Free"]}', tc.v('svc'))::jsonb) ? 'error', 'made-up option refused');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'add_to_cart', format('{"service_id":"%s","picks":["Piloted"]}', tc.v('svc'))::jsonb)->'cart_line'->>'id' = tc.v('svc'), 'cart line');
select tc.ok(jsonb_array_length(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'track_orders', '{}')->'orders') = 1, 'own orders only');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'track_orders', '{"code":"GH-C2ORDER2"}') ? 'error', 'another client''s order code is refused');
select tc.ok(public.chat_tool((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'track_orders', '{"code":"GH-GUEST001"}') ? 'error', 'a guest order with another e-mail is refused');
select tc.put('f', public.chat_ai_finish((tc.v('c')::jsonb->>'thread')::uuid, (tc.v('p2')::jsonb->>'ticket')::uuid, 'Piloted is $55.', '{"cards":[]}',
  '{"model":"claude-haiku-5-5","input":1000,"output":200,"cache_read":0,"cache_write":0}')::text);
select tc.ok((select cost_usd from public.chat_usage order by id desc limit 1) = 0.0002, 'cost logged: 1000×0.10 + 200×0.50 per million');
select tc.ok((select ai_ticket from public.chat_threads where id = (tc.v('c')::jsonb->>'thread')::uuid) is null, 'ticket used up');
select tc.expect_error(format($q$select public.chat_tool('%s', '%s', 'track_orders', '{}')$q$, tc.v('c')::jsonb->>'thread', tc.v('p2')::jsonb->>'ticket'), 'ticket');
reset role; select tc.sql();

-- the guest's tools. 47 (changed on purpose): a typed e-mail is no proof, the order must be linked to this chat (with its key)
update public.chat_threads set status = 'ai', ai_ticket = gen_random_uuid(), ai_ticket_at = now() where id = (tc.v('g')::jsonb->>'thread')::uuid;
select tc.as_service();
select tc.ok(public.chat_tool((tc.v('g')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'track_orders', '{"code":"gh-guest001"}') ? 'error', 'the same e-mail alone is not enough');
reset role; select tc.sql();
update public.chat_threads set order_id = (select id from public.orders where code = 'GH-GUEST001') where id = (tc.v('g')::jsonb->>'thread')::uuid;
select tc.as_service();
select tc.ok(jsonb_array_length(public.chat_tool((tc.v('g')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'track_orders', '{"code":"gh-guest001"}')->'orders') = 1, 'guest tracks own order');
select tc.ok(public.chat_tool((tc.v('g')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'track_orders', '{"code":"GH-C1ORDER1"}') ? 'error', 'guest cannot track a signed-in client''s order');
-- "asked twice for something the agent cannot do" hands off
select public.chat_tool((tc.v('g')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'cannot_help', '{"what":"sell gold"}');
select tc.ok((public.chat_tool((tc.v('g')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'cannot_help', '{"what":"sell gold"}')->>'handed_off')::boolean, 'second cannot = handoff');
reset role; select tc.sql();
select tc.ok((select status from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid) = 'waiting', 'guest chat waits for a human');

-- 6. topic handoff and "Talk to a human" from the client side
select tc.as_user(tc.u('ec1'));
select tc.put('p3', public.chat_post((tc.v('c')::jsonb->>'thread')::uuid, null, 'I want a refund please')::text);
select tc.ok((tc.v('p3')::jsonb->>'ai')::boolean = false, 'refund goes to a human');
select tc.ok((public.chat_thread((tc.v('c')::jsonb->>'thread')::uuid, null)->>'status') = 'waiting', 'client sees waiting');
reset role; select tc.sql();

-- 7. staff: inbox, internal notes never reach the client, take over, assign
select tc.as_user(tc.u('e51'));   -- support agent
select tc.ok(jsonb_array_length(public.chat_inbox('open')) = 2 and (select count(*) from public.chat_threads) = 2, 'support agent sees all chats');
select public.chat_staff_post((tc.v('c')::jsonb->>'thread')::uuid, 'VIP client, be nice', true);
select tc.ok((select status from public.chat_threads where id = (tc.v('c')::jsonb->>'thread')::uuid) = 'waiting', 'a note does not take over');
select public.chat_staff_post((tc.v('c')::jsonb->>'thread')::uuid, 'Hi, I can help with the refund.', false);
select tc.ok((select status = 'assigned' and assigned_to = tc.u('e51') from public.chat_threads where id = (tc.v('c')::jsonb->>'thread')::uuid), 'a reply takes over');
-- a quote card is priced by the database: a made-up total from the browser is replaced
select public.chat_staff_post((tc.v('c')::jsonb->>'thread')::uuid, 'Here is your quote', false,
  jsonb_build_object('cards', jsonb_build_array(jsonb_build_object('type', 'cart', 'total', 1, 'discount', 'save5', 'line', jsonb_build_object('id', tc.v('svc'), 'qty', 2, 'opts', '["Piloted"]'::jsonb)))));
select tc.ok((select (meta->'cards'->0->>'total')::numeric = 110 and meta->'cards'->0->>'discount' = 'SAVE5' from public.chat_messages where body = 'Here is your quote'), 'staff quote card priced by the database');
select tc.expect_error(format($q$select public.chat_assign('%s', '%s')$q$, tc.v('c')::jsonb->>'thread', tc.u('eb1')), 'Chat permission');
select public.chat_assign((tc.v('c')::jsonb->>'thread')::uuid, tc.u('ea1'));
select tc.expect_error(format($q$select public.chat_delete('%s')$q$, tc.v('c')::jsonb->>'thread'), 'Users permission');
select tc.expect_error($q$select public.chat_settings_save('{"ai_on":false}')$q$, 'AI agent permission');
reset role; select tc.as_user(tc.u('ec1'));
select tc.ok((public.chat_thread((tc.v('c')::jsonb->>'thread')::uuid, null)->'messages')::text not like '%VIP client%', 'internal note hidden from the client (RPC)');
select tc.ok((select count(*) from public.chat_messages where role = 'internal_note') = 0 and (select count(*) from public.chat_messages) > 0, 'internal note hidden from the client (table)');
select tc.ok((public.chat_post((tc.v('c')::jsonb->>'thread')::uuid, null, 'thanks')->>'ai')::boolean = false, 'no AI after a human took over');
reset role; select tc.sql();

-- 8. staff create an order from the chat: priced by the database, owned by the client
select tc.as_user(tc.u('ea1'));
select tc.put('oc', public.chat_create_order((tc.v('c')::jsonb->>'thread')::uuid, format('[{"id":"%s","qty":1,"opts":["Piloted"],"game":"chatgame"}]', tc.v('svc'))::jsonb, 'from chat', null, null));
reset role; select tc.sql();
select tc.ok((select total = 55 and client_id = tc.u('ec1') from public.orders where code = tc.v('oc')), 'chat order: database price, client owns it');
select tc.ok((select order_id from public.chat_threads where id = (tc.v('c')::jsonb->>'thread')::uuid) = (select id from public.orders where code = tc.v('oc')), 'chat linked to the order');
select tc.as_user(tc.u('ec2'));
select tc.expect_error(format($q$select public.chat_create_order('%s', '[]', 'x')$q$, tc.v('c')::jsonb->>'thread'), 'Chat permission');
reset role; select tc.sql();

-- 9. leave a message after the wait, rating at the end
update public.chat_threads set waiting_since = now() - interval '1 hour' where id = (tc.v('g')::jsonb->>'thread')::uuid;
select tc.as_anon();
select tc.ok((public.chat_thread((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token')->>'offer_leave')::boolean, 'offer to leave a message');
select public.chat_leave_message((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token', 'discord', 'gina#1', 'please ping me');
select tc.ok((public.chat_thread((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token')->>'left_message')::boolean, 'message left');
select tc.expect_error(format($q$select public.chat_close('%s', '%s', 9)$q$, tc.v('g')::jsonb->>'thread', tc.v('g')::jsonb->>'token'), '1 to 5');
select public.chat_close((tc.v('g')::jsonb->>'thread')::uuid, tc.v('g')::jsonb->>'token', 5, 'great');
reset role; select tc.sql();
select tc.ok((select status = 'resolved' and rating = 5 from public.chat_threads where id = (tc.v('g')::jsonb->>'thread')::uuid), 'rated and closed');

-- 10. rate limits
select tc.as_anon('10.9.9.9');
select tc.put('r', public.chat_start(null, 'Spam', 'spam@x.test')::text);
reset role; select tc.sql(); update public.chat_settings set ai_on = false; select tc.as_anon('10.9.9.9');   -- team / menu bot: 20 a minute (8 when the AI is on)
do $$ begin for i in 1..20 loop perform public.chat_post((tc.v('r')::jsonb->>'thread')::uuid, tc.v('r')::jsonb->>'token', 'msg ' || i); end loop; end $$;
select tc.expect_error(format($q$select public.chat_post('%s', '%s', 'one more')$q$, tc.v('r')::jsonb->>'thread', tc.v('r')::jsonb->>'token'), 'Slow down');
reset role; select tc.sql();
update public.chat_settings set limit_ip_hour = 5; delete from public.chat_messages where thread_id = (tc.v('r')::jsonb->>'thread')::uuid;
select tc.as_anon('10.9.9.9');
select tc.expect_error(format($q$select public.chat_post('%s', '%s', 'x')$q$, tc.v('r')::jsonb->>'thread', tc.v('r')::jsonb->>'token'), 'Too many messages');
reset role; select tc.sql(); update public.chat_settings set limit_ip_hour = 40, ai_on = true;

-- 11. monthly budget: over budget = no AI, handoff, alert once
update public.chat_threads set status = 'ai', ai_ticket = gen_random_uuid(), ai_ticket_at = now() where id = (tc.v('r')::jsonb->>'thread')::uuid;
update public.chat_settings set budget_usd = 0.0001;
delete from net.calls;
select tc.as_service();
select tc.ok((public.chat_ai_begin((tc.v('r')::jsonb->>'thread')::uuid, (select ai_ticket from public.chat_threads where id = (tc.v('r')::jsonb->>'thread')::uuid))->>'stop')::boolean, 'over budget stops the AI');
reset role; select tc.sql();
select tc.ok((select status from public.chat_threads where id = (tc.v('r')::jsonb->>'thread')::uuid) = 'waiting', 'over budget hands off');
update public.chat_threads set status = 'ai', ai_ticket = '00000000-0000-0000-0000-0000000000ff', ai_ticket_at = now() where id = (tc.v('r')::jsonb->>'thread')::uuid;
select tc.as_service();
select public.chat_ai_finish((tc.v('r')::jsonb->>'thread')::uuid, '00000000-0000-0000-0000-0000000000ff', 'x', '{}', '{"model":"claude-haiku-5-5","input":10,"output":10}');
select public.chat_ai_finish((tc.v('r')::jsonb->>'thread')::uuid, '00000000-0000-0000-0000-0000000000ff', '', '{}', '{"model":"claude-haiku-5-5","input":10,"output":10}');
reset role; select tc.sql();
select tc.ok((select alerted from public.chat_settings) like '%:100', 'budget alert recorded');
select tc.ok((select count(*) from net.calls where body::text like '%this month%') = 1, 'budget alert sent once');

-- 12. privacy: export (chat) and delete on request (users permission)
select tc.as_user(tc.u('ea1'));
select tc.ok(jsonb_array_length(public.chat_export((tc.v('c')::jsonb->>'thread')::uuid)) = 1, 'export one transcript');
reset role; select tc.as_user(tc.u('ea3'));
select tc.ok(public.chat_delete(null, 'GUEST@x.test') = 1, 'delete by e-mail');
select tc.ok(public.chat_delete(null, 'client1@x.test') = 1, 'delete a signed-in client''s chats by e-mail');
reset role; select tc.sql();
select tc.ok((select count(*) from public.chat_messages m join public.chat_threads t on t.id = m.thread_id where t.guest_email = 'guest@x.test') = 0, 'messages deleted too');
select tc.ok((select count(*) from public.audit_log where action = 'chat_delete') = 2, 'deletes are audited');

rollback;

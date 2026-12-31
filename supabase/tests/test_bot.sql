-- Free menu bot (15_chat_menu_bot.sql): human-or-bot choice, numbered menu, FAQ, catalog, tracking, misses, settings.
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create schema if not exists tb; grant usage on schema tb to anon, authenticated, service_role;
create or replace function tb.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tb.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tb.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tb.as_anon(ip text default '10.1.0.1') returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); perform set_config('request.headers', json_build_object('x-forwarded-for', ip)::text, false); set role anon; end $$;
create or replace function tb.sql() returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', '', false); perform set_config('request.headers', '', false); end $$;
create or replace function tb.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tb to anon, authenticated, service_role;
create table tb.box (k text primary key, v text); grant all on tb.box to anon, authenticated, service_role;
create or replace function tb.v(k text) returns text language sql stable as $$ select v from tb.box where box.k = $1 $$;
create or replace function tb.put(k text, v text) returns void language sql as $$ insert into tb.box values (k, v) on conflict (k) do update set v = excluded.v $$;
grant execute on function tb.v(text), tb.put(text, text) to anon, authenticated, service_role;
-- the last thing the bot said in a thread, and where it is
create or replace function tb.last(th uuid) returns jsonb language sql stable security definer as $$
  select jsonb_build_object('body', body, 'meta', meta, 'role', role) from public.chat_messages where thread_id = th and role in ('ai', 'system') order by id desc limit 1 $$;
create or replace function tb.state(th uuid) returns jsonb language sql stable security definer as $$ select bot_state from public.chat_threads where id = th $$;
create or replace function tb.status(th uuid) returns text language sql stable security definer as $$ select status from public.chat_threads where id = th $$;
create or replace function tb.row(th uuid) returns jsonb language sql stable security definer as $$ select to_jsonb(t) from public.chat_threads t where id = th $$;
grant execute on function tb.last(uuid), tb.state(uuid), tb.status(uuid), tb.row(uuid) to anon, authenticated;
-- a guest posts as anon
create or replace function tb.age(th uuid) returns void language sql security definer as $$
  update public.chat_messages set created_at = created_at - interval '2 minutes' where thread_id = th and role = 'client' $$;   -- skip the 8-a-minute limit
grant execute on function tb.age(uuid) to anon, authenticated;
create or replace function tb.say(k text, msg text) returns jsonb language plpgsql as $$
begin perform tb.age((tb.v(k)::jsonb->>'thread')::uuid); return public.chat_post((tb.v(k)::jsonb->>'thread')::uuid, tb.v(k)::jsonb->>'token', msg); end $$;
create or replace function tb.th(k text) returns uuid language sql stable as $$ select (tb.v(k)::jsonb->>'thread')::uuid $$;
grant execute on function tb.say(text, text), tb.th(text) to anon, authenticated;

-- people, catalog, FAQ, knowledge base, a run, the payment methods
insert into auth.users(id, email) values (tb.u('fc1'), 'botclient1@x.test'), (tb.u('fc2'), 'botclient2@x.test'), (tb.u('fa1'), 'botchat@x.test'), (tb.u('fa2'), 'botai@x.test');
insert into public.platform_roles(user_id, role, perms) values (tb.u('fa1'), 'admin', '{chat}'), (tb.u('fa2'), 'admin', '{ai_agent}');
insert into public.items(team_id, kind, data, visible, sort_order) values
  ((select id from public.teams where is_host limit 1), 'game', '{"slug":"botgame","name":"Bot Game"}', true, -100),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"botgame","category":"Raids","title":"Phoenix Raid Clear","price":"40","options":["Mode: Selfplay | Piloted +15"],"summary":"Full clear","eta":"1 day"}', true, 1),
  ((select id from public.teams where is_host limit 1), 'service', '{"game":"botgame","category":"Raids","title":"Phoenix Secret Thing","price":"5"}', false, 2),
  ((select id from public.teams where is_host limit 1), 'faq', '{"question":"Do you offer coaching sessions?","answer":"Yes, live coaching on Discord."}', true, -100);
insert into public.chat_kb(question, answer, visible) values ('Which regions do you play on?', 'EU and NA servers.', true);
select tb.put('svc', (select id::text from public.items where data->>'title' = 'Phoenix Raid Clear'));
update public.items set data = data || '{"payment_methods":["PayPal","Crypto"],"payment_note":"Pay after we confirm."}' where kind = 'site' and team_id = (select id from public.teams where is_host limit 1);
insert into public.items(team_id, kind, data, visible)
  select (select id from public.teams where is_host limit 1), 'site', '{"payment_methods":["PayPal","Crypto"],"payment_note":"Pay after we confirm."}', true
  where not exists (select 1 from public.items where kind = 'site' and team_id = (select id from public.teams where is_host limit 1));
insert into public.orders(code, team_id, customer_name, email, client_id, items, total, status) values
  ('GH-BOTC1A01', (select id from public.teams where is_host limit 1), 'Bot One', 'botclient1@x.test', tb.u('fc1'), '[]', 50, 'in_progress'),
  ('GH-BOTGUEST', (select id from public.teams where is_host limit 1), 'Gail', 'gail@x.test', null, '[]', 30, 'pending'),
  ('GH-BOTOTHER', (select id from public.teams where is_host limit 1), 'Other', 'other@x.test', null, '[]', 99, 'completed');
update public.chat_settings set ai_on = false, bot = 'menu', ask_first = true, menu = public.chat_bot_default_menu(), bot_texts = '{}', handoff_topics = array['refund'], limit_ip_hour = 2000, limit_thread = 1000, budget_usd = 20;
delete from net.calls;
insert into public.platform_secrets(key, value) values ('support_webhook', 'https://discord.com/api/webhooks/9/support') on conflict (key) do update set value = excluded.value;

-- 1. the defaults: menu bot on, ask first, no Claude
select tb.as_anon();
select tb.ok(public.chat_config()->>'bot' = 'menu' and (public.chat_config()->>'ask_first')::boolean and not (public.chat_config()->>'ai')::boolean, 'menu bot by default');
-- nobody calls the bot's insides directly
select tb.expect_error($q$select public.chat_bot(gen_random_uuid(), 'hi')$q$, 'permission denied');
select tb.expect_error($q$select public.chat_bot_say(gen_random_uuid(), 'hi', null, null, null)$q$, 'permission denied');
select tb.expect_error($q$select public.chat_bot_save('{"mode":"off"}')$q$, 'permission denied');

-- 2. first message: the bot asks "human or instant answers?" (no AI ticket, no handoff)
select tb.put('g', public.chat_start(null, 'Gail Smith', 'gail@x.test', null, '{"game":"botgame"}')::text);
select tb.put('r', tb.say('g', 'how much is a phoenix raid?')::text);
select tb.ok((tb.v('r')::jsonb->>'bot')::boolean and not (tb.v('r')::jsonb->>'ai')::boolean and tb.v('r')::jsonb->>'ticket' is null, 'bot answered, no AI');
select tb.ok(tb.status(tb.th('g')) = 'ai' and tb.last(tb.th('g'))->>'body' like 'Thanks, Gail!%', 'asks how to continue, by first name');
select tb.ok(jsonb_array_length(tb.last(tb.th('g'))->'meta'->'choices') = 2 and (tb.last(tb.th('g'))->'meta'->>'bot')::boolean, 'two buttons: human / instant answers');
-- the client reads the buttons through chat_thread
select tb.ok((select bool_or(m->'meta'->'choices' @> '[{"n":"2"}]') from jsonb_array_elements(public.chat_thread(tb.th('g'), tb.v('g')::jsonb->>'token')->'messages') m), 'buttons reach the client');

-- 3. "2": the first question is answered from the catalog (hidden services never show)
select tb.say('g', '2');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'svc' and tb.last(tb.th('g'))->'meta'->'choices' @> '[{"n":"1","label":"Phoenix Raid Clear · Bot Game"}]', 'service list from the first question');
select tb.ok(tb.last(tb.th('g'))::text not like '%Secret Thing%', 'hidden service not listed');
select tb.say('g', '1');
select tb.ok(tb.last(tb.th('g'))->'meta'->'cards'->0->>'id' = tb.v('svc') and (tb.last(tb.th('g'))->'meta'->'cards'->0->>'price')::numeric = 40
  and (tb.last(tb.th('g'))->'meta'->'cards'->0->>'from')::boolean, 'service card: from $40, opens the service page');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'menu' and jsonb_array_length(tb.last(tb.th('g'))->'meta'->'choices') = 8, 'back on the menu with 8 buttons');

-- 4. menu numbers, Arabic digits, payment from Site & icons
select tb.say('g', '٤');
select tb.ok(tb.last(tb.th('g'))->>'body' like '%PayPal%Crypto%Pay after we confirm.%', 'payment answer from the site settings');
select tb.ok((tb.row(tb.th('g'))->>'lang') = 'en', 'Arabic digits alone keep English');
select tb.say('g', '5');
select tb.ok(tb.last(tb.th('g'))->>'body' like '%encrypted%', 'fixed answer');
-- free text → FAQ (question words count double)
select tb.say('g', 'any coaching sessions?');
select tb.ok(tb.last(tb.th('g'))->>'body' like '%live coaching on Discord%', 'FAQ match');
-- the FAQ list has the site FAQ and the knowledge base
select tb.say('g', '7');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'faq' and tb.last(tb.th('g'))::text like '%Which regions do you play on?%', 'FAQ list includes the knowledge base');
select tb.put('kbn', (select x->>'n' from jsonb_array_elements(tb.last(tb.th('g'))->'meta'->'choices') x where x->>'label' = 'Which regions do you play on?'));
select tb.say('g', tb.v('kbn'));
select tb.ok(tb.last(tb.th('g'))->>'body' like '%EU and NA servers.%', 'knowledge-base answer by number');

-- 5. games → services
select tb.say('g', '1');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'game' and tb.last(tb.th('g'))->'meta'->'choices' @> '[{"n":"1","label":"Bot Game"}]', 'games as buttons');
select tb.say('g', '1');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'svc' and jsonb_array_length(tb.state(tb.th('g'))->'ids') = 1, 'services of that game (visible only)');
select tb.say('g', '0');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'menu', '0 = main menu');

-- 6. tracking: own order (same e-mail) shows the status; someone else's order only gets the tracking link
select tb.say('g', '2');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'code', 'asks for the order code');
select tb.say('g', 'gh-botguest');
-- 47 (changed on purpose): the same e-mail alone gives only the link; an order linked to this chat shows its status
select tb.ok(tb.last(tb.th('g'))->>'body' not like '%waiting to start%', 'the code and the e-mail are not enough');
reset role; select tb.sql(); update public.chat_threads set order_id = (select id from public.orders where code = 'GH-BOTGUEST') where id = tb.th('g');
select tb.say('g', '2'); select tb.say('g', 'gh-botguest');
select tb.ok(tb.last(tb.th('g'))->>'body' like 'Order GH-BOTGUEST: waiting to start, not paid yet.%', 'own order status');
select tb.ok(tb.row(tb.th('g'))->>'order_id' is not null, 'chat linked to the order');
select tb.say('g', 'GH-BOTOTHER');
select tb.ok(tb.last(tb.th('g'))->>'body' like 'Open the tracking page to see order GH-BOTOTHER.%' and tb.last(tb.th('g'))::text not like '%completed%'
  and tb.last(tb.th('g'))->'meta'->'cards'->0->>'code' = 'GH-BOTOTHER', 'other order: link only, no status');

-- 7. upcoming runs (none) and Arabic
select tb.say('g', '3');
select tb.ok(tb.last(tb.th('g'))->>'body' like 'No runs are scheduled%', 'no runs');
select tb.say('g', 'القائمة');
select tb.ok((tb.row(tb.th('g'))->>'lang') = 'ar' and tb.last(tb.th('g'))->>'body' like 'كيف أساعدك%'
  and tb.last(tb.th('g'))->'meta'->'choices' @> '[{"n":"2","label":"تتبع طلبي"}]', 'Arabic menu');

-- 8. three misses in a row: menu, offer a human, then hand over
select tb.say('g', 'zzqx wobble');
select tb.ok(tb.state(tb.th('g'))->>'miss' = '1', 'first miss');
select tb.say('g', 'zzqx wobble again');
select tb.ok(tb.state(tb.th('g'))->>'step' = 'choose' and tb.state(tb.th('g'))->>'miss' = '2', 'second miss offers a human');
select tb.say('g', 'zzqx wobble more');
select tb.ok(tb.status(tb.th('g')) = 'waiting', 'third miss hands over');
reset role; select tb.sql();
select tb.ok((select handoff_reason from public.chat_threads where id = tb.th('g')) = 'the menu bot could not help', 'handoff reason');
select tb.ok((select count(*) from net.calls) = 1, 'one Discord ping');
-- once a human has it, the bot stays quiet
select tb.as_anon();
select tb.put('n', (select count(*)::text from jsonb_array_elements(public.chat_thread(tb.th('g'), tb.v('g')::jsonb->>'token')->'messages') m where m->>'role' = 'ai'));
select tb.say('g', '1');
select tb.ok((select count(*)::text from jsonb_array_elements(public.chat_thread(tb.th('g'), tb.v('g')::jsonb->>'token')->'messages') m where m->>'role' = 'ai') = tb.v('n'), 'bot silent while waiting');

-- 9. "1" on the first question = a human at once; handoff topics still win
select tb.put('h', public.chat_start(null, 'Hana', 'hana@x.test')::text);
select tb.say('h', 'hello');
select tb.say('h', '1');
select tb.ok(tb.status(tb.th('h')) = 'waiting', '"1" → human');
select tb.put('t', public.chat_start(null, 'Tom', 'tom@x.test')::text);
select tb.say('t', 'I want a refund');
select tb.ok(tb.status(tb.th('t')) = 'waiting' and (tb.row(tb.th('t'))->>'handoff_reason') = 'topic: refund', 'refund topic goes to a human');
select tb.put('w', public.chat_start(null, 'Wes', 'wes@x.test')::text);
select tb.say('w', 'hi'); select tb.say('w', '2'); select tb.say('w', 'can I talk to a real person');
select tb.ok(tb.status(tb.th('w')) = 'waiting', 'asking for a person hands over');

-- 10. a signed-in client: their orders as buttons
select tb.as_user(tb.u('fc1'));
select tb.put('c', public.chat_start(null, null, null)::text);
select tb.say('c', 'hello'); select tb.say('c', '2'); select tb.say('c', '2');
select tb.ok(tb.state(tb.th('c'))->>'step' = 'code' and tb.last(tb.th('c'))->'meta'->'choices' @> '[{"n":"1"}]' and tb.last(tb.th('c'))::text like '%GH-BOTC1A01%'
  and tb.last(tb.th('c'))::text not like '%GH-BOTOTHER%', 'own orders listed, nobody else''s');
select tb.say('c', '1');
select tb.ok(tb.last(tb.th('c'))->>'body' like 'Order GH-BOTC1A01: in progress%', 'pick an order by number');
-- another client can't read this chat
select tb.as_user(tb.u('fc2'));
select tb.ok((select count(*) from public.chat_messages where thread_id = tb.th('c')) = 0, 'other client sees no bot messages');

-- 11. settings: only ai_agent; validation; custom sentences; modes
select tb.as_user(tb.u('fa1'));
select tb.expect_error($q$select public.chat_bot_save('{"mode":"off"}')$q$, 'AI agent permission');
select tb.as_user(tb.u('fa2'));
select tb.expect_error($q$select public.chat_bot_save('{"menu":[{"label":"X","action":"hack"}]}')$q$, 'Unknown menu action');
select tb.expect_error($q$select public.chat_bot_save('{"menu":[{"label":"X","action":"answer"}]}')$q$, 'Write the answer');
select tb.expect_error($q$select public.chat_bot_save('{"menu":[{"label":"","action":"human"}]}')$q$, 'needs a name');
select tb.expect_error($q$select public.chat_bot_save('{"mode":"magic"}')$q$, 'Pick Claude AI');
select public.chat_bot_save('{"ask_first":false,"menu":[{"label":"Opening hours","action":"answer","answer":"Every day 10-22."},{"label":"Human please","action":"human"}],"bot_texts":{"more":{"en":"Need more?"},"nope":{"en":"x"}}}');
reset role; select tb.sql();
select tb.ok((select not ask_first and jsonb_array_length(menu) = 2 and bot_texts = '{"more":{"en":"Need more?"}}' from public.chat_settings), 'saved; unknown sentence keys dropped');
select tb.ok((select count(*) from public.audit_log where action = 'chat_bot_settings') >= 1, 'audited');
select tb.as_anon('10.1.0.2');
select tb.put('k', public.chat_start(null, 'Kim', 'kim@x.test')::text);
select tb.say('k', '1');
select tb.ok(tb.last(tb.th('k'))->>'body' = E'Every day 10-22.\n\nNeed more?', 'no "ask first": number goes straight to the menu; custom sentence used');
-- team only: the bot is off, chats go to a human
select tb.as_user(tb.u('fa2'));
select public.chat_bot_save('{"mode":"off"}');
select tb.as_anon('10.1.0.3');
select tb.ok(public.chat_config()->>'bot' = 'off', 'team only');
select tb.put('o', public.chat_start(null, 'Ola', 'ola@x.test')::text);
select tb.say('o', 'hello');
select tb.ok(tb.status(tb.th('o')) = 'waiting', 'team only: a human answers');
-- Claude AI: the ticket comes back as before; out of budget the menu bot (fallback) answers instead
select tb.as_user(tb.u('fa2'));
select public.chat_bot_save('{"mode":"ai","fallback":"menu"}');
reset role; select tb.sql();
select tb.ok((select ai_on and bot = 'menu' from public.chat_settings), 'AI on with the menu bot as fallback');
select tb.as_anon('10.1.0.4');
select tb.put('a', public.chat_start(null, 'Ari', 'ari@x.test')::text);
select tb.put('ra', tb.say('a', 'hello')::text);
select tb.ok((tb.v('ra')::jsonb->>'ai')::boolean and tb.v('ra')::jsonb->>'ticket' is not null, 'AI mode gives a ticket');
reset role; select tb.sql();
update public.chat_threads set ai_ticket = null where id = tb.th('a');
update public.chat_settings set budget_usd = 0.000001;
insert into public.chat_usage(thread_id, kind, model, tokens_in, tokens_out, cost_usd) values (tb.th('a'), 'reply', 'claude-haiku-5-5', 1, 1, 1);
select tb.as_anon('10.1.0.4');
select tb.ok(public.chat_config()->>'bot' = 'menu', 'over budget: the menu bot is shown');
select tb.put('ra', tb.say('a', '1')::text);
select tb.ok(not (tb.v('ra')::jsonb->>'ai')::boolean and (tb.v('ra')::jsonb->>'bot')::boolean and tb.status(tb.th('a')) = 'ai', 'over budget: menu bot answers, free');

reset role; select tb.sql();
rollback;

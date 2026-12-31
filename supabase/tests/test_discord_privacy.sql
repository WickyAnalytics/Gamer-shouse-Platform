-- Phase 10 (35_discord_privacy.sql): no customer name, contact or notes in anything built for Discord.
-- Local test database only; rolled back at the end.
\set ON_ERROR_STOP 1
begin;
create or replace function public.dp_ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
insert into public.orders(code, team_id, game, game_name, customer_name, discord, email, notes, items, total, payment_status)
select 'DP-ONE00000', id, 'wow', 'World of Warcraft', 'Zed Private', 'zed#9999', 'zed@private.test', 'my phone 555-0199', '[{"title":"Raid","qty":1,"price":98765}]', 98765, 'paid'
  from public.teams where is_host;
-- the bot's message
select public.dp_ok(public.discord_order_payload(o.id)::text !~* 'zed|private\.test|555-0199', 'bot message: no name, contact or notes') from public.orders o where code = 'DP-ONE00000';
select public.dp_ok(public.discord_order_payload(o.id)->'message'->'embeds'->0->>'description' ~ 'World of Warcraft', 'the game is named') from public.orders o where code = 'DP-ONE00000';
select public.dp_ok(public.discord_order_payload(o.id)::text !~ '\$|98765' and public.discord_order_payload(o.id)->'message'->'embeds'->0->>'description' ~ 'Raid ×1', 'services stay, no price or total (50, changed on purpose)') from public.orders o where code = 'DP-ONE00000';
-- the webhook message (full and short)
select public.dp_ok((public.order_embed(o, t, 'x', 1, true))::text !~* 'zed|private\.test|555-0199', 'webhook message: no name, contact or notes')
  from public.orders o join public.teams t on t.id = o.team_id where o.code = 'DP-ONE00000';
select public.dp_ok(pg_get_functiondef('public.post_order_message(text,text)'::regprocedure) !~ '''who'', o\.customer_name', 'relayed chat is signed Client');
rollback;

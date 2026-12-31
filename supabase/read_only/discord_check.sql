-- READ ONLY (one SELECT, changes nothing). Paste into Supabase → SQL Editor to see why an order did not appear in Discord.
-- It never shows a token, a secret or a webhook address: only "yes" or "no".
with h as (select * from public.teams where is_host limit 1),
     s as (select t.* from public.team_secrets t join h on h.id = t.team_id),
     k as (select max(value) filter (where key = 'functions_url') as url, max(value) filter (where key = 'sync_secret') as sec from public.platform_secrets),
     o as (select x.* from public.orders x where x.payment_status = 'paid' and not x.archived order by x.paid_at desc nulls last limit 1)
select 1 as nr, 'Is the bot turned on (Admin page, Discord bot)?' as question,
       case when k.url is null and k.sec is null then 'NO' when k.url is null then 'NO: the function address is missing' when k.sec is null then 'NO: the secret is missing'
            when k.url !~ '^https://[a-z0-9]+\.supabase\.co/functions/v1/discord/?$' then 'yes, but the address does not end in /functions/v1/discord' else 'yes' end as answer from k
union all select 2, 'Does the main team have a channel ID (needed by the bot)?', case when coalesce((select discord_channel_id from s), '') = '' then 'NO' else 'yes' end
union all select 3, 'Does the main team have a webhook (used only when the bot is off)?', case when coalesce((select discord_webhook from s), '') = '' then 'NO' else 'yes' end
union all select 4, 'The newest paid order', coalesce((select code || ' · team ' || case when o.team_id = h.id then 'main' else 'another team' end || ' · paid ' || coalesce(to_char(paid_at, 'DD Mon HH24:MI'), '?') from o, h), 'none')
union all select 5, 'Does that order have a Discord post?', coalesce((select case when discord_message_id is null then 'NO' when discord_message_id like 'pending:%' then 'NO: it is stuck while posting' else 'yes' end from o), '-')
union all select 6, 'Can the database send messages out (pg_net)?', case when to_regclass('net._http_response') is null then 'NO: turn on the extension pg_net (Database, Extensions)' else 'yes' end
union all select 7, 'Messages waiting to be sent', case when to_regclass('net.http_request_queue') is null then '-' else (xpath('//n/text()', query_to_xml('select count(*) as n from net.http_request_queue', true, false, '')))[1]::text end
union all select 8, 'The last answers (last 6 hours)', case when to_regclass('net._http_response') is null then '-' else coalesce(nullif(replace(array_to_string(xpath('//a/text()',
       query_to_xml('select to_char(created, ''HH24:MI'') || '' = '' || coalesce(status_code::text, ''no answer'') || '' '' || left(coalesce(error_msg, content, ''''), 160) as a from net._http_response order by created desc limit 6', true, false, ''))::text[], E'\n'), '&quot;', '"'), ''), 'none: nothing was sent') end
order by nr;

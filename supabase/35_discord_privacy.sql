-- 35_discord_privacy.sql: Phase 10, no customer details in Discord (SEC-16) and Start keeps the booster (BUG-13).
-- Needs 07 and 19. Safe to run twice. No table, column or row changes, and no Edge Function change (nothing to paste).
--
-- What changes in Discord (owner's choices, 2026-12-19):
--   * order posts no longer show the customer's name, Discord, e-mail or notes (Total stays)
--   * a relayed client chat message is shown as from "Client" (the message text itself is relayed as before)
--   * Start on an order that already has a booster keeps that booster. On an unassigned order it works as before.
-- This replaces 28_discord_assignment_mode.sql: do not run 28.
-- Messages already in Discord keep their old text until the bot next edits them (webhook posts are never edited).

create or replace function public.order_lead(o public.orders) returns text
language plpgsql stable set search_path = public as $$
declare rt text; ft text;
begin
  select name into rt from public.teams where id = o.requested_team;
  select name into ft from public.teams where id = o.fulfil_team;
  return 'A customer requested '   -- 35:
      || case when coalesce(o.category, '') <> '' then 'a service under the category **' || o.category || '**' else 'a custom service' end
      || case when coalesce(o.game_name, '') <> '' then ' from the game **' || o.game_name || '**' else '' end || '.'
      || E'\n'
      || case when ft is not null then '**Team:** ' || ft || ' (assigned)'
              when rt is not null then '**Team:** ' || rt || ' (chosen by the client, waiting for the team to accept)'
              else '**Team:** none chosen. The owner decides: take it or pass it to a team.' end;
end $$;

create or replace function public.order_embed(o public.orders, t public.teams, headline text, color int, p_full boolean) returns jsonb
language plpgsql stable set search_path = public as $$
declare f jsonb; tn text;
begin
  select name into tn from public.teams where id = coalesce(o.fulfil_team, o.requested_team);
  f := jsonb_build_array(
    jsonb_build_object('name','Game','value',coalesce(nullif(o.game_name,''),'—'),'inline',true),
    jsonb_build_object('name','Category','value',coalesce(nullif(o.category,''),'—'),'inline',true),
    jsonb_build_object('name','Team','value',coalesce(tn || case when o.fulfil_team is null then ' (requested)' else '' end, 'No team chosen'),'inline',true),
    jsonb_build_object('name','Status','value',initcap(replace(o.status,'_',' ')),'inline',true),
    jsonb_build_object('name','Payment','value',initcap(o.payment_status) || case when o.payment_plan = 'upfront' then case when o.payment_status = 'paid' then '' else ' (must pay before work starts)' end else ' (older order: pays after)' end,'inline',true));
  if p_full then
    f := f || jsonb_build_array(
      jsonb_build_object('name','Total','value','$' || trim(trailing '.' from trim(trailing '0' from to_char(o.total,'FM999999990.00'))),'inline',true));
    -- 35: no customer name, Discord, e-mail or notes here: staff read them on the website
  end if;
  return jsonb_build_object(
    'username', left(t.name || ' orders', 80),
    'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),   -- customer text can never ping @everyone
    'embeds', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'title', left(headline, 250),
      'description', nullif(left(case when p_full then public.order_lead(o) || E'\n\n' else '' end || public.order_items_text(o.items), 3800), ''),
      'color', color,
      'url', case when coalesce(t.site_url,'') ~ '^https?://' then rtrim(t.site_url,'/') || '/#/dashboard' end,
      'fields', f,
      'footer', jsonb_build_object('text', 'Order ' || o.code),
      'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))));
end $$;

create or replace function public.post_order_message(p_code text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; t public.teams; b text := left(trim(coalesce(p_body,'')), 1000);
begin
  if b = '' then raise exception 'Write a message first'; end if;
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  if o.client_id is not null and o.client_id is distinct from auth.uid() then raise exception 'Sign in with the account that placed this order'; end if;
  if (select count(*) from public.order_messages where order_id = o.id and sender = 'client' and created_at > now() - interval '1 minute') >= 10 then raise exception 'Slow down a little. Try again in a minute'; end if;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'client', o.customer_name, b);
  select * into t from public.teams where id = o.team_id;
  if public.bot_enabled() then perform public.discord_sync(o.id, 'chat', jsonb_build_object('who', 'Client', 'text', b));
  else perform public.discord_post(coalesce(o.fulfil_team, o.team_id), public.order_embed(o, t, '💬 ' || o.code || ' · Client: ' || left(b, 180), 3900150, false)); end if;
end $$;

create or replace function public.discord_order_action(p_order uuid, p_action text, p_discord_id text) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare o public.orders; uid uuid; nm text; plat boolean; resp uuid; lead boolean; tm uuid;
begin
  select user_id into uid from public.profiles where discord_id = p_discord_id;
  if uid is null then return jsonb_build_object('ok', false, 'error', 'Your Discord is not linked to an account. On the website open My orders and paste your Discord ID under "Link Discord".'); end if;
  select * into o from public.orders where id = p_order; if not found then return jsonb_build_object('ok', false, 'error', 'Order not found.'); end if;
  plat := exists (select 1 from auth.users u join public.platform_admins p on lower(u.email) = p.email where u.id = uid and u.email_confirmed_at is not null);
  resp := coalesce(o.fulfil_team, o.requested_team, o.team_id);
  lead := exists (select 1 from public.team_members m where m.user_id = uid and m.role in ('owner','admin') and m.team_id in (resp, o.team_id));
  if not (plat or lead) then return jsonb_build_object('ok', false, 'error', 'Only admins and the team leader of this order can use these buttons.'); end if;
  select coalesce((select display_name from public.team_members where user_id = uid order by (team_id = resp) desc limit 1), (select split_part(email, '@', 1) from auth.users where id = uid)) into nm;
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('app.discord_skip', '1', true);
  if p_action = 'take' then
    if o.fulfil_team is not null then return jsonb_build_object('ok', false, 'error', 'This order already has a team.'); end if;
    tm := coalesce(o.requested_team, o.team_id);
    perform set_config('app.routing', '1', true);
    update public.orders set fulfil_team = tm where id = o.id;
  elsif p_action = 'start' then
    if public.order_awaits_payment(o) then return jsonb_build_object('ok', false, 'error', 'Not paid yet. Work starts only after payment. Press "Mark paid" once the client has paid, then Start.'); end if;
    -- 35: keep the booster who already has the order (BUG-13); an unassigned order goes to whoever presses, as before
    update public.orders set status = 'in_progress', assigned_to = coalesce(o.assigned_to, uid),
      assigned_name = case when o.assigned_to is null then nm else o.assigned_name end
     where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;

-- same grants as 19: only the Edge Function (service role) calls it
revoke execute on function public.discord_order_action(uuid, text, text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_action(uuid, text, text) to service_role;
  end if;
end $$;

select 'discord privacy ready' as result;

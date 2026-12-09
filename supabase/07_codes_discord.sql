-- ════════════════════════════════════════════════════════════════════
--  07 · Team codes + one Discord message per order (with buttons)
--  Run AFTER 06_payouts.sql. Safe to run twice.
--
--  Team codes: every team has a short code (e.g. K7M2QX). A client types it in the
--  order form, sees the team name and its members to confirm, and the order is sent
--  to that team. Codes are private: nobody can list them.
--
--  Discord bot (optional): one message per order that updates in place and has buttons
--  (Take, Start, Complete, Paid, Cancel…) that only admins and the team leader can use.
--  Needs the Edge Function in supabase/functions/discord (see docs/DISCORD.md).
--  Without the bot, the old webhook messages keep working.
-- ════════════════════════════════════════════════════════════════════

-- ── 1. team codes ───────────────────────────────────────────────────
create table if not exists public.team_codes (
  team_id uuid primary key references public.teams(id) on delete cascade,
  code    text not null unique check (code ~ '^[A-Z0-9]{4,12}$'),
  created_at timestamptz not null default now());
alter table public.team_codes enable row level security;
drop policy if exists "codes staff read" on public.team_codes;
create policy "codes staff read" on public.team_codes for select using (public.is_team_staff(team_id));
revoke all on public.team_codes from anon, authenticated;
grant select on public.team_codes to authenticated;

create or replace function public.gen_team_code() returns text language plpgsql as $$
declare a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; c text; i int;
begin
  loop
    c := ''; for i in 1..6 loop c := c || substr(a, 1 + floor(random() * length(a))::int, 1); end loop;
    exit when not exists (select 1 from public.team_codes where code = c);
  end loop;
  return c;
end $$;
insert into public.team_codes(team_id, code) select id, public.gen_team_code() from public.teams on conflict do nothing;
create or replace function public.team_code_for_new() returns trigger language plpgsql security definer set search_path = public as $$
begin insert into public.team_codes(team_id, code) values (new.id, public.gen_team_code()) on conflict do nothing; return new; end $$;
drop trigger if exists team_code_for_new on public.teams;
create trigger team_code_for_new after insert on public.teams for each row execute function public.team_code_for_new();

create or replace function public.set_team_code(p_team uuid, p_code text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := upper(trim(coalesce(p_code, '')));
begin
  if not public.is_team_admin(p_team) then raise exception 'Only team owners and admins change the code'; end if;
  if c = '' then c := public.gen_team_code(); end if;
  if c !~ '^[A-Z0-9]{4,12}$' then raise exception 'Use 4 to 12 letters or numbers'; end if;
  begin
    insert into public.team_codes(team_id, code) values (p_team, c) on conflict (team_id) do update set code = excluded.code, created_at = now();
  exception when unique_violation then raise exception 'That code is already used by another team'; end;
  return c;
end $$;

-- public: type a code, get the team to confirm (name, logo, members). Unknown code → null.
create or replace function public.team_by_code(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t public.teams;
begin
  select tt.* into t from public.teams tt join public.team_codes c on c.team_id = tt.id where c.code = upper(trim(coalesce(p_code, '')));
  if not found then return null; end if;
  return jsonb_build_object('slug', t.slug, 'name', t.name, 'logo', t.logo, 'tagline', t.tagline, 'games', to_jsonb(t.games),
    'members', coalesce((select jsonb_agg(jsonb_build_object('name', m.display_name, 'role', case when m.role in ('owner','admin') then 'Team leader' else 'Booster' end)
        order by (m.role in ('owner','admin')) desc, m.display_name) from public.team_members m where m.team_id = t.id), '[]'::jsonb));
end $$;

-- the client's order form now sends the team CODE
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text, p_team_req text default null, p_discount text default null)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; dc public.discount_codes; pct int := 0; sub numeric; gname text; lines jsonb; tot numeric; c text; n int := 0; rt uuid; cats text;
begin
  select * into t from public.teams where slug = p_team;
  if not found then raise exception 'Unknown team'; end if;
  if coalesce(trim(p_name),'') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if coalesce(trim(p_discord),'') = '' and coalesce(trim(p_email),'') = '' then raise exception 'Add a Discord username or an email so we can reach you'; end if;
  if char_length(coalesce(p_discord,'')) > 120 or char_length(coalesce(p_email,'')) > 160 or char_length(coalesce(p_notes,'')) > 3000 then raise exception 'Some text is too long'; end if;
  if coalesce(p_email,'') <> '' and p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email address doesn''t look right'; end if;
  if p_plan is null or p_plan not in ('upfront','after') then p_plan := 'after'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 100 then raise exception 'Your order is empty'; end if;
  if jsonb_array_length(p_items) = 0 and char_length(coalesce(trim(p_notes),'')) < 5 then raise exception 'Please describe what you need'; end if;
  if (select count(*) from public.orders where team_id = t.id and created_at > now() - interval '1 minute') >= 30 then raise exception 'We are receiving a lot of orders right now. Please try again in a minute'; end if;
  if coalesce(p_team_req,'') <> '' then
    select team_id into rt from public.team_codes where code = upper(trim(p_team_req));
    if rt is null then raise exception 'That team code was not found. Check it, or leave it empty and we will pick a team'; end if;
  end if;

  -- prices and titles come from OUR catalog, never from the browser
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.data->>'title', 'category', s.data->>'category', 'qty', q.qty,
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then public.opt_price(regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric, s.data->'options', q.opts) end,
           'opts', public.opt_labels(s.data->'options', q.opts),
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty, coalesce(x->'opts', '[]'::jsonb) as opts from jsonb_array_elements(p_items) x) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and jsonb_array_length(p_items) > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;
  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  sub := tot;
  if coalesce(trim(p_discount),'') <> '' then
    select * into dc from public.discount_codes where team_id = t.id and upper(code) = upper(trim(p_discount)) and active and (max_uses is null or uses < max_uses) and (expires_at is null or expires_at > now()) and (min_total is null or sub >= min_total);
    if not found then raise exception 'That discount code is not valid for this order'; end if;
    pct := dc.percent; tot := round(sub * (100 - pct) / 100.0, 2);
  end if;
  select string_agg(distinct nullif(l->>'category',''), ', ') into cats from jsonb_array_elements(lines) l;
  select data->>'name' into gname from public.items where team_id = t.id and kind = 'game' and data->>'slug' = p_game limit 1;

  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, game, game_name, category, requested_team, customer_name, discord, email, items, total, notes, payment_plan, subtotal, discount_code, discount_percent)
      values (auth.uid(), c, t.id, p_game, gname, left(cats, 300), rt, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan, sub, dc.code, pct);
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  if dc.id is not null then update public.discount_codes set uses = uses + 1 where id = dc.id; end if;
  return c;
end $$;

-- ── 2. Discord bot: one message per order, edited in place ──────────
alter table public.orders add column if not exists discord_channel_id text;
alter table public.orders add column if not exists discord_message_id text;
alter table public.team_secrets add column if not exists discord_channel_id text;
alter table public.profiles add column if not exists discord_id text check (discord_id is null or discord_id ~ '^\d{15,25}$');
create unique index if not exists profiles_discord_id on public.profiles(discord_id) where discord_id is not null;
create table if not exists public.platform_secrets (key text primary key, value text not null);
alter table public.platform_secrets enable row level security;
revoke all on public.platform_secrets from anon, authenticated;

create or replace function public.bot_enabled() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.platform_secrets where key = 'functions_url') and exists (select 1 from public.platform_secrets where key = 'sync_secret') $$;

create or replace function public.set_discord_bot(p_url text, p_secret text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  if coalesce(trim(p_url), '') = '' then delete from public.platform_secrets where key in ('functions_url', 'sync_secret'); return; end if;
  if p_url !~ '^https://' or char_length(coalesce(p_secret, '')) < 12 then raise exception 'Use the https:// function URL and a secret of at least 12 characters'; end if;
  insert into public.platform_secrets(key, value) values ('functions_url', trim(p_url)), ('sync_secret', p_secret)
    on conflict (key) do update set value = excluded.value;
end $$;

create or replace function public.discord_bot_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  return jsonb_build_object('enabled', public.bot_enabled(), 'url', (select value from public.platform_secrets where key = 'functions_url'));
end $$;

create or replace function public.set_team_channel(p_team uuid, p_channel text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  if coalesce(trim(p_channel), '') <> '' and trim(p_channel) !~ '^\d{15,25}$' then raise exception 'A channel ID is a long number. Right click the channel in Discord → Copy Channel ID'; end if;
  insert into public.team_secrets(team_id, discord_channel_id) values (p_team, nullif(trim(p_channel), ''))
    on conflict (team_id) do update set discord_channel_id = excluded.discord_channel_id;
end $$;

create or replace function public.discord_status(p_team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  return jsonb_build_object('bot', public.bot_enabled(), 'channel', (select discord_channel_id from public.team_secrets where team_id = p_team),
    'webhook', coalesce((select discord_webhook <> '' from public.team_secrets where team_id = p_team), false), 'code', (select code from public.team_codes where team_id = p_team));
end $$;

create or replace function public.set_my_discord_id(p_id text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if coalesce(trim(p_id), '') <> '' and trim(p_id) !~ '^\d{15,25}$' then raise exception 'A Discord ID is a long number (15 to 25 digits). Turn on Developer Mode, right click yourself → Copy User ID'; end if;
  begin
    insert into public.profiles(user_id, display_name) values (auth.uid(), split_part((select email from auth.users where id = auth.uid()), '@', 1)) on conflict (user_id) do nothing;
    update public.profiles set discord_id = nullif(trim(p_id), '') where user_id = auth.uid();
  exception when unique_violation then raise exception 'That Discord ID is already linked to another account'; end;
end $$;

-- every webhook post stays quiet while the bot is on (the bot keeps ONE message per order instead)
create or replace function public.discord_post(p_team uuid, p_payload jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare w text;
begin
  if coalesce(current_setting('app.import', true), '') = '1' then return; end if;
  if public.bot_enabled() and coalesce(current_setting('app.discord_force', true), '') <> '1' then return; end if;
  select discord_webhook into w from public.team_secrets where team_id = p_team;
  if coalesce(w,'') = '' then return; end if;
  begin
    perform net.http_post(url := w, body := p_payload, headers := '{"Content-Type":"application/json"}'::jsonb);
  exception when others then
    raise warning 'discord_post failed: %', sqlerrm;
  end;
end $$;
create or replace function public.test_discord(p_team uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t public.teams;
begin
  if not public.is_team_admin(p_team) then raise exception 'Admins only'; end if;
  select * into t from public.teams where id = p_team;
  perform set_config('app.discord_force', '1', true);
  perform public.discord_post(p_team, jsonb_build_object('username', left(t.name || ' orders', 80), 'allowed_mentions', jsonb_build_object('parse','[]'::jsonb),
    'content', '✅ Discord notifications are connected. New orders and status changes will appear in this channel.'));
end $$;

-- call the Edge Function (asynchronously, after commit)
create or replace function public.discord_sync(p_order uuid, p_op text, p_extra jsonb default '{}'::jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare u text; s text;
begin
  select value into u from public.platform_secrets where key = 'functions_url'; select value into s from public.platform_secrets where key = 'sync_secret';
  if u is null or s is null then return; end if;
  begin
    perform net.http_post(url := u, body := jsonb_build_object('op', p_op, 'order_id', p_order) || coalesce(p_extra, '{}'::jsonb),
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-sync-secret', s));
  exception when others then raise warning 'discord_sync failed: %', sqlerrm; end;
end $$;

create or replace function public.orders_discord_trigger() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.import', true), '') = '1' or coalesce(current_setting('app.discord_skip', true), '') = '1' then return null; end if;
  if tg_op = 'UPDATE' and (new.status, new.payment_status, new.assigned_name, new.fulfil_team, new.requested_team, new.archived, new.client_confirmed_at, new.total)
       is not distinct from (old.status, old.payment_status, old.assigned_name, old.fulfil_team, old.requested_team, old.archived, old.client_confirmed_at, old.total) then return null; end if;
  if public.bot_enabled() then perform public.discord_sync(new.id, 'upsert'); end if;
  return null;
end $$;
drop trigger if exists orders_discord_trigger on public.orders;
create trigger orders_discord_trigger after insert or update on public.orders for each row execute function public.orders_discord_trigger();

-- a client's chat message is posted as a reply under the order's message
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
  if public.bot_enabled() then perform public.discord_sync(o.id, 'chat', jsonb_build_object('who', o.customer_name, 'text', b));
  else perform public.discord_post(coalesce(o.fulfil_team, o.team_id), public.order_embed(o, t, '💬 ' || o.code || ' · Client: ' || left(b, 180), 3900150, false)); end if;
end $$;

-- what the Edge Function needs to draw the message (service role only)
create or replace function public.discord_order_payload(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; t public.teams; head text; col int; ch text; tn text; last_ev text;
begin
  select * into o from public.orders where id = p_order; if not found then return null; end if;
  select * into t from public.teams where id = o.team_id;
  select name into tn from public.teams where id = coalesce(o.fulfil_team, o.requested_team);
  select s.discord_channel_id into ch from public.team_secrets s where s.team_id in (coalesce(o.fulfil_team, o.requested_team, o.team_id)) and s.discord_channel_id is not null;
  if ch is null then select s.discord_channel_id into ch from public.team_secrets s where s.team_id = o.team_id; end if;
  head := case when o.archived then '🗄️ ' || o.code || ' · Archived'
    when o.status = 'cancelled' then '🚫 ' || o.code || ' · Cancelled'
    when o.status = 'completed' then '✅ ' || o.code || ' · Completed' || case when o.payment_status = 'paid' then ' · Paid' else ' · awaiting payment' end || case when o.client_confirmed_at is not null then ' · client confirmed' else '' end
    when o.status = 'in_progress' then '🛠️ ' || o.code || ' · In progress' || coalesce(' · ' || o.assigned_name, '')
    when o.fulfil_team is null then '🆕 ' || o.code || ' · Pending · needs a team'
    else '🕒 ' || o.code || ' · Pending · ' || coalesce(tn, 'team') end;
  col := case when o.status = 'completed' then 2278750 when o.status = 'in_progress' then 3900150 when o.status = 'cancelled' then 7041664 when o.fulfil_team is null then 16096779 else 10181046 end;
  select e.actor_name || ': ' || e.detail into last_ev from public.order_events e where e.order_id = o.id order by e.id desc limit 1;
  return jsonb_build_object('order_id', o.id, 'code', o.code, 'status', o.status, 'payment', o.payment_status, 'archived', o.archived, 'has_team', o.fulfil_team is not null,
    'channel_id', ch, 'sent_channel_id', o.discord_channel_id, 'message_id', o.discord_message_id,
    'message', jsonb_set(public.order_embed(o, t, head, col, true), '{embeds,0,footer,text}', to_jsonb('Order ' || o.code || coalesce(' · last: ' || left(last_ev, 120), ''))));
end $$;

create or replace function public.discord_store_message(p_order uuid, p_channel text, p_message text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('app.discord_skip', '1', true); perform set_config('app.split', '1', true);
  update public.orders set discord_channel_id = nullif(p_channel, ''), discord_message_id = nullif(p_message, '') where id = p_order;
end $$;


-- one writer at a time per order, so two quick changes never post two messages
create or replace function public.discord_claim_message(p_order uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform set_config('app.discord_skip', '1', true); perform set_config('app.split', '1', true);
  update public.orders set discord_message_id = 'pending:' || extract(epoch from now())::bigint
   where id = p_order and (discord_message_id is null or (discord_message_id like 'pending:%' and split_part(discord_message_id, ':', 2)::bigint < extract(epoch from now())::bigint - 30));
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- a button was clicked in Discord. Only platform admins and team leaders (owner/admin) of the responsible team may act.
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
  elsif p_action = 'start' then update public.orders set status = 'in_progress', assigned_to = uid, assigned_name = nm where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;

-- grants
grant execute on function public.team_by_code(text), public.gen_team_code() to anon, authenticated;
revoke execute on function public.gen_team_code() from anon, authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text,text,text), public.post_order_message(text,text) to anon, authenticated;
grant execute on function public.set_team_code(uuid,text), public.set_team_channel(uuid,text), public.discord_status(uuid), public.set_my_discord_id(text), public.set_discord_bot(text,text), public.discord_bot_status(), public.test_discord(uuid) to authenticated;
revoke execute on function public.discord_claim_message(uuid), public.discord_sync(uuid,text,jsonb), public.discord_order_payload(uuid), public.discord_store_message(uuid,text,text), public.discord_order_action(uuid,text,text), public.bot_enabled(),
  public.discord_post(uuid,jsonb), public.team_code_for_new(), public.orders_discord_trigger() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_payload(uuid), public.discord_store_message(uuid,text,text), public.discord_claim_message(uuid), public.discord_order_action(uuid,text,text) to service_role;
  end if;
end $$;
select 'Team codes and Discord bot ready' as result;

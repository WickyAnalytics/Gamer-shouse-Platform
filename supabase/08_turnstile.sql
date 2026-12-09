-- 08 · Spam protection with Cloudflare Turnstile (v8, Phase 0)
-- Run once after 01–07. Safe to run again. Changes nothing until an admin turns it on (Admin → Spam protection).
--
-- How it works
--   1. The browser shows a Turnstile check and sends the token to the `captcha` Edge Function.
--   2. The function verifies the token with Cloudflare (server side, secret key never reaches the browser) and calls
--      captcha_issue() with the service role. That returns a one-time pass id, valid for 10 minutes.
--   3. The browser calls create_order_checked(pass, …) or post_order_message_checked(pass, …). Those mark the pass used
--      in the current transaction and call the normal create_order / post_order_message.
--   4. Triggers on orders and order_messages refuse a client insert that did not come with a pass used in the same
--      transaction. So calling create_order directly does not get around the check.
--   Staff, platform admins and the SQL editor are never asked for a pass (imports, manual orders).
--   Sign-up and sign-in use Supabase Auth's own Turnstile check (Authentication → Attack Protection).

-- ── settings: on/off flags live with the other platform secrets (no API access) ──
-- keys: turnstile_forms = 'on' | 'off', turnstile_auth = 'on' | 'off', turnstile_site_key, turnstile_secret

create table if not exists public.captcha_passes (
  id uuid primary key default gen_random_uuid(),
  action text not null check (action in ('order', 'chat')),
  created_at timestamptz not null default now(),
  used_at timestamptz,
  used_txid bigint
);
create index if not exists captcha_passes_created on public.captcha_passes(created_at);
alter table public.captcha_passes enable row level security;
-- RLS on and NO policies: nobody can read or write it through the API. Only the security definer functions below.
revoke all on public.captcha_passes from anon, authenticated;

-- Is the check switched on for forms (orders, requests, first chat message)?
create or replace function public.captcha_required() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select value = 'on' from public.platform_secrets where key = 'turnstile_forms'), false)
     and exists (select 1 from public.platform_secrets where key = 'turnstile_site_key') $$;

-- Is the current request from a customer (anon or a signed-in user who is not staff of that team)?
create or replace function public.captcha_applies(p_team uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare r text := coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'));
begin
  if r is null or r not in ('anon', 'authenticated') then return false; end if;   -- SQL editor, service role, cron
  if p_team is not null and public.is_team_staff(p_team) then return false; end if;
  return public.captcha_required();
end $$;

-- Public: what the browser needs to draw the widget. The secret is never returned.
create or replace function public.turnstile_config() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'forms', public.captcha_required(),
    'auth', coalesce((select value = 'on' from public.platform_secrets where key = 'turnstile_auth'), false),
    'site_key', (select value from public.platform_secrets where key = 'turnstile_site_key')) $$;
grant execute on function public.turnstile_config() to anon, authenticated;

-- Admin: status for the settings card (no secret, only whether one is saved).
create or replace function public.turnstile_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  return public.turnstile_config() || jsonb_build_object('has_secret', exists (select 1 from public.platform_secrets where key = 'turnstile_secret'),
    'passes_24h', (select count(*) from public.captcha_passes where created_at > now() - interval '24 hours'));
end $$;

-- Admin: save keys and switches. An empty secret keeps the saved one.
create or replace function public.set_turnstile(p_site_key text, p_secret text, p_forms boolean, p_auth boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Platform admins only'; end if;
  p_site_key := nullif(trim(coalesce(p_site_key, '')), ''); p_secret := nullif(trim(coalesce(p_secret, '')), '');
  if p_site_key is not null and p_site_key !~ '^[0-9A-Za-z_-]{10,100}$' then raise exception 'That site key does not look right. Copy it from Cloudflare → Turnstile'; end if;
  if p_secret is not null and p_secret !~ '^[0-9A-Za-z_-]{10,200}$' then raise exception 'That secret key does not look right. Copy it from Cloudflare → Turnstile'; end if;
  if p_site_key is null then delete from public.platform_secrets where key = 'turnstile_site_key';
  else insert into public.platform_secrets(key, value) values ('turnstile_site_key', p_site_key) on conflict (key) do update set value = excluded.value; end if;
  if p_secret is not null then insert into public.platform_secrets(key, value) values ('turnstile_secret', p_secret) on conflict (key) do update set value = excluded.value; end if;
  if coalesce(p_forms, false) and (p_site_key is null or not exists (select 1 from public.platform_secrets where key = 'turnstile_secret')) then
    raise exception 'Save the site key and the secret key before turning the check on'; end if;
  insert into public.platform_secrets(key, value) values ('turnstile_forms', case when p_forms then 'on' else 'off' end), ('turnstile_auth', case when p_auth then 'on' else 'off' end)
    on conflict (key) do update set value = excluded.value;
  return public.turnstile_status();
end $$;

-- Edge Function only (service role): the secret, to verify tokens with Cloudflare.
create or replace function public.captcha_secret() returns text
language sql stable security definer set search_path = public as $$
  select value from public.platform_secrets where key = 'turnstile_secret' $$;

-- Edge Function only (service role): issue a pass after Cloudflare said the token is good.
create or replace function public.captcha_issue(p_action text) returns uuid
language plpgsql security definer set search_path = public as $$
declare id uuid;
begin
  if p_action not in ('order', 'chat') then raise exception 'Unknown action'; end if;
  delete from public.captcha_passes where created_at < now() - interval '1 day';
  insert into public.captcha_passes(action) values (p_action) returning captcha_passes.id into id;
  return id;
end $$;

revoke all on function public.captcha_secret() from public, anon, authenticated;
revoke all on function public.captcha_issue(text) from public, anon, authenticated;
grant execute on function public.captcha_secret() to service_role;
grant execute on function public.captcha_issue(text) to service_role;

-- Mark a pass as used by THIS transaction. Raises if it is unknown, used, expired or for another action.
create or replace function public.captcha_use(p_pass text, p_action text) returns void
language plpgsql security definer set search_path = public as $$
declare pid uuid; n int;
begin
  begin pid := nullif(trim(coalesce(p_pass, '')), '')::uuid; exception when others then pid := null; end;
  if pid is null then raise exception 'Please complete the anti-spam check and try again'; end if;
  update public.captcha_passes set used_at = now(), used_txid = txid_current()
    where id = pid and action = p_action and used_at is null and created_at > now() - interval '10 minutes';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'The anti-spam check expired. Please try again'; end if;
  perform set_config('gh.captcha_pass', pid::text, true);   -- transaction-local, read by the triggers below
end $$;
revoke all on function public.captcha_use(text, text) from public, anon, authenticated;

create or replace function public.captcha_passed(p_action text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare pid uuid;
begin
  begin pid := nullif(current_setting('gh.captcha_pass', true), '')::uuid; exception when others then return false; end;
  return pid is not null and exists (select 1 from public.captcha_passes where id = pid and action = p_action and used_txid = txid_current());
end $$;
revoke all on function public.captcha_passed(text) from public, anon, authenticated;

-- ── enforcement ──
create or replace function public.orders_captcha_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.captcha_applies(new.team_id) and not public.captcha_passed('order') then
    raise exception 'Please complete the anti-spam check and try again' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists orders_captcha_guard on public.orders;
create trigger orders_captcha_guard before insert on public.orders for each row execute function public.orders_captcha_guard();

-- Only the FIRST client message on an order needs a pass.
create or replace function public.messages_captcha_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.sender = 'client' and public.captcha_applies(new.team_id)
     and not exists (select 1 from public.order_messages m where m.order_id = new.order_id and m.sender = 'client')
     and not public.captcha_passed('chat') then
    raise exception 'Please complete the anti-spam check and try again' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists messages_captcha_guard on public.order_messages;
create trigger messages_captcha_guard before insert on public.order_messages for each row execute function public.messages_captcha_guard();

-- ── what the website calls ──
create or replace function public.create_order_checked(p_captcha text, p_team text, p_game text, p_name text, p_discord text, p_email text,
  p_items jsonb, p_notes text, p_plan text, p_team_req text default null, p_discount text default null) returns text
language plpgsql security definer set search_path = public as $$
begin
  if public.captcha_required() then perform public.captcha_use(p_captcha, 'order'); end if;
  return public.create_order(p_team, p_game, p_name, p_discord, p_email, p_items, p_notes, p_plan, p_team_req, p_discount);
end $$;
grant execute on function public.create_order_checked(text, text, text, text, text, text, jsonb, text, text, text, text) to anon, authenticated;

create or replace function public.post_order_message_checked(p_captcha text, p_code text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.captcha_required() and nullif(trim(coalesce(p_captcha, '')), '') is not null then perform public.captcha_use(p_captcha, 'chat'); end if;
  perform public.post_order_message(p_code, p_body);
end $$;
grant execute on function public.post_order_message_checked(text, text, text) to anon, authenticated;

select 'Turnstile ready (off until an admin turns it on)' as result;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Gamer's House · v8 Phase 5 · AI support chat with admin handoff
-- Run AFTER 13_runs_checkout.sql. Safe to run again (idempotent). Paste the whole file into Supabase → SQL Editor → Run.
--
-- How it fits together
--   • The browser calls only the chat_* RPCs below. A guest proves who they are with a random thread token
--     (we store only its SHA-256), a signed-in client with their login.
--   • chat_post() saves the client's message and, when the AI should answer, hands back a one-time "ticket".
--     The browser gives that ticket to the `support` Edge Function, which calls the Claude API.
--   • The Edge Function uses the service role, and ONLY the chat_ai_* / chat_tool functions (service role only).
--     Every tool works for the thread's own client: the catalog, prices from opt_price (the same SQL as checkout),
--     runs, and that client's own orders. Never the vault, other clients, staff notes or internal notes.
--   • Staff with the `chat` permission see every conversation (Support Inbox), live through Realtime.
--     Internal notes are never returned to a client, by RLS or by any client RPC.
--   • Agent settings need the `ai_agent` permission. Delete-on-request needs `users` (or the owner).
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════

do $$ begin
  if to_regprocedure('public.has_perm(text)') is null or to_regclass('public.runs') is null or to_regprocedure('public.captcha_use(text,text)') is null then
    raise exception 'Run 08_turnstile.sql, 10_roles.sql and 13_runs_checkout.sql first';
  end if;
end $$;

-- ═══ 1. tables ═════════════════════════════════════════════════════════════════════════════════════════════
-- Agent settings: one row. Everything here is edited in Support → Agent settings.
create table if not exists public.chat_settings (
  id             int primary key default 1 check (id = 1),
  ai_on          boolean not null default false,         -- off until the Claude key and the function are set up
  model          text not null default 'claude-haiku-5-5' check (model in ('claude-haiku-5-5', 'claude-sonnet-5-5')),
  effort         text not null default 'low' check (effort in ('low', 'medium', 'high')),
  agent_name     text not null default 'House Assistant' check (char_length(agent_name) between 1 and 40),
  avatar         text check (avatar is null or char_length(avatar) <= 500),
  tone           text not null default 'Friendly, short and clear. Gamer-friendly but professional. No slang the client did not use first.' check (char_length(tone) <= 600),
  instructions   text not null default '' check (char_length(instructions) <= 6000),
  welcome        text not null default 'Hi! I can help you pick a service, get an exact price, find a seat on a raid or check your order. Ask me anything, or tap “Talk to a human”.' check (char_length(welcome) <= 600),
  handoff_topics text[] not null default array['refund', 'chargeback', 'complaint', 'scam', 'banned', 'ban', 'suspended', 'hacked', 'stolen', 'payment problem',
                   'paid but', 'discount', 'custom price', 'استرداد', 'استرجاع', 'شكوى', 'حظر', 'باند', 'اختراق', 'خصم'],
  max_discount   int not null default 0 check (max_discount between 0 and 90),   -- 0 = the agent never talks about discounts
  discount_code  text check (discount_code is null or char_length(discount_code) <= 40),
  hours          text not null default '' check (char_length(hours) <= 400),        -- when the AI answers; empty = always
  timezone       text not null default 'UTC' check (char_length(timezone) <= 60),
  reply_time     text not null default 'about 15 minutes' check (char_length(reply_time) <= 120),
  wait_minutes   int not null default 10 check (wait_minutes between 1 and 240),
  limit_thread   int not null default 60 check (limit_thread between 5 and 1000),      -- client messages per conversation
  limit_ip_hour  int not null default 40 check (limit_ip_hour between 5 and 2000),     -- client messages per IP per hour
  budget_usd     numeric not null default 20 check (budget_usd >= 0),                   -- monthly AI budget; 0 = no AI
  prices         jsonb not null default '{"claude-haiku-5-5": {"in": 0.10, "out": 0.50}, "claude-sonnet-5-5": {"in": 2, "out": 10}}',
  alerted        text,                                                                  -- 'YYYY-MM:80' / 'YYYY-MM:100' (budget alerts sent)
  updated_at     timestamptz not null default now(),
  updated_by     uuid
);
insert into public.chat_settings(id) values (1) on conflict (id) do nothing;

create table if not exists public.chat_threads (
  id              uuid primary key default gen_random_uuid(),
  client_id       uuid references auth.users(id) on delete set null,
  guest_name      text check (guest_name is null or char_length(guest_name) <= 80),
  guest_email     text check (guest_email is null or char_length(guest_email) <= 160),
  token_hash      text not null,
  status          text not null default 'ai' check (status in ('ai', 'waiting', 'assigned', 'resolved')),
  assigned_to     uuid references auth.users(id) on delete set null,
  assigned_name   text,
  order_id        uuid references public.orders(id) on delete set null,
  game            text,
  cart            jsonb not null default '[]',
  cart_value      numeric,
  page            text,
  lang            text,
  handoff_reason  text,
  waiting_since   timestamptz,
  ai_strikes      int not null default 0,
  unread_staff    int not null default 0,
  unread_client   int not null default 0,
  ai_ticket       uuid,
  ai_ticket_at    timestamptz,
  leave_via       text check (leave_via is null or leave_via in ('email', 'discord')),
  leave_contact   text check (leave_contact is null or char_length(leave_contact) <= 160),
  rating          int check (rating between 1 and 5),
  rating_note     text check (rating_note is null or char_length(rating_note) <= 500),
  tokens_in       bigint not null default 0,
  tokens_out      bigint not null default 0,
  cost_usd        numeric not null default 0,
  ip_hash         text,
  last_message_at timestamptz not null default now(),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists chat_threads_status on public.chat_threads(status, last_message_at desc);
create index if not exists chat_threads_client on public.chat_threads(client_id, created_at desc);

create table if not exists public.chat_messages (
  id          bigint generated always as identity primary key,
  thread_id   uuid not null references public.chat_threads(id) on delete cascade,
  role        text not null check (role in ('client', 'ai', 'admin', 'system', 'internal_note')),
  author_id   uuid,
  author_name text,
  body        text not null check (char_length(body) between 1 and 8000),
  meta        jsonb not null default '{}',
  created_at  timestamptz not null default now()
);
create index if not exists chat_messages_thread on public.chat_messages(thread_id, id);

create table if not exists public.chat_events (
  id         bigint generated always as identity primary key,
  thread_id  uuid not null references public.chat_threads(id) on delete cascade,
  kind       text not null,
  actor_id   uuid,
  actor_name text,
  detail     jsonb not null default '{}',
  at         timestamptz not null default now()
);
create index if not exists chat_events_thread on public.chat_events(thread_id, id);

create table if not exists public.chat_usage (
  id         bigint generated always as identity primary key,
  thread_id  uuid references public.chat_threads(id) on delete set null,
  kind       text not null default 'reply' check (kind in ('reply', 'suggest')),
  model      text not null,
  tokens_in  int not null default 0,
  tokens_out int not null default 0,
  cache_read int not null default 0,
  cache_write int not null default 0,
  cost_usd   numeric not null default 0,
  at         timestamptz not null default now()
);
create index if not exists chat_usage_at on public.chat_usage(at);

-- rate limits: one row per client message (hashed IP only), kept for a day
create table if not exists public.chat_hits (ip_hash text not null, at timestamptz not null default now());
create index if not exists chat_hits_ip on public.chat_hits(ip_hash, at);

-- the agent's extra knowledge, written by admins
create table if not exists public.chat_kb (
  id         uuid primary key default gen_random_uuid(),
  question   text not null check (char_length(question) between 1 and 300),
  answer     text not null check (char_length(answer) between 1 and 3000),
  sort_order int not null default 0,
  visible    boolean not null default true,
  updated_at timestamptz not null default now()
);
-- canned replies for staff
create table if not exists public.chat_canned (
  id         uuid primary key default gen_random_uuid(),
  title      text not null check (char_length(title) between 1 and 80),
  body       text not null check (char_length(body) between 1 and 2000),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
-- per staff member: ping me on Discord when a chat waits for a human
create table if not exists public.chat_staff_prefs (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  discord_ping boolean not null default false,
  sound        boolean not null default true
);

-- ═══ 2. row-level security (shown to the owner in docs/ROLES.md) ══════════════════════════════════════════
alter table public.chat_settings    enable row level security;
alter table public.chat_threads     enable row level security;
alter table public.chat_messages    enable row level security;
alter table public.chat_events      enable row level security;
alter table public.chat_usage       enable row level security;
alter table public.chat_hits        enable row level security;
alter table public.chat_kb          enable row level security;
alter table public.chat_canned      enable row level security;
alter table public.chat_staff_prefs enable row level security;

-- clients see only their own threads; staff with `chat` see all. Nobody writes directly (RPCs only).
drop policy if exists "chat threads own or staff read" on public.chat_threads;
create policy "chat threads own or staff read" on public.chat_threads for select
  using ((client_id is not null and client_id = auth.uid()) or public.has_perm('chat'));
-- messages: staff with `chat` read everything; a signed-in client reads their own thread, never internal notes
drop policy if exists "chat messages own or staff read" on public.chat_messages;
create policy "chat messages own or staff read" on public.chat_messages for select
  using (public.has_perm('chat') or (role <> 'internal_note' and exists (
    select 1 from public.chat_threads t where t.id = chat_messages.thread_id and t.client_id is not null and t.client_id = auth.uid())));
drop policy if exists "chat events staff read" on public.chat_events;
create policy "chat events staff read" on public.chat_events for select using (public.has_perm('chat'));
drop policy if exists "chat usage staff read" on public.chat_usage;
create policy "chat usage staff read" on public.chat_usage for select using (public.has_perm('ai_agent') or public.has_perm('reports'));
drop policy if exists "chat settings staff read" on public.chat_settings;
create policy "chat settings staff read" on public.chat_settings for select using (public.has_perm('ai_agent') or public.has_perm('chat'));
-- knowledge base: chat staff read, ai_agent edits
drop policy if exists "chat kb staff read" on public.chat_kb;
drop policy if exists "chat kb agent insert" on public.chat_kb;
drop policy if exists "chat kb agent update" on public.chat_kb;
drop policy if exists "chat kb agent delete" on public.chat_kb;
create policy "chat kb staff read"   on public.chat_kb for select using (public.has_perm('chat') or public.has_perm('ai_agent'));
create policy "chat kb agent insert" on public.chat_kb for insert with check (public.has_perm('ai_agent'));
create policy "chat kb agent update" on public.chat_kb for update using (public.has_perm('ai_agent')) with check (public.has_perm('ai_agent'));
create policy "chat kb agent delete" on public.chat_kb for delete using (public.has_perm('ai_agent'));
-- canned replies: anyone with `chat`
drop policy if exists "chat canned staff read" on public.chat_canned;
drop policy if exists "chat canned staff insert" on public.chat_canned;
drop policy if exists "chat canned staff update" on public.chat_canned;
drop policy if exists "chat canned staff delete" on public.chat_canned;
create policy "chat canned staff read"   on public.chat_canned for select using (public.has_perm('chat'));
create policy "chat canned staff insert" on public.chat_canned for insert with check (public.has_perm('chat'));
create policy "chat canned staff update" on public.chat_canned for update using (public.has_perm('chat')) with check (public.has_perm('chat'));
create policy "chat canned staff delete" on public.chat_canned for delete using (public.has_perm('chat'));
-- own preferences only
drop policy if exists "chat prefs own" on public.chat_staff_prefs;
create policy "chat prefs own" on public.chat_staff_prefs for select using (user_id = auth.uid());
-- chat_hits: RLS on and no policies = nobody but the functions below.

revoke all on public.chat_settings, public.chat_threads, public.chat_messages, public.chat_events, public.chat_usage, public.chat_hits,
  public.chat_kb, public.chat_canned, public.chat_staff_prefs from anon, authenticated;
grant select on public.chat_threads, public.chat_messages to authenticated;
grant select on public.chat_settings, public.chat_events, public.chat_usage, public.chat_staff_prefs to authenticated;
grant select, insert, update, delete on public.chat_kb, public.chat_canned to authenticated;

-- Realtime: the Support Inbox listens to threads and messages (RLS still applies to every listener)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'chat_threads') then
      alter publication supabase_realtime add table public.chat_threads; end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'chat_messages') then
      alter publication supabase_realtime add table public.chat_messages; end if;
  end if;
exception when others then raise notice 'Realtime publication not changed: %', sqlerrm; end $$;

-- ═══ 3. small helpers ══════════════════════════════════════════════════════════════════════════════════════
create or replace function public.chat_hash(p text) returns text language sql immutable as $$
  select encode(sha256(convert_to(coalesce(p, ''), 'UTF8')), 'hex') $$;

-- the caller's IP (from the request headers Supabase passes to the database), hashed. We never store the raw IP.
create or replace function public.chat_req_ip() returns text language plpgsql stable as $$
declare h jsonb; ip text;
begin
  begin h := nullif(current_setting('request.headers', true), '')::jsonb; exception when others then h := null; end;
  ip := coalesce(h->>'cf-connecting-ip', h->>'x-real-ip', split_part(coalesce(h->>'x-forwarded-for', ''), ',', 1));
  ip := nullif(trim(ip), '');
  return case when ip is null then null else public.chat_hash('ip:' || ip) end;
end $$;

-- the shop that sells (the host team): the agent only talks about its catalog
create or replace function public.chat_host() returns uuid language sql stable security definer set search_path = public as $$
  select id from public.teams order by is_host desc nulls last, created_at limit 1 $$;

-- is the AI on duty right now? hours = lines like "Mon-Fri 10:00-22:00" or "Sat 12:00-02:00"; empty = always
create or replace function public.chat_in_hours(p_hours text, p_tz text, p_at timestamptz default now()) returns boolean
language plpgsql stable as $$
declare ln text; m text[]; days text[] := array['mon','tue','wed','thu','fri','sat','sun']; loc timestamp; d int; a int; b int; s int; e int; mins int; prev int;
begin
  if coalesce(trim(p_hours), '') = '' then return true; end if;
  begin loc := p_at at time zone coalesce(nullif(trim(p_tz), ''), 'UTC'); exception when others then loc := p_at at time zone 'UTC'; end;
  d := extract(isodow from loc)::int; mins := extract(hour from loc)::int * 60 + extract(minute from loc)::int;
  for ln in select trim(x) from regexp_split_to_table(p_hours, E'\n') x loop
    m := regexp_match(lower(ln), '^(mon|tue|wed|thu|fri|sat|sun)[a-z]*(?:\s*-\s*(mon|tue|wed|thu|fri|sat|sun)[a-z]*)?\s+(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})$');
    if m is null then continue; end if;
    a := array_position(days, m[1]); b := coalesce(array_position(days, m[2]), a);
    s := m[3]::int * 60 + m[4]::int; e := m[5]::int * 60 + m[6]::int;
    -- today inside the day range and inside the time range (an end at or before the start runs past midnight)
    if (case when a <= b then d between a and b else d >= a or d <= b end) then
      if e > s and mins >= s and mins < e then return true; end if;
      if e <= s and mins >= s then return true; end if;
    end if;
    prev := case when d = 1 then 7 else d - 1 end;   -- the tail of yesterday's overnight shift
    if e <= s and mins < e and (case when a <= b then prev between a and b else prev >= a or prev <= b end) then return true; end if;
  end loop;
  return false;
end $$;

create or replace function public.chat_month_cost() returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(cost_usd), 0) from public.chat_usage where at >= date_trunc('month', now()) $$;

-- the value of a cart the browser describes, priced by the database (shown to staff only; never charged)
create or replace function public.chat_cart_value(p jsonb) returns numeric language plpgsql stable security definer set search_path = public as $$
declare x jsonb; s public.items; ru public.runs; tot numeric := 0; q int;
begin
  if p is null or jsonb_typeof(p) <> 'array' then return null; end if;
  for x in select v from jsonb_array_elements(p) v limit 50 loop
    begin
      q := least(greatest(coalesce((x->>'qty')::int, 1), 1), 99);
      if x ? 'run' then
        select * into ru from public.runs where id = (x->>'run')::uuid and visible;
        if found then tot := tot + coalesce(ru.sale_price, ru.price) * q; end if;
      else
        select * into s from public.items where id = (x->>'id')::uuid and kind = 'service' and visible;
        if found and s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then
          tot := tot + public.opt_price(regexp_replace(s.data->>'price', '[^0-9.]', '', 'g')::numeric, s.data->'options', coalesce(x->'opts', '[]')) * q;
        end if;
      end if;
    exception when others then null;   -- an old cart line is simply left out
    end;
  end loop;
  return round(tot, 2);
end $$;

-- who is this staff member (for names on messages)
create or replace function public.chat_staff_name(u uuid default auth.uid()) returns text language sql stable security definer set search_path = public, auth as $$
  select coalesce((select display_name from public.profiles where user_id = u and coalesce(display_name, '') <> ''),
                  (select display_name from public.team_members where user_id = u limit 1),
                  (select split_part(email, '@', 1) from auth.users where id = u), 'Support') $$;

create or replace function public.chat_event(p_thread uuid, p_kind text, p_detail jsonb default '{}') returns void
language sql security definer set search_path = public as $$
  insert into public.chat_events(thread_id, kind, actor_id, actor_name, detail)
  values (p_thread, p_kind, auth.uid(), case when auth.uid() is not null then public.chat_staff_name() end, coalesce(p_detail, '{}')) $$;

-- the thread, if the caller owns it (signed in as its client, or holding its token)
create or replace function public.chat_auth(p_thread uuid, p_token text) returns public.chat_threads
language plpgsql stable security definer set search_path = public as $$
declare t public.chat_threads;
begin
  select * into t from public.chat_threads where id = p_thread;
  if not found then raise exception 'This chat was not found. Start a new one'; end if;
  if coalesce((t.client_id is not null and t.client_id = auth.uid()) or (coalesce(p_token, '') <> '' and t.token_hash = public.chat_hash(p_token)), false) then return t; end if;
  raise exception 'This chat was not found. Start a new one';
end $$;

-- the Discord ping for "waiting for a human". It never contains what the client wrote, their e-mail or their name.
create or replace function public.chat_ping(p_thread uuid) returns void language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; w text; mentions text; site text; gname text; payload jsonb;
begin
  select * into t from public.chat_threads where id = p_thread;
  if not found then return; end if;
  w := (select value from public.platform_secrets where key = 'support_webhook');
  if coalesce(w, '') = '' then return; end if;
  select string_agg('<@' || p.discord_id || '>', ' ') into mentions
    from public.chat_staff_prefs s join public.profiles p on p.user_id = s.user_id
   where s.discord_ping and p.discord_id is not null;
  select data->>'name' into gname from public.items where kind = 'game' and data->>'slug' = t.game limit 1;
  site := (select value from public.platform_secrets where key = 'site_url');
  payload := jsonb_build_object('content', concat_ws(' ', mentions, '🙋 A client is waiting for a human in the Support Inbox.'),
    'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', coalesce((select jsonb_agg(p.discord_id) from public.chat_staff_prefs s join public.profiles p on p.user_id = s.user_id where s.discord_ping and p.discord_id is not null), '[]'::jsonb)),
    'embeds', jsonb_build_array(jsonb_build_object('title', 'Support chat waiting', 'color', 16753920,
      'description', concat_ws(E'\n', 'Reason: ' || coalesce(t.handoff_reason, 'asked for a human'),
        case when gname is not null then 'Game: ' || gname end,
        case when coalesce(t.cart_value, 0) > 0 then 'Cart: $' || t.cart_value end,
        case when t.order_id is not null then 'Linked to an order' end,
        case when site is not null then 'Open: ' || site || '#/support' end))));
  begin
    perform net.http_post(url := w, body := payload, headers := '{"Content-Type":"application/json"}'::jsonb);
  exception when others then raise warning 'support ping failed: %', sqlerrm; end;
end $$;

-- hand the conversation to the humans (used by the client button, the topic list, the AI tool and the budget guard)
create or replace function public.chat_do_handoff(p_thread uuid, p_reason text, p_by text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings;
begin
  select * into t from public.chat_threads where id = p_thread for update;
  if not found or t.status in ('waiting', 'assigned') then return; end if;
  select * into s from public.chat_settings where id = 1;
  -- (when the AI itself hands off, its closing words are still saved: the ticket stays until chat_ai_finish)
  update public.chat_threads set status = 'waiting', waiting_since = now(), handoff_reason = left(coalesce(p_reason, 'asked for a human'), 80),
    ai_ticket = case when p_by = 'ai' then ai_ticket end, updated_at = now() where id = p_thread;
  insert into public.chat_messages(thread_id, role, body, meta)
    values (p_thread, 'system', 'An admin has been notified. Usual reply time: ' || s.reply_time || '.', jsonb_build_object('kind', 'handoff', 'by', p_by));
  insert into public.chat_events(thread_id, kind, detail) values (p_thread, 'handoff', jsonb_build_object('reason', p_reason, 'by', p_by));
  perform public.chat_ping(p_thread);
end $$;

-- does a client message touch a topic that must always go to a human?
create or replace function public.chat_topic_hit(p_body text, p_topics text[]) returns text language plpgsql immutable as $$
declare tp text; b text := lower(coalesce(p_body, ''));
begin
  foreach tp in array coalesce(p_topics, '{}') loop
    tp := lower(trim(tp)); if tp = '' then continue; end if;
    if tp ~ '^[a-z0-9 ''-]+$' then   -- English words: whole words only ("ban" must not match "band")
      if b ~ ('(^|[^a-z0-9])' || regexp_replace(tp, '([.*+?^${}()|\[\]\\-])', '\\\1', 'g') || '($|[^a-z0-9])') then return tp; end if;
    elsif position(tp in b) > 0 then return tp; end if;
  end loop;
  return null;
end $$;

-- ═══ 4. what the website calls (clients and guests) ══════════════════════════════════════════════════════
create or replace function public.chat_config() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('agent_name', s.agent_name, 'avatar', s.avatar, 'welcome', s.welcome, 'reply_time', s.reply_time,
    'wait_minutes', s.wait_minutes, 'ai', s.ai_on and s.budget_usd > 0 and public.chat_in_hours(s.hours, s.timezone),
    'captcha', public.captcha_required())
  from public.chat_settings s where s.id = 1 $$;

-- start a conversation. Guests: name + e-mail (+ Turnstile pass when spam protection is on). Returns the thread and,
-- for this browser only, its secret token (stored hashed). A signed-in client gets their open conversation back.
create or replace function public.chat_start(p_captcha text, p_name text, p_email text, p_order_code text default null, p_page jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); o public.orders; ip text := public.chat_req_ip();
        nm text := left(trim(coalesce(p_name, '')), 80); em text := lower(left(trim(coalesce(p_email, '')), 160)); uid uuid := auth.uid();
begin
  if uid is not null then
    select * into t from public.chat_threads where client_id = uid and status <> 'resolved' order by last_message_at desc limit 1;
    if found then
      update public.chat_threads set token_hash = public.chat_hash(tok) where id = t.id;
      return jsonb_build_object('thread', t.id, 'token', tok, 'resumed', true);
    end if;
    nm := coalesce((select nullif(trim(display_name), '') from public.profiles where user_id = uid), nullif(nm, ''), 'Client');
    em := coalesce(nullif(em, ''), (select lower(email) from auth.users where id = uid));
  else
    if nm = '' then raise exception 'Please enter your name'; end if;
    if em !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Please enter a valid e-mail so we can reply if you leave'; end if;
    if public.captcha_required() then perform public.captcha_use(p_captcha, 'chat'); end if;
  end if;
  if ip is not null and (select count(*) from public.chat_threads where ip_hash = ip and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many new chats from your connection. Please try again later'; end if;
  if coalesce(trim(p_order_code), '') <> '' then
    select * into o from public.orders where code = upper(trim(p_order_code));
    -- only the client's own order: their account, or (guests) the same e-mail as on the order
    if found and not coalesce((o.client_id is not null and o.client_id = uid) or (o.client_id is null and lower(coalesce(o.email, '')) = em and em <> ''), false) then o := null; end if;
  end if;
  insert into public.chat_threads(client_id, guest_name, guest_email, token_hash, order_id, game, page, ip_hash)
  values (uid, nullif(nm, ''), nullif(em, ''), public.chat_hash(tok), o.id, coalesce(o.game, left(p_page->>'game', 60)), left(p_page->>'page', 200), ip)
  returning * into t;
  insert into public.chat_events(thread_id, kind, detail) values (t.id, 'started', jsonb_build_object('signed_in', uid is not null, 'order', o.code));
  return jsonb_build_object('thread', t.id, 'token', tok, 'resumed', false);
end $$;

-- the client's view: status + messages after `p_after` (never internal notes). Also clears the client's unread count.
create or replace function public.chat_thread(p_thread uuid, p_token text, p_after bigint default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; last_admin timestamptz;
begin
  t := public.chat_auth(p_thread, p_token);
  select * into s from public.chat_settings where id = 1;
  if t.unread_client > 0 then update public.chat_threads set unread_client = 0 where id = t.id; end if;
  select max(created_at) into last_admin from public.chat_messages where thread_id = t.id and role = 'admin';
  return jsonb_build_object(
    'status', t.status, 'assigned_name', t.assigned_name, 'rating', t.rating, 'reply_time', s.reply_time,
    'order', (select code from public.orders where id = t.order_id),
    'busy', t.ai_ticket is not null and t.ai_ticket_at > now() - interval '90 seconds',
    -- no human has answered within N minutes: offer to leave a message
    'offer_leave', t.status = 'waiting' and t.leave_via is null and t.waiting_since < now() - make_interval(mins => s.wait_minutes)
                   and (last_admin is null or last_admin < t.waiting_since),
    'left_message', t.leave_via is not null,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'role', m.role, 'name', m.author_name, 'body', m.body, 'meta', m.meta, 'at', m.created_at) order by m.id)
                 from public.chat_messages m where m.thread_id = t.id and m.id > coalesce(p_after, 0) and m.role <> 'internal_note'), '[]'::jsonb));
end $$;

-- the client sends a message. Returns {id, ai, ticket}: when `ai` is true the browser asks the support function for the answer.
create or replace function public.chat_post(p_thread uuid, p_token text, p_body text, p_page jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; b text := left(trim(coalesce(p_body, '')), 2000); ip text := public.chat_req_ip(); mid bigint;
        hit text; ai boolean; tk uuid; cv numeric; ord public.orders;
begin
  t := public.chat_auth(p_thread, p_token);
  select * into s from public.chat_settings where id = 1;
  if b = '' then raise exception 'Write a message first'; end if;
  if t.ai_ticket is not null and t.ai_ticket_at > now() - interval '90 seconds' then raise exception 'One moment, the answer is still coming'; end if;
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client') >= s.limit_thread then
    raise exception 'This chat is very long. Please start a new chat or contact us on Discord'; end if;
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client' and created_at > now() - interval '1 minute') >= 8 then
    raise exception 'Slow down a little. Try again in a minute'; end if;
  if ip is not null then
    delete from public.chat_hits where at < now() - interval '1 day';
    if (select count(*) from public.chat_hits where ip_hash = ip and at > now() - interval '1 hour') >= s.limit_ip_hour then
      raise exception 'Too many messages from your connection. Please try again later'; end if;
    insert into public.chat_hits(ip_hash) values (ip);
  end if;

  insert into public.chat_messages(thread_id, role, author_id, author_name, body)
    values (t.id, 'client', auth.uid(), coalesce(t.guest_name, 'Client'), b) returning id into mid;
  -- page context (what the staff see next to the chat): game, cart value priced by the database, the order page
  cv := case when p_page ? 'cart' then public.chat_cart_value(p_page->'cart') end;
  if coalesce(p_page->>'order', '') <> '' and t.order_id is null then
    select * into ord from public.orders where code = upper(trim(p_page->>'order'))
      and ((client_id is not null and client_id = auth.uid()) or (client_id is null and t.guest_email is not null and lower(coalesce(email, '')) = t.guest_email));
  end if;
  update public.chat_threads set unread_staff = unread_staff + 1, last_message_at = now(), updated_at = now(),
    status = case when status = 'resolved' then 'ai' else status end, rating = case when status = 'resolved' then null else rating end,
    game = coalesce(nullif(left(p_page->>'game', 60), ''), game), page = coalesce(nullif(left(p_page->>'page', 200), ''), page),
    cart = case when p_page ? 'cart' and jsonb_typeof(p_page->'cart') = 'array' then p_page->'cart' else cart end,
    cart_value = coalesce(cv, cart_value), order_id = coalesce(order_id, ord.id),
    lang = case when b ~ '[؀-ۿ]' then 'ar' else coalesce(lang, 'en') end
  where id = t.id returning * into t;

  -- topics that must always go to a human
  hit := public.chat_topic_hit(b, s.handoff_topics);
  if t.status = 'ai' and hit is not null then perform public.chat_do_handoff(t.id, 'topic: ' || hit, 'topic'); end if;
  select * into t from public.chat_threads where id = t.id;
  ai := t.status = 'ai' and s.ai_on and s.budget_usd > 0 and public.chat_in_hours(s.hours, s.timezone);
  if t.status = 'ai' and not ai then
    -- the AI is off, out of hours or out of budget: a human answers
    perform public.chat_do_handoff(t.id, case when not s.ai_on then 'AI is off' when s.budget_usd <= 0 then 'AI budget is 0' else 'outside AI hours' end, 'auto');
  end if;
  if ai then
    tk := gen_random_uuid();
    update public.chat_threads set ai_ticket = tk, ai_ticket_at = now() where id = t.id;
  end if;
  return jsonb_build_object('id', mid, 'ai', ai, 'ticket', tk);
end $$;

-- the client presses "Talk to a human"
create or replace function public.chat_handoff(p_thread uuid, p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads;
begin
  t := public.chat_auth(p_thread, p_token);
  if t.status = 'resolved' then update public.chat_threads set status = 'ai', rating = null where id = t.id; end if;
  perform public.chat_do_handoff(t.id, 'client asked for a human', 'client');
end $$;

-- nobody answered in time: the client leaves a message and picks e-mail or Discord to continue
create or replace function public.chat_leave_message(p_thread uuid, p_token text, p_via text, p_contact text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; c text := left(trim(coalesce(p_contact, '')), 160); b text := left(trim(coalesce(p_body, '')), 2000);
begin
  t := public.chat_auth(p_thread, p_token);
  if p_via not in ('email', 'discord') then raise exception 'Pick e-mail or Discord'; end if;
  if c = '' then raise exception 'Tell us where to reach you'; end if;
  if p_via = 'email' and c !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That e-mail does not look right'; end if;
  update public.chat_threads set leave_via = p_via, leave_contact = c, unread_staff = unread_staff + 1, last_message_at = now(), updated_at = now() where id = t.id;
  if b <> '' then insert into public.chat_messages(thread_id, role, author_name, body) values (t.id, 'client', coalesce(t.guest_name, 'Client'), b); end if;
  insert into public.chat_messages(thread_id, role, body, meta) values (t.id, 'system',
    'Thanks! We will continue by ' || case p_via when 'email' then 'e-mail' else 'Discord' end || ' as soon as someone is free.', '{"kind":"left"}');
  insert into public.chat_events(thread_id, kind, detail) values (t.id, 'left_message', jsonb_build_object('via', p_via));
end $$;

-- end of the chat: "Was this helpful?" 1–5. Closes the conversation.
create or replace function public.chat_close(p_thread uuid, p_token text, p_rating int default null, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads;
begin
  t := public.chat_auth(p_thread, p_token);
  if p_rating is not null and p_rating not between 1 and 5 then raise exception 'Pick 1 to 5 stars'; end if;
  update public.chat_threads set status = 'resolved', rating = coalesce(p_rating, rating), rating_note = coalesce(left(nullif(trim(p_note), ''), 500), rating_note),
    ai_ticket = null, waiting_since = null, updated_at = now() where id = t.id;
  insert into public.chat_events(thread_id, kind, detail) values (t.id, case when p_rating is null then 'closed_by_client' else 'rated' end, jsonb_build_object('rating', p_rating));
end $$;

-- signed-in clients: their history
create or replace function public.my_chats() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'status', t.status, 'created_at', t.created_at, 'last_message_at', t.last_message_at, 'rating', t.rating, 'unread', t.unread_client,
    'preview', (select left(body, 120) from public.chat_messages m where m.thread_id = t.id and m.role <> 'internal_note' order by id desc limit 1)) order by t.last_message_at desc), '[]'::jsonb)
  from public.chat_threads t where auth.uid() is not null and t.client_id = auth.uid() $$;

-- ═══ 5. the Edge Function's side (service role only) ═════════════════════════════════════════════════════
-- checks the one-time ticket from chat_post and returns what the agent needs: settings, the shop's knowledge,
-- the thread's own context and the recent conversation (internal notes left out).
create or replace function public.chat_ai_begin(p_thread uuid, p_ticket uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; host uuid := public.chat_host(); site jsonb; spent numeric; ord jsonb;
begin
  select * into t from public.chat_threads where id = p_thread for update;
  if not found or t.ai_ticket is null or t.ai_ticket <> p_ticket or t.ai_ticket_at < now() - interval '90 seconds' or t.status <> 'ai' then
    raise exception 'ticket'; end if;
  select * into s from public.chat_settings where id = 1;
  spent := public.chat_month_cost();
  if not s.ai_on or spent >= s.budget_usd then
    update public.chat_threads set ai_ticket = null where id = t.id;
    perform public.chat_do_handoff(t.id, case when s.ai_on then 'AI monthly budget used up' else 'AI is off' end, 'budget');
    return jsonb_build_object('stop', true, 'reply_time', s.reply_time);
  end if;
  select data into site from public.items where team_id = host and kind = 'site' limit 1;
  select jsonb_build_object('code', o.code, 'status', o.status, 'payment', o.payment_status, 'game', o.game_name) into ord from public.orders o where o.id = t.order_id;
  return jsonb_build_object(
    'settings', jsonb_build_object('agent_name', s.agent_name, 'model', s.model, 'effort', s.effort, 'tone', s.tone, 'instructions', s.instructions,
      'handoff_topics', to_jsonb(s.handoff_topics), 'max_discount', s.max_discount, 'discount_code', case when s.max_discount > 0 then s.discount_code end,
      'reply_time', s.reply_time, 'prices', s.prices),
    'shop', jsonb_build_object(
      'brand', site->>'brand', 'discord', site->>'discord', 'email', site->>'email', 'mode_tip', site->>'mode_tip', 'payment_note', site->>'payment_note',
      'payment_methods', site->'payment_methods', 'protection_title', site->>'protection_title', 'protection_text', site->>'protection_text',
      'protection', site->'protection', 'steps', site->'steps', 'rewards', site->'rewards', 'legal_links', site->'legal_links',
      'games', (select coalesce(jsonb_agg(jsonb_build_object('slug', g.data->>'slug', 'name', g.data->>'name', 'status', g.data->>'status', 'group', g.data->>'group',
                  'categories', (select coalesce(jsonb_agg(distinct c.data->>'name'), '[]') from public.items c where c.team_id = host and c.kind = 'category' and c.visible and c.data->>'game' = g.data->>'slug'))
                  order by g.sort_order), '[]') from public.items g where g.team_id = host and g.kind = 'game' and g.visible),
      'faq', (select coalesce(jsonb_agg(jsonb_build_object('q', f.data->>'question', 'a', f.data->>'answer') order by f.sort_order), '[]')
               from public.items f where f.team_id = host and f.kind = 'faq' and f.visible),
      'kb', (select coalesce(jsonb_agg(jsonb_build_object('q', k.question, 'a', k.answer) order by k.sort_order, k.question), '[]') from public.chat_kb k where k.visible)),
    'thread', jsonb_build_object('signed_in', t.client_id is not null, 'name', t.guest_name, 'lang', t.lang, 'game', t.game, 'page', t.page,
      'cart_value', t.cart_value, 'order', ord, 'strikes', t.ai_strikes),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('role', x.role, 'name', x.author_name, 'body', x.body) order by x.id), '[]') from (
                  select * from public.chat_messages m where m.thread_id = t.id and m.role in ('client', 'ai', 'admin') order by m.id desc limit 30) x));
end $$;

-- a price for a service with the client's picks (labels, like checkout) or for run seats. Uses opt_price, the SAME
-- function create_order uses. p_cart adds the cart line the website puts in the cart.
create or replace function public.chat_quote(p_input jsonb, p_cart boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare host uuid := public.chat_host(); s public.items; ru public.runs; base numeric; unit numeric; res jsonb; picks jsonb; qty int;
begin
  p_input := coalesce(p_input, '{}');
  if coalesce(p_input->>'run_id', '') <> '' then
    begin select * into ru from public.runs where id = (p_input->>'run_id')::uuid and visible and status in ('scheduled', 'full');
    exception when others then return jsonb_build_object('error', 'No such run'); end;
    if not found or (ru.starts_at is not null and ru.starts_at <= now()) then return jsonb_build_object('error', 'That run is not open'); end if;
    qty := least(greatest(coalesce((p_input->>'qty')::int, 1), 1), 100);
    if ru.seats_total - ru.seats_taken < qty then return jsonb_build_object('error', format('Only %s seat(s) left', greatest(ru.seats_total - ru.seats_taken, 0))); end if;
    res := jsonb_build_object('run_id', ru.id, 'game_slug', ru.game, 'title', ru.title, 'qty', qty, 'unit_price', coalesce(ru.sale_price, ru.price),
      'total', coalesce(ru.sale_price, ru.price) * qty, 'seats_left', ru.seats_total - ru.seats_taken, 'starts_at', ru.starts_at);
    if p_cart then res := res || jsonb_build_object('cart_line', jsonb_build_object('run', ru.id, 'qty', qty, 'game', ru.game)); end if;
    return res;
  end if;
  begin
    select r.* into s from public.items r join public.items g on g.team_id = r.team_id and g.kind = 'game' and g.visible and g.data->>'slug' = r.data->>'game'
     where r.id = (p_input->>'service_id')::uuid and r.team_id = host and r.kind = 'service' and r.visible;
  exception when others then return jsonb_build_object('error', 'No such service'); end;
  if not found then return jsonb_build_object('error', 'No such service'); end if;
  picks := case when jsonb_typeof(p_input->'picks') = 'array' then p_input->'picks' else '[]'::jsonb end;
  qty := least(greatest(coalesce((p_input->>'qty')::int, 1), 1), 99);
  if s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then
    base := regexp_replace(s.data->>'price', '[^0-9.]', '', 'g')::numeric;
    begin unit := public.opt_price(base, s.data->'options', picks);
    exception when others then return jsonb_build_object('error', 'One of the picks does not match the options. Use the exact labels from the service options', 'options', s.data->'options'); end;
  end if;
  res := jsonb_build_object('service_id', s.id, 'game_slug', s.data->>'game', 'title', s.data->>'title', 'qty', qty, 'picks', picks,
    'options_text', public.opt_labels(s.data->'options', picks), 'unit_price', unit, 'total', unit * qty, 'quote_only', unit is null, 'eta', s.data->>'eta');
  if p_cart then res := res || jsonb_build_object('cart_line', jsonb_build_object('id', s.id, 'qty', qty, 'opts', picks, 'game', s.data->>'game')); end if;
  return res;
end $$;

-- the agent's tools. Each one acts for the thread's own client and nobody else.
create or replace function public.chat_tool(p_thread uuid, p_ticket uuid, p_name text, p_input jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; host uuid := public.chat_host(); q text; words text[]; n int; oc text; em text; o public.orders; s public.items;
begin
  select * into t from public.chat_threads where id = p_thread;
  if not found or t.ai_ticket is null or t.ai_ticket <> p_ticket or t.ai_ticket_at < now() - interval '3 minutes' then raise exception 'ticket'; end if;
  p_input := coalesce(p_input, '{}');

  if p_name = 'search_services' then
    q := lower(left(coalesce(p_input->>'query', ''), 120));
    words := array(select w from regexp_split_to_table(q, '\s+') w where char_length(w) >= 2 limit 8);
    return coalesce((select jsonb_agg(z.x order by z.score desc, z.hot desc, z.so) from (
      select jsonb_build_object('service_id', r.id, 'game', g.data->>'name', 'game_slug', r.data->>'game', 'category', r.data->>'category', 'title', r.data->>'title',
               'price', coalesce(nullif(r.data->>'price', ''), 'Quote'), 'unit', r.data->>'unit', 'eta', r.data->>'eta', 'summary', left(r.data->>'summary', 300),
               'options', r.data->'options', 'tags', r.data->'tags') as x,
             (select count(*) from unnest(words) w where lower(concat_ws(' ', r.data->>'title', r.data->>'category', r.data->>'summary', r.data->>'tags', g.data->>'name')) like '%' || w || '%') as score,
             coalesce(r.data->>'hot', '') = 'true' as hot, r.sort_order as so
        from public.items r join public.items g on g.team_id = r.team_id and g.kind = 'game' and g.visible and g.data->>'slug' = r.data->>'game'
       where r.team_id = host and r.kind = 'service' and r.visible
         and (coalesce(p_input->>'game', '') = '' or r.data->>'game' = p_input->>'game' or lower(g.data->>'name') like '%' || lower(p_input->>'game') || '%')
         and (cardinality(words) = 0 or exists (select 1 from unnest(words) w where lower(concat_ws(' ', r.data->>'title', r.data->>'category', r.data->>'summary', r.data->>'tags', g.data->>'name')) like '%' || w || '%'))
       order by 2 desc, 3 desc, 4
       limit 8) z), '[]'::jsonb);

  elsif p_name = 'service_details' then
    select r.* into s from public.items r join public.items g on g.team_id = r.team_id and g.kind = 'game' and g.visible and g.data->>'slug' = r.data->>'game'
     where r.id = (p_input->>'service_id')::uuid and r.team_id = host and r.kind = 'service' and r.visible;
    if not found then return jsonb_build_object('error', 'No such service'); end if;
    return jsonb_build_object('service_id', s.id, 'game_slug', s.data->>'game') || (s.data - 'gallery' - 'icon' - 'hot' - 'quick' - 'game');

  elsif p_name in ('price_quote', 'add_to_cart') then
    return public.chat_quote(p_input, p_name = 'add_to_cart');

  elsif p_name = 'list_runs' then
    return coalesce((select jsonb_agg(jsonb_build_object('run_id', r.id, 'game_slug', r.game, 'title', r.title, 'run_type', r.run_type, 'difficulty', r.difficulty,
             'region', r.region, 'starts_at_utc', r.starts_at, 'flex_start', r.starts_at is null, 'seats_left', r.seats_total - r.seats_taken,
             'price', coalesce(r.sale_price, r.price), 'old_price', case when r.sale_price is not null then r.price end) order by r.starts_at nulls last)
      from (select * from public.runs r where r.visible and r.status in ('scheduled', 'full') and (r.starts_at is null or r.starts_at > now())
              and (coalesce(p_input->>'game', '') = '' or r.game = p_input->>'game')
            order by r.starts_at nulls last limit least(greatest(coalesce((p_input->>'limit')::int, 8), 1), 20)) r), '[]'::jsonb);

  elsif p_name = 'track_orders' then
    -- only this client's orders: their account's orders, or (guests) an order with the same e-mail as the chat
    oc := upper(trim(coalesce(p_input->>'code', '')));
    em := lower(coalesce(t.guest_email, ''));
    if t.client_id is not null and oc = '' then
      return jsonb_build_object('orders', coalesce((select jsonb_agg(public.track_order(o2.code) - 'mine' order by o2.created_at desc)
        from (select * from public.orders where client_id = t.client_id order by created_at desc limit 10) o2), '[]'::jsonb));
    end if;
    if oc = '' then return jsonb_build_object('error', 'Ask the client for their order code (it looks like ABC-1234ABCD)'); end if;
    select * into o from public.orders where public.orders.code = oc;
    if not found or not coalesce((t.client_id is not null and o.client_id = t.client_id) or (o.client_id is null and em <> '' and lower(coalesce(o.email, '')) = em), false) then
      return jsonb_build_object('error', 'No order with that code belongs to this client. They can check it on the Track order page, or sign in with the account that placed it');
    end if;
    return jsonb_build_object('orders', jsonb_build_array(public.track_order(o.code) - 'mine'));

  elsif p_name = 'handoff_to_human' then
    perform public.chat_do_handoff(t.id, left(coalesce(p_input->>'reason', 'AI handoff'), 80), 'ai');
    if coalesce(trim(p_input->>'summary'), '') <> '' then
      insert into public.chat_messages(thread_id, role, author_name, body, meta)
        values (t.id, 'internal_note', 'AI summary', left(p_input->>'summary', 1500), '{"kind":"ai_summary"}');
    end if;
    return jsonb_build_object('ok', true, 'told_client', 'An admin has been notified');

  elsif p_name = 'cannot_help' then
    update public.chat_threads set ai_strikes = ai_strikes + 1 where id = t.id returning ai_strikes into n;
    insert into public.chat_events(thread_id, kind, detail) values (t.id, 'ai_cannot', jsonb_build_object('what', left(p_input->>'what', 200)));
    if n >= 2 then
      perform public.chat_do_handoff(t.id, 'asked twice for something the AI cannot do', 'ai');
      return jsonb_build_object('handed_off', true);
    end if;
    return jsonb_build_object('handed_off', false, 'strikes', n);
  end if;
  return jsonb_build_object('error', 'Unknown tool');
end $$;

-- the agent's answer: saved as one message, with cart cards and usage. Also checks the monthly budget alerts.
create or replace function public.chat_ai_finish(p_thread uuid, p_ticket uuid, p_body text, p_meta jsonb, p_usage jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; mid bigint; cost numeric; pr jsonb; spent numeric; mon text := to_char(now(), 'YYYY-MM'); lvl text; w text;
        ti int := coalesce((p_usage->>'input')::int, 0); tw int := coalesce((p_usage->>'cache_write')::int, 0); tr int := coalesce((p_usage->>'cache_read')::int, 0); tout int := coalesce((p_usage->>'output')::int, 0);
begin
  select * into t from public.chat_threads where id = p_thread for update;
  if not found then raise exception 'ticket'; end if;
  -- handed off, taken over or closed while the answer was being written: count the cost but do not post it
  select * into s from public.chat_settings where id = 1;
  pr := coalesce(s.prices->(coalesce(p_usage->>'model', s.model)), '{"in": 2, "out": 10}');
  cost := round(((ti + tw * 1.25 + tr * 0.1) * (pr->>'in')::numeric + tout * (pr->>'out')::numeric) / 1000000.0, 6);
  insert into public.chat_usage(thread_id, kind, model, tokens_in, tokens_out, cache_read, cache_write, cost_usd)
    values (t.id, 'reply', coalesce(p_usage->>'model', s.model), ti + tw + tr, tout, tr, tw, cost);
  if coalesce(trim(p_body), '') <> '' and t.ai_ticket = p_ticket and t.status in ('ai', 'waiting') then
    insert into public.chat_messages(thread_id, role, author_name, body, meta)
      values (t.id, 'ai', s.agent_name, left(p_body, 8000), coalesce(p_meta, '{}')) returning id into mid;
  end if;
  update public.chat_threads set tokens_in = tokens_in + ti + tw + tr, tokens_out = tokens_out + tout, cost_usd = cost_usd + cost,
    ai_ticket = case when ai_ticket = p_ticket then null else ai_ticket end, unread_client = unread_client + case when mid is null then 0 else 1 end,
    last_message_at = now(), updated_at = now() where id = t.id;
  -- monthly budget: alert the owner at 80% and 100% (Discord support channel + a line in Agent settings)
  spent := public.chat_month_cost();
  lvl := case when s.budget_usd > 0 and spent >= s.budget_usd then '100' when s.budget_usd > 0 and spent >= s.budget_usd * 0.8 then '80' end;
  if lvl is not null and coalesce(s.alerted, '') not in (mon || ':' || lvl, mon || ':100') then
    update public.chat_settings set alerted = mon || ':' || lvl where id = 1;
    perform public.audit('ai_budget_alert', 'chat_settings', '1', null, jsonb_build_object('spent', round(spent, 2), 'budget', s.budget_usd, 'level', lvl));
    w := (select value from public.platform_secrets where key = 'support_webhook');
    if coalesce(w, '') <> '' then
      begin
        perform net.http_post(url := w, headers := '{"Content-Type":"application/json"}'::jsonb, body := jsonb_build_object('content',
          '⚠️ AI support chat has used ' || lvl || '% of this month''s budget ($' || round(spent, 2) || ' of $' || s.budget_usd || ').'
          || case when lvl = '100' then ' New chats now go straight to the team until the budget is raised in Support → Agent settings.' else '' end));
      exception when others then raise warning 'budget alert failed: %', sqlerrm; end;
    end if;
  end if;
  return jsonb_build_object('id', mid, 'status', (select status from public.chat_threads where id = t.id));
end $$;

-- AI-suggested replies for staff: the function first checks the staff member with the user's own login (this RPC),
-- then drafts with the Claude API and logs the cost with chat_log_usage.
create or replace function public.chat_suggest_context(p_thread uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t public.chat_threads;
begin
  if not public.has_perm('chat') then raise exception 'You need the Chat permission'; end if;
  select * into t from public.chat_threads where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  return jsonb_build_object('thread', p_thread, 'staff', public.chat_staff_name(), 'lang', t.lang,
    'kb', (select coalesce(jsonb_agg(jsonb_build_object('q', k.question, 'a', k.answer) order by k.sort_order), '[]') from public.chat_kb k where k.visible),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('role', x.role, 'name', x.author_name, 'body', x.body) order by x.id), '[]') from (
                  select * from public.chat_messages m where m.thread_id = t.id order by m.id desc limit 30) x));
end $$;
create or replace function public.chat_log_usage(p_thread uuid, p_usage jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare s public.chat_settings; pr jsonb; cost numeric; ti int := coalesce((p_usage->>'input')::int, 0); tw int := coalesce((p_usage->>'cache_write')::int, 0);
        tr int := coalesce((p_usage->>'cache_read')::int, 0); tout int := coalesce((p_usage->>'output')::int, 0);
begin
  select * into s from public.chat_settings where id = 1;
  pr := coalesce(s.prices->(coalesce(p_usage->>'model', s.model)), '{"in": 2, "out": 10}');
  cost := round(((ti + tw * 1.25 + tr * 0.1) * (pr->>'in')::numeric + tout * (pr->>'out')::numeric) / 1000000.0, 6);
  insert into public.chat_usage(thread_id, kind, model, tokens_in, tokens_out, cache_read, cache_write, cost_usd)
    values (p_thread, 'suggest', coalesce(p_usage->>'model', s.model), ti + tw + tr, tout, tr, tw, cost);
  update public.chat_threads set tokens_in = tokens_in + ti + tw + tr, tokens_out = tokens_out + tout, cost_usd = cost_usd + cost where id = p_thread;
end $$;
create or replace function public.chat_ai_settings() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('model', model, 'effort', effort, 'ai_on', ai_on, 'agent_name', agent_name, 'tone', tone, 'over_budget', public.chat_month_cost() >= budget_usd)
  from public.chat_settings where id = 1 $$;

-- ═══ 6. Support Inbox (staff with the `chat` permission) ═════════════════════════════════════════════════
create or replace function public.chat_need() returns void language plpgsql stable security definer set search_path = public as $$
begin if not public.has_perm('chat') then raise exception 'You need the Chat permission'; end if; end $$;

create or replace function public.chat_inbox(p_status text default 'open', p_q text default '', p_limit int default 100) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare q text := lower(trim(coalesce(p_q, '')));
begin
  perform public.chat_need();
  return coalesce((select jsonb_agg(x order by (x->>'status' = 'waiting') desc, (x->>'last_message_at') desc) from (
    select jsonb_build_object('id', t.id, 'status', t.status, 'assigned_to', t.assigned_to, 'assigned_name', t.assigned_name,
      'client', coalesce(t.guest_name, 'Client'), 'email', t.guest_email, 'signed_in', t.client_id is not null,
      'game', (select data->>'name' from public.items where kind = 'game' and data->>'slug' = t.game limit 1), 'game_slug', t.game,
      'cart_value', t.cart_value, 'order', (select code from public.orders where id = t.order_id), 'unread', t.unread_staff,
      'waiting_since', t.waiting_since, 'reason', t.handoff_reason, 'rating', t.rating, 'lang', t.lang, 'left', t.leave_via,
      'cost', round(t.cost_usd, 4), 'last_message_at', t.last_message_at, 'created_at', t.created_at,
      'preview', (select left(body, 140) from public.chat_messages m where m.thread_id = t.id and m.role in ('client', 'ai', 'admin') order by id desc limit 1)) x
    from public.chat_threads t
    where (case coalesce(p_status, 'open')
             when 'open' then t.status <> 'resolved' when 'mine' then t.assigned_to = auth.uid() and t.status <> 'resolved'
             when 'all' then true else t.status = p_status end)
      and (q = '' or lower(concat_ws(' ', t.guest_name, t.guest_email, t.game, (select code from public.orders where id = t.order_id))) like '%' || q || '%'
           or exists (select 1 from public.chat_messages m where m.thread_id = t.id and lower(m.body) like '%' || q || '%'))
    order by t.last_message_at desc limit least(greatest(coalesce(p_limit, 100), 1), 300)) z), '[]'::jsonb);
end $$;

-- open one conversation: everything, including internal notes and events, plus the client's orders
create or replace function public.chat_open(p_thread uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads;
begin
  perform public.chat_need();
  select * into t from public.chat_threads where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  if t.unread_staff > 0 then update public.chat_threads set unread_staff = 0 where id = t.id; end if;
  return jsonb_build_object(
    'thread', to_jsonb(t) - 'token_hash' - 'ip_hash' - 'ai_ticket',
    'game_name', (select data->>'name' from public.items where kind = 'game' and data->>'slug' = t.game limit 1),
    'order', (select code from public.orders where id = t.order_id),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'role', m.role, 'name', m.author_name, 'body', m.body, 'meta', m.meta, 'at', m.created_at) order by m.id)
                 from public.chat_messages m where m.thread_id = t.id), '[]'::jsonb),
    'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'by', e.actor_name, 'detail', e.detail, 'at', e.at) order by e.id)
                 from public.chat_events e where e.thread_id = t.id), '[]'::jsonb),
    'orders', case when public.can_view_orders() then coalesce((select jsonb_agg(jsonb_build_object('code', o.code, 'status', o.status, 'payment', o.payment_status,
                 'total', o.total, 'game', o.game_name, 'at', o.created_at) order by o.created_at desc)
                 from (select * from public.orders o where (t.client_id is not null and o.client_id = t.client_id)
                         or (t.guest_email is not null and lower(o.email) = t.guest_email) order by created_at desc limit 20) o), '[]'::jsonb) else '[]'::jsonb end,
    'profile', case when t.client_id is not null and public.can_see_profile(t.client_id) then
                 (select jsonb_build_object('name', p.display_name, 'discord', p.discord, 'type', p.account_type) from public.profiles p where p.user_id = t.client_id) end);
end $$;

-- staff reply or internal note. A reply takes the chat over (the AI stops) unless it is assigned to someone else.
create or replace function public.chat_staff_post(p_thread uuid, p_body text, p_internal boolean default false, p_meta jsonb default '{}') returns bigint
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; b text := left(trim(coalesce(p_body, '')), 4000); mid bigint; nm text := public.chat_staff_name(); mt jsonb := '{}';
begin
  perform public.chat_need();
  if b = '' then raise exception 'Write a message first'; end if;
  select * into t from public.chat_threads where id = p_thread for update;
  if not found then raise exception 'Chat not found'; end if;
  -- only known card types go to the client (a quote / cart card)
  -- a quote card is priced again here by the database (never by the browser)
  if not p_internal and jsonb_typeof(p_meta->'cards') = 'array' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'cart', 'line', q->'cart_line', 'title', q->>'title', 'options_text', q->>'options_text', 'qty', q->'qty',
             'unit_price', q->'unit_price', 'total', q->'total', 'quote_only', coalesce((q->>'quote_only')::boolean, false), 'starts_at', q->'starts_at', 'discount', d)), '[]')
      into mt from (select public.chat_quote(jsonb_build_object('service_id', c->'line'->>'id', 'run_id', c->'line'->>'run', 'qty', c->'line'->'qty', 'picks', c->'line'->'opts'), true) q,
                           nullif(upper(trim(coalesce(c->>'discount', ''))), '') d
                    from jsonb_array_elements(p_meta->'cards') c where c->>'type' = 'cart' limit 5) x where not (q ? 'error');
    mt := case when jsonb_array_length(mt) > 0 then jsonb_build_object('cards', mt) else '{}' end;
  end if;
  insert into public.chat_messages(thread_id, role, author_id, author_name, body, meta)
    values (t.id, case when p_internal then 'internal_note' else 'admin' end, auth.uid(), nm, b, mt) returning id into mid;
  if not p_internal then
    update public.chat_threads set status = 'assigned', assigned_to = coalesce(case when status = 'assigned' then assigned_to end, auth.uid()),
      assigned_name = coalesce(case when status = 'assigned' then assigned_name end, nm), ai_ticket = null, waiting_since = null,
      unread_client = unread_client + 1, last_message_at = now(), updated_at = now() where id = t.id;
    if t.status <> 'assigned' then insert into public.chat_events(thread_id, kind, actor_id, actor_name) values (t.id, 'taken_over', auth.uid(), nm); end if;
  end if;
  return mid;
end $$;

create or replace function public.chat_take_over(p_thread uuid) returns void
language plpgsql security definer set search_path = public as $$
declare nm text := public.chat_staff_name();
begin
  perform public.chat_need();
  update public.chat_threads set status = 'assigned', assigned_to = auth.uid(), assigned_name = nm, ai_ticket = null, waiting_since = null, updated_at = now() where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  insert into public.chat_messages(thread_id, role, body, meta) values (p_thread, 'system', nm || ' from our team joined the chat.', '{"kind":"joined"}');
  perform public.chat_event(p_thread, 'taken_over');
end $$;

create or replace function public.chat_staff_list() returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
begin
  perform public.chat_need();
  return coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', public.chat_staff_name(u.id)) order by public.chat_staff_name(u.id))
    from auth.users u where exists (select 1 from public.platform_roles r where r.user_id = u.id and (r.role in ('owner', 'support') or (r.role = 'admin' and 'chat' = any(r.perms))))), '[]'::jsonb);
end $$;

create or replace function public.chat_assign(p_thread uuid, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  perform public.chat_need();
  if not exists (select 1 from public.platform_roles r where r.user_id = p_user and (r.role in ('owner', 'support') or (r.role = 'admin' and 'chat' = any(r.perms)))) then
    raise exception 'That person cannot answer chats (they need the Chat permission)'; end if;
  nm := public.chat_staff_name(p_user);
  update public.chat_threads set status = 'assigned', assigned_to = p_user, assigned_name = nm, ai_ticket = null, waiting_since = null, updated_at = now() where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  perform public.chat_event(p_thread, 'assigned', jsonb_build_object('to', nm));
end $$;

-- resolve, give back to the AI, or put back in the waiting queue
create or replace function public.chat_set_status(p_thread uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.chat_need();
  if p_status not in ('ai', 'waiting', 'resolved') then raise exception 'Unknown status'; end if;
  update public.chat_threads set status = p_status, ai_ticket = null, ai_strikes = case when p_status = 'ai' then 0 else ai_strikes end,
    assigned_to = case when p_status = 'resolved' then assigned_to end, assigned_name = case when p_status = 'resolved' then assigned_name end,
    waiting_since = case when p_status = 'waiting' then now() end, updated_at = now() where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  if p_status = 'ai' then insert into public.chat_messages(thread_id, role, body, meta) values (p_thread, 'system', 'You are chatting with our assistant again. Tap “Talk to a human” any time.', '{"kind":"back_to_ai"}'); end if;
  if p_status = 'resolved' then insert into public.chat_messages(thread_id, role, body, meta) values (p_thread, 'system', 'This chat was marked as solved. Was it helpful?', '{"kind":"resolved"}'); end if;
  perform public.chat_event(p_thread, 'status', jsonb_build_object('to', p_status));
end $$;

-- From the chat: create an order (or a custom request when there are no items) for the client.
-- Prices come from the catalog through create_order, exactly like checkout; a discount code is checked there too.
create or replace function public.orders_chat_client() returns trigger language plpgsql security definer set search_path = public as $$
declare v text := coalesce(current_setting('app.chat_client', true), '');
begin
  if v <> '' and public.has_perm('chat') then new.client_id := case when v = '-' then null else v::uuid end; end if;
  return new;
end $$;
drop trigger if exists orders_chat_client on public.orders;
create trigger orders_chat_client before insert on public.orders for each row execute function public.orders_chat_client();

create or replace function public.chat_create_order(p_thread uuid, p_items jsonb, p_notes text, p_discount text default null, p_discord text default null) returns text
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; host text; gm text; oc text;
begin
  perform public.chat_need();
  select * into t from public.chat_threads where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  if coalesce(t.guest_email, '') = '' and coalesce(trim(p_discord), '') = '' then raise exception 'This client has no e-mail on the chat. Add their Discord'; end if;
  select slug into host from public.teams where id = public.chat_host();
  select (x->>'game') into gm from jsonb_array_elements(coalesce(p_items, '[]')) x limit 1;
  gm := coalesce(gm, t.game);
  -- staff are checked above, so this order does not need the visitor's anti-spam pass
  if public.captcha_required() then perform public.captcha_use(public.captcha_issue('order')::text, 'order'); end if;
  perform set_config('app.chat_client', coalesce(t.client_id::text, '-'), true);
  oc := public.create_order(host, gm, coalesce(t.guest_name, 'Client'), nullif(trim(coalesce(p_discord, '')), ''), t.guest_email,
            coalesce((select jsonb_agg(x - 'game') from jsonb_array_elements(coalesce(p_items, '[]')) x), '[]'),
            concat_ws(E'\n', nullif(trim(coalesce(p_notes, '')), ''), 'Created from a support chat by ' || public.chat_staff_name()), 'after', null, nullif(trim(coalesce(p_discount, '')), ''));
  perform set_config('app.chat_client', '', true);
  update public.chat_threads set order_id = coalesce(order_id, (select id from public.orders o where o.code = oc)), updated_at = now() where id = t.id;
  insert into public.chat_messages(thread_id, role, author_id, author_name, body, meta)
    values (t.id, 'admin', auth.uid(), public.chat_staff_name(), 'I created your order ' || oc || '. You can follow it on the Track order page.', jsonb_build_object('cards', jsonb_build_array(jsonb_build_object('type', 'order', 'code', oc))));
  update public.chat_threads set unread_client = unread_client + 1, last_message_at = now() where id = t.id;
  perform public.chat_event(t.id, 'order_created', jsonb_build_object('code', oc));
  return oc;
end $$;

-- canned replies and own preferences
create or replace function public.chat_set_prefs(p_discord_ping boolean, p_sound boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.chat_need();
  insert into public.chat_staff_prefs(user_id, discord_ping, sound) values (auth.uid(), coalesce(p_discord_ping, false), coalesce(p_sound, true))
    on conflict (user_id) do update set discord_ping = excluded.discord_ping, sound = excluded.sound;
end $$;

-- transcripts: export one, or every chat in a date range (CSV is built in the browser)
create or replace function public.chat_export(p_thread uuid default null, p_from timestamptz default null, p_to timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.chat_need();
  return coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'client', t.guest_name, 'email', t.guest_email, 'status', t.status, 'rating', t.rating,
      'created_at', t.created_at, 'cost_usd', t.cost_usd,
      'messages', (select coalesce(jsonb_agg(jsonb_build_object('at', m.created_at, 'role', m.role, 'name', m.author_name, 'body', m.body) order by m.id), '[]') from public.chat_messages m where m.thread_id = t.id))
      order by t.created_at)
    from public.chat_threads t
    where (p_thread is not null and t.id = p_thread) or (p_thread is null and t.created_at >= coalesce(p_from, now() - interval '30 days') and t.created_at < coalesce(p_to, now() + interval '1 minute'))), '[]'::jsonb);
end $$;

-- privacy: delete one transcript, or every chat of one e-mail, on request. Needs the Users permission (or the owner). Audited.
create or replace function public.chat_delete(p_thread uuid default null, p_email text default null) returns int
language plpgsql security definer set search_path = public, auth as $$
declare n int; em text := lower(trim(coalesce(p_email, '')));
begin
  if not (public.has_perm('users') or public.is_owner()) then raise exception 'You need the Users permission to delete transcripts'; end if;
  if p_thread is null and em = '' then raise exception 'Pick a chat or type an e-mail'; end if;
  delete from public.chat_threads t where (p_thread is not null and t.id = p_thread)
     or (em <> '' and (t.guest_email = em or t.client_id in (select id from auth.users where lower(email) = em)));
  get diagnostics n = row_count;
  perform public.audit('chat_delete', 'chat_threads', coalesce(p_thread::text, 'email'), null, jsonb_build_object('deleted', n), case when em <> '' then 'by e-mail request' end);
  return n;
end $$;

-- ═══ 7. Agent settings (ai_agent permission) ════════════════════════════════════════════════════════════
create or replace function public.chat_settings_get() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('ai_agent') or public.has_perm('chat')) then raise exception 'You need the AI agent permission'; end if;
  return (select to_jsonb(s) from public.chat_settings s where id = 1) || jsonb_build_object(
    'month_cost', round(public.chat_month_cost(), 4),
    'month_chats', (select count(*) from public.chat_threads where created_at >= date_trunc('month', now())),
    'month_ai_resolved', (select count(*) from public.chat_threads t where t.created_at >= date_trunc('month', now()) and t.status = 'resolved'
                            and not exists (select 1 from public.chat_messages m where m.thread_id = t.id and m.role = 'admin')),
    'avg_rating', (select round(avg(rating), 2) from public.chat_threads where rating is not null and created_at >= now() - interval '90 days'),
    'support_webhook', exists (select 1 from public.platform_secrets where key = 'support_webhook'),
    'site_url', (select value from public.platform_secrets where key = 'site_url'),
    'in_hours', public.chat_in_hours((select hours from public.chat_settings where id = 1), (select timezone from public.chat_settings where id = 1)));
end $$;

create or replace function public.chat_settings_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb; dc public.discount_codes; host uuid := public.chat_host(); s public.chat_settings;
begin
  if not public.has_perm('ai_agent') then raise exception 'You need the AI agent permission'; end if;
  select to_jsonb(x) into before from public.chat_settings x where id = 1;
  if coalesce(trim(p->>'discount_code'), '') <> '' then
    select * into dc from public.discount_codes where team_id = host and upper(code) = upper(trim(p->>'discount_code'));
    if not found then raise exception 'That discount code does not exist (Discounts)'; end if;
    if dc.percent > coalesce((p->>'max_discount')::int, 0) then raise exception 'That code gives % percent, more than the most the agent may mention', dc.percent; end if;
  end if;
  update public.chat_settings set
    ai_on = coalesce((p->>'ai_on')::boolean, ai_on),
    model = coalesce(nullif(p->>'model', ''), model),
    effort = coalesce(nullif(p->>'effort', ''), effort),
    agent_name = coalesce(nullif(trim(p->>'agent_name'), ''), agent_name),
    avatar = case when p ? 'avatar' then nullif(trim(p->>'avatar'), '') else avatar end,
    tone = coalesce(p->>'tone', tone),
    instructions = coalesce(p->>'instructions', instructions),
    welcome = coalesce(nullif(trim(p->>'welcome'), ''), welcome),
    handoff_topics = case when p ? 'handoff_topics' then array(select left(trim(x), 60) from jsonb_array_elements_text(p->'handoff_topics') x where trim(x) <> '' limit 80) else handoff_topics end,
    max_discount = coalesce((p->>'max_discount')::int, max_discount),
    discount_code = case when p ? 'discount_code' then nullif(upper(trim(p->>'discount_code')), '') else discount_code end,
    hours = coalesce(p->>'hours', hours),
    timezone = coalesce(nullif(trim(p->>'timezone'), ''), timezone),
    reply_time = coalesce(nullif(trim(p->>'reply_time'), ''), reply_time),
    wait_minutes = coalesce((p->>'wait_minutes')::int, wait_minutes),
    limit_thread = coalesce((p->>'limit_thread')::int, limit_thread),
    limit_ip_hour = coalesce((p->>'limit_ip_hour')::int, limit_ip_hour),
    budget_usd = coalesce((p->>'budget_usd')::numeric, budget_usd),
    prices = case when jsonb_typeof(p->'prices') = 'object' then p->'prices' else prices end,
    alerted = case when (p->>'budget_usd') is not null and (p->>'budget_usd')::numeric <> budget_usd then null else alerted end,
    updated_at = now(), updated_by = auth.uid()
  where id = 1 returning * into s;
  begin perform now() at time zone s.timezone; exception when others then raise exception 'Unknown time zone. Use a name like Africa/Cairo or UTC'; end;
  perform public.audit('chat_settings', 'chat_settings', '1', before, to_jsonb(s));
  return public.chat_settings_get();
end $$;

-- the Discord channel for support pings (a webhook URL, kept with the other secrets) and the site link used in it
create or replace function public.set_support_webhook(p_url text, p_site_url text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.has_perm('ai_agent') or public.has_perm('settings')) then raise exception 'You need the AI agent or Settings permission'; end if;
  if p_url is null then null;   -- keep the saved webhook (only the site link changes)
  elsif trim(p_url) = '' then delete from public.platform_secrets where key = 'support_webhook';
  elsif trim(p_url) !~ '^https://(discord\.com|discordapp\.com|ptb\.discord\.com|canary\.discord\.com)/api/webhooks/' then raise exception 'Paste a Discord webhook link (https://discord.com/api/webhooks/…)';
  else insert into public.platform_secrets(key, value) values ('support_webhook', trim(p_url)) on conflict (key) do update set value = excluded.value; end if;
  if p_site_url is not null then
    if trim(p_site_url) = '' then delete from public.platform_secrets where key = 'site_url';
    elsif trim(p_site_url) !~ '^https://' then raise exception 'The site link must start with https://';
    else insert into public.platform_secrets(key, value) values ('site_url', trim(p_site_url)) on conflict (key) do update set value = excluded.value; end if;
  end if;
  perform public.audit('support_webhook', 'platform_secrets', 'support_webhook', null, jsonb_build_object('webhook', case when p_url is null then 'kept' when trim(p_url) = '' then 'removed' else 'set' end));
end $$;

-- AI cost report for Agent settings: by day this month, and the most expensive chats
create or replace function public.chat_usage_report() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('ai_agent') or public.has_perm('reports')) then raise exception 'You need the AI agent or Reports permission'; end if;
  return jsonb_build_object(
    'days', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'cost', c, 'replies', n) order by d) from (
              select date_trunc('day', at)::date d, round(sum(cost_usd), 4) c, count(*) n from public.chat_usage where at >= date_trunc('month', now()) group by 1) x), '[]'),
    'top', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'client', guest_name, 'cost', round(cost_usd, 4), 'tokens', tokens_in + tokens_out) order by cost_usd desc) from (
              select * from public.chat_threads where created_at >= date_trunc('month', now()) order by cost_usd desc limit 10) x), '[]'));
end $$;

-- ═══ 8. rights: Supabase gives every role every function by default, so we list them all ═════════════════
revoke all on function public.chat_quote(jsonb,boolean), public.chat_hash(text), public.chat_req_ip(), public.chat_host(), public.chat_in_hours(text,text,timestamptz), public.chat_month_cost(),
  public.chat_cart_value(jsonb), public.chat_staff_name(uuid), public.chat_event(uuid,text,jsonb), public.chat_auth(uuid,text), public.chat_ping(uuid),
  public.chat_do_handoff(uuid,text,text), public.chat_topic_hit(text,text[]), public.chat_config(), public.chat_start(text,text,text,text,jsonb),
  public.chat_thread(uuid,text,bigint), public.chat_post(uuid,text,text,jsonb), public.chat_handoff(uuid,text), public.chat_leave_message(uuid,text,text,text,text),
  public.chat_close(uuid,text,int,text), public.my_chats(), public.chat_ai_begin(uuid,uuid), public.chat_tool(uuid,uuid,text,jsonb),
  public.chat_ai_finish(uuid,uuid,text,jsonb,jsonb), public.chat_suggest_context(uuid), public.chat_log_usage(uuid,jsonb), public.chat_ai_settings(),
  public.chat_need(), public.chat_inbox(text,text,int), public.chat_open(uuid), public.chat_staff_post(uuid,text,boolean,jsonb), public.chat_take_over(uuid),
  public.chat_staff_list(), public.chat_assign(uuid,uuid), public.chat_set_status(uuid,text), public.orders_chat_client(),
  public.chat_create_order(uuid,jsonb,text,text,text), public.chat_set_prefs(boolean,boolean), public.chat_export(uuid,timestamptz,timestamptz),
  public.chat_delete(uuid,text), public.chat_settings_get(), public.chat_settings_save(jsonb), public.set_support_webhook(text,text), public.chat_usage_report()
  from public, anon, authenticated;
-- clients and guests
grant execute on function public.chat_config(), public.chat_start(text,text,text,text,jsonb), public.chat_thread(uuid,text,bigint), public.chat_post(uuid,text,text,jsonb),
  public.chat_handoff(uuid,text), public.chat_leave_message(uuid,text,text,text,text), public.chat_close(uuid,text,int,text) to anon, authenticated;
grant execute on function public.my_chats() to authenticated;
-- staff (each one checks the permission inside)
grant execute on function public.chat_inbox(text,text,int), public.chat_open(uuid), public.chat_staff_post(uuid,text,boolean,jsonb), public.chat_take_over(uuid),
  public.chat_staff_list(), public.chat_assign(uuid,uuid), public.chat_set_status(uuid,text), public.chat_create_order(uuid,jsonb,text,text,text),
  public.chat_set_prefs(boolean,boolean), public.chat_export(uuid,timestamptz,timestamptz), public.chat_delete(uuid,text), public.chat_settings_get(),
  public.chat_settings_save(jsonb), public.set_support_webhook(text,text), public.chat_usage_report(), public.chat_suggest_context(uuid) to authenticated;
-- the support Edge Function (service role) only
grant execute on function public.chat_ai_begin(uuid,uuid), public.chat_tool(uuid,uuid,text,jsonb), public.chat_ai_finish(uuid,uuid,text,jsonb,jsonb),
  public.chat_log_usage(uuid,jsonb), public.chat_ai_settings() to service_role;
-- RLS policies call has_perm (granted in 10); these helpers are only used inside the functions above.

select 'Support chat ready' as result;

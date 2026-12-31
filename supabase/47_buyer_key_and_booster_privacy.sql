-- 47_buyer_key_and_booster_privacy.sql  (roles and routing, phase 2)
-- 1. A guest order has a private key. The browser makes it, only its hash is stored here, and the site sends it in the
--    request header x-order-key. Without the key the order code shows the game, the stage and the dates, nothing else.
-- 2. Boosters get a small job record (my_jobs, job_chat, job_history) and no longer read order rows, so the client's
--    e-mail, Discord and the total never reach them.
-- 3. Discord posts show the job reference (J-XXXXXX), not the order code.
-- Needs 46. Safe to run twice. No table, column or row is removed.

do $$ begin
  if to_regprocedure('public.order_own_role(uuid, uuid)') is null then
    raise exception 'Run 46_roles_money_and_permissions.sql first'; end if;
end $$;

-- ═══ 1. the buyer key ══════════════════════════════════════════════════
create table if not exists public.order_keys (
  order_id   uuid primary key references public.orders(id) on delete cascade,
  key_hash   text not null,
  created_at timestamptz not null default now()
);
create index if not exists order_keys_hash on public.order_keys(key_hash);
alter table public.order_keys enable row level security;      -- no policy: only the functions below read it
revoke all on public.order_keys from public, anon, authenticated;

-- the hash of the key in this request, or null. Short or odd values count as no key.
create or replace function public.order_key_sent() returns text
language plpgsql stable security definer set search_path = public as $$
declare k text;
begin
  begin k := nullif(current_setting('request.headers', true), '')::json->>'x-order-key'; exception when others then return null; end;
  if k is null or k !~ '^[A-Za-z0-9_-]{40,128}$' then return null; end if;
  return public.chat_hash(k);
end $$;

create or replace function public.order_key_ok(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.order_keys k where k.order_id = p_order and k.key_hash = public.order_key_sent()) $$;

-- every way to place a guest order (create_order, create_order_checked, custom_offer_accept) passes here
create or replace function public.orders_store_key() returns trigger
language plpgsql security definer set search_path = public as $$
declare h text := public.order_key_sent();
begin
  if new.client_id is null and h is not null and not coalesce(new.imported, false) then
    insert into public.order_keys(order_id, key_hash) values (new.id, h) on conflict (order_id) do nothing;
  end if;
  return null;
end $$;
drop trigger if exists orders_store_key on public.orders;
create trigger orders_store_key after insert on public.orders for each row execute function public.orders_store_key();

-- may this request act as the buyer? The account of the order, or (guest order) the key. Never the booster of the job.
create or replace function public.order_client_ok(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(case when o.client_id is not null then o.client_id = auth.uid()
                       else public.order_key_ok(o.id) and coalesce(public.order_own_role(o.id) not in ('the booster', 'one of the boosters'), true) end, false) $$;

-- signed in with the confirmed e-mail that is on the guest order
create or replace function public.order_email_mine(o public.orders) returns boolean
language sql stable security definer set search_path = public, auth as $$
  select o.client_id is null and coalesce(trim(o.email), '') <> '' and exists (
    select 1 from auth.users u where u.id = auth.uid() and u.email_confirmed_at is not null and lower(u.email) = lower(trim(o.email))) $$;

create or replace function public.order_client_must(o public.orders) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if public.order_client_ok(o) then return; end if;
  if o.client_id is not null then raise exception 'Sign in with the account that placed this order'; end if;
  raise exception 'This order needs its private link. Open the link you got when you ordered, sign in with the e-mail you ordered with, or contact support';
end $$;

-- an order that staff made in a support chat has no key yet: the guest's own chat gets it, once
create or replace function public.chat_order_key(p_thread uuid, p_token text, p_code text) returns boolean
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; o public.orders; h text := public.order_key_sent();
begin
  t := public.chat_auth(p_thread, p_token);
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found or h is null or o.client_id is not null
     or not exists (select 1 from public.chat_events e where e.thread_id = t.id and e.kind = 'order_created' and e.detail->>'code' = o.code) then return false; end if;
  insert into public.order_keys(order_id, key_hash) values (o.id, h) on conflict (order_id) do nothing;
  return public.order_key_ok(o.id);
end $$;

-- ═══ what an order code shows ═══
-- p_full: the buyer and staff who read orders. Everybody else: game, stage and dates.
create or replace function public.order_card(o public.orders, p_full boolean) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when p_full then (select jsonb_build_object('code', o.code, 'game', o.game_name, 'category', o.category,
    'team', coalesce(ft.name, rt.name, t.name), 'team_confirmed', (o.fulfil_team is not null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('title', i->>'title', 'qty', i->'qty', 'price', i->'price', 'opts', i->'opts')), '[]'::jsonb) from jsonb_array_elements(o.items) i),
    'total', o.total, 'subtotal', o.subtotal, 'discount_code', o.discount_code, 'discount_percent', o.discount_percent, 'status', o.status, 'payment_status', o.payment_status, 'payment_plan', o.payment_plan,
    'assigned_name', o.assigned_name, 'created_at', o.created_at, 'completed_at', o.completed_at, 'client_confirmed_at', o.client_confirmed_at, 'mine', (o.client_id is not null and o.client_id = auth.uid()),
    -- v8 Phase 6A (only for whoever may act as the client: the code holder of a guest order, or the signed-in client)
    'can_act', public.order_client_ok(o),
    'review', case when public.order_client_ok(o) then (select jsonb_build_object('rating', r.rating, 'status', r.status, 'body', r.body) from public.reviews r where r.order_id = o.id and r.source = 'order') end,
    'can_review', public.order_client_ok(o) and o.status = 'completed' and o.completed_at >= now() - make_interval(days => (select review_days from public.trust_settings where id = 1))
                  and not exists (select 1 from public.reviews r where r.order_id = o.id and r.source = 'order'),
    'boosters', case when o.status = 'completed' and public.order_client_ok(o) then coalesce((select jsonb_agg(distinct jsonb_build_object('slug', bp.slug, 'name', bp.display_name)) from public.booster_profiles bp
                 where bp.visible and (bp.user_id = o.assigned_to or exists (select 1 from public.order_shares sh where sh.order_id = o.id and sh.booster_id = bp.user_id))), '[]'::jsonb) end,
    'dispute', case when public.order_client_ok(o) then (select jsonb_build_object('status', d.status, 'resolution', d.resolution, 'amount', d.amount, 'at', d.created_at)
                 from public.disputes d where d.order_id = o.id order by d.created_at desc limit 1) end,
    'can_dispute', public.order_client_ok(o) and o.status <> 'cancelled' and not exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'open')
                  and (o.status <> 'completed' or o.completed_at >= now() - make_interval(days => (select dispute_days from public.trust_settings where id = 1))))
  from public.teams t
  left join public.teams ft on ft.id = o.fulfil_team
  left join public.teams rt on rt.id = o.requested_team
  where t.id = o.team_id)
    else jsonb_build_object('code', o.code, 'game', o.game_name, 'stage', coalesce(o.stage, o.status), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'client_confirmed_at', o.client_confirmed_at, 'limited', true, 'has_account', o.client_id is not null, 'can_act', false, 'mine', false,
      'can_claim', public.order_email_mine(o) and not public.is_active_booster(auth.uid())) end $$;

create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select public.order_card(o, public.order_client_ok(o) or public.can_view_orders())
    from public.orders o where o.code = upper(trim(p_code)) limit 1 $$;


create or replace function public.order_view_code(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; v jsonb;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) limit 1;
  if not found then return null; end if;
  v := public.track_order(p_code);
  if v is null then return null; end if;
  return v || jsonb_build_object('stage', case when v ? 'limited' then coalesce(o.stage, o.status) when public.order_client_ok(o) or public.can_view_orders() then o.stage end,
                                 'actions', to_jsonb(public.order_buyer_actions(o)),
                                 -- 29: the steps of the order and the automatic confirmation date (client only)
                                 'timeline', case when public.order_client_ok(o) then public.order_timeline(o) end,
                                 'confirm_due', case when public.order_client_ok(o) then public.order_confirm_due(o) end);
end $$;

create or replace function public.order_for_client(p_code text) returns public.orders
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found then raise exception 'Order not found'; end if;
  perform public.order_client_must(o);   -- 47
  return o;
end $$;

create or replace function public.order_chat(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(p_code));
  if not found or not public.order_client_ok(o) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'sender', m.sender, 'name', m.sender_name, 'body', m.body, 'at', m.created_at) order by m.id)
                   from public.order_messages m where m.order_id = o.id), '[]'::jsonb);
end $$;

create or replace function public.post_order_message(p_code text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; t public.teams; b text := left(trim(coalesce(p_body,'')), 1000);
begin
  if b = '' then raise exception 'Write a message first'; end if;
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  perform public.order_client_must(o);   -- 47
  if (select count(*) from public.order_messages where order_id = o.id and sender = 'client' and created_at > now() - interval '1 minute') >= 10 then raise exception 'Slow down a little. Try again in a minute'; end if;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'client', o.customer_name, b);
  select * into t from public.teams where id = o.team_id;
  if public.bot_enabled() then perform public.discord_sync(o.id, 'chat', jsonb_build_object('who', 'Client', 'text', b));
  else perform public.discord_post(coalesce(o.fulfil_team, o.team_id), public.order_embed(o, t, '💬 ' || public.job_ref(o.id) || ' · Client: ' || left(b, 180), 3900150, false)); end if;
end $$;

create or replace function public.confirm_order(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  perform public.order_client_must(o);   -- 47
  if o.status <> 'completed' then raise exception 'The team has not marked this order completed yet'; end if;
  if o.client_confirmed_at is not null then return; end if;
  perform set_config('app.confirm', '1', true);
  update public.orders set client_confirmed_at = now() where id = o.id;
end $$;

create or replace function public.claim_order(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where code = upper(trim(p_code)) and client_id is null for update;
  if not found then raise exception 'That order is not available to claim'; end if;
  -- 47: the key of the order, or the confirmed e-mail that is on it; never a booster
  if public.order_own_role(o.id) is not null then raise exception 'You work on this order, so you can''t be its buyer'; end if;
  if public.is_active_booster(auth.uid()) then raise exception 'Booster accounts can''t buy. To place an order, use a separate client account'; end if;
  if not (public.order_key_ok(o.id) or public.order_email_mine(o)) then
    raise exception 'This order needs its private link. Open the link you got when you ordered, sign in with the e-mail you ordered with, or contact support'; end if;
  perform set_config('app.confirm', '1', true);   -- a client action: skips the staff-only checks in orders_guard
  perform set_config('app.claim', '1', true);
  update public.orders set client_id = auth.uid() where id = o.id;
  perform set_config('app.claim', '', true);
  perform set_config('app.confirm', '', true);
end $$;

create or replace function public.orders_lockdown() returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- claim_order: a client links a guest order to their account (orders_guard keeps client_id, so set it here)
  if coalesce(current_setting('app.claim', true), '') = '1' and old.client_id is null and auth.uid() is not null then
    new.client_id := auth.uid();
  end if;
  -- 47: admin_attach_order gives a guest order to the buyer's account
  if coalesce(current_setting('app.claim_to', true), '') <> '' and old.client_id is null and public.has_perm('orders') then
    new.client_id := current_setting('app.claim_to', true)::uuid;
  end if;
  if coalesce(current_setting('app.job', true), '') = '1' or coalesce(current_setting('app.routing', true), '') = '1'
     or coalesce(current_setting('app.confirm', true), '') = '1' then return new; end if;
  if not public.order_plain_booster(old.team_id, old.fulfil_team, old.requested_team) then return new; end if;
  if (to_jsonb(new) - 'staff_notes' - 'updated_at') = (to_jsonb(old) - 'staff_notes' - 'updated_at') and old.assigned_to = auth.uid() then
    return new;   -- a booster edits the notes of their own job
  end if;
  raise exception 'Boosters change orders with the Start work / Mark completed / Release buttons. Ask your team leader for anything else.';
end $$;

-- ═══ support chat: a typed e-mail is no proof any more, the key or the account is ═══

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
    -- only the client's own order: their account, or (guests) the key of the order
    if found and not coalesce((o.client_id is not null and o.client_id = uid) or public.order_client_ok(o), false) then o := null; end if;
  end if;
  insert into public.chat_threads(client_id, guest_name, guest_email, token_hash, order_id, game, page, ip_hash)
  values (uid, nullif(nm, ''), nullif(em, ''), public.chat_hash(tok), o.id, coalesce(o.game, left(p_page->>'game', 60)), left(p_page->>'page', 200), ip)
  returning * into t;
  insert into public.chat_events(thread_id, kind, detail) values (t.id, 'started', jsonb_build_object('signed_in', uid is not null, 'order', o.code));
  return jsonb_build_object('thread', t.id, 'token', tok, 'resumed', false);
end $$;

create or replace function public.chat_post(p_thread uuid, p_token text, p_body text, p_page jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; b text := left(trim(coalesce(p_body, '')), 2000); ip text := public.chat_req_ip(); mid bigint;
        hit text; ai boolean; tk uuid; cv numeric; ord public.orders; bot boolean := false;
begin
  t := public.chat_auth(p_thread, p_token);
  select * into s from public.chat_settings where id = 1;
  if b = '' then raise exception 'Write a message first'; end if;
  if t.ai_ticket is not null and t.ai_ticket_at > now() - interval '90 seconds' then raise exception 'One moment, the answer is still coming'; end if;
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client') >= s.limit_thread then
    raise exception 'This chat is very long. Please start a new chat or contact us on Discord'; end if;
  -- 8 a minute for the paid AI; 20 for the free menu bot and the team (tapping buttons is quick)
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client' and created_at > now() - interval '1 minute') >= (case when s.ai_on then 8 else 20 end) then
    raise exception 'Slow down a little. Try again in a minute'; end if;
  if ip is not null then
    delete from public.chat_hits where at < now() - interval '1 day';
    if (select count(*) from public.chat_hits where ip_hash = ip and at > now() - interval '1 hour') >= s.limit_ip_hour then
      raise exception 'Too many messages from your connection. Please try again later'; end if;
    insert into public.chat_hits(ip_hash) values (ip);
  end if;

  insert into public.chat_messages(thread_id, role, author_id, author_name, body)
    values (t.id, 'client', auth.uid(), coalesce(t.guest_name, 'Client'), b) returning id into mid;
  cv := case when p_page ? 'cart' then public.chat_cart_value(p_page->'cart') end;
  if coalesce(p_page->>'order', '') <> '' and t.order_id is null then
    select * into ord from public.orders where code = upper(trim(p_page->>'order'))
      and client_id is not null and client_id = auth.uid();
  end if;
  if t.order_id is null and ord.id is null and public.order_key_sent() is not null then   -- 47: a guest's own order
    select x.* into ord from public.orders x join public.order_keys k on k.order_id = x.id where k.key_hash = public.order_key_sent() and public.order_client_ok(x) order by x.created_at desc limit 1;
  end if;
  update public.chat_threads set unread_staff = unread_staff + 1, last_message_at = now(), updated_at = now(),
    status = case when status = 'resolved' then 'ai' else status end, rating = case when status = 'resolved' then null else rating end,
    bot_state = case when status = 'resolved' then '{}' else bot_state end,
    game = coalesce(nullif(left(p_page->>'game', 60), ''), game), page = coalesce(nullif(left(p_page->>'page', 200), ''), page),
    cart = case when p_page ? 'cart' and jsonb_typeof(p_page->'cart') = 'array' then p_page->'cart' else cart end,
    cart_value = coalesce(cv, cart_value), order_id = coalesce(order_id, ord.id),
    lang = case when b ~ '[ء-ي]' then 'ar' when b ~ '[A-Za-z]{3,}' then 'en' else coalesce(lang, 'en') end   -- digits alone keep the language
  where id = t.id returning * into t;

  hit := public.chat_topic_hit(b, s.handoff_topics);
  if t.status = 'ai' and hit is not null then perform public.chat_do_handoff(t.id, 'topic: ' || hit, 'topic'); end if;
  select * into t from public.chat_threads where id = t.id;
  ai := t.status = 'ai' and s.ai_on and s.budget_usd > 0 and public.chat_in_hours(s.hours, s.timezone) and public.chat_month_cost() < s.budget_usd;
  if t.status = 'ai' and not ai then
    if s.bot = 'menu' then
      perform public.chat_bot(t.id, b); bot := true;
    else
      perform public.chat_do_handoff(t.id, case when not s.ai_on then 'assistant is off' when s.budget_usd <= 0 then 'AI budget is 0'
        when public.chat_month_cost() >= s.budget_usd then 'AI monthly budget used up' else 'outside AI hours' end, 'auto');
    end if;
  end if;
  if ai then
    tk := gen_random_uuid();
    update public.chat_threads set ai_ticket = tk, ai_ticket_at = now() where id = t.id;
  end if;
  return jsonb_build_object('id', mid, 'ai', ai, 'ticket', tk, 'bot', bot);
end $$;

create or replace function public.chat_bot_track(p_thread uuid, p_lang text, p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; o public.orders; oc text := upper(trim(coalesce(p_code, ''))); st text; pay text;
begin
  select * into t from public.chat_threads where id = p_thread;
  select * into o from public.orders where code = oc;
  if found and coalesce((t.client_id is not null and o.client_id = t.client_id) or (o.client_id is null and (t.order_id = o.id or public.order_client_ok(o))), false) then
    st := case o.status when 'pending' then case when p_lang = 'ar' then 'قيد الانتظار' else 'waiting to start' end
                        when 'in_progress' then case when p_lang = 'ar' then 'قيد التنفيذ' else 'in progress' end
                        when 'completed' then case when p_lang = 'ar' then 'مكتمل' else 'completed' end
                        else case when p_lang = 'ar' then 'ملغي' else 'cancelled' end end;
    pay := case o.payment_status when 'paid' then case when p_lang = 'ar' then 'مدفوع' else 'paid' end
                                 when 'refunded' then case when p_lang = 'ar' then 'مسترد' else 'refunded' end
                                 else case when p_lang = 'ar' then 'غير مدفوع' else 'not paid yet' end end;
    if t.order_id is null then update public.chat_threads set order_id = o.id where id = t.id; end if;
    perform public.chat_bot_say(p_thread, replace(replace(replace(public.chat_bot_t('order_status', p_lang), '{code}', o.code), '{status}', st), '{payment}', pay)
      || E'\n\n' || public.chat_bot_t('more', p_lang), public.chat_bot_menu_choices(p_lang),
      jsonb_build_array(jsonb_build_object('type', 'order', 'code', o.code)), jsonb_build_object('step', 'menu', 'miss', 0));
  else
    perform public.chat_bot_say(p_thread, replace(public.chat_bot_t('order_link', p_lang), '{code}', oc) || E'\n\n' || public.chat_bot_t('more', p_lang),
      public.chat_bot_menu_choices(p_lang), jsonb_build_array(jsonb_build_object('type', 'order', 'code', oc)), jsonb_build_object('step', 'menu', 'miss', 0));
  end if;
end $$;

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
    -- only this client's orders: their account's orders, or (guests) the order this chat was opened with
    oc := upper(trim(coalesce(p_input->>'code', '')));
    em := lower(coalesce(t.guest_email, ''));
    if t.client_id is not null and oc = '' then
      return jsonb_build_object('orders', coalesce((select jsonb_agg(public.order_card(q.x, true) - 'mine' order by (q.x).created_at desc)
        from (select x from public.orders x where x.client_id = t.client_id order by x.created_at desc limit 10) q), '[]'::jsonb));
    end if;
    if oc = '' then return jsonb_build_object('error', 'Ask the client for their order code (it looks like ABC-1234ABCD)'); end if;
    select * into o from public.orders where public.orders.code = oc;
    if not found or not coalesce((t.client_id is not null and o.client_id = t.client_id) or (o.client_id is null and t.order_id = o.id), false) then
      return jsonb_build_object('error', 'No order with that code belongs to this client. They can check it on the Track order page, or sign in with the account that placed it');
    end if;
    return jsonb_build_object('orders', jsonb_build_array(public.order_card(o, true) - 'mine'));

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

-- ═══ the game login: only the booster at work, never a suspended account ═══

create or replace function public.view_order_login(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; l public.order_logins; sec text; nm text;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order; if not found then raise exception 'Order not found'; end if;
  if public.is_suspended() then raise exception 'This account is suspended. Contact support'; end if;   -- 47
  if o.assigned_to is distinct from auth.uid() then raise exception 'Only the booster assigned to this order can see the login'; end if;
  if o.status <> 'in_progress' then raise exception 'The login can only be opened while the order is in progress'; end if;
  select * into l from public.order_logins where order_id = o.id;
  if l.secret_id is null then raise exception 'The client has not added login details'; end if;
  if (select count(*) from public.order_login_views where order_id = o.id and viewer = auth.uid() and viewed_at > now() - interval '1 minute') >= 5 then
    raise exception 'Too many views in a minute. Try again shortly'; end if;
  select decrypted_secret into sec from vault.decrypted_secrets where id = l.secret_id;
  nm := coalesce(o.assigned_name, (select display_name from public.team_members where user_id = auth.uid() limit 1), 'booster');
  insert into public.order_login_views(order_id, viewer, viewer_name) values (o.id, auth.uid(), nm);
  perform public.audit('order_login.view', 'order', o.id::text, null, jsonb_build_object('code', o.code));
  return sec::jsonb;
end $$;

create or replace function public.order_login_status(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; l public.order_logins;
begin
  select * into o from public.orders where id = p_order; if not found then raise exception 'Order not found'; end if;
  if not (public.has_perm('orders') or public.is_team_admin(o.team_id) or public.is_team_admin(coalesce(o.fulfil_team, o.team_id)) or (o.assigned_to = auth.uid() and not public.is_suspended() and public.job_active(o))) then
    raise exception 'Not allowed'; end if;
  select * into l from public.order_logins where order_id = o.id;
  return jsonb_build_object('has', l.secret_id is not null, 'hint', case when l.secret_id is not null then l.login_hint end, 'deleted_at', l.deleted_at,
    'can_view', l.secret_id is not null and o.status = 'in_progress' and o.assigned_to = auth.uid(),
    'views', (select coalesce(jsonb_agg(jsonb_build_object('name', v.viewer_name, 'at', v.viewed_at) order by v.id desc), '[]'::jsonb) from public.order_login_views v where v.order_id = o.id));
end $$;

create or replace function public.custom_offers_mine() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'token', o.token, 'title', o.title, 'game', o.game, 'price', o.price,
           'status', case when o.status = 'open' and o.expires_at <= now() then 'expired' else o.status end,
           'expires_at', o.expires_at, 'created_at', o.created_at, 'order_ref', case when x.id is not null then public.job_ref(x.id) end, 'order_status', x.status, 'payment_status', x.payment_status)
         order by o.created_at desc), '[]'::jsonb)
    from public.custom_offers o left join public.orders x on x.id = o.order_id
   where o.booster_id = auth.uid() and o.created_at > now() - interval '120 days' $$;

create or replace function public.my_earnings(p_limit int default 100) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object(
    'balance', coalesce((select sum(amount) from public.ledger_entries where user_id = uid), 0),
    'earned', coalesce((select sum(amount) from public.ledger_entries where user_id = uid and kind in ('earning', 'reversal')), 0),
    'paid', coalesce(-(select sum(amount) from public.ledger_entries where user_id = uid and kind = 'payout'), 0),
    -- 47: booked and payable now, and booked but held (the client has not confirmed, a report or a refund is open)
    'ready', coalesce((select sum(q.net) from (select x.order_id, sum(x.amount) as net from public.ledger_entries x where x.user_id = uid group by x.order_id) q
                         join public.orders o on o.id = q.order_id where q.net > 0 and public.order_payout_problem(o) is null), 0),
    'waiting', coalesce((select sum(q.net) from (select x.order_id, sum(x.amount) as net from public.ledger_entries x where x.user_id = uid group by x.order_id) q
                         join public.orders o on o.id = q.order_id where q.net > 0 and public.order_payout_problem(o) is not null), 0),
    'entries', coalesce((select jsonb_agg(public.ledger_entry_json(x) order by x.created_at desc)
                           from (select * from public.ledger_entries where user_id = uid order by created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x), '[]'::jsonb));
end $$;

-- ═══ the Team hub is for the team's leaders and the Payouts and Reports permissions ═══

create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.is_team_admin(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', o.code, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', o.customer_name, 'service', coalesce(o.items->0->>'title', ''), 'total', o.total, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', o.house_percent,
      'locked', o.split_locked_at is not null, 'hold', public.order_hub_problem(o), 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', o.orig_price, 'fx_rate', o.fx_rate,
      'imported', o.imported, 'notes', o.notes, 'game_rule', (select jsonb_build_object('mode', i.data->>'split_mode', 'leftover', i.data->>'split_leftover', 'seats', i.data->>'split_seats') from public.items i where i.team_id = o.team_id and i.kind = 'game' and i.data->>'slug' = o.game limit 1), 'house', coalesce(o.house_percent, (select tt.house_percent from public.teams tt where tt.id = p_team), 0),
      'shares', coalesce((select jsonb_agg(jsonb_build_object('booster_id', s.booster_id, 'name', b.name, 'done', s.done, 'manual', s.manual_amount, 'note', s.note,
          'share', round(coalesce(s.paid_amount, c.b_share), 4), 'full', c.b_full, 'paid', s.batch_id is not null, 'paid_at', s.paid_at) order by b.name)
        from public.order_shares s join public.boosters b on b.id = s.booster_id
        left join lateral (select * from public.calc_shares(o.id) cc where cc.b_id = s.booster_id) c on true
        where s.order_id = o.id
          and (b.user_id = auth.uid() or not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team))), '[]'::jsonb)) as x   -- 34:
    from public.orders o
    where coalesce(o.fulfil_team, o.team_id) = p_team and o.status in ('in_progress', 'completed')
      and (not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team) or public.order_mine(o.id))                        -- 34:
    order by coalesce(o.completed_at, o.created_at) desc limit greatest(least(coalesce(p_limit, 400), 2000), 1)) q), '[]'::jsonb);
end $$;

create or replace function public.team_balances(p_team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team) or public.has_perm('payouts');   -- 46: the person who pays sees how to pay
begin
  if not (public.is_team_admin(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'active', b.active, 'user_id', b.user_id, 'linked', b.user_id is not null,
      'email', case when adm or b.user_id = auth.uid() then bp.email end, 'payout_method', case when adm or b.user_id = auth.uid() then bp.payout_method end,
      'owed', coalesce(w.owed, 0), 'pending', coalesce(w.pending, 0), 'owed_runs', coalesce(w.owed_runs, 0), 'pending_runs', coalesce(w.pending_runs, 0),
      'paid_gross', coalesce(p.gross, 0), 'paid_fee', coalesce(p.fee, 0), 'paid_net', coalesce(p.net, 0), 'paid_runs', coalesce(p.runs, 0), 'batches', coalesce(p.batches, 0),
      'last_paid', p.last_paid) order by b.active desc, b.name)
    from public.boosters b
    left join public.booster_private bp on bp.booster_id = b.id
    left join lateral (
      select sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then c.b_share end) as owed,   -- 39
             sum(case when o.split_locked_at is null then c.b_share end) as pending,
             sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then least(s.done, o.runs) end) as owed_runs,
             sum(case when o.split_locked_at is null then least(s.done, o.runs) end) as pending_runs
      from public.order_shares s join public.orders o on o.id = s.order_id
      cross join lateral public.calc_shares(o.id) c
      where s.booster_id = b.id and c.b_id = b.id and s.batch_id is null and not public.order_full_refund(o)
        and not exists (select 1 from public.order_closeout x where x.order_id = o.id and x.payout_sent)) w on true
    left join lateral (
      select sum(l.gross) as gross, sum(l.fee) as fee, sum(l.net) as net, sum(l.runs) as runs, count(*) as batches, max(pb.created_at) as last_paid
      from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where l.booster_id = b.id) p on true
    where b.team_id = p_team and (adm or b.user_id = auth.uid())), '[]'::jsonb);
end $$;

create or replace function public.team_batches(p_team uuid, p_limit int default 60) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team) or public.has_perm('payouts');   -- 46: the person who pays sees how to pay
begin
  if not (public.is_team_admin(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(jsonb_build_object('id', pb.id, 'code', pb.code, 'fx_rate', pb.fx_rate, 'note', pb.note, 'created_at', pb.created_at,
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('booster_id', l.booster_id, 'name', b.name, 'gross', l.gross, 'fee', l.fee, 'net', l.net, 'runs', l.runs, 'orders', l.orders, 'local', round(l.net * pb.fx_rate, 2)) order by b.name), '[]'::jsonb)
                from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and (adm or b.user_id = auth.uid()))) order by pb.created_at desc)
    from (select * from public.payout_batches where team_id = p_team order by created_at desc limit greatest(least(coalesce(p_limit, 60), 300), 1)) pb
    where adm or exists (select 1 from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and b.user_id = auth.uid())), '[]'::jsonb);
end $$;

-- ═══ Discord posts: the job reference, not the order code ═══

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
      'footer', jsonb_build_object('text', 'Job ' || public.job_ref(o.id)),
      'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))));
end $$;

create or replace function public.discord_order_payload(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; t public.teams; head text; col int; ch text; tn text; last_ev text;
begin
  select * into o from public.orders where id = p_order; if not found then return null; end if;
  select * into t from public.teams where id = o.team_id;
  select name into tn from public.teams where id = coalesce(o.fulfil_team, o.requested_team);
  select s.discord_channel_id into ch from public.team_secrets s where s.team_id in (coalesce(o.fulfil_team, o.requested_team, o.team_id)) and s.discord_channel_id is not null;
  if ch is null then select s.discord_channel_id into ch from public.team_secrets s where s.team_id = o.team_id; end if;
  head := case when o.archived then '🗄️ ' || public.job_ref(o.id) || ' · Archived'
    when o.status = 'cancelled' then '🚫 ' || public.job_ref(o.id) || ' · Cancelled'
    when o.status = 'completed' then '✅ ' || public.job_ref(o.id) || ' · Completed' || case when o.payment_status = 'paid' then ' · Paid' else ' · awaiting payment' end || case when o.client_confirmed_at is not null then ' · client confirmed' else '' end
    when o.status = 'in_progress' then '🛠️ ' || public.job_ref(o.id) || ' · In progress' || coalesce(' · ' || o.assigned_name, '')
    when o.fulfil_team is null then '🆕 ' || public.job_ref(o.id) || ' · Pending · needs a team' || case when public.order_awaits_payment(o) then ' · waiting for payment' when o.payment_status = 'paid' then ' · paid' else '' end
    when public.order_awaits_payment(o) then '⏳ ' || public.job_ref(o.id) || ' · Waiting for payment · ' || coalesce(tn, 'team')
    else '🕒 ' || public.job_ref(o.id) || ' · Paid · ready to start · ' || coalesce(tn, 'team') end;
  col := case when o.status = 'completed' then 2278750 when o.status = 'in_progress' then 3900150 when o.status = 'cancelled' then 7041664 when o.fulfil_team is null then 16096779 else 10181046 end;
  select e.actor_name || ': ' || e.detail into last_ev from public.order_events e where e.order_id = o.id order by e.id desc limit 1;
  return jsonb_build_object('order_id', o.id, 'code', o.code, 'status', o.status, 'payment', o.payment_status, 'archived', o.archived, 'has_team', o.fulfil_team is not null,
    'channel_id', ch, 'sent_channel_id', o.discord_channel_id, 'message_id', o.discord_message_id,
    'message', jsonb_set(public.order_embed(o, t, head, col, true), '{embeds,0,footer,text}', to_jsonb('Job ' || public.job_ref(o.id) || coalesce(' · last: ' || left(last_ev, 120), ''))));
end $$;

create or replace function public.orders_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); an text; t public.teams; tn text; oldn text;
begin
  select * into t from public.teams where id = new.team_id;
  select display_name into an from public.team_members where user_id = actor order by (team_id = new.team_id) desc limit 1;
  an := coalesce(an, case when actor is null then 'System' when public.is_platform_admin() then 'Owner' else 'Staff' end);
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'created', 'Order placed');
    if new.requested_team is not null then
      select name into tn from public.teams where id = new.requested_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'team', 'Client chose team ' || coalesce(tn, '?'));
    end if;
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🆕 New order ' || public.job_ref(new.id) || ' · Pending', 16096779, true));
    if new.requested_team is not null and new.requested_team <> new.team_id then
      perform public.discord_post(new.requested_team, public.order_embed(new, t, '🆕 A client requested your team · ' || public.job_ref(new.id), 16096779, true));
    end if;
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'status', initcap(replace(old.status,'_',' ')) || ' → ' || initcap(replace(new.status,'_',' ')));
    perform public.discord_post(new.team_id, public.order_embed(new, t,
      case new.status
        when 'in_progress' then '🛠️ ' || public.job_ref(new.id) || ' · In progress' || coalesce(' · ' || new.assigned_name, '')
        when 'completed'   then '✅ ' || public.job_ref(new.id) || ' · Work completed' || coalesce(' · by ' || new.assigned_name, '') || case when new.payment_status = 'unpaid' then ' · awaiting payment' else '' end
        when 'cancelled'   then '🚫 ' || public.job_ref(new.id) || ' · Cancelled by ' || an
        else '↩️ ' || public.job_ref(new.id) || ' · Back to Pending' end,
      case new.status when 'in_progress' then 3900150 when 'completed' then 2278750 when 'cancelled' then 7041664 else 16096779 end, false));
  end if;
  if new.payment_status is distinct from old.payment_status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'payment', initcap(old.payment_status) || ' → ' || initcap(new.payment_status));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '💰 ' || public.job_ref(new.id) || ' · Payment: ' || initcap(new.payment_status), 11032055, false));
  end if;
  if new.assigned_name is distinct from old.assigned_name then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'assigned', 'Assigned to ' || coalesce(new.assigned_name, 'nobody'));
  end if;
  if new.archived is distinct from old.archived then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'archive', case when new.archived then 'Archived' else 'Restored from archive' end);
  end if;
  if new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null
     and coalesce(current_setting('app.admin_confirm', true), '') <> '' then
    -- 39: an admin confirmed for the buyer; the setting carries the reason
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'confirmed',
      left('Confirmed for the buyer by an admin · ' || current_setting('app.admin_confirm', true), 600));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || public.job_ref(new.id) || ' · Confirmed by an admin', 2278750, false));
  elsif new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id,
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then 'System' else 'Client' end, 'confirmed',
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1'
           then 'Confirmed automatically: the protection period ended with no problem report' else 'Client confirmed the job is done' end);
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || public.job_ref(new.id) || case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then ' · Confirmed automatically (no problem reported)' else ' · Client confirmed the job is done' end || case when new.payment_status <> 'paid' then ' · payment still due' else '' end, 2278750, false));
  end if;
  -- team routing: assigned / passed / taken / declined
  if new.fulfil_team is distinct from old.fulfil_team or new.requested_team is distinct from old.requested_team then
    if new.fulfil_team is not null then
      select name into tn from public.teams where id = new.fulfil_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team: ' || coalesce(tn, '?') || ' will do this order');
      perform public.discord_post(new.team_id, public.order_embed(new, t, '📨 ' || public.job_ref(new.id) || ' · Team ' || coalesce(tn, '?') || ' takes this order', 10181046, false));
      if new.fulfil_team <> new.team_id then
        perform public.discord_post(new.fulfil_team, public.order_embed(new, t, '📨 ' || public.job_ref(new.id) || ' · Assigned to your team', 10181046, true));
      end if;
    elsif old.fulfil_team is not null or old.requested_team is not null then
      select name into oldn from public.teams where id = coalesce(old.fulfil_team, old.requested_team);
      if new.requested_team is null then
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team ' || coalesce(oldn, '?') || ' passed on this order. The owner decides');
        perform public.discord_post(new.team_id, public.order_embed(new, t, '↩️ ' || public.job_ref(new.id) || ' · Team ' || coalesce(oldn, '?') || ' passed. Needs a team', 16096779, false));
      else
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team removed from this order');
      end if;
    end if;
  end if;
  return null;
end $$;

create or replace function public.submit_job_proof(p_order uuid, p_paths text[], p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; t public.teams; files text[]; p text; nm text;
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.can_close_orders() then perform public.job_check(o); end if;
  if o.status = 'pending' then raise exception 'Press Start work first'; end if;
  if o.status <> 'in_progress' then raise exception 'Proof can only be sent for orders in progress'; end if;
  if o.assigned_to is distinct from auth.uid() and not public.order_is_lead(o.team_id, o.fulfil_team) then
    raise exception 'Only the booster working on this order can send proof'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if found and c.checked then raise exception 'An admin already checked this order'; end if;
  files := public.proof_files(o, p_paths, 'work');
  nm := public.job_name(o);
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (o.id, 'work', p, n, auth.uid(), nm);
  end loop;
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, submitted_by)
    values (o.id, coalesce(o.assigned_to, auth.uid()), coalesce(o.assigned_name, nm), 'submitted', now(), auth.uid())
  on conflict (order_id) do update set work_state = 'submitted', submitted_at = now(), submitted_by = auth.uid(), review_note = null,
    payee_user = excluded.payee_user, payee_name = excluded.payee_name, updated_at = now();
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, nm, 'proof', 'Sent ' || cardinality(files) || ' proof screenshot' || case when cardinality(files) > 1 then 's' else '' end
            || ' for admin check' || coalesce(': ' || n, ''));
  select * into t from public.teams where id = o.team_id;
  perform public.discord_post(coalesce(o.fulfil_team, o.team_id),
    public.order_embed(o, t, '📸 ' || public.job_ref(o.id) || ' · Proof sent by ' || coalesce(nm, 'the booster') || ' · waiting for admin check', 3900150, false));
end $$;

create or replace function public.send_back_proof(p_order uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; t public.teams; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_close_orders() then raise exception 'Only an admin can review proof'; end if;
  perform public.order_self_deal(p_order, 'send back', n);   -- 46
  if n is null then raise exception 'Write what the booster needs to fix'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if not found or c.work_state <> 'submitted' then raise exception 'There is no proof waiting for a check'; end if;
  update public.order_closeout set work_state = 'sent_back', review_note = n, updated_at = now() where order_id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, nm, 'review', 'Sent the proof back: ' || n);
  select * into t from public.teams where id = o.team_id;
  perform public.discord_post(coalesce(o.fulfil_team, o.team_id),
    public.order_embed(o, t, '↩️ ' || public.job_ref(o.id) || ' · Proof sent back to ' || coalesce(c.payee_name, 'the booster') || ': ' || left(n, 150), 16096779, false));
end $$;

-- ═══ an admin gives a guest order to the buyer's account (the buyer lost the link) ═══
create or replace function public.admin_attach_order(p_order uuid, p_email text, p_reason text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare o public.orders; u uuid; why text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission'; end if;
  if why is null or char_length(why) < 5 then raise exception 'Write how you checked that this is the buyer (at least 5 letters)'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.kind = 'market' then raise exception 'Marketplace orders always belong to an account'; end if;
  if o.client_id is not null then raise exception 'This order already belongs to an account'; end if;
  select x.id into u from auth.users x where lower(x.email) = lower(trim(coalesce(p_email, ''))) and x.email_confirmed_at is not null;
  if u is null then raise exception 'No confirmed account with that e-mail. Ask the buyer to sign up and confirm the e-mail first'; end if;
  if u = auth.uid() then raise exception 'You can''t give an order to yourself'; end if;
  if public.is_suspended(u) then raise exception 'That account is suspended'; end if;
  if public.is_active_booster(u) or o.assigned_to = u then raise exception 'That is a booster account. Boosters can''t be the buyer'; end if;
  perform set_config('app.confirm', '1', true);
  perform set_config('app.claim_to', u::text, true);
  update public.orders set client_id = u where id = o.id;
  perform set_config('app.claim_to', '', true);
  perform set_config('app.confirm', '', true);
  if not exists (select 1 from public.orders where id = o.id and client_id = u) then raise exception 'The order could not be added to that account'; end if;
  perform public.admin_order_event(o, 'attached', 'Added to the buyer''s account by an admin: ' || why);
  perform public.audit('order.attach', 'orders', o.code, null, jsonb_build_object('client', u), why);
  perform public.notify(u, 'order_added', 'Your order is in your account', 'Order ' || o.code || ' was added to your account.', '/track/?code=' || o.code, o.id);
end $$;

-- ═══ 2. the booster's own functions ════════════════════════════════════
create or replace function public.client_first_name(p text) returns text language sql immutable as $$
  select case when coalesce(trim(p), '') = '' or p like '%@%' or p like '%#%' then 'Client' else left(split_part(trim(p), ' ', 1), 40) end $$;

-- the caller's own job, or an error
create or replace function public.job_mine(p_order uuid) returns public.orders
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended. Contact support'; end if;
  select * into o from public.orders where id = p_order;
  if not found or o.assigned_to is distinct from auth.uid() or o.kind <> 'boost' or o.archived
     or (o.status = 'completed' and coalesce(o.completed_at, o.updated_at) <= now() - interval '30 days') then raise exception 'This job is not yours'; end if;
  return o;
end $$;
create or replace function public.job_active(o public.orders) returns boolean language sql immutable as $$
  select coalesce(o.stage in ('assigned', 'in_progress', 'proof_review', 'changes_requested'), false) $$;

-- a fixed list of fields: no code, e-mail, Discord, account, total, discount, points or house share
create or replace function public.my_jobs() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'ref', public.job_ref(o.id), 'game', o.game, 'game_name', o.game_name, 'category', o.category,
             'created_at', o.created_at, 'completed_at', o.completed_at, 'lines', public.job_lines(o), 'runs', o.runs, 'seats', o.seats, 'stage', o.stage, 'status', o.status,
             'client', case when o.stage in ('awaiting_payment', 'refunded', 'cancelled') then null else public.client_first_name(o.customer_name) end,
             'notes', case when o.stage in ('awaiting_payment', 'refunded', 'cancelled') then null else o.notes end,
             'chat', public.job_active(o), 'actions', to_jsonb(public.order_staff_actions(o)), 'earnings', public.job_earnings(o),
             'payout', (select jsonb_build_object('amount', c.payout_amount, 'at', c.payout_at) from public.order_closeout c where c.order_id = o.id and c.payout_sent and c.payee_user = uid),
             'release_request', (select jsonb_build_object('id', r.id, 'reason', r.reason, 'created_at', r.created_at)
                                   from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'))
           order by o.created_at desc)
    from public.orders o
   where o.assigned_to = uid and o.kind = 'boost' and not o.archived
     and (o.status in ('pending', 'in_progress')
          or (o.status in ('completed', 'cancelled') and coalesce(o.completed_at, o.updated_at) > now() - interval '30 days'))), '[]'::jsonb);
end $$;

create or replace function public.job_chat(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders := public.job_mine(p_order);
begin
  if not public.job_active(o) then return jsonb_build_object('open', false, 'messages', '[]'::jsonb); end if;
  return jsonb_build_object('open', true, 'messages', coalesce((
    select jsonb_agg(jsonb_build_object('id', m.id, 'sender', m.sender, 'body', m.body, 'at', m.created_at,
             'name', case when m.sender = 'client' then public.client_first_name(m.sender_name) else m.sender_name end) order by m.id)
      from public.order_messages m where m.order_id = o.id), '[]'::jsonb));
end $$;

create or replace function public.job_chat_post(p_order uuid, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders := public.job_mine(p_order); b text := left(trim(coalesce(p_body, '')), 1000);
begin
  if not public.job_active(o) then raise exception 'The chat is open while you work on the job'; end if;
  if b = '' then raise exception 'Write a message first'; end if;
  if (select count(*) from public.order_messages m where m.order_id = o.id and m.sender = 'team' and m.created_at > now() - interval '1 minute') >= 20 then
    raise exception 'Slow down a little. Try again in a minute'; end if;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'team', coalesce(public.job_name(o), 'Booster'), b);
end $$;

-- what happened since the job became theirs, without prices, payments or names
create or replace function public.job_history(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders := public.job_mine(p_order); first bigint;
begin
  select max(e.id) into first from public.order_events e where e.order_id = o.id and e.kind = 'assigned' and e.detail = 'Assigned to ' || o.assigned_name;
  return coalesce((select jsonb_agg(jsonb_build_object('at', e.at, 'text',
             case e.kind when 'assigned' then 'The job became yours' when 'confirmed' then 'The client confirmed'
                         when 'dispute' then 'A problem was reported' else e.detail end) order by e.id)
    from public.order_events e
   where e.order_id = o.id and e.id >= coalesce(first, 0)
     and (e.kind in ('status', 'proof', 'confirmed', 'dispute', 'release') or (e.kind = 'assigned' and e.id = first)
          or (e.kind = 'review' and e.detail like 'Sent the proof back: %'))), '[]'::jsonb);
end $$;

-- ═══ 3. boosters stop reading order rows (the policies stay, this function answers for them) ═══
-- Orders they placed as a client stay readable. Everything that looked through the order row closes with it:
-- order_messages, order_events and order_views.
create or replace function public.order_booster_own_job(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_assigned uuid, p_client uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not public.order_plain_booster(p_team, p_fulfil, p_req) or coalesce(p_client = auth.uid(), false) $$;

-- 25 took these two inner helpers from visitors only: any signed-in account could read a whole order (by its id) or write a line in its history
revoke all on function public.admin_order_lock(uuid), public.admin_order_event(public.orders, text, text) from public, anon, authenticated;
revoke all on function public.order_key_sent(), public.order_key_ok(uuid), public.orders_store_key(), public.order_client_ok(public.orders),
  public.order_email_mine(public.orders), public.order_client_must(public.orders), public.order_card(public.orders, boolean),
  public.job_mine(uuid), public.job_active(public.orders), public.client_first_name(text) from public, anon, authenticated;
revoke all on function public.admin_attach_order(uuid, text, text), public.my_jobs(), public.job_chat(uuid), public.job_chat_post(uuid, text), public.job_history(uuid) from public, anon;
grant execute on function public.admin_attach_order(uuid, text, text), public.my_jobs(), public.job_chat(uuid), public.job_chat_post(uuid, text), public.job_history(uuid) to authenticated;
grant execute on function public.chat_order_key(uuid, text, text), public.track_order(text) to anon, authenticated;

notify pgrst, 'reload schema';

select 'roles phase 2 ready: guest orders have a private key, boosters see only their job, Discord shows J-references' as result;

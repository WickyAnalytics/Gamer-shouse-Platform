-- 19_pay_first.sql: payment comes before the work (decided by george, 2026-12-10).
-- Additive and safe to run twice: nothing is dropped, renamed or deleted. The only data change is section 6.
-- Run after 18_lockdown.sql.
--
-- Before: checkout offered "after the work is done" (the default) or "before you start", and anyone allowed to
--         start an order could start it whether it was paid or not.
-- After:  * every NEW order is pay-first (payment_plan = 'upfront'), whatever the browser sends;
--         * a pay-first order cannot move to "In progress" or "Completed" until it is marked paid
--           (website buttons, the Discord "Start" button, the dashboard, everyone, admins included);
--         * plain boosters don't see unpaid pay-first orders on the open job list, so they can't claim them;
--         * Discord messages say "Waiting for payment" / "Paid · ready to start".
--         * older unpaid "pay after" orders that have NOT started yet are switched to pay-first (section 6);
--           started, finished, paid, cancelled, archived and imported orders keep their plan.
--         Imported history (orders.imported) is never touched.
do $$ begin
  if to_regprocedure('public.start_job(uuid)') is null then raise exception 'Run 18_lockdown.sql first'; end if;
end $$;

-- ── 1. the rule in one place ──
create or replace function public.order_awaits_payment(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select o.payment_plan = 'upfront' and o.payment_status <> 'paid' $$;

-- ── 2. new orders are always pay-first ──
alter table public.orders alter column payment_plan set default 'upfront';

create or replace function public.orders_pay_first_new() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(new.imported, false) then new.payment_plan := 'upfront'; end if;
  return new;
end $$;
drop trigger if exists orders_pay_first_new on public.orders;
create trigger orders_pay_first_new before insert on public.orders for each row execute function public.orders_pay_first_new();

-- ── 3. no work before payment ──
-- Runs after the other "before update" triggers (alphabetical order), so it sees the final values.
-- Leaders may still assign a booster in advance; only starting / completing is blocked.
-- A refund or "mark unpaid" on work already running is allowed (that is a money question, not a start).
create or replace function public.orders_pay_first_gate() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('in_progress', 'completed') and old.status not in ('in_progress', 'completed')
     and public.order_awaits_payment(new) then
    raise exception 'This order is not paid yet. Work can start only after the payment is confirmed (mark it paid first).';
  end if;
  return new;
end $$;
drop trigger if exists orders_zzzz_pay_first on public.orders;
create trigger orders_zzzz_pay_first before update on public.orders for each row execute function public.orders_pay_first_gate();

-- ── 4. boosters only see paid jobs on the open list ──
create or replace function public.order_visible_to_booster_v2(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_status text, p_assigned uuid,
  p_archived boolean, p_client uuid, p_plan text, p_pay text)
returns boolean language sql stable security definer set search_path = public as $$
  select not public.order_plain_booster(p_team, p_fulfil, p_req)
      or p_assigned = auth.uid()
      or p_client = auth.uid()
      or (p_status = 'pending' and p_assigned is null and not p_archived and not (p_plan = 'upfront' and p_pay <> 'paid'))
      or exists (select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id where s.order_id = p_id and b.user_id = auth.uid()) $$;

drop policy if exists "orders booster scope" on public.orders;
create policy "orders booster scope" on public.orders as restrictive for select to authenticated
  using (public.order_visible_to_booster_v2(id, team_id, fulfil_team, requested_team, status, assigned_to, archived, client_id, payment_plan, payment_status));

-- ── 5. Discord: the Start button explains itself, messages show the payment state ──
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
    update public.orders set status = 'in_progress', assigned_to = uid, assigned_name = nm where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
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
  head := case when o.archived then '🗄️ ' || o.code || ' · Archived'
    when o.status = 'cancelled' then '🚫 ' || o.code || ' · Cancelled'
    when o.status = 'completed' then '✅ ' || o.code || ' · Completed' || case when o.payment_status = 'paid' then ' · Paid' else ' · awaiting payment' end || case when o.client_confirmed_at is not null then ' · client confirmed' else '' end
    when o.status = 'in_progress' then '🛠️ ' || o.code || ' · In progress' || coalesce(' · ' || o.assigned_name, '')
    when o.fulfil_team is null then '🆕 ' || o.code || ' · Pending · needs a team' || case when public.order_awaits_payment(o) then ' · waiting for payment' when o.payment_status = 'paid' then ' · paid' else '' end
    when public.order_awaits_payment(o) then '⏳ ' || o.code || ' · Waiting for payment · ' || coalesce(tn, 'team')
    else '🕒 ' || o.code || ' · Paid · ready to start · ' || coalesce(tn, 'team') end;
  col := case when o.status = 'completed' then 2278750 when o.status = 'in_progress' then 3900150 when o.status = 'cancelled' then 7041664 when o.fulfil_team is null then 16096779 else 10181046 end;
  select e.actor_name || ': ' || e.detail into last_ev from public.order_events e where e.order_id = o.id order by e.id desc limit 1;
  return jsonb_build_object('order_id', o.id, 'code', o.code, 'status', o.status, 'payment', o.payment_status, 'archived', o.archived, 'has_team', o.fulfil_team is not null,
    'channel_id', ch, 'sent_channel_id', o.discord_channel_id, 'message_id', o.discord_message_id,
    'message', jsonb_set(public.order_embed(o, t, head, col, true), '{embeds,0,footer,text}', to_jsonb('Order ' || o.code || coalesce(' · last: ' || left(last_ev, 120), ''))));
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
      jsonb_build_object('name','Customer','value',left(o.customer_name || case when coalesce(o.discord,'')<>'' then ' · Discord: ' || o.discord else '' end || case when coalesce(o.email,'')<>'' then ' · ' || o.email else '' end, 1000),'inline',false),
      jsonb_build_object('name','Total','value','$' || trim(trailing '.' from trim(trailing '0' from to_char(o.total,'FM999999990.00'))),'inline',true));
    if coalesce(o.notes,'') <> '' then f := f || jsonb_build_array(jsonb_build_object('name','Notes','value',left(o.notes,1000),'inline',false)); end if;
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
-- ── 6. older unpaid "pay after" orders that haven't started become pay-first too (george, 2026-12-10) ──
-- Only orders that are pending (not started), unpaid, not archived and not imported. Started, finished, paid,
-- cancelled and imported orders keep their plan. Each switched order gets a line in its history.
-- orders_guard normally keeps the plan fixed, so it is paused for this one update only (same transaction).
create or replace function public.pay_first_switch_old_orders() returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  alter table public.orders disable trigger orders_guard_trg;
  with sw as (
    update public.orders set payment_plan = 'upfront'
     where payment_plan = 'after' and payment_status = 'unpaid' and status = 'pending' and not archived and not coalesce(imported, false)
    returning id, team_id)
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    select id, team_id, 'System', 'payment', 'Now pay-first: work starts after payment' from sw;
  get diagnostics n = row_count;
  alter table public.orders enable trigger orders_guard_trg;
  return n;
end $$;
revoke all on function public.pay_first_switch_old_orders() from public, anon, authenticated;


-- ── grants ──
revoke all on function public.order_awaits_payment(public.orders), public.orders_pay_first_new(), public.orders_pay_first_gate(),
  public.order_visible_to_booster_v2(uuid, uuid, uuid, uuid, text, uuid, boolean, uuid, text, text) from public, anon;
grant execute on function public.order_awaits_payment(public.orders),
  public.order_visible_to_booster_v2(uuid, uuid, uuid, uuid, text, uuid, boolean, uuid, text, text) to authenticated;
revoke execute on function public.discord_order_action(uuid,text,text), public.discord_order_payload(uuid) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_payload(uuid), public.discord_order_action(uuid,text,text), public.order_awaits_payment(public.orders) to service_role;
  end if;
end $$;

select 'Pay-first ready. Older unpaid pay-after orders switched to pay-first: ' || public.pay_first_switch_old_orders() as result;

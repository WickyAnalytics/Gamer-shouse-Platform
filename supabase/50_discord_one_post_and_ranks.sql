-- 50_discord_one_post_and_ranks.sql  (owner's decisions of 2026-12-31)
-- DISCORD
--   1. An order appears in Discord only once it is paid. An unpaid order rings the website bell of the owner and the Orders admins.
--   2. One post per order. With the bot on, that post is edited: paid, booster, in progress, proof, done, not paid, refunded.
--      With the bot off (team webhook, which cannot edit) there is one post when the order is paid, and a second one only when
--      the order is cancelled, refunded or marked unpaid afterwards, or goes to another team.
--   3. The post is short: status, game, services, payment, booster. No total and no prices.
--   4. A client's chat message rings the bell of the booster (or of the admins when nobody has the job). No extra post.
-- JOBS
--   5. Pro boosters apply and an admin picks. Elite and Legendary boosters take a paid job at once.
--   6. A team leader starts only a job that is theirs. The owner and Orders admins keep their buttons.
-- The Edge Function "discord" does not change. Needs 49. Safe to run twice. No table, column, policy or row is removed.

do $$ begin
  if to_regprocedure('public.orders_direct_fields()') is null then raise exception 'Run 49_order_fields.sql first'; end if;
  if to_regprocedure('public.booster_rank_of(uuid)') is null then raise exception 'Run 43_ranks_and_custom_links.sql first'; end if;
end $$;

-- ═══ 1. what a post says ═══════════════════════════════════════════════

-- May a NEW post be made for this order? (An order that has a post keeps it, whatever happens.)
create or replace function public.discord_ready(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select not public.order_awaits_payment(o) and o.payment_status <> 'refunded' and not o.archived
     and o.status in ('pending', 'in_progress') $$;

create or replace function public.discord_headline(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if o.archived then return '🗄️ Archived'; end if;
  if o.payment_status = 'refunded' then return '💸 Refunded'; end if;
  if o.status = 'cancelled' then return '🚫 Cancelled'; end if;
  if public.order_full_refund(o) then return '💸 Refund in progress · do not work on it'; end if;
  return case public.order_stage_of(o)
    when 'awaiting_payment' then '⏳ Waiting for payment'
    when 'open' then '🟢 Paid · needs a booster'
    when 'applied' then '🙋 Paid · boosters applied, pick one'
    when 'assigned' then '👤 Paid · booster found, not started'
    when 'in_progress' then '🛠️ In progress'
    when 'proof_review' then '📸 Proof sent · needs a check'
    when 'changes_requested' then '↩️ Proof sent back to the booster'
    when 'awaiting_customer' then '⏰ Work done · waiting for the client'
    when 'disputed' then '⚠️ Problem reported'
    when 'completed' then '✅ Done'
    when 'paid_out' then '✅ Done · booster paid'
    else '🟢 Paid' end;   -- marketplace orders have no stage
end $$;

create or replace function public.discord_colour(o public.orders) returns int
language sql stable security definer set search_path = public as $$
  select case when o.archived or o.status = 'cancelled' or o.payment_status = 'refunded' then 7041664
              when public.order_awaits_payment(o) then 16096779
              when exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'open') then 15548997
              when o.status = 'in_progress' then 3900150
              when o.status = 'pending' and o.assigned_to is not null then 10181046
              else 2278750 end $$;

-- Same arguments as before. No customer name, contact, notes or prices: staff read them on the website.
create or replace function public.order_embed(o public.orders, t public.teams, headline text, color int, p_full boolean) returns jsonb
language plpgsql stable set search_path = public as $$
declare f jsonb; tn text; lines text;
begin
  select name into tn from public.teams where id = coalesce(o.fulfil_team, o.requested_team) and id <> o.team_id;
  select string_agg('• ' || left(coalesce(x->>'title', 'Service'), 150) || ' ×' || coalesce(x->>'qty', '1')
           || case when coalesce(x->>'opts', '') <> '' then ' · ' || left(x->>'opts', 200) else '' end, E'\n') into lines
    from jsonb_array_elements(case when jsonb_typeof(o.items) = 'array' then o.items else '[]'::jsonb end) x;
  f := jsonb_build_array(
    jsonb_build_object('name', 'Payment', 'value', case o.payment_status when 'paid' then '✅ Paid' when 'refunded' then '💸 Refunded' else '⏳ Not paid' end, 'inline', true),
    jsonb_build_object('name', 'Booster', 'value', coalesce(nullif(o.assigned_name, ''), 'Nobody yet'), 'inline', true));
  if tn is not null then f := f || jsonb_build_array(jsonb_build_object('name', 'Team', 'value', tn, 'inline', true)); end if;
  return jsonb_build_object(
    'username', left(t.name || ' orders', 80),
    'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),   -- customer text can never ping @everyone
    'embeds', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'title', left(headline, 250),
      'description', left('**' || coalesce(nullif(o.game_name, ''), 'Custom request') || '**' || coalesce(' · ' || nullif(o.category, ''), '') || coalesce(E'\n' || lines, ''), 3800),
      'color', color,
      'url', case when coalesce(t.site_url, '') ~ '^https?://' then rtrim(t.site_url, '/') || '/dashboard/' end,
      'fields', f,
      'footer', jsonb_build_object('text', 'Job ' || public.job_ref(o.id)),
      'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))));
end $$;

-- ═══ 2. the bot: one post, edited ══════════════════════════════════════

create or replace function public.discord_order_payload(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; t public.teams; ch text;
begin
  select * into o from public.orders where id = p_order; if not found then return null; end if;
  select * into t from public.teams where id = o.team_id;
  if o.discord_message_id is not null or public.discord_ready(o) then   -- else no channel: the bot skips the order
    select s.discord_channel_id into ch from public.team_secrets s where s.team_id = coalesce(o.fulfil_team, o.requested_team, o.team_id);
    if ch is null then select s.discord_channel_id into ch from public.team_secrets s where s.team_id = o.team_id; end if;
  end if;
  return jsonb_build_object('order_id', o.id, 'code', o.code, 'status', o.status, 'payment', o.payment_status, 'archived', o.archived,
    'has_team', o.fulfil_team is not null or o.requested_team is null,   -- no "Take order" step when no other team was asked for
    'channel_id', ch, 'sent_channel_id', o.discord_channel_id, 'message_id', o.discord_message_id,
    'message', public.order_embed(o, t, public.discord_headline(o), public.discord_colour(o), true));
end $$;

create or replace function public.orders_discord_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.import', true), '') = '1' or coalesce(current_setting('app.discord_skip', true), '') = '1' then return null; end if;
  if tg_op = 'UPDATE' and (new.status, new.payment_status, new.assigned_name, new.fulfil_team, new.requested_team, new.archived, new.client_confirmed_at, new.stage)
       is not distinct from (old.status, old.payment_status, old.assigned_name, old.fulfil_team, old.requested_team, old.archived, old.client_confirmed_at, old.stage) then return null; end if;
  if new.discord_message_id is null and not public.discord_ready(new) then return null; end if;   -- not paid yet, or an old order without a post
  if public.bot_enabled() then perform public.discord_sync(new.id, 'upsert'); end if;
  return null;
end $$;

-- a refund that is asked for, cancelled or sent changes the post too
create or replace function public.refunds_discord() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.bot_enabled() and exists (select 1 from public.orders o where o.id = new.order_id and o.discord_message_id is not null) then
    perform public.discord_sync(new.order_id, 'upsert'); end if;
  return null;
end $$;
drop trigger if exists refunds_discord on public.refunds;
create trigger refunds_discord after insert or update of status on public.refunds for each row execute function public.refunds_discord();

-- "Confirm for buyer" on many orders: every order's own post changes; the extra summary post (with order codes) is gone
create or replace function public.admin_confirm_for_buyer_bulk(p_orders uuid[], p_reason text) returns integer
language plpgsql security definer set search_path = public as $$
declare i uuid; n int := 0; why text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to confirm for the buyer'; end if;
  why := public.admin_reason(p_reason, 'why you confirm for the buyer');
  if coalesce(cardinality(p_orders), 0) = 0 then raise exception 'Tick at least one order'; end if;
  if cardinality(p_orders) > 200 then raise exception 'At most 200 orders at a time'; end if;
  foreach i in array (select array_agg(distinct x) from unnest(p_orders) x) loop
    perform public.admin_confirm_for_buyer(i, why);   -- same checks and history line as one by one; any refusal undoes all
    n := n + 1;
  end loop;
  return n;
end $$;

-- ═══ 3. no bot: the team webhook ═══════════════════════════════════════

-- the webhook of the team that does the order, or the main team's
create or replace function public.discord_team(o public.orders) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce((select s.team_id from public.team_secrets s where s.team_id = coalesce(o.fulfil_team, o.requested_team, o.team_id) and coalesce(s.discord_webhook, '') <> ''), o.team_id) $$;

create or replace function public.orders_webhook_post() returns trigger
language plpgsql security definer set search_path = public as $$
declare t public.teams; was boolean := false;
begin
  if tg_op = 'UPDATE' then was := not public.order_awaits_payment(old) and old.payment_status <> 'refunded' and old.status in ('pending', 'in_progress') and not old.archived; end if;
  if not (public.discord_ready(new) and not was)
     and not (was and (new.status = 'cancelled' and old.status <> 'cancelled' or new.payment_status is distinct from old.payment_status))
     and not (was and public.discord_ready(new) and public.discord_team(new) is distinct from public.discord_team(old)) then return null; end if;
  select * into t from public.teams where id = new.team_id;
  perform public.discord_post(public.discord_team(new), public.order_embed(new, t, public.discord_headline(new), public.discord_colour(new), true));
  return null;
end $$;
drop trigger if exists orders_webhook_post on public.orders;
create trigger orders_webhook_post after insert or update of status, payment_status, archived, fulfil_team, requested_team on public.orders
  for each row execute function public.orders_webhook_post();

-- the history lines stay; the Discord posts that were mixed in are gone (sections 2 and 3 do that now)
create or replace function public.orders_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); an text; tn text; oldn text;
begin
  select display_name into an from public.team_members where user_id = actor order by (team_id = new.team_id) desc limit 1;
  an := coalesce(an, case when actor is null then 'System' when public.is_platform_admin() then 'Owner' else 'Staff' end);
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'created', 'Order placed');
    if new.requested_team is not null then
      select name into tn from public.teams where id = new.requested_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'team', 'Client chose team ' || coalesce(tn, '?'));
    end if;
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'status', initcap(replace(old.status,'_',' ')) || ' → ' || initcap(replace(new.status,'_',' ')));
  end if;
  if new.payment_status is distinct from old.payment_status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'payment', initcap(old.payment_status) || ' → ' || initcap(new.payment_status));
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
  elsif new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id,
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then 'System' else 'Client' end, 'confirmed',
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1'
           then 'Confirmed automatically: the protection period ended with no problem report' else 'Client confirmed the job is done' end);
  end if;
  -- team routing: assigned / passed / taken / declined
  if new.fulfil_team is distinct from old.fulfil_team or new.requested_team is distinct from old.requested_team then
    if new.fulfil_team is not null then
      select name into tn from public.teams where id = new.fulfil_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team: ' || coalesce(tn, '?') || ' will do this order');
    elsif old.fulfil_team is not null or old.requested_team is not null then
      select name into oldn from public.teams where id = coalesce(old.fulfil_team, old.requested_team);
      if new.requested_team is null then
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team ' || coalesce(oldn, '?') || ' passed on this order. The owner decides');
      else
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team removed from this order');
      end if;
    end if;
  end if;
  return null;
end $$;

create or replace function public.submit_job_proof(p_order uuid, p_paths text[], p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; files text[]; p text; nm text;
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
end $$;

create or replace function public.send_back_proof(p_order uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; nm text := public.chat_staff_name();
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
end $$;

-- ═══ 4. the bell ═══════════════════════════════════════════════════════

create or replace function public.orders_unpaid_alert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.kind = 'market' or new.imported or coalesce(current_setting('app.import', true), '') = '1' or not public.order_awaits_payment(new) then return null; end if;
    perform public.notify_admins('order_unpaid', 'New order, not paid yet', 'Order ' || new.code || ' · ' || coalesce(nullif(new.game_name, ''), 'custom request')
      || case when new.total > 0 then ' · $' || trim(trailing '.' from trim(trailing '0' from to_char(new.total, 'FM999999990.00'))) else ' · price to agree' end
      || '. Contact the client, then mark it paid.', '/dashboard/', new.id);
  exception when others then null;   -- a notification must never block an order
  end;
  return null;
end $$;
drop trigger if exists orders_unpaid_alert on public.orders;
create trigger orders_unpaid_alert after insert on public.orders for each row execute function public.orders_unpaid_alert();

-- at most one alert per order in 10 minutes, however many messages the client writes
create or replace function public.client_message_alert(o public.orders) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.notifications n where n.order_id = o.id and n.kind = 'client_message' and n.created_at > now() - interval '10 minutes'
               and (o.assigned_to is null or n.user_id = o.assigned_to)) then return; end if;
  if o.assigned_to is not null then
    perform public.notify(o.assigned_to, 'client_message', 'New message from your client', 'Job ' || public.job_ref(o.id) || ': open the chat to read it.', '/jobs/', o.id);
  else
    perform public.notify_admins('client_message', 'New message from a client', 'Order ' || o.code || ': open the chat to read it.', '/dashboard/', o.id);
  end if;
exception when others then null;
end $$;

create or replace function public.post_order_message(p_code text, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; b text := left(trim(coalesce(p_body,'')), 1000);
begin
  if b = '' then raise exception 'Write a message first'; end if;
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  perform public.order_client_must(o);   -- 47
  if (select count(*) from public.order_messages where order_id = o.id and sender = 'client' and created_at > now() - interval '1 minute') >= 10 then raise exception 'Slow down a little. Try again in a minute'; end if;
  insert into public.order_messages(order_id, team_id, sender, sender_name, body) values (o.id, o.team_id, 'client', o.customer_name, b);
  perform public.client_message_alert(o);   -- 50: the bell instead of a Discord post for every message
end $$;

-- ═══ 5. who may take a job ═════════════════════════════════════════════

create or replace function public.job_mode_for(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when public.booster_rank_of(p_user) in ('elite', 'legendary') then 'first_come' else public.job_mode() end $$;

-- may this person start a job that belongs to somebody else? (the owner and Orders admins; the database itself)
create or replace function public.order_starts_any(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_user is null or public.jwt_claim('role') = 'service_role' or public.is_platform_admin() or public.has_perm('orders') $$;

create or replace function public.job_board() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); g text[]; n int; mx int;
begin
  perform public.job_booster_check();
  select games into g from public.booster_profiles where user_id = uid;
  n := public.job_active_count(uid); mx := public.job_max_for(uid);
  return jsonb_build_object('mode', public.job_mode_for(uid), 'games', to_jsonb(coalesce(g, '{}')), 'active', n, 'max', mx,
    'jobs', coalesce((select jsonb_agg(public.job_public(o) || jsonb_build_object(
        'applicants', (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied'),
        'application_id', (select a.id from public.order_applications a where a.order_id = o.id and a.booster_id = uid and a.status = 'applied'),
        'problem', public.job_apply_problem(o, uid)) order by o.created_at)
      from public.orders o
     where o.status = 'pending' and o.assigned_to is null and public.job_is_open(o) and public.job_member(o, uid)
       and public.job_game_ok(g, o)), '[]'::jsonb));
end $$;

create or replace function public.apply_for_job(p_order uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; a public.order_applications; why text; n text := left(nullif(trim(coalesce(p_note, '')), ''), 500);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order for update;   -- one decision at a time per order
  if not found then raise exception 'Order not found'; end if;
  why := public.job_apply_problem(o, auth.uid());
  if why is not null then raise exception '%', why; end if;
  insert into public.order_applications(order_id, booster_id, note) values (o.id, auth.uid(), n) returning * into a;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.job_name(o), 'Booster'), 'application', 'Applied for this job' || coalesce(' · ' || n, ''));
  if public.job_mode_for(auth.uid()) = 'first_come' then   -- 50: Elite and Legendary pick up at once
    perform public.job_accept_core(o, a, case when public.job_mode() = 'first_come' then 'first come, first served' else 'picked up by a ' || initcap(public.booster_rank_of(auth.uid())) || ' booster' end);
    return jsonb_build_object('application_id', a.id, 'status', 'accepted', 'assigned', true);
  end if;
  return jsonb_build_object('application_id', a.id, 'status', 'applied', 'assigned', false);
end $$;

create or replace function public.start_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; lead boolean; why text;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  lead := public.order_starts_any(auth.uid());   -- 50: a team leader starts only their own jobs, like every booster
  if o.status <> 'pending' then raise exception 'This order is not waiting to start'; end if;
  if o.assigned_to is not null and o.assigned_to <> auth.uid() and not lead then
    raise exception 'Another booster already has this order'; end if;
  -- 27: an open job goes to a booster through the job board (apply, then an admin accepts), or in first_come mode to the
  -- first booster who could apply for it (game on their profile, under their job limit)
  if o.assigned_to is null and not lead then
    if public.order_awaits_payment(o) then   -- the same words as 19's pay-first gate, which would say it next
      raise exception 'This order is not paid yet. Work can start only after the payment is confirmed (mark it paid first).'; end if;
    if public.job_mode_for(auth.uid()) <> 'first_come' then raise exception 'Apply for this job on the Jobs page. An admin picks the booster'; end if;
    why := public.job_apply_problem(o, auth.uid());
    if why is not null and why <> 'You already applied for this job' then raise exception '%', why; end if;
  end if;
  perform set_config('app.job', '1', true);
  update public.orders set status = 'in_progress',
    assigned_to = coalesce(o.assigned_to, auth.uid()),
    assigned_name = case when o.assigned_to is null then public.job_name(o) else o.assigned_name end
  where id = o.id;
  perform set_config('app.job', '', true);
end $$;

create or replace function public.order_staff_actions(o public.orders) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); a text[] := '{}'; c public.order_closeout;
        live boolean := o.status in ('pending', 'in_progress');
        lead boolean; job boolean; closer boolean; payer boolean; orders_p boolean; pay_p boolean; router boolean; checked boolean;
        open_job boolean; starter boolean;
begin
  if uid is null then return a; end if;
  select * into c from public.order_closeout where order_id = o.id;
  checked := coalesce(c.checked, false);
  lead := public.order_is_lead(o.team_id, o.fulfil_team);
  closer := public.can_close_orders(); payer := public.can_pay_out();
  orders_p := public.has_perm('orders'); pay_p := public.has_perm('payments');
  router := public.is_team_admin(o.team_id) or public.has_perm('routing');
  open_job := public.job_is_open(o);
  -- job_check (22): signed in, not a market order, on the order's team, not archived
  job := o.kind <> 'market' and not o.archived
         and (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team)));

  -- job buttons (start_job, release_job, request_release; pay-first: orders_zzzz_pay_first)
  -- 27: a plain booster starts an order nobody has only in first_come mode, and only if they could apply for it
  starter := o.assigned_to = uid or public.order_starts_any(uid)   -- 50: was every team leader
             or (o.assigned_to is null and public.job_mode_for(uid) = 'first_come'
                 and coalesce(public.job_apply_problem(o, uid), 'You already applied for this job') = 'You already applied for this job');
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and starter and not public.order_full_refund(o) then a := array_append(a, 'start_job'); end if;   -- 39
  if job and o.status = 'pending' and o.assigned_to = uid and not lead then a := array_append(a, 'release_job'); end if;   -- 27: before the start only
  if job and o.status = 'in_progress' and o.assigned_to = uid
     and not exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending') then
    a := array_append(a, 'request_release'); end if;

  -- 27: the job board
  if open_job and public.job_apply_problem(o, uid) is null then a := array_append(a, 'apply'); end if;
  if exists (select 1 from public.order_applications x where x.order_id = o.id and x.booster_id = uid and x.status = 'applied') then
    a := array_append(a, 'withdraw_application'); end if;
  if orders_p and open_job and exists (select 1 from public.order_applications x where x.order_id = o.id and x.status = 'applied') then
    a := a || array['accept_application', 'decline_application']; end if;
  if orders_p and o.kind <> 'market' and exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending') then
    a := a || array['approve_release', 'reject_release']; end if;

  -- proof, check and payout (submit_job_proof, review_order_proof, send_back_proof, record_payout)
  if (closer or job) and o.status = 'in_progress' and (o.assigned_to = uid or lead) and not checked then a := array_append(a, 'send_proof'); end if;
  if closer and o.status = 'in_progress' and c.work_state = 'submitted' and not checked then a := array_append(a, 'check_proof'); end if;
  if closer and checked and not c.payout_sent then a := array_append(a, 'uncheck_proof'); end if;
  if closer and c.work_state = 'submitted' then a := array_append(a, 'send_back_proof'); end if;
  if payer and checked and o.status = 'completed' and not c.payout_sent and public.order_payout_problem(o) is null then a := array_append(a, 'record_payout'); end if;   -- 29: payout gate
  if c.order_id is not null and (closer or payer or lead or o.assigned_to = uid) then a := array_append(a, 'view_proof'); end if;

  -- admin buttons (admin_mark_paid, admin_assign, admin_cancel, admin_reopen, admin_archive, admin_unarchive)
  if pay_p and o.kind <> 'market' and o.status <> 'cancelled' and o.payment_status = 'unpaid' then a := array_append(a, 'mark_paid'); end if;
  if orders_p and o.kind <> 'market' and not o.archived and live then a := array_append(a, 'assign'); end if;
  if orders_p and o.kind <> 'market' and live then a := array_append(a, 'cancel'); end if;
  if orders_p and o.kind <> 'market' and o.status in ('completed', 'cancelled')
     and not (o.assigned_to is not null and (public.order_awaits_payment(o) or public.order_full_refund(o))) then a := array_append(a, 'reopen'); end if;   -- 39
  if orders_p and not o.archived and o.status in ('completed', 'cancelled') then a := array_append(a, 'archive'); end if;
  if orders_p and o.archived then a := array_append(a, 'unarchive'); end if;

  -- routing between teams (route_order)
  if router and live and o.fulfil_team is distinct from o.team_id then a := array_append(a, 'take'); end if;
  if router and live then a := array_append(a, 'pass'); end if;
  if not router and o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team)
     and (o.assigned_to is null or public.is_team_staff(o.team_id)) then
    a := a || array['accept', 'decline'];
  elsif not router and o.fulfil_team is not null and o.status = 'pending' and public.is_team_staff(o.fulfil_team) then
    a := array_append(a, 'decline');
  end if;
  -- 39: confirm on the buyer's behalf (admin_confirm_for_buyer: Orders permission, waiting for the client, no open dispute)
  if orders_p and o.kind <> 'market' and public.order_stage_of(o) = 'awaiting_customer' and not public.order_has_open_dispute(o.id) then
    a := array_append(a, 'confirm_for_buyer'); end if;
  -- 46: no buttons for deciding about your own job (the owner keeps them, and writes a reason)
  if (closer or payer) and not public.is_owner() and public.order_own_role(o.id) is not null then
    a := array(select x from unnest(a) x where x not in ('assign', 'accept_application', 'check_proof', 'uncheck_proof', 'send_back_proof', 'record_payout', 'confirm_for_buyer')); end if;
  -- 46: taking a free job for yourself is an assignment, so other admins don't get the Start button for it
  if orders_p and not public.is_owner() and o.assigned_to is null then a := array_remove(a, 'start_job'); end if;
  return a;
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
    if public.order_full_refund(o) then return jsonb_build_object('ok', false, 'error', 'This order is being refunded (or was refunded), so work can''t start on it.'); end if;   -- 39:
    if public.order_awaits_payment(o) then return jsonb_build_object('ok', false, 'error', 'Not paid yet. Work starts only after payment. Press "Mark paid" once the client has paid, then Start.'); end if;
    -- 50: Discord never hands out a free job (not in first_come mode either), and a leader starts only a job that is theirs
    if o.assigned_to is null and o.status = 'pending' then
      return jsonb_build_object('ok', false, 'error', 'This job has no booster yet. Boosters take it or apply on the website (Jobs page). Once somebody has the job, it can be started here.');
    end if;
    if o.assigned_to is distinct from uid and not (plat or public.has_perm('orders')) then
      return jsonb_build_object('ok', false, 'error', 'Only the booster who has this job, or an Orders admin, can start it.'); end if;
    update public.orders set status = 'in_progress' where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action in ('paid', 'unpaid') and not public.has_perm('payments') then
    return jsonb_build_object('ok', false, 'error', 'Only an admin with the Payments permission can mark an order paid or unpaid.');   -- 46: same rule as the website
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;

revoke all on function public.discord_ready(public.orders), public.discord_headline(public.orders), public.discord_colour(public.orders), public.discord_team(public.orders),
  public.orders_webhook_post(), public.refunds_discord(), public.orders_unpaid_alert(), public.client_message_alert(public.orders), public.job_mode_for(uuid), public.order_starts_any(uuid)
  from public, anon, authenticated;
revoke execute on function public.discord_order_payload(uuid), public.discord_order_action(uuid, text, text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_payload(uuid), public.discord_order_action(uuid, text, text) to service_role; end if;
end $$;

notify pgrst, 'reload schema';

select '50 ready: one Discord post per paid order, Elite and Legendary take jobs at once' as result;

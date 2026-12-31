-- 51_auto_start_pause_paylist.sql  (owner's notes of 2026-12-31)
-- 1. AUTO START. A paid order goes to "In progress" as soon as it has a booster (accepted, assigned, or taken by an Elite or
--    Legendary booster), and an order that already had a booster starts when it is paid. No "Start work" step any more.
--    Orders that wait with a booster today keep their Start button. A change made by hand in the SQL Editor starts nothing.
-- 2. PAUSE. The booster can say "Paused" or "Not started yet", with a reason. The owner and the Orders admins get a bell alert.
-- 3. PROOF. Screenshots, links to an image site (Imgur and similar), or both.
-- 4. PAYMENT LIST. Per booster all orders that can be paid now, paid at once with one screenshot and one message to the booster.
--    Every rule of "Pay booster" stays: checked, confirmed or protection over, no open report or refund, not your own job.
--    Orders with a split are still paid in the Team hub.
-- Needs 50. Safe to run twice. No table, column, policy or row is removed.

do $$ begin
  if to_regprocedure('public.job_mode_for(uuid)') is null then raise exception 'Run 50_discord_one_post_and_ranks.sql first'; end if;
end $$;

-- ═══ 1. auto start ═════════════════════════════════════════════════════

alter table public.orders add column if not exists work_hold text check (work_hold in ('paused', 'not_started'));
alter table public.orders add column if not exists work_hold_reason text;
alter table public.orders add column if not exists work_hold_at timestamptz;

-- runs after the guards (pay first, refunds, own job) and before the stage is worked out
create or replace function public.orders_autostart() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'market' and not new.archived and new.status = 'pending' and new.assigned_to is not null
     and (new.assigned_to is distinct from old.assigned_to or new.payment_status is distinct from old.payment_status)
     and (auth.uid() is not null or public.jwt_claim('role') = 'service_role')   -- a person or a payment; not a repair by hand
     and not public.order_awaits_payment(new) and not public.order_full_refund(new) then
    new.status := 'in_progress';
  end if;
  if new.work_hold is not null and (new.status <> 'in_progress' or new.assigned_to is distinct from old.assigned_to) then
    new.work_hold := null; new.work_hold_reason := null; new.work_hold_at := null;
  end if;
  return new;
end $$;
drop trigger if exists orders_zzzzzz_c_autostart on public.orders;
create trigger orders_zzzzzz_c_autostart before update on public.orders for each row execute function public.orders_autostart();

create or replace function public.orders_direct_fields() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated', 'anon') then return new; end if;
  new.house_percent := old.house_percent; new.share_percent := old.share_percent; new.share_base := old.share_base;
  new.runs := old.runs; new.seats := old.seats; new.split_mode := old.split_mode; new.leftover_mode := old.leftover_mode;
  new.split_locked_at := old.split_locked_at; new.run_type := old.run_type; new.source := old.source;
  new.currency := old.currency; new.orig_price := old.orig_price; new.fx_rate := old.fx_rate;
  new.imported := old.imported; new.import_key := old.import_key;
  new.completed_at := old.completed_at; new.paid_at := old.paid_at;
  new.requested_team := old.requested_team; new.fulfil_team := old.fulfil_team;                -- route_order (Routing)
  new.discord_channel_id := old.discord_channel_id; new.discord_message_id := old.discord_message_id;
  new.work_hold := old.work_hold; new.work_hold_reason := old.work_hold_reason; new.work_hold_at := old.work_hold_at;   -- 51: set_job_hold
  return new;
end $$;

create or replace function public.start_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; lead boolean; why text;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  lead := public.order_starts_any(auth.uid());   -- 50: a team leader starts only their own jobs, like every booster
  if o.status = 'in_progress' and (o.assigned_to = auth.uid() or lead) then return; end if;   -- 51: it started by itself; an old page may still ask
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

create or replace function public.applications_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  begin
    select * into o from public.orders where id = new.order_id;
    if new.status = 'accepted' then
      perform public.notify(new.booster_id, 'job_accepted', 'You got the job', 'Job ' || public.job_ref(o.id) || ' is yours and in progress. Open My jobs.', '/jobs/', o.id);
    elsif new.status = 'declined' then
      perform public.notify(new.booster_id, 'job_declined', 'Application declined', 'Job ' || public.job_ref(o.id) || ' went another way.', '/jobs/', o.id);
    end if;
  exception when others then
    null;
  end;
  return null;
end $$;

-- ═══ 2. paused, not started yet ════════════════════════════════════════

create or replace function public.set_job_hold(p_order uuid, p_state text, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; mine boolean; nm text; lbl text; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if p_state is null or p_state not in ('in_progress', 'paused', 'not_started') then raise exception 'Pick In progress, Paused or Not started yet'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  mine := o.assigned_to is not distinct from auth.uid();
  if mine then perform public.job_check(o);
  elsif not (public.has_perm('orders') and p_state = 'in_progress') then raise exception 'This job is not yours'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if o.status <> 'in_progress' or o.archived then raise exception 'Only a job in progress can be paused'; end if;
  if o.work_hold is not distinct from nullif(p_state, 'in_progress') then raise exception 'The job already has this status'; end if;
  if p_state <> 'in_progress' then
    select * into c from public.order_closeout where order_id = o.id;
    if coalesce(c.work_state, 'none') in ('submitted', 'checked') then raise exception 'You already sent proof for this job. Wait for the admin''s answer'; end if;
    if r is null or char_length(r) < 5 then raise exception 'Write why (at least 5 letters). An admin reads it and contacts you and the client'; end if;
  end if;
  if (select count(*) from public.order_events e where e.order_id = o.id and e.kind = 'hold' and e.at > now() - interval '1 hour') >= 10 then
    raise exception 'The status was changed too often. Try again in an hour, or contact an admin'; end if;
  lbl := case p_state when 'paused' then 'Paused' when 'not_started' then 'Not started yet' else 'In progress' end;
  nm := case when mine then coalesce(public.job_name(o), 'Booster') else coalesce(public.chat_staff_name(), 'Admin') end;
  perform set_config('app.job', '1', true);
  update public.orders set work_hold = nullif(p_state, 'in_progress'), work_hold_reason = case when p_state <> 'in_progress' then r end,
         work_hold_at = case when p_state <> 'in_progress' then now() end where id = o.id;
  perform set_config('app.job', '', true);
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, nm, 'hold', 'Work status: ' || lbl || coalesce(' · ' || r, ''));
  if p_state <> 'in_progress' then
    perform public.notify_admins('job_hold', 'A job is ' || case p_state when 'paused' then 'paused' else 'not started yet' end,
      left('Order ' || o.code || ' · ' || nm || ': ' || r || ' · Contact the booster and the client.', 300), '/dashboard/', o.id);
  elsif mine then
    perform public.notify_admins('job_resumed', 'A job goes on', 'Order ' || o.code || ' · ' || nm || ' is working on it again.', '/dashboard/', o.id);
  end if;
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

  -- 51: the booster says that the work is paused or not started yet; an Orders admin may set it back
  if job and o.status = 'in_progress' and o.assigned_to = uid and coalesce(c.work_state, 'none') not in ('submitted', 'checked') then a := array_append(a, 'set_hold'); end if;
  if o.status = 'in_progress' and o.work_hold is not null and (orders_p or (job and o.assigned_to = uid)) then a := array_append(a, 'resume'); end if;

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
             'hold', case when o.work_hold is not null then jsonb_build_object('state', o.work_hold, 'reason', o.work_hold_reason, 'at', o.work_hold_at) end,
             'payout', (select jsonb_build_object('amount', c.payout_amount, 'at', c.payout_at) from public.order_closeout c where c.order_id = o.id and c.payout_sent and c.payee_user = uid),
             'release_request', (select jsonb_build_object('id', r.id, 'reason', r.reason, 'created_at', r.created_at)
                                   from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'))
           order by o.created_at desc)
    from public.orders o
   where o.assigned_to = uid and o.kind = 'boost' and not o.archived
     and (o.status in ('pending', 'in_progress')
          or (o.status in ('completed', 'cancelled') and coalesce(o.completed_at, o.updated_at) > now() - interval '30 days'))), '[]'::jsonb);
end $$;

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
     and (e.kind in ('status', 'proof', 'confirmed', 'dispute', 'release', 'hold') or (e.kind = 'assigned' and e.id = first)
          or (e.kind = 'review' and e.detail like 'Sent the proof back: %'))), '[]'::jsonb);
end $$;

create or replace function public.discord_headline(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if o.archived then return '🗄️ Archived'; end if;
  if o.payment_status = 'refunded' then return '💸 Refunded'; end if;
  if o.status = 'cancelled' then return '🚫 Cancelled'; end if;
  if public.order_full_refund(o) then return '💸 Refund in progress · do not work on it'; end if;
  if o.status = 'in_progress' and o.work_hold = 'paused' then return '⏸️ Paused by the booster'; end if;             -- 51
  if o.status = 'in_progress' and o.work_hold = 'not_started' then return '🕒 Booster found · not started yet'; end if;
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
              when o.status = 'in_progress' and o.work_hold is not null then 16096779   -- 51
              when o.status = 'in_progress' then 3900150
              when o.status = 'pending' and o.assigned_to is not null then 10181046
              else 2278750 end $$;

create or replace function public.orders_discord_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.import', true), '') = '1' or coalesce(current_setting('app.discord_skip', true), '') = '1' then return null; end if;
  if tg_op = 'UPDATE' and (new.status, new.payment_status, new.assigned_name, new.fulfil_team, new.requested_team, new.archived, new.client_confirmed_at, new.stage, new.work_hold)
       is not distinct from (old.status, old.payment_status, old.assigned_name, old.fulfil_team, old.requested_team, old.archived, old.client_confirmed_at, old.stage, old.work_hold) then return null; end if;
  if new.discord_message_id is null and not public.discord_ready(new) then return null; end if;   -- not paid yet, or an old order without a post
  if public.bot_enabled() then perform public.discord_sync(new.id, 'upsert'); end if;
  return null;
end $$;

-- ═══ 3. proof: screenshots, links or both ══════════════════════════════

alter table public.order_proofs add column if not exists url text;
alter table public.order_proofs alter column path drop not null;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'order_proofs_file_or_link') then
    alter table public.order_proofs add constraint order_proofs_file_or_link check ((path is null) <> (url is null) and (url is null or url ~ '^https://')); end if;
end $$;

-- only https links to known image sites, so nobody can send an admin to a page that looks like something else
create or replace function public.proof_links(p_order uuid, p_links text[]) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare l text; res text[] := '{}';
begin
  foreach l in array coalesce(p_links, '{}') loop
    l := trim(coalesce(l, '')); if l = '' or l = any(res) then continue; end if;
    if l !~* '^https://([a-z0-9-]+\.)?(imgur\.com|imgbb\.com|ibb\.co|postimg\.cc|postimages\.org|gyazo\.com|prnt\.sc|imgchest\.com|imgbox\.com|freeimage\.host)/[a-z0-9/_.,?=&%#~+-]{1,250}$' then
      raise exception 'Use a full https:// link from Imgur, ImgBB, Postimages, Gyazo, Lightshot (prnt.sc), ImgChest, imgbox or Freeimage'; end if;
    if exists (select 1 from public.order_proofs x where x.order_id = p_order and x.url = l) then raise exception 'That link was already sent'; end if;
    res := res || l;
  end loop;
  if cardinality(res) > 10 then raise exception 'Up to 10 links at a time'; end if;
  return res;
end $$;

create or replace function public.send_job_proof(p_order uuid, p_paths text[], p_links text[], p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; files text[] := '{}'; links text[]; p text; nm text; what text;
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.can_close_orders() then perform public.job_check(o); end if;
  if o.status = 'pending' then raise exception 'This job has not started yet'; end if;
  if o.status <> 'in_progress' then raise exception 'Proof can only be sent for orders in progress'; end if;
  if o.assigned_to is distinct from auth.uid() and not public.order_is_lead(o.team_id, o.fulfil_team) then
    raise exception 'Only the booster working on this order can send proof'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if found and c.checked then raise exception 'An admin already checked this order'; end if;
  links := public.proof_links(o.id, p_links);
  if cardinality(coalesce(p_paths, '{}')) > 0 then files := public.proof_files(o, p_paths, 'work'); end if;
  if cardinality(files) + cardinality(links) = 0 then raise exception 'Add at least one screenshot or one link'; end if;
  nm := public.job_name(o);
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (o.id, 'work', p, n, auth.uid(), nm);
  end loop;
  foreach p in array links loop
    insert into public.order_proofs(order_id, kind, url, note, by_user, by_name) values (o.id, 'work', p, n, auth.uid(), nm);
  end loop;
  if o.work_hold is not null then   -- proof means the work went on
    perform set_config('app.job', '1', true);
    update public.orders set work_hold = null, work_hold_reason = null, work_hold_at = null where id = o.id;
    perform set_config('app.job', '', true);
  end if;
  what := concat_ws(' and ', case when cardinality(files) > 0 then cardinality(files) || ' proof screenshot' || case when cardinality(files) > 1 then 's' else '' end end,
    case when cardinality(links) > 0 then cardinality(links) || ' proof link' || case when cardinality(links) > 1 then 's' else '' end end);
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, submitted_by)
    values (o.id, coalesce(o.assigned_to, auth.uid()), coalesce(o.assigned_name, nm), 'submitted', now(), auth.uid())
  on conflict (order_id) do update set work_state = 'submitted', submitted_at = now(), submitted_by = auth.uid(), review_note = null,
    payee_user = excluded.payee_user, payee_name = excluded.payee_name, updated_at = now();
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, nm, 'proof', 'Sent ' || what || ' for admin check' || coalesce(': ' || n, ''));
end $$;

-- the old name keeps working (screenshots only)
create or replace function public.submit_job_proof(p_order uuid, p_paths text[], p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
begin perform public.send_job_proof(p_order, p_paths, null, p_note); end $$;

-- ═══ 4. the payment list ═══════════════════════════════════════════════

create table if not exists public.booster_payments (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique,
  payee_user  uuid not null,
  payee_name  text,
  amount      numeric not null check (amount >= 0),
  orders      integer not null check (orders > 0),
  method      text,
  note        text,
  proof_order uuid not null references public.orders(id) on delete restrict,   -- the order that holds the payment screenshots
  paid_by     uuid,
  paid_by_name text,
  paid_at     timestamptz not null default now()
);
alter table public.booster_payments enable row level security;
revoke all on public.booster_payments from anon, authenticated;   -- only through the functions below
alter table public.order_closeout add column if not exists payment_id uuid references public.booster_payments(id) on delete restrict;
create index if not exists order_closeout_payment on public.order_closeout(payment_id) where payment_id is not null;

-- what a booster gets for one order: what the ledger booked (after a partial refund too), or the share when nothing is booked
create or replace function public.order_payout_amount(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select greatest(round(case when exists (select 1 from public.ledger_entries l where l.order_id = o.id and l.account = 'booster')
                             then public.ledger_net(o.id, 'booster') else public.job_earnings(o) end, 2), 0) $$;

create or replace function public.payout_list() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.can_pay_out() then raise exception 'You need the Payouts permission to see the payment list'; end if;
  perform public.order_tick(null);   -- protection periods that have ended confirm first
  return jsonb_build_object(
    'boosters', coalesce((select jsonb_agg(b.j order by b.nm) from (
      select max(q.name) as nm, jsonb_build_object('user_id', q.payee, 'name', max(q.name), 'total', sum(q.amount) filter (where q.why is null), 'waiting', count(*) filter (where q.why is not null),
               'waiting_total', coalesce(sum(q.amount) filter (where q.why is not null), 0),
               'orders', coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'code', q.code, 'ref', q.ref, 'game', q.game_name, 'service', q.service, 'completed_at', q.completed_at,
                           'amount', q.amount, 'own', q.own) order by q.completed_at) filter (where q.why is null), '[]'::jsonb)) as j
        from (select o.id, o.code, public.job_ref(o.id) as ref, o.game_name, o.completed_at, c.payee_user as payee, coalesce(c.payee_name, o.assigned_name, 'Booster') as name,
                     (select string_agg(coalesce(x->>'title', 'Service') || ' ×' || coalesce(x->>'qty', '1'), ', ') from jsonb_array_elements(case when jsonb_typeof(o.items) = 'array' then o.items else '[]'::jsonb end) x) as service,
                     public.order_payout_amount(o) as amount, public.order_payout_problem(o) as why, public.order_own_role(o.id) is not null as own
                from public.order_closeout c join public.orders o on o.id = c.order_id
               where c.checked and not c.payout_sent and c.payee_kind = 'booster' and c.payee_user is not null and o.status = 'completed' and o.kind <> 'market'
                 and o.payment_status <> 'refunded'
                 and not exists (select 1 from public.order_shares s where s.order_id = o.id)) q
       group by q.payee) b), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'code', p.code, 'name', p.payee_name, 'amount', p.amount, 'orders', p.orders, 'method', p.method, 'note', p.note,
                          'by', p.paid_by_name, 'at', p.paid_at) order by p.paid_at desc) from (select * from public.booster_payments order by paid_at desc limit 50) p), '[]'::jsonb));
end $$;

-- p_total is what the admin saw. If an order changed meanwhile the payment stops, so the recorded sum is the sum that was sent.
create or replace function public.pay_booster(p_user uuid, p_orders uuid[], p_total numeric, p_paths text[], p_method text default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; first public.orders; ids uuid[]; amounts numeric[] := '{}'; i int; files text[]; p text; sum_ numeric := 0; pid uuid := gen_random_uuid(); pcode text; who text; why text;
        nm text := public.chat_staff_name(); m text := left(nullif(trim(coalesce(p_method, '')), ''), 80); n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_pay_out() then raise exception 'You need the Payouts permission to record a payment'; end if;
  select array_agg(distinct x order by x) into ids from unnest(p_orders) x where x is not null;
  if coalesce(cardinality(ids), 0) = 0 then raise exception 'Tick at least one order'; end if;
  if cardinality(ids) > 200 then raise exception 'At most 200 orders in one payment'; end if;
  for i in 1 .. cardinality(ids) loop
    perform public.order_self_deal(ids[i], 'pay', n);      -- nobody pays their own work (the owner may, with a note)
    perform public.order_tick(ids[i]);
    select * into o from public.orders where id = ids[i] for update;
    if not found then raise exception 'Order not found'; end if;
    select * into c from public.order_closeout where order_id = o.id for update;
    if not found or not c.checked or o.status <> 'completed' then raise exception 'Order %: the work is not checked yet', o.code; end if;
    if c.payee_user is distinct from p_user or c.payee_kind <> 'booster' then raise exception 'Order % belongs to another booster', o.code; end if;
    if c.payout_sent then raise exception 'Order % was already paid. Refresh the list', o.code; end if;
    why := public.order_payout_problem(o);
    if why is not null then raise exception 'Order %: %', o.code, why; end if;
    amounts := amounts || public.order_payout_amount(o); sum_ := sum_ + amounts[i];
    who := coalesce(who, c.payee_name, o.assigned_name);
    if o.id::text = split_part(coalesce(p_paths[1], ''), '/', 1) then first := o; end if;
  end loop;
  if p_total is null or abs(p_total - sum_) > 0.005 then raise exception 'The amount changed: it is $% now. Refresh the list and check it again', sum_; end if;
  if first.id is null then raise exception 'Add a screenshot of the payment first'; end if;
  files := public.proof_files(first, p_paths, 'payout');
  perform pg_advisory_xact_lock(hashtext('booster_payments'));
  pcode := 'BP-' || to_char(now(), 'YYYYMMDD') || '-' || lpad(((select count(*) from public.booster_payments where code like 'BP-' || to_char(now(), 'YYYYMMDD') || '-%') + 1)::text, 3, '0');
  insert into public.booster_payments(id, code, payee_user, payee_name, amount, orders, method, note, proof_order, paid_by, paid_by_name)
    values (pid, pcode, p_user, who, sum_, cardinality(ids), m, n, first.id, auth.uid(), nm);
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (first.id, 'payout', p, pcode, auth.uid(), nm);
  end loop;
  perform set_config('app.bulk_pay', '1', true);
  for i in 1 .. cardinality(ids) loop
    update public.order_closeout set payout_sent = true, payout_by = auth.uid(), payout_by_name = nm, payout_at = now(), payout_amount = amounts[i],
      payout_method = m, payout_note = left(concat_ws(' · ', pcode, n), 1000), payment_id = pid, updated_at = now() where order_id = ids[i];
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      select x.id, x.team_id, nm, 'payout', 'Payment sent to ' || coalesce(who, 'the booster') || ' · $' || amounts[i] || ' · part of ' || pcode || coalesce(' · ' || m, '') from public.orders x where x.id = ids[i];
  end loop;
  perform set_config('app.bulk_pay', '', true);
  perform public.audit('money.booster_payment', 'booster_payments', pcode, null, jsonb_build_object('payee', p_user, 'amount', sum_, 'orders', cardinality(ids), 'method', m), n);
  perform public.notify(p_user, 'paid_out', 'Payment sent: $' || sum_, 'You were paid $' || sum_ || ' for ' || cardinality(ids) || ' job' || case when cardinality(ids) > 1 then 's' else '' end
    || coalesce(' · ' || m, '') || '. See My earnings.', '/jobs/', null);
  return jsonb_build_object('code', pcode, 'amount', sum_, 'orders', cardinality(ids));
end $$;

create or replace function public.orders_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record; g text[]; gm text := coalesce(nullif(new.game_name, ''), nullif(new.game, ''), 'a custom request'); jr text := public.job_ref(new.id);
begin
  begin
    if new.kind = 'market' or new.stage is null then return null; end if;
    if new.stage = 'open' and coalesce(old.stage, '') not in ('open', 'applied') and public.job_is_open(new) then
      for r in select distinct m.user_id, bp.games from public.team_members m join public.booster_profiles bp on bp.user_id = m.user_id
                where m.team_id in (new.team_id, new.fulfil_team) loop
        if public.job_member(new, r.user_id) and public.job_game_ok(r.games, new) then
          perform public.notify(r.user_id, 'job_open', 'New job: ' || gm, 'Job ' || jr || ' is open. Apply from the job board.', '/jobs/', new.id);
        end if;
      end loop;
    elsif new.stage = 'proof_review' then
      perform public.notify_admins('proof_sent', 'Proof waiting for a check', 'Order ' || new.code || ' has proof ready to check.', '/dashboard/', new.id);
    elsif new.stage = 'changes_requested' then
      perform public.notify(new.assigned_to, 'proof_back', 'Proof sent back', 'Job ' || jr || ' needs changes. Open it to see why.', '/jobs/', new.id);
    elsif new.stage = 'awaiting_customer' then
      perform public.notify(new.client_id, 'confirm_now', 'Please confirm your order', 'Order ' || new.code || ' is done. Confirm it, or report a problem.', '/track/?code=' || new.code, new.id);
    elsif new.stage = 'paid_out' and coalesce(current_setting('app.bulk_pay', true), '') <> '1' then   -- 51: one message for the whole payment
      perform public.notify(new.assigned_to, 'paid_out', 'Payout recorded', 'Job ' || jr || ' has been paid out.', '/jobs/', new.id);
    elsif new.stage = 'disputed' then
      perform public.notify_admins('dispute', 'A problem was reported', 'Order ' || new.code || ' has an open problem report.', '/dashboard/', new.id);
    end if;
  exception when others then
    null;   -- a notification must never block an order action
  end;
  return null;
end $$;

-- the payment screenshots of a bulk payment show on every order it paid
create or replace function public.payment_proof_order(p_order uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select p.proof_order from public.order_closeout c join public.booster_payments p on p.id = c.payment_id
   where c.order_id = p_order and (public.can_pay_out() or public.can_close_orders() or c.payee_user = auth.uid()) $$;
create or replace function public.order_closeout_get(p_order uuid) returns jsonb
language sql stable security invoker set search_path = public as $$
  select jsonb_build_object(
    'closeout', (select to_jsonb(c) from public.order_closeout c where c.order_id = p_order),
    'proofs', coalesce((select jsonb_agg(jsonb_build_object('kind', x.kind, 'path', x.path, 'url', x.url, 'note', x.note, 'by_name', x.by_name, 'at', x.at) order by x.at, x.id)
                        from public.order_proofs x where x.order_id = p_order or (x.kind = 'payout' and x.order_id = public.payment_proof_order(p_order))), '[]'::jsonb),
    'can_check', public.can_close_orders(),
    'can_pay', public.can_pay_out()) $$;

revoke all on function public.orders_autostart(), public.proof_links(uuid, text[]), public.order_payout_amount(public.orders) from public, anon, authenticated;
revoke all on function public.set_job_hold(uuid, text, text), public.send_job_proof(uuid, text[], text[], text), public.payout_list(),
  public.pay_booster(uuid, uuid[], numeric, text[], text, text), public.payment_proof_order(uuid) from public, anon;
grant execute on function public.set_job_hold(uuid, text, text), public.send_job_proof(uuid, text[], text[], text), public.payout_list(),
  public.pay_booster(uuid, uuid[], numeric, text[], text, text), public.payment_proof_order(uuid) to authenticated;

notify pgrst, 'reload schema';

select '51 ready: jobs start by themselves, pause with a reason, proof links, payment list' as result;

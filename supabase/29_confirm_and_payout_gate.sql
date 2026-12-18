-- 29_confirm_and_payout_gate.sql: buyer confirmation, protection period and payout gate (Phase 4 of
-- docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, P6, decision D9 of 2026-12-18). Needs 27 (job_settings). Additive and safe to run
-- twice. No table, column, policy or trigger is dropped and no order is changed when it runs.
--
-- THE RULE (owner decision D9, 2026-12-18)
--   After the admin checks the proof, the order is "done, waiting for the client" (stage awaiting_customer). The booster
--   is paid only when
--     * the client presses "Confirm the job is done", or
--     * the protection period (job_settings.protection_days, default 3 days) ends with no open problem report: the
--       order then confirms itself ("Confirmed automatically" in the order history, actor System),
--   and never while a problem report (dispute) is open.
--   Orders that were already done and waiting when 29 first runs get the full period counted from that moment
--   (job_settings.gate_start), not from when they were checked (owner's choice).
--
-- NEW
--   job_settings.protection_days    1–30, default 3. Saved with job_protection_save (Settings permission, audited)
--   job_settings.gate_start         when 29 first ran (set once; a second run keeps it)
--   order_confirm_due(order)        when the order confirms itself (NULL if it isn't waiting for the client)
--   order_payout_problem(order)     why the booster can't be paid yet (NULL = the gate is open)
--   order_tick(order or NULL)       confirms the orders whose period ended (proof checked, booster not paid, no
--                                   dispute, not refunded; never old orders without a closeout or already paid out). Called by
--                                   record_payout and by the app before it shows orders (anyone may call it: it only
--                                   applies rules that are due, like market_tick in 22). There is no timer in the
--                                   database: an order whose period ended shows "waiting for client" until the next call.
--   order_timeline(order)           the steps the client sees on the track page
--
-- RE-CREATED (same signature; what changes)
--   record_payout        refuses while the client hasn't confirmed (shows the automatic date) or a dispute is open.
--                        Everything else word for word as 20.
--   order_staff_actions  "record_payout" only when the gate is open (as 27 otherwise).
--   order_views          also returns confirm_due and, for the Payouts permission, payout_wait (as 27 otherwise).
--   order_view_code      also returns timeline and confirm_due, only to whoever may act as the client (as 26 otherwise).
--   job_settings_get     also returns protection_days (as 27 otherwise).
--   orders_audit         an automatic confirmation is written as "Confirmed automatically…" by System instead of
--                        "Client confirmed the job is done" (and the same in the Discord post). As 04 otherwise.
--
-- NOT CHANGED: confirm_order (the client's button), open_dispute and its 14-day window (trust_settings.dispute_days),
-- the "disputed" stage (26 already puts an order with an open dispute in "disputed"), marketplace orders (they keep
-- market_tick and their own protection period), refunds, the ledger.
do $$ begin
  if to_regclass('public.job_settings') is null then raise exception 'Run 27_job_board.sql first'; end if;
end $$;

-- ═══ 1. settings ══════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.job_settings add column if not exists protection_days int not null default 3;
alter table public.job_settings add column if not exists gate_start timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'job_settings_protection_days') then
    alter table public.job_settings add constraint job_settings_protection_days check (protection_days between 1 and 30);
  end if;
end $$;
-- one row: the moment the gate started (a second run keeps the first moment)
update public.job_settings set gate_start = now() where id = 1 and gate_start is null;

-- ═══ 2. the gate ══════════════════════════════════════════════════════════════════════════════════════════════════
-- Only orders the gate is for: proof checked and the booster not paid yet. Old orders completed before 20 (no closeout)
-- and orders already paid out keep today's behaviour (the client may still confirm, nothing happens by itself), so the
-- first run on live does not confirm, log or post anything for them.
create or replace function public.order_confirm_due(o public.orders) returns timestamptz
language sql stable security definer set search_path = public as $$
  select case when o.kind = 'market' or o.status <> 'completed' or o.client_confirmed_at is not null
                or not exists (select 1 from public.order_closeout c where c.order_id = o.id and c.checked and not c.payout_sent) then null
              else greatest(coalesce(o.completed_at, now()), coalesce(s.gate_start, now())) + make_interval(days => s.protection_days) end
    from public.job_settings s where s.id = 1 $$;

create or replace function public.order_has_open_dispute(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.disputes d where d.order_id = p_order and d.status = 'open') $$;

-- Why the booster of order o can't be paid yet (NULL = they can). Marketplace orders are not gated here (22 pays sellers).
create or replace function public.order_payout_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
declare due timestamptz;
begin
  if o.kind = 'market' then return null; end if;
  if public.order_has_open_dispute(o.id) then
    return 'The client reported a problem with this order (open dispute). Resolve it before paying the booster';
  end if;
  if o.status = 'completed' and o.client_confirmed_at is null then
    due := public.order_confirm_due(o);
    if due is null or due > now() then
      return 'Waiting for the client to confirm. If nobody reports a problem, the order confirms itself on '
             || to_char(due at time zone 'UTC', 'Mon DD, YYYY HH24:MI') || ' UTC. Pay the booster after that';
    end if;
  end if;
  return null;
end $$;

-- Confirms the orders whose protection period ended (or only p_order). Returns how many it confirmed.
create or replace function public.order_tick(p_order uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
        claims text := current_setting('request.jwt.claims', true);
        sub text := current_setting('request.jwt.claim.sub', true);
        rl text := current_setting('request.jwt.claim.role', true);
begin
  for r in select o.id from public.orders o
            where o.status = 'completed' and o.client_confirmed_at is null and o.kind <> 'market' and o.payment_status <> 'refunded'
              and (p_order is null or o.id = p_order)
              and public.order_confirm_due(o) <= now() and not public.order_has_open_dispute(o.id)   -- (due is NULL unless checked and unpaid)
            order by o.completed_at limit 500
            for update skip locked loop
    -- as the database itself (like order_stage_sync): the guards check people, and this is not a person's edit
    perform set_config('request.jwt.claims', '', true);
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', '', true);
    perform set_config('app.confirm', '1', true);
    perform set_config('app.auto_confirm', '1', true);
    update public.orders set client_confirmed_at = now() where id = r.id and client_confirmed_at is null;
    n := n + 1;
  end loop;
  perform set_config('app.confirm', '', true);
  perform set_config('app.auto_confirm', '', true);
  perform set_config('request.jwt.claims', coalesce(claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(sub, ''), true);
  perform set_config('request.jwt.claim.role', coalesce(rl, ''), true);
  return n;
end $$;

-- ═══ 3. the client's timeline (track page) ════════════════════════════════════════════════════════════════════════
-- Paid → Booster assigned (first name only) → In progress → Proof under review → Done, please confirm → Completed.
-- state: done / now / todo. NULL for cancelled, refunded and marketplace orders (the track page shows them its own way).
create or replace function public.order_timeline(o public.orders) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.order_closeout; n int; paid boolean := o.payment_status = 'paid'; auto boolean; first text;
        st text[] := array['paid', 'assigned', 'in_progress', 'proof', 'confirm', 'completed'];
        lb text[]; at timestamptz[]; out jsonb := '[]'::jsonb; i int; s text;
begin
  if o.kind = 'market' or o.status = 'cancelled' or o.payment_status = 'refunded' then return null; end if;
  select * into c from public.order_closeout where order_id = o.id;
  -- how many steps are done (the next one is "now")
  n := case
         when o.status = 'completed' then case when o.client_confirmed_at is not null then 6 else 4 end
         when o.status = 'in_progress' then case when c.work_state in ('submitted', 'checked') then 3 else 2 end
         when public.order_awaits_payment(o) then 0
         when o.assigned_to is null then 1
         else 2 end;
  auto := exists (select 1 from public.order_events e where e.order_id = o.id and e.kind = 'confirmed' and e.actor_name = 'System');
  first := nullif(split_part(trim(coalesce(o.assigned_name, '')), ' ', 1), '');
  lb := array['Paid',
              'Booster assigned' || case when n >= 2 and first is not null then ': ' || first else '' end,
              'In progress', 'Proof under review',
              case when n > 4 then 'Done' else 'Done, please confirm' end,
              case when auto then 'Completed (confirmed automatically)' else 'Completed' end];
  at := array[
    coalesce(o.paid_at, (select min(e.at) from public.order_events e where e.order_id = o.id and e.kind = 'payment' and e.detail like '%→ Paid')),
    case when n >= 2 then (select max(e.at) from public.order_events e where e.order_id = o.id and e.kind = 'assigned' and e.detail <> 'Assigned to nobody') end,
    case when n >= 3 then (select max(e.at) from public.order_events e where e.order_id = o.id and e.kind = 'status' and e.detail like '%→ In Progress') end,
    case when n >= 4 then c.submitted_at end,
    case when n >= 4 then o.completed_at end,
    o.client_confirmed_at];
  for i in 1..6 loop
    s := case when i = 1 then case when paid then 'done' when n = 0 then 'now' else 'todo' end
              when i <= n then 'done' when i = n + 1 then 'now' else 'todo' end;
    out := out || jsonb_build_object('key', st[i], 'label', lb[i], 'state', s, 'at', at[i]);
  end loop;
  return out;
end $$;

-- ═══ 4. settings RPC ══════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.job_protection_save(p_days int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_days is null or p_days not between 1 and 30 then raise exception 'The protection period must be 1 to 30 days'; end if;
  select to_jsonb(s) into before from public.job_settings s where id = 1;
  update public.job_settings set protection_days = p_days, updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('job_settings', 'job_settings', '1', before, (select to_jsonb(s) from public.job_settings s where id = 1));
  return public.job_settings_get();
end $$;

-- ═══ 5. re-created functions (see the header for what changes in each) ═══════════════════════════════════════════

create or replace function public.job_settings_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return (select jsonb_build_object('assignment_mode', s.assignment_mode, 'max_active_jobs', s.max_active_jobs, 'updated_at', s.updated_at, 'protection_days', s.protection_days,
                                    'can_edit', public.has_perm('settings'))
            from public.job_settings s where s.id = 1);
end $$;

create or replace function public.record_payout(p_order uuid, p_paths text[], p_amount numeric default null, p_method text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; files text[]; p text; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000); m text := left(nullif(trim(coalesce(p_method, '')), ''), 80);
begin
  if not public.can_pay_out() then raise exception 'You need the Payouts permission to record a payment'; end if;
  if p_amount is not null and p_amount < 0 then raise exception 'The amount can''t be negative'; end if;
  perform public.order_tick(p_order);   -- 29: a protection period that has ended confirms the order first
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if not found or not c.checked or o.status <> 'completed' then raise exception 'Tick "Checked" first. Payment comes after the work is checked'; end if;
  if c.payout_sent then raise exception 'Payment was already recorded for this order'; end if;
  -- 29 (decision D9): the buyer confirmed, or the protection period ended with no open dispute
  if public.order_payout_problem(o) is not null then raise exception '%', public.order_payout_problem(o); end if;
  files := public.proof_files(o, p_paths, 'payout');
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (o.id, 'payout', p, n, auth.uid(), nm);
  end loop;
  update public.order_closeout set payout_sent = true, payout_by = auth.uid(), payout_by_name = nm, payout_at = now(),
    payout_amount = round(p_amount, 2), payout_method = m, payout_note = n, updated_at = now() where order_id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, nm, 'payout', 'Payment sent to ' || coalesce(c.payee_name, 'the booster')
            || coalesce(' · $' || round(p_amount, 2)::text, '') || coalesce(' · ' || m, '') || coalesce(' · ' || n, ''));
  perform public.audit('money.payout_sent', 'orders', o.code, jsonb_build_object('payout_sent', false),
    jsonb_build_object('payout_sent', true, 'payee', c.payee_user, 'amount', round(p_amount, 2), 'method', m), n);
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
  starter := o.assigned_to = uid or lead
             or (o.assigned_to is null and public.job_mode() = 'first_come'
                 and coalesce(public.job_apply_problem(o, uid), 'You already applied for this job') = 'You already applied for this job');
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and starter then a := array_append(a, 'start_job'); end if;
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
     and not (o.assigned_to is not null and public.order_awaits_payment(o)) then a := array_append(a, 'reopen'); end if;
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
  return a;
end $$;

create or replace function public.order_views(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare orders_p boolean := public.has_perm('orders'); payer boolean := public.can_pay_out();
begin
  if cardinality(coalesce(p_ids, '{}')) > 5000 then raise exception 'Too many orders at once'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'stage', o.stage, 'actions', to_jsonb(public.order_staff_actions(o)),
             'applicants', case when orders_p then (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied') end,
             'release_requested', exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'
                                          and (orders_p or r.booster_id = auth.uid())),
             -- 29: the automatic confirmation date, and why the booster can't be paid yet (Payouts permission)
             'confirm_due', public.order_confirm_due(o),
             'payout_wait', case when payer and o.status = 'completed' and not coalesce((select c.payout_sent from public.order_closeout c where c.order_id = o.id), false)
                                 then public.order_payout_problem(o) end))
                     from public.orders o where o.id = any(p_ids) and public.order_staff_visible(o)), '[]'::jsonb);
end $$;

create or replace function public.order_view_code(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; v jsonb;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) limit 1;
  if not found then return null; end if;
  v := public.track_order(p_code);
  if v is null then return null; end if;
  return v || jsonb_build_object('stage', case when public.order_client_ok(o) then o.stage end,
                                 'actions', to_jsonb(public.order_buyer_actions(o)),
                                 -- 29: the steps of the order and the automatic confirmation date (client only)
                                 'timeline', case when public.order_client_ok(o) then public.order_timeline(o) end,
                                 'confirm_due', case when public.order_client_ok(o) then public.order_confirm_due(o) end);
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
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🆕 New order ' || new.code || ' · Pending', 16096779, true));
    if new.requested_team is not null and new.requested_team <> new.team_id then
      perform public.discord_post(new.requested_team, public.order_embed(new, t, '🆕 A client requested your team · ' || new.code, 16096779, true));
    end if;
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'status', initcap(replace(old.status,'_',' ')) || ' → ' || initcap(replace(new.status,'_',' ')));
    perform public.discord_post(new.team_id, public.order_embed(new, t,
      case new.status
        when 'in_progress' then '🛠️ ' || new.code || ' · In progress' || coalesce(' · ' || new.assigned_name, '')
        when 'completed'   then '✅ ' || new.code || ' · Work completed' || coalesce(' · by ' || new.assigned_name, '') || case when new.payment_status = 'unpaid' then ' · awaiting payment' else '' end
        when 'cancelled'   then '🚫 ' || new.code || ' · Cancelled by ' || an
        else '↩️ ' || new.code || ' · Back to Pending' end,
      case new.status when 'in_progress' then 3900150 when 'completed' then 2278750 when 'cancelled' then 7041664 else 16096779 end, false));
  end if;
  if new.payment_status is distinct from old.payment_status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'payment', initcap(old.payment_status) || ' → ' || initcap(new.payment_status));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '💰 ' || new.code || ' · Payment: ' || initcap(new.payment_status), 11032055, false));
  end if;
  if new.assigned_name is distinct from old.assigned_name then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'assigned', 'Assigned to ' || coalesce(new.assigned_name, 'nobody'));
  end if;
  if new.archived is distinct from old.archived then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'archive', case when new.archived then 'Archived' else 'Restored from archive' end);
  end if;
  if new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id,
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then 'System' else 'Client' end, 'confirmed',
      case when coalesce(current_setting('app.auto_confirm', true), '') = '1'
           then 'Confirmed automatically: the protection period ended with no problem report' else 'Client confirmed the job is done' end);
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || new.code || case when coalesce(current_setting('app.auto_confirm', true), '') = '1' then ' · Confirmed automatically (no problem reported)' else ' · Client confirmed the job is done' end || case when new.payment_status <> 'paid' then ' · payment still due' else '' end, 2278750, false));
  end if;
  -- team routing: assigned / passed / taken / declined
  if new.fulfil_team is distinct from old.fulfil_team or new.requested_team is distinct from old.requested_team then
    if new.fulfil_team is not null then
      select name into tn from public.teams where id = new.fulfil_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team: ' || coalesce(tn, '?') || ' will do this order');
      perform public.discord_post(new.team_id, public.order_embed(new, t, '📨 ' || new.code || ' · Team ' || coalesce(tn, '?') || ' takes this order', 10181046, false));
      if new.fulfil_team <> new.team_id then
        perform public.discord_post(new.fulfil_team, public.order_embed(new, t, '📨 ' || new.code || ' · Assigned to your team', 10181046, true));
      end if;
    elsif old.fulfil_team is not null or old.requested_team is not null then
      select name into oldn from public.teams where id = coalesce(old.fulfil_team, old.requested_team);
      if new.requested_team is null then
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team ' || coalesce(oldn, '?') || ' passed on this order. The owner decides');
        perform public.discord_post(new.team_id, public.order_embed(new, t, '↩️ ' || new.code || ' · Team ' || coalesce(oldn, '?') || ' passed. Needs a team', 16096779, false));
      else
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team removed from this order');
      end if;
    end if;
  end if;
  return null;
end $$;

-- ═══ 6. grants ════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.order_confirm_due(public.orders), public.order_has_open_dispute(uuid), public.order_payout_problem(public.orders),
  public.order_timeline(public.orders), public.order_tick(uuid), public.job_protection_save(int) from public;
grant execute on function public.order_tick(uuid) to anon, authenticated;
grant execute on function public.job_protection_save(int) to authenticated;

select 'Payout gate ready: protection period ' || s.protection_days || ' days, '
       || (select count(*) from public.orders o where public.order_confirm_due(o) is not null)
       || ' checked orders waiting for the client (they confirm themselves '
       || s.protection_days || ' days from now unless the client confirms or reports a problem first)' as result
  from public.job_settings s where s.id = 1;

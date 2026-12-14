-- 26_order_stage.sql: one order stage and server-decided actions (Phase 2 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, T-09,
-- decision D4). Needs 01–25. Additive and safe to run twice. Nothing is dropped, renamed or deleted, and no existing
-- function, trigger or policy is replaced: every name below is new. NO business rule changes: who may do what, pay-first,
-- the closeout, payouts and the marketplace work exactly as before. The stage is a mirror of today's columns, and
-- `actions` lists what the caller can already do today.
--
--   orders.stage                 one word for where an order is (list below). Market orders (kind = 'market') keep NULL:
--                                they have their own states in market_deals and their own page.
--   order_stage_of(order)        computes the stage from today's columns (internal)
--   orders_zzzzzzz_stage         keeps orders.stage right on every insert/update (fires after every other order trigger)
--   order_closeout_stage /
--   disputes_stage               refresh the stage when the closeout (proof / Checked / payout) or a dispute changes
--   order_stage_sync(order)      the refresh itself (internal; also the back-fill below)
--   order_events.actor_id        who did it (auth.uid()), filled for every new event; old rows stay NULL
--   assert_stage(order, stages)  plain-English check for future order functions (not used by any existing function yet)
--   order_view(order id)         staff and boosters: the order row they can already read + stage + actions
--   order_views(order ids)       the same for the dashboard list: id, stage and actions only
--   order_view_code(code)        buyers (guest or signed in): exactly what track_order shows + stage + actions
--
-- STAGE PRECEDENCE (first match wins; market orders: NULL)
--    1 refunded           payment_status = 'refunded'
--    2 cancelled          status = 'cancelled'
--    3 disputed           an open dispute (disputes.status = 'open')
--    4 paid_out           status = 'completed' and order_closeout.payout_sent
--    5 completed          status = 'completed' and client_confirmed_at is set
--    6 awaiting_customer  status = 'completed' (Checked by an admin, or an older completed order) and not confirmed yet
--    7 changes_requested  status = 'in_progress' and closeout work_state = 'sent_back'
--    8 proof_review       status = 'in_progress' and closeout work_state = 'submitted' (or 'checked', only for a moment
--                         inside review_order_proof)
--    9 in_progress        status = 'in_progress'
--   10 awaiting_payment   status = 'pending' and the order must be paid first (order_awaits_payment: upfront and not paid)
--   11 assigned           status = 'pending' and assigned_to is set
--   12 open               status = 'pending' and nobody assigned
--   (applied: reserved for Phase 3, nothing produces it)
-- Why paid_out needs status = 'completed': an admin can reopen an order after the payout (admin_reopen); payout_sent stays
-- true but the work is running again, so the stage follows the work. Older "pay after" orders (payment_plan 'after') can be
-- started unpaid, so they are open/assigned while pending, never awaiting_payment.
--
-- HOW THE REFRESH STAYS QUIET: a refresh is an UPDATE of orders.stage only, run as the database itself (the caller's
-- sign-in is set aside for that one statement and put back right after, as discord_order_action already does). With no
-- signed-in user the guards (orders_guard, orders_perm_guard, orders_zzz_lockdown, orders_zzzzzz_admin_guard) let it through,
-- and the last trigger (orders_zzzzzzz_stage) then copies every other column back from the old row, so updated_at and
-- everything else stay exactly as they were. The event, Discord and money triggers only react to status, payment,
-- assignment, routing, archive, confirmation and total, so a stage-only update makes no order_events, no Discord post and no
-- audit row. Only order_stage_sync turns on the refresh mode (app.stage_sync); anyone else who tries to write
-- orders.stage gets an error.
do $$ begin
  if to_regprocedure('public.admin_reopen(uuid, text, text)') is null then raise exception 'Run 25_admin_order_rpcs.sql first'; end if;
  if to_regclass('public.order_closeout') is null or to_regclass('public.disputes') is null then raise exception 'Run 16_trust.sql and 20_closeout.sql first'; end if;
end $$;

-- ═══ 1. columns ═══════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists stage text;
alter table public.orders drop constraint if exists orders_stage_known;
alter table public.orders add constraint orders_stage_known check (stage is null or stage in (
  'awaiting_payment', 'open', 'applied', 'assigned', 'in_progress', 'proof_review', 'changes_requested', 'awaiting_customer',
  'completed', 'paid_out', 'disputed', 'cancelled', 'refunded'));
create index if not exists orders_stage on public.orders(stage);

alter table public.order_events add column if not exists actor_id uuid;

-- ═══ 2. the stage ═════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.order_stage_of(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
declare c public.order_closeout;
begin
  if o.kind = 'market' then return null; end if;
  if o.payment_status = 'refunded' then return 'refunded'; end if;
  if o.status = 'cancelled' then return 'cancelled'; end if;
  if exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'open') then return 'disputed'; end if;
  select * into c from public.order_closeout where order_id = o.id;
  if o.status = 'completed' then
    if coalesce(c.payout_sent, false) then return 'paid_out'; end if;
    if o.client_confirmed_at is not null then return 'completed'; end if;
    return 'awaiting_customer';
  end if;
  if o.status = 'in_progress' then
    if c.work_state = 'sent_back' then return 'changes_requested'; end if;
    if c.work_state in ('submitted', 'checked') then return 'proof_review'; end if;
    return 'in_progress';
  end if;
  if public.order_awaits_payment(o) then return 'awaiting_payment'; end if;
  if o.assigned_to is not null then return 'assigned'; end if;
  return 'open';
end $$;

-- staff wording, for error messages
create or replace function public.order_stage_label(s text) returns text language sql immutable set search_path = public as $$
  select case s when 'awaiting_payment' then 'waiting for payment' when 'open' then 'open (no booster yet)' when 'applied' then 'boosters applied'
    when 'assigned' then 'assigned, not started' when 'in_progress' then 'in progress' when 'proof_review' then 'proof waiting for a check'
    when 'changes_requested' then 'proof sent back' when 'awaiting_customer' then 'done, waiting for the client'
    when 'completed' then 'completed' when 'paid_out' then 'booster paid' when 'disputed' then 'disputed' when 'cancelled' then 'cancelled'
    when 'refunded' then 'refunded' else coalesce(s, 'a marketplace order') end $$;

-- the last BEFORE trigger on orders (7 z: after orders_zzzzzz_admin_guard)
create or replace function public.orders_stage_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and coalesce(current_setting('app.stage_sync', true), '') = '1' then
    new := old;                                  -- a refresh changes nothing but the stage
    new.stage := public.order_stage_of(old);
    return new;
  end if;
  if tg_op = 'UPDATE' and new.stage is distinct from old.stage then
    raise exception 'The order stage is set by the database. Use the order buttons instead';
  end if;
  new.stage := public.order_stage_of(new);
  return new;
end $$;
drop trigger if exists orders_zzzzzzz_stage on public.orders;
create trigger orders_zzzzzzz_stage before insert or update on public.orders for each row execute function public.orders_stage_trigger();

-- refresh the stage of one order (or of every order when p_order is null). Returns how many rows changed.
create or replace function public.order_stage_sync(p_order uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
        claims text := current_setting('request.jwt.claims', true);
        sub text := current_setting('request.jwt.claim.sub', true);
        rl text := current_setting('request.jwt.claim.role', true);
        flag text := current_setting('app.stage_sync', true);
begin
  -- as the database itself: the guards check people, and this is not a person's edit
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('app.stage_sync', '1', true);
  update public.orders o set stage = public.order_stage_of(o)
   where (p_order is null or o.id = p_order) and o.stage is distinct from public.order_stage_of(o);
  get diagnostics n = row_count;
  perform set_config('app.stage_sync', coalesce(flag, ''), true);
  perform set_config('request.jwt.claims', coalesce(claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(sub, ''), true);
  perform set_config('request.jwt.claim.role', coalesce(rl, ''), true);
  return n;
end $$;

-- closeout and disputes → the order's stage. A change made INSIDE an order update (orders_finish_guard resets the closeout
-- when a Checked order is reopened) is skipped here: that same order update recomputes the stage in its last trigger.
create or replace function public.order_stage_follow() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if pg_trigger_depth() > 1 then return null; end if;
  perform public.order_stage_sync(case when tg_op = 'DELETE' then old.order_id else new.order_id end);
  return null;
end $$;
drop trigger if exists order_closeout_stage on public.order_closeout;
create trigger order_closeout_stage after insert or update or delete on public.order_closeout for each row execute function public.order_stage_follow();
drop trigger if exists disputes_stage on public.disputes;
create trigger disputes_stage after insert or update or delete on public.disputes for each row execute function public.order_stage_follow();

-- ═══ 3. who did it ════════════════════════════════════════════════════════════════════════════════════════════════
-- every new order event gets the signed-in person's id (NULL for guests, the payment provider and the SQL Editor)
create or replace function public.order_events_actor() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.actor_id := auth.uid();
  return new;
end $$;
drop trigger if exists order_events_actor on public.order_events;
create trigger order_events_actor before insert on public.order_events for each row execute function public.order_events_actor();

-- ═══ 4. assert_stage: for order functions written from now on ═════════════════════════════════════════════════════
create or replace function public.assert_stage(p_order uuid, p_allowed text[]) returns text
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; s text;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  s := public.order_stage_of(o);
  if s is null then raise exception 'Marketplace orders have their own steps (Members → Marketplace)'; end if;
  if not (s = any(coalesce(p_allowed, '{}'))) then
    raise exception 'Order % is "%" right now, so this can''t be done. It has to be: %.', o.code, public.order_stage_label(s),
      coalesce((select string_agg(public.order_stage_label(x), ' or ') from unnest(p_allowed) x), 'nothing');
  end if;
  return s;
end $$;

-- ═══ 5. who sees which order, and what they can do ════════════════════════════════════════════════════════════════
-- the same rule as the select policies on orders today ("orders staff read" OR "orders perm read", AND the restrictive
-- "orders booster scope" and "orders market not for boosters"). Tested against the real policies in test_order_stage.sql.
create or replace function public.order_staff_visible(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  -- coalesce: the policy helpers can answer NULL (unknown), and a policy treats NULL as "no"
  select coalesce(auth.uid() is not null
     and (public.is_team_staff(o.team_id)
          or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team))
          or (o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team))
          or public.can_view_orders())
     and public.order_visible_to_booster_v2(o.id, o.team_id, o.fulfil_team, o.requested_team, o.status, o.assigned_to, o.archived,
                                            o.client_id, o.payment_plan, o.payment_status)
     and (o.kind <> 'market' or o.client_id = auth.uid() or not public.order_plain_booster(o.team_id, o.fulfil_team, o.requested_team)), false) $$;

-- Staff and booster actions. Each one is listed only when the button was shown before AND its function would accept the
-- call right now (same checks, same order). Names = the buttons:
--   start_job / release_job (18)  send_proof / check_proof / uncheck_proof / send_back_proof / record_payout / view_proof (20)
--   mark_paid / assign / cancel / reopen (25)  archive / unarchive (23)  take / pass / accept / decline (route_order, 03/10)
create or replace function public.order_staff_actions(o public.orders) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); a text[] := '{}'; c public.order_closeout;
        live boolean := o.status in ('pending', 'in_progress');
        lead boolean; job boolean; closer boolean; payer boolean; orders_p boolean; pay_p boolean; router boolean; checked boolean;
begin
  if uid is null then return a; end if;
  select * into c from public.order_closeout where order_id = o.id;
  checked := coalesce(c.checked, false);
  lead := public.order_is_lead(o.team_id, o.fulfil_team);
  closer := public.can_close_orders(); payer := public.can_pay_out();
  orders_p := public.has_perm('orders'); pay_p := public.has_perm('payments');
  router := public.is_team_admin(o.team_id) or public.has_perm('routing');
  -- job_check (22): signed in, not a market order, on the order's team, not archived
  job := o.kind <> 'market' and not o.archived
         and (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team)));

  -- job buttons (start_job, release_job; pay-first: orders_zzzz_pay_first)
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and (o.assigned_to is null or o.assigned_to = uid or lead) then
    a := array_append(a, 'start_job'); end if;
  if job and live and o.assigned_to = uid and not lead then a := array_append(a, 'release_job'); end if;

  -- proof, check and payout (submit_job_proof, review_order_proof, send_back_proof, record_payout)
  if (closer or job) and o.status = 'in_progress' and (o.assigned_to = uid or lead) and not checked then a := array_append(a, 'send_proof'); end if;
  if closer and o.status = 'in_progress' and c.work_state = 'submitted' and not checked then a := array_append(a, 'check_proof'); end if;
  if closer and checked and not c.payout_sent then a := array_append(a, 'uncheck_proof'); end if;
  if closer and c.work_state = 'submitted' then a := array_append(a, 'send_back_proof'); end if;
  if payer and checked and o.status = 'completed' and not c.payout_sent then a := array_append(a, 'record_payout'); end if;
  if c.order_id is not null and (closer or payer or lead or o.assigned_to = uid) then a := array_append(a, 'view_proof'); end if;

  -- admin buttons (admin_mark_paid, admin_assign, admin_cancel, admin_reopen, admin_archive, admin_unarchive)
  if pay_p and o.kind <> 'market' and o.status <> 'cancelled' and o.payment_status = 'unpaid' then a := array_append(a, 'mark_paid'); end if;
  if orders_p and o.kind <> 'market' and not o.archived and live then a := array_append(a, 'assign'); end if;
  if orders_p and o.kind <> 'market' and live then a := array_append(a, 'cancel'); end if;
  -- reopen without a target: back to in progress when someone is assigned (then pay-first applies), else pending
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

-- Buyer actions on the track page (only for whoever may act as the client: the code holder of a guest order, or the
-- signed-in client). pay (payment_start), confirm (confirm_order), review (submit_review), open_dispute, chat
-- (post_order_message). Market orders confirm with market_confirm on their own panel, so "confirm" is not listed for them.
create or replace function public.order_buyer_actions(o public.orders) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare a text[] := '{}'; s public.trust_settings; p public.payment_settings;
begin
  if not public.order_client_ok(o) then return a; end if;
  select * into s from public.trust_settings where id = 1;
  select * into p from public.payment_settings where id = 1;
  if public.order_payable(o) and p.site_url is not null and (coalesce(p.paypal_on, false) or coalesce(p.crypto_on, false)) then a := array_append(a, 'pay'); end if;
  if o.kind <> 'market' and o.status = 'completed' and o.client_confirmed_at is null then a := array_append(a, 'confirm'); end if;
  if o.status = 'completed' and o.completed_at >= now() - make_interval(days => s.review_days)
     and not exists (select 1 from public.reviews r where r.order_id = o.id and r.source = 'order') then a := array_append(a, 'review'); end if;
  if o.status <> 'cancelled' and not exists (select 1 from public.disputes d where d.order_id = o.id and d.status = 'open')
     and (o.status <> 'completed' or o.completed_at >= now() - make_interval(days => s.dispute_days)) then a := array_append(a, 'open_dispute'); end if;
  a := array_append(a, 'chat');
  return a;
end $$;

-- staff / booster: one order (null when the caller can't read it today)
create or replace function public.order_view(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found or not public.order_staff_visible(o) then return null; end if;
  return to_jsonb(o) || jsonb_build_object('stage', o.stage, 'actions', to_jsonb(public.order_staff_actions(o)));
end $$;

-- staff / booster: the dashboard list (id, stage, actions for every order in p_ids the caller can read today)
create or replace function public.order_views(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if cardinality(coalesce(p_ids, '{}')) > 5000 then raise exception 'Too many orders at once'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'stage', o.stage, 'actions', to_jsonb(public.order_staff_actions(o))))
                     from public.orders o where o.id = any(p_ids) and public.order_staff_visible(o)), '[]'::jsonb);
end $$;

-- buyers: what track_order shows today, plus the stage and the buttons. The stage is shown only to whoever may act as the
-- client (it tells proof and dispute steps that track_order keeps to them).
create or replace function public.order_view_code(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; v jsonb;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) limit 1;
  if not found then return null; end if;
  v := public.track_order(p_code);
  if v is null then return null; end if;
  return v || jsonb_build_object('stage', case when public.order_client_ok(o) then o.stage end,
                                 'actions', to_jsonb(public.order_buyer_actions(o)));
end $$;

-- ═══ 6. grants ════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.order_stage_of(public.orders), public.order_stage_label(text), public.orders_stage_trigger(),
  public.order_stage_sync(uuid), public.order_stage_follow(), public.order_events_actor(), public.assert_stage(uuid, text[]),
  public.order_staff_visible(public.orders), public.order_staff_actions(public.orders), public.order_buyer_actions(public.orders),
  public.order_view(uuid), public.order_views(uuid[]), public.order_view_code(text) from public, anon, authenticated;
grant execute on function public.order_view(uuid), public.order_views(uuid[]) to authenticated;
grant execute on function public.order_view_code(text) to anon, authenticated;

-- ═══ 7. back-fill (quiet: see "HOW THE REFRESH STAYS QUIET" at the top; changes 0 rows when run again) ═════════════
select public.order_stage_sync(null) as orders_given_a_stage;

-- every non-market order has a stage from now on
alter table public.orders drop constraint if exists orders_stage_set;
alter table public.orders add constraint orders_stage_set check (kind = 'market' or stage is not null);

select 'Order stage ready: ' || (select count(*) from public.orders where stage is not null) || ' orders have a stage' as result;

-- 27_job_board.sql: job board and applications (Phase 3 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, T-05 + T-10, decision D8,
-- SEC-5). Needs 01–26. Additive and safe to run twice. No table, column, policy or trigger is dropped, and no data is
-- deleted. Six existing functions are re-created with the same signature (create or replace), each listed below with
-- what changes.
--
-- THE FLOW (owner decision D8, 2026-12-15)
--   1. A paid order with nobody on it is OPEN. Approved boosters who play its game see it on the job board (job_board()),
--      without the customer's name, e-mail, Discord, notes or order code.
--   2. A booster APPLIES (apply_for_job). The order's stage becomes "applied".
--   3. An admin with the Orders permission ACCEPTS one applicant (accept_application): the booster is assigned (the same
--      assignment code admin_assign uses), the other applicants are declined. Or the admin declines one.
--      Setting assignment_mode = 'first_come': apply_for_job accepts at once (today's "Start" speed, kept as an option).
--   4. The booster presses Start (start_job, unchanged for them: assigned -> in progress, pay-first still applies).
--   5. Giving a job back (release_job): before it starts, at once (back to open). After it starts, it becomes a RELEASE
--      REQUEST that an admin approves (back to open) or rejects.
--
-- NEW
--   job_settings (one row)        assignment_mode ('apply' default | 'first_come'), max_active_jobs (default 3)
--   booster_profiles.max_active_jobs   per-booster override (NULL = the default)
--   order_applications            who applied for which order; one ACTIVE application per booster per order
--   order_release_requests        a booster asks to give back a started job; one pending request per order
--   job_board(), my_job_applications(), my_jobs(), apply_for_job, withdraw_application, accept_application,
--   decline_application, request_release, approve_release, reject_release, order_applicants, job_settings_get/save,
--   set_booster_max_jobs, job_boosters_admin
--   trigger orders_jobs_follow    when an order is assigned another way, cancelled, archived, refunded or unpaid, its
--                                 open applications expire; a pending release request is closed when it no longer fits
--   policy "orders boosters see own jobs only" (RESTRICTIVE, SEC-5): a plain booster no longer reads orders nobody is
--                                 assigned to. Open jobs come only from job_board(). Order events, order messages and
--                                 the closeout follow the orders policy, so they are closed too.
--
-- RE-CREATED (same signature; what changes)
--   order_stage_of       produces "applied" (open + at least one active application). Nothing else changes.
--   order_staff_visible  also applies the new SEC-5 rule (it mirrors the orders read policies for order_view).
--   order_staff_actions  new action names (apply, withdraw_application, accept_application, decline_application,
--                        request_release, approve_release, reject_release); release_job is listed only before the job
--                        starts; start_job for a plain booster on an unassigned order only in first_come mode.
--   order_views          also returns the number of active applicants (Orders permission) and a pending release request.
--   admin_assign         the same checks, messages and event, now through the shared order_assign_to() (also used by
--                        accept_application), so the assignment rules live in one place.
--   start_job            unchanged for leaders, admins and assigned boosters. A plain booster can no longer start an
--                        order nobody is assigned to in 'apply' mode (apply instead); in 'first_come' mode they still can,
--                        if they could apply for it (game, workload).
--   release_job          before the start: as before (back to open) plus an order event. After the start: creates a
--                        release request instead of putting the order back.
--
-- WHY A SEPARATE TABLE FOR RELEASE REQUESTS: an application is about getting a job, a release request about giving one
-- back. They have different states (applied/accepted/declined/withdrawn/expired vs pending/approved/rejected/cancelled),
-- different people decide them, and mixing them would break "one active application per booster per order".
do $$ begin
  if to_regprocedure('public.order_view(uuid)') is null then raise exception 'Run 26_order_stage.sql first'; end if;
end $$;

-- ═══ 1. settings ══════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.job_settings (
  id              int primary key default 1 check (id = 1),
  assignment_mode text not null default 'apply' check (assignment_mode in ('apply', 'first_come')),
  max_active_jobs int not null default 3 check (max_active_jobs between 1 and 50),
  updated_at      timestamptz not null default now(),
  updated_by      uuid
);
insert into public.job_settings(id) values (1) on conflict (id) do nothing;
alter table public.job_settings enable row level security;   -- no policy: read and written through the functions below
revoke all on public.job_settings from anon, authenticated;

alter table public.booster_profiles add column if not exists max_active_jobs int;
alter table public.booster_profiles drop constraint if exists booster_profiles_max_jobs;
alter table public.booster_profiles add constraint booster_profiles_max_jobs check (max_active_jobs is null or max_active_jobs between 0 and 50);

create or replace function public.job_mode() returns text language sql stable security definer set search_path = public as $$
  select coalesce((select assignment_mode from public.job_settings where id = 1), 'apply') $$;

-- ═══ 2. tables ════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.order_applications (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references public.orders(id) on delete restrict,
  booster_id    uuid not null references auth.users(id) on delete cascade,
  note          text check (note is null or char_length(note) <= 500),
  status        text not null default 'applied' check (status in ('applied', 'accepted', 'declined', 'withdrawn', 'expired')),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  decided_by    uuid,
  decision_note text check (decision_note is null or char_length(decision_note) <= 500)
);
-- one ACTIVE application per booster per order (they can apply again after withdrawing or after the order reopens)
create unique index if not exists order_applications_one_active on public.order_applications(order_id, booster_id) where status = 'applied';
create index if not exists order_applications_order on public.order_applications(order_id, status);
create index if not exists order_applications_booster on public.order_applications(booster_id, status, created_at desc);

create table if not exists public.order_release_requests (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references public.orders(id) on delete restrict,
  booster_id    uuid not null references auth.users(id) on delete cascade,
  reason        text check (reason is null or char_length(reason) <= 500),
  status        text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  decided_by    uuid,
  decision_note text check (decision_note is null or char_length(decision_note) <= 500)
);
create unique index if not exists order_release_requests_one_pending on public.order_release_requests(order_id) where status = 'pending';
create index if not exists order_release_requests_booster on public.order_release_requests(booster_id, created_at desc);

-- a booster reads their own rows; staff with the Orders permission read all. Nobody writes directly (functions only).
alter table public.order_applications enable row level security;
alter table public.order_release_requests enable row level security;
drop policy if exists "applications own read" on public.order_applications;
create policy "applications own read" on public.order_applications for select to authenticated using (booster_id = auth.uid());
drop policy if exists "applications staff read" on public.order_applications;
create policy "applications staff read" on public.order_applications for select to authenticated using (public.has_perm('orders'));
drop policy if exists "release requests own read" on public.order_release_requests;
create policy "release requests own read" on public.order_release_requests for select to authenticated using (booster_id = auth.uid());
drop policy if exists "release requests staff read" on public.order_release_requests;
create policy "release requests staff read" on public.order_release_requests for select to authenticated using (public.has_perm('orders'));
revoke all on public.order_applications, public.order_release_requests from anon, authenticated;
grant select on public.order_applications, public.order_release_requests to authenticated;

-- ═══ 3. who may take which job ════════════════════════════════════════════════════════════════════════════════════
-- the booster's games (free text on their profile) against the order's game slug and name, compared as slugs
-- ("World of Warcraft" = "world-of-warcraft"). An order without a game matches nobody: an admin assigns it by hand.
create or replace function public.job_game_ok(p_games text[], o public.orders) returns boolean
language sql immutable set search_path = public as $$
  select exists (select 1 from unnest(coalesce(p_games, '{}')) g
                  where public.slugify(g) <> '' and public.slugify(g) in (public.slugify(o.game), public.slugify(o.game_name))) $$;

-- open = on the job board: a paid boosting order, waiting, nobody on it, not archived
create or replace function public.job_is_open(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select o.kind = 'boost' and o.status = 'pending' and o.assigned_to is null and not o.archived
     and o.payment_status = 'paid' and not public.order_awaits_payment(o) $$;

-- jobs that keep a booster busy: assigned, in progress, proof waiting, proof sent back (boosting orders only)
create or replace function public.job_active_count(p_user uuid) returns integer
language sql stable security definer set search_path = public as $$
  select count(*)::int from public.orders o
   where o.assigned_to = p_user and o.kind = 'boost' and o.stage in ('assigned', 'in_progress', 'proof_review', 'changes_requested') $$;

create or replace function public.job_max_for(p_user uuid) returns integer
language sql stable security definer set search_path = public as $$
  select coalesce((select max_active_jobs from public.booster_profiles where user_id = p_user),
                  (select max_active_jobs from public.job_settings where id = 1), 3) $$;

create or replace function public.job_member(o public.orders, p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_user is not null and not public.is_suspended(p_user)
     and exists (select 1 from public.team_members m where m.user_id = p_user and m.team_id in (o.team_id, o.fulfil_team)) $$;

-- Why p_user may NOT apply for order o right now (NULL = they may). One place for apply_for_job, the board and the
-- buttons, so a button is shown only when the function would accept the call.
create or replace function public.job_apply_problem(o public.orders, p_user uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare g text[]; n int; mx int;
begin
  if p_user is null then return 'Sign in first'; end if;
  if public.is_suspended(p_user) then return 'This account is suspended'; end if;
  if o.kind = 'market' then return 'Marketplace orders are delivered by their seller'; end if;
  if not public.job_member(o, p_user) then return 'Only approved boosters of the team can take this job'; end if;
  if not public.job_is_open(o) then return 'This job is no longer open'; end if;
  select games into g from public.booster_profiles where user_id = p_user;
  if cardinality(coalesce(g, '{}')) = 0 then return 'Add the games you play to your profile (My public profile) first'; end if;
  if not public.job_game_ok(g, o) then
    return 'This job is for ' || coalesce(nullif(o.game_name, ''), nullif(o.game, ''), 'a custom request') || '. Add that game to your profile if you play it';
  end if;
  if exists (select 1 from public.order_applications a where a.order_id = o.id and a.booster_id = p_user and a.status = 'applied') then
    return 'You already applied for this job'; end if;
  n := public.job_active_count(p_user); mx := public.job_max_for(p_user);
  if n >= mx then return format('You have %s active jobs and the most is %s. Finish one first', n, mx); end if;
  return null;
end $$;

-- what a booster may know about a job before getting it: no customer, no contacts, no notes, no order code
create or replace function public.job_ref(p_id uuid) returns text language sql immutable set search_path = public as $$
  select 'J-' || upper(left(replace(p_id::text, '-', ''), 6)) $$;

-- the booster's share with today's split rule (calc_shares: total minus the house percent). The house percent is 0 until
-- the owner decides the commission (D6), so today this equals the order total.
create or replace function public.job_earnings(o public.orders) returns numeric
language sql stable security definer set search_path = public as $$
  select round(o.total * (1 - coalesce(o.house_percent, (select t.house_percent from public.teams t where t.id = coalesce(o.fulfil_team, o.team_id)), 0) / 100), 2) $$;

create or replace function public.job_lines(o public.orders) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'title', left(x->>'title', 200), 'category', left(x->>'category', 120),
           'qty', case when (x->>'qty') ~ '^\d{1,4}$' then (x->>'qty')::int else 1 end,
           'opts', left(x->>'opts', 500), 'run', case when x ? 'run' then true end,
           'eta', (select left(i.data->>'eta', 60) from public.items i
                    where (x->>'id') ~* '^[0-9a-f-]{36}$' and i.id = (x->>'id')::uuid and i.kind = 'service')))), '[]'::jsonb)
    from jsonb_array_elements(case when jsonb_typeof(o.items) = 'array' then o.items else '[]'::jsonb end) x $$;

create or replace function public.job_public(o public.orders) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', o.id, 'ref', public.job_ref(o.id), 'game', o.game, 'game_name', o.game_name, 'category', o.category,
    'created_at', o.created_at, 'lines', public.job_lines(o), 'runs', o.runs, 'seats', o.seats, 'stage', o.stage,
    'eta', (select l->>'eta' from jsonb_array_elements(public.job_lines(o)) l where l ? 'eta' limit 1),
    'earnings', public.job_earnings(o), 'currency', 'USD') $$;

-- ═══ 4. the board ═════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.job_booster_check() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if not exists (select 1 from public.team_members where user_id = auth.uid()) then
    raise exception 'Only approved boosters see the job board. Apply to become a booster from your account page'; end if;
end $$;

-- the caller's board: open jobs for the games on their profile, plus what the page needs for its empty states
create or replace function public.job_board() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); g text[]; n int; mx int;
begin
  perform public.job_booster_check();
  select games into g from public.booster_profiles where user_id = uid;
  n := public.job_active_count(uid); mx := public.job_max_for(uid);
  return jsonb_build_object('mode', public.job_mode(), 'games', to_jsonb(coalesce(g, '{}')), 'active', n, 'max', mx,
    'jobs', coalesce((select jsonb_agg(public.job_public(o) || jsonb_build_object(
        'applicants', (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied'),
        'application_id', (select a.id from public.order_applications a where a.order_id = o.id and a.booster_id = uid and a.status = 'applied'),
        'problem', public.job_apply_problem(o, uid)) order by o.created_at)
      from public.orders o
     where o.status = 'pending' and o.assigned_to is null and public.job_is_open(o) and public.job_member(o, uid)
       and public.job_game_ok(g, o)), '[]'::jsonb));
end $$;

-- the caller's applications (last 100), with the same safe job details
create or replace function public.my_job_applications() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
    select public.job_public(o) || jsonb_build_object('application_id', a.id, 'status', a.status, 'note', a.note,
             'applied_at', a.created_at, 'decided_at', a.decided_at, 'decision_note', a.decision_note,
             'assigned_to_me', o.assigned_to = uid, 'created_at', a.created_at) as x
      from public.order_applications a join public.orders o on o.id = a.order_id
     where a.booster_id = uid order by a.created_at desc limit 100) s), '[]'::jsonb);
end $$;

-- the caller's own jobs (assigned to them), with the stage, the buttons and a pending release request
create or replace function public.my_jobs() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  return coalesce((select jsonb_agg(to_jsonb(o) || jsonb_build_object('ref', public.job_ref(o.id), 'stage', o.stage,
             'actions', to_jsonb(public.order_staff_actions(o)), 'earnings', public.job_earnings(o),
             'release_request', (select jsonb_build_object('id', r.id, 'reason', r.reason, 'created_at', r.created_at)
                                   from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'))
           order by o.created_at desc)
    from public.orders o
   where o.assigned_to = uid and o.kind = 'boost' and not o.archived
     and (o.status in ('pending', 'in_progress') or (o.status = 'completed' and coalesce(o.completed_at, o.updated_at) > now() - interval '30 days'))), '[]'::jsonb);
end $$;

-- ═══ 5. assignment (one place) ════════════════════════════════════════════════════════════════════════════════════
-- Put order o (already locked by the caller) on p_user. The checks, messages and event admin_assign has used since 25.
-- Internal: callers check the permission first (admin_assign, accept_application, apply_for_job in first_come mode).
create or replace function public.order_assign_to(o public.orders, p_user uuid, p_reason text) returns text
language plpgsql security definer set search_path = public as $$
declare nm text; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if public.is_suspended(p_user) then raise exception 'That account is suspended'; end if;
  select m.display_name into nm from public.team_members m
   where m.user_id = p_user and m.team_id in (o.team_id, coalesce(o.fulfil_team, o.team_id)) order by (m.team_id = o.fulfil_team) desc limit 1;
  if not found then raise exception 'That person is not a member of the team doing this order'; end if;
  perform set_config('app.job', '1', true);   -- a booster taking a job in first_come mode passes the booster lockdown (18)
  update public.orders set assigned_to = p_user, assigned_name = coalesce(nm, 'Booster') where id = o.id;
  perform set_config('app.job', '', true);
  perform public.admin_order_event(o, 'assign', 'Assigned to ' || coalesce(nm, 'a booster') || coalesce(' · ' || r, ''));
  return coalesce(nm, 'Booster');
end $$;

-- 25's admin_assign, with the "assign to a person" part moved into order_assign_to (same behaviour)
create or replace function public.admin_assign(p_order uuid, p_user uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to assign orders'; end if;
  o := public.admin_order_lock(p_order);
  if o.archived then raise exception 'This order is archived'; end if;
  if o.status not in ('pending', 'in_progress') then raise exception 'Only pending or running orders can be assigned'; end if;
  if p_user is null then
    update public.orders set assigned_to = null, assigned_name = null, status = 'pending' where id = o.id;   -- back on the open list
    perform public.admin_order_event(o, 'assign', 'Unassigned' || case when o.status = 'in_progress' then ' (back to pending)' else '' end || coalesce(' · ' || r, ''));
    return;
  end if;
  perform public.order_assign_to(o, p_user, r);
end $$;

-- accept application a on order o (both locked by the caller): assign, accept it, decline the other active ones
create or replace function public.job_accept_core(o public.orders, a public.order_applications, p_detail text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if o.assigned_to is not null then raise exception 'This job already has a booster'; end if;
  if not public.job_is_open(o) then raise exception 'This job is no longer open'; end if;
  perform set_config('app.job_accept', '1', true);   -- orders_jobs_follow leaves the applications to us
  perform public.order_assign_to(o, a.booster_id, p_detail);
  perform set_config('app.job_accept', '', true);
  update public.order_applications set status = 'accepted', decided_at = now(), decided_by = auth.uid() where id = a.id;
  update public.order_applications set status = 'declined', decided_at = now(), decided_by = auth.uid(),
         decision_note = 'Another booster got this job'
   where order_id = o.id and status = 'applied' and id <> a.id;
end $$;

-- ═══ 6. applications ══════════════════════════════════════════════════════════════════════════════════════════════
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
  if public.job_mode() = 'first_come' then
    perform public.job_accept_core(o, a, 'first come, first served');
    return jsonb_build_object('application_id', a.id, 'status', 'accepted', 'assigned', true);
  end if;
  return jsonb_build_object('application_id', a.id, 'status', 'applied', 'assigned', false);
end $$;

create or replace function public.withdraw_application(p_application uuid) returns void
language plpgsql security definer set search_path = public as $$
declare a public.order_applications; o public.orders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into a from public.order_applications where id = p_application and booster_id = auth.uid();
  if not found then raise exception 'Application not found'; end if;
  select * into o from public.orders where id = a.order_id for update;
  select * into a from public.order_applications where id = p_application for update;
  if a.status <> 'applied' then raise exception 'This application is already %', a.status; end if;
  update public.order_applications set status = 'withdrawn', decided_at = now(), decided_by = auth.uid() where id = a.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.job_name(o), 'Booster'), 'application', 'Withdrew their application');
end $$;

-- Orders permission. Two admins pressing Accept at the same time: the order row lock lets one through; the second one
-- then finds the order assigned and gets "This job already has a booster".
create or replace function public.accept_application(p_application uuid) returns void
language plpgsql security definer set search_path = public as $$
declare a public.order_applications; o public.orders;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to accept boosters'; end if;
  select * into a from public.order_applications where id = p_application;
  if not found then raise exception 'Application not found'; end if;
  o := public.admin_order_lock(a.order_id);
  select * into a from public.order_applications where id = p_application for update;
  if a.status <> 'applied' then raise exception 'This application is already %', a.status; end if;
  perform public.job_accept_core(o, a, 'application accepted');
end $$;

create or replace function public.decline_application(p_application uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare a public.order_applications; o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500); nm text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to decline boosters'; end if;
  select * into a from public.order_applications where id = p_application;
  if not found then raise exception 'Application not found'; end if;
  o := public.admin_order_lock(a.order_id);
  select * into a from public.order_applications where id = p_application for update;
  if a.status <> 'applied' then raise exception 'This application is already %', a.status; end if;
  update public.order_applications set status = 'declined', decided_at = now(), decided_by = auth.uid(), decision_note = r where id = a.id;
  select coalesce((select display_name from public.booster_profiles where user_id = a.booster_id), public.chat_staff_name(a.booster_id)) into nm;
  perform public.admin_order_event(o, 'application', 'Declined ' || coalesce(nm, 'a booster') || coalesce(' · ' || r, ''));
end $$;

-- ═══ 7. giving a job back ═════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.job_release_request_core(o public.orders, p_reason text) returns uuid
language plpgsql security definer set search_path = public as $$
declare rid uuid; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if exists (select 1 from public.order_release_requests q where q.order_id = o.id and q.status = 'pending') then
    raise exception 'You already asked to give this job back. An admin will answer soon'; end if;
  insert into public.order_release_requests(order_id, booster_id, reason) values (o.id, auth.uid(), r) returning order_release_requests.id into rid;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.job_name(o), 'Booster'), 'release', 'Asked to give this job back' || coalesce(' · ' || r, ''));
  return rid;
end $$;

-- 18's release_job. Before the start: as before (back to open) plus an order event. After the start: a release request.
create or replace function public.release_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  if o.status not in ('pending', 'in_progress') then raise exception 'This order can no longer be released'; end if;
  if o.assigned_to is distinct from auth.uid() then raise exception 'You can only release your own jobs'; end if;
  if o.status = 'in_progress' then
    perform public.job_release_request_core(o, null);   -- work has started: an admin decides
    return;
  end if;
  perform set_config('app.job', '1', true);
  update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id;
  perform set_config('app.job', '', true);
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, coalesce(public.job_name(o), 'Booster'), 'release', 'Gave the job back before starting · back on the job board');
end $$;

create or replace function public.request_release(p_order uuid, p_reason text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  if o.assigned_to is distinct from auth.uid() then raise exception 'You can only release your own jobs'; end if;
  if o.status = 'pending' then raise exception 'This job has not started yet: use Release job'; end if;
  if o.status <> 'in_progress' then raise exception 'This order can no longer be released'; end if;
  return public.job_release_request_core(o, p_reason);
end $$;

create or replace function public.approve_release(p_request uuid, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare q public.order_release_requests; o public.orders; n text := left(nullif(trim(coalesce(p_note, '')), ''), 500); nm text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to approve a release'; end if;
  select * into q from public.order_release_requests where id = p_request;
  if not found then raise exception 'Release request not found'; end if;
  o := public.admin_order_lock(q.order_id);
  select * into q from public.order_release_requests where id = p_request for update;
  if q.status <> 'pending' then raise exception 'This request is already %', q.status; end if;
  if o.assigned_to is distinct from q.booster_id or o.status <> 'in_progress' or o.archived then
    raise exception 'This order changed since the request (it is %). Refresh and check it again', public.order_stage_label(o.stage); end if;
  nm := o.assigned_name;
  -- decided first, so orders_jobs_follow does not close it as "cancelled"
  update public.order_release_requests set status = 'approved', decided_at = now(), decided_by = auth.uid(), decision_note = n where id = q.id;
  update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id;
  -- a proof the old booster sent stays as evidence, but the next booster starts with a clean "work" step
  update public.order_closeout set work_state = 'none', review_note = left('Released by ' || coalesce(nm, 'the booster') || coalesce(' · ' || n, ''), 500), updated_at = now()
   where order_id = o.id and not checked and work_state in ('submitted', 'sent_back');
  perform public.admin_order_event(o, 'release', 'Release approved: ' || coalesce(nm, 'the booster') || ' is off this job · back on the job board' || coalesce(' · ' || n, ''));
end $$;

create or replace function public.reject_release(p_request uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare q public.order_release_requests; o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to answer a release request'; end if;
  select * into q from public.order_release_requests where id = p_request;
  if not found then raise exception 'Release request not found'; end if;
  o := public.admin_order_lock(q.order_id);
  select * into q from public.order_release_requests where id = p_request for update;
  if q.status <> 'pending' then raise exception 'This request is already %', q.status; end if;
  update public.order_release_requests set status = 'rejected', decided_at = now(), decided_by = auth.uid(), decision_note = r where id = q.id;
  perform public.admin_order_event(o, 'release', 'Release request rejected: the booster keeps the job' || coalesce(' · ' || r, ''));
end $$;

-- ═══ 8. start_job: apply first ════════════════════════════════════════════════════════════════════════════════════
-- 18's start_job plus one rule for plain boosters on an order nobody is assigned to (marked "27:").
create or replace function public.start_job(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; lead boolean; why text;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  perform public.job_check(o);
  lead := public.order_is_lead(o.team_id, o.fulfil_team);
  if o.status <> 'pending' then raise exception 'This order is not waiting to start'; end if;
  if o.assigned_to is not null and o.assigned_to <> auth.uid() and not lead then
    raise exception 'Another booster already has this order'; end if;
  -- 27: an open job goes to a booster through the job board (apply, then an admin accepts), or in first_come mode to the
  -- first booster who could apply for it (game on their profile, under their job limit)
  if o.assigned_to is null and not lead then
    if public.order_awaits_payment(o) then   -- the same words as 19's pay-first gate, which would say it next
      raise exception 'This order is not paid yet. Work can start only after the payment is confirmed (mark it paid first).'; end if;
    if public.job_mode() <> 'first_come' then raise exception 'Apply for this job on the Jobs page. An admin picks the booster'; end if;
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

-- ═══ 9. applications and release requests follow the order ════════════════════════════════════════════════════════
create or replace function public.orders_jobs_follow() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int := 0; why text;
begin
  if coalesce(current_setting('app.job_accept', true), '') <> '1' and not public.job_is_open(new) then
    why := case when new.payment_status = 'refunded' then 'The order was refunded'
                when new.status = 'cancelled' then 'The order was cancelled'
                when new.archived then 'The order was archived'
                when new.assigned_to is not null then 'Another booster got this job'
                when public.order_awaits_payment(new) or new.payment_status <> 'paid' then 'The order is waiting for payment again'
                else 'The job is no longer open' end;
    update public.order_applications set status = 'expired', decided_at = now(), decision_note = why
     where order_id = new.id and status = 'applied';
    get diagnostics n = row_count;
  end if;
  update public.order_release_requests set status = 'cancelled', decided_at = now(),
         decision_note = 'The order changed (' || public.order_stage_label(public.order_stage_of(new)) || ')'
   where order_id = new.id and status = 'pending'
     and (new.assigned_to is distinct from booster_id or new.status <> 'in_progress' or new.archived);
  if n > 0 then perform public.order_stage_sync(new.id); end if;   -- "applied" -> the order's real stage
  return null;
end $$;
drop trigger if exists orders_jobs_follow on public.orders;
create trigger orders_jobs_follow after update on public.orders for each row
  when (old.status is distinct from new.status or old.assigned_to is distinct from new.assigned_to or old.archived is distinct from new.archived
        or old.payment_status is distinct from new.payment_status or old.payment_plan is distinct from new.payment_plan)
  execute function public.orders_jobs_follow();

-- an application changes the order's stage (open <-> applied); same refresh as the closeout and disputes (26)
drop trigger if exists order_applications_stage on public.order_applications;
create trigger order_applications_stage after insert or update or delete on public.order_applications
  for each row execute function public.order_stage_follow();

-- ═══ 10. the stage: "applied" ═════════════════════════════════════════════════════════════════════════════════════
-- 26's order_stage_of plus "applied" (marked "27:"), between awaiting_payment and assigned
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
  -- 27: at least one booster applied and nobody was accepted yet
  if exists (select 1 from public.order_applications a where a.order_id = o.id and a.status = 'applied') then return 'applied'; end if;
  return 'open';
end $$;

-- ═══ 11. SEC-5: boosters read only their own jobs ═════════════════════════════════════════════════════════════════
-- A plain booster (team member, not a leader, no Orders/Payments permission) reads an order only when it is theirs:
-- assigned to them, their own purchase, or one they have a payout share in. RESTRICTIVE: it narrows "orders booster
-- scope" (19), which stays as it is; leaders, admins and permission holders are not affected.
create or replace function public.order_booster_own_job(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_assigned uuid, p_client uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not public.order_plain_booster(p_team, p_fulfil, p_req)
      or p_assigned = auth.uid()
      or p_client = auth.uid()
      or exists (select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id where s.order_id = p_id and b.user_id = auth.uid()) $$;
drop policy if exists "orders boosters see own jobs only" on public.orders;
create policy "orders boosters see own jobs only" on public.orders as restrictive for select to authenticated
  using (public.order_booster_own_job(id, team_id, fulfil_team, requested_team, assigned_to, client_id));

-- 26's order_staff_visible plus the same rule (marked "27:"), so order_view never shows more than the table does
create or replace function public.order_staff_visible(o public.orders) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(auth.uid() is not null
     and (public.is_team_staff(o.team_id)
          or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team))
          or (o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team))
          or public.can_view_orders())
     and public.order_visible_to_booster_v2(o.id, o.team_id, o.fulfil_team, o.requested_team, o.status, o.assigned_to, o.archived,
                                            o.client_id, o.payment_plan, o.payment_status)
     and public.order_booster_own_job(o.id, o.team_id, o.fulfil_team, o.requested_team, o.assigned_to, o.client_id)   -- 27
     and (o.kind <> 'market' or o.client_id = auth.uid() or not public.order_plain_booster(o.team_id, o.fulfil_team, o.requested_team)), false) $$;

-- ═══ 12. the buttons ══════════════════════════════════════════════════════════════════════════════════════════════
-- 26's order_staff_actions with the Phase 3 names (changes marked "27:"). Each name is listed only when its function would
-- accept the call right now:
--   apply (apply_for_job)  withdraw_application  accept_application / decline_application (per applicant, Orders perm)
--   release_job (before the start)  request_release (after the start)  approve_release / reject_release (Orders perm)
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
  if payer and checked and o.status = 'completed' and not c.payout_sent then a := array_append(a, 'record_payout'); end if;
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

-- 26's order_views plus, for the Orders permission, the number of active applicants and a pending release request
create or replace function public.order_views(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare orders_p boolean := public.has_perm('orders');
begin
  if cardinality(coalesce(p_ids, '{}')) > 5000 then raise exception 'Too many orders at once'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'stage', o.stage, 'actions', to_jsonb(public.order_staff_actions(o)),
             'applicants', case when orders_p then (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied') end,
             'release_requested', exists (select 1 from public.order_release_requests r where r.order_id = o.id and r.status = 'pending'
                                          and (orders_p or r.booster_id = auth.uid()))))
                     from public.orders o where o.id = any(p_ids) and public.order_staff_visible(o)), '[]'::jsonb);
end $$;

-- ═══ 13. admin: applicants and release requests of one order ══════════════════════════════════════════════════════
create or replace function public.job_booster_card(p_user uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('user_id', p_user,
    'name', coalesce((select nullif(display_name, '') from public.booster_profiles where user_id = p_user),
                     (select nullif(display_name, '') from public.team_members where user_id = p_user order by created_at limit 1),
                     public.chat_staff_name(p_user)),
    'games', coalesce((select to_jsonb(games) from public.booster_profiles where user_id = p_user), '[]'::jsonb),
    'rank', (select nullif(rank, '') from public.booster_profiles where user_id = p_user),
    'region', (select nullif(region, '') from public.booster_profiles where user_id = p_user),
    'slug', (select slug from public.booster_profiles where user_id = p_user and visible),
    'active_jobs', public.job_active_count(p_user), 'max_jobs', public.job_max_for(p_user),
    'max_override', (select max_active_jobs from public.booster_profiles where user_id = p_user),
    'completed_jobs', (select count(*) from public.orders o where o.assigned_to = p_user and o.kind = 'boost' and o.status = 'completed'),
    'suspended', public.is_suspended(p_user)) $$;

create or replace function public.order_applicants(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to see applicants'; end if;
  if not exists (select 1 from public.orders where id = p_order) then raise exception 'Order not found'; end if;
  return jsonb_build_object(
    'applications', coalesce((select jsonb_agg(public.job_booster_card(a.booster_id) || jsonb_build_object('id', a.id, 'status', a.status,
        'note', a.note, 'created_at', a.created_at, 'decided_at', a.decided_at, 'decision_note', a.decision_note)
        order by (a.status = 'applied') desc, a.created_at)
      from public.order_applications a where a.order_id = p_order), '[]'::jsonb),
    'release_requests', coalesce((select jsonb_agg(public.job_booster_card(r.booster_id) || jsonb_build_object('id', r.id, 'status', r.status,
        'reason', r.reason, 'created_at', r.created_at, 'decided_at', r.decided_at, 'decision_note', r.decision_note)
        order by (r.status = 'pending') desc, r.created_at desc)
      from public.order_release_requests r where r.order_id = p_order), '[]'::jsonb));
end $$;

-- ═══ 14. settings ═════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.job_settings_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return (select jsonb_build_object('assignment_mode', s.assignment_mode, 'max_active_jobs', s.max_active_jobs, 'updated_at', s.updated_at,
                                    'can_edit', public.has_perm('settings'))
            from public.job_settings s where s.id = 1);
end $$;

create or replace function public.job_settings_save(p_mode text, p_max int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_mode not in ('apply', 'first_come') then raise exception 'Choose "Boosters apply" or "First come, first served"'; end if;
  if p_max is null or p_max not between 1 and 50 then raise exception 'The job limit must be between 1 and 50'; end if;
  select to_jsonb(s) into before from public.job_settings s where id = 1;
  update public.job_settings set assignment_mode = p_mode, max_active_jobs = p_max, updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('job_settings', 'job_settings', '1', before, (select to_jsonb(s) from public.job_settings s where id = 1));
  return public.job_settings_get();
end $$;

-- a booster's own limit (NULL = the default). Settings or Teams permission. 0 = no new jobs for now.
create or replace function public.set_booster_max_jobs(p_user uuid, p_max int) returns void
language plpgsql security definer set search_path = public as $$
declare before int;
begin
  if not (public.has_perm('settings') or public.has_perm('teams')) then raise exception 'You need the Settings or Teams permission'; end if;
  if p_max is not null and p_max not between 0 and 50 then raise exception 'The job limit must be between 0 and 50 (empty = the default)'; end if;
  if not exists (select 1 from public.booster_profiles where user_id = p_user) then
    raise exception 'This booster has no profile yet. Ask them to fill in My public profile first'; end if;
  select max_active_jobs into before from public.booster_profiles where user_id = p_user;
  update public.booster_profiles set max_active_jobs = p_max where user_id = p_user;
  perform public.audit('booster_max_jobs', 'booster_profiles', p_user::text, jsonb_build_object('max', before), jsonb_build_object('max', p_max));
end $$;

-- every booster of the main team: games, workload, limit. For the settings screen (who sees no jobs and why).
create or replace function public.job_boosters_admin() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('settings') or public.has_perm('teams') or public.has_perm('orders')) then
    raise exception 'You need the Settings, Teams or Orders permission'; end if;
  return coalesce((select jsonb_agg(public.job_booster_card(m.user_id) || jsonb_build_object('role', m.role) order by m.display_name)
    from (select distinct on (tm.user_id) tm.user_id, tm.role, tm.display_name from public.team_members tm
           join public.teams t on t.id = tm.team_id where t.is_host and tm.role = 'booster' order by tm.user_id) m), '[]'::jsonb);
end $$;

-- ═══ 15. grants ═══════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.job_mode(), public.job_game_ok(text[], public.orders), public.job_is_open(public.orders), public.job_active_count(uuid),
  public.job_max_for(uuid), public.job_member(public.orders, uuid), public.job_apply_problem(public.orders, uuid), public.job_ref(uuid),
  public.job_earnings(public.orders), public.job_lines(public.orders), public.job_public(public.orders), public.job_booster_check(),
  public.order_assign_to(public.orders, uuid, text), public.job_accept_core(public.orders, public.order_applications, text),
  public.job_release_request_core(public.orders, text), public.orders_jobs_follow(), public.job_booster_card(uuid),
  public.job_board(), public.my_job_applications(), public.my_jobs(), public.apply_for_job(uuid, text), public.withdraw_application(uuid),
  public.accept_application(uuid), public.decline_application(uuid, text), public.request_release(uuid, text), public.approve_release(uuid, text),
  public.reject_release(uuid, text), public.order_applicants(uuid), public.job_settings_get(), public.job_settings_save(text, int),
  public.set_booster_max_jobs(uuid, int), public.job_boosters_admin(), public.order_booster_own_job(uuid, uuid, uuid, uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.job_board(), public.my_job_applications(), public.my_jobs(), public.apply_for_job(uuid, text),
  public.withdraw_application(uuid), public.accept_application(uuid), public.decline_application(uuid, text), public.request_release(uuid, text),
  public.approve_release(uuid, text), public.reject_release(uuid, text), public.order_applicants(uuid), public.job_settings_get(),
  public.job_settings_save(text, int), public.set_booster_max_jobs(uuid, int), public.job_boosters_admin() to authenticated;
-- the read policy calls it as the signed-in person
grant execute on function public.order_booster_own_job(uuid, uuid, uuid, uuid, uuid, uuid) to authenticated;

-- ═══ 16. refresh (quiet, like 26's back-fill; nothing to change on a database without applications) ═══════════════
select public.order_stage_sync(null) as orders_restaged;

select 'Job board ready: assignment mode "' || public.job_mode() || '", '
       || (select count(*) from public.order_applications where status = 'applied') || ' open applications' as result;

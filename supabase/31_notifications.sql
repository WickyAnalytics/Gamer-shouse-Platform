-- 31_notifications.sql: in-app notifications and the bell (Phase 6 of docs/HANDOFF/MVP_CORE_FLOW_PLAN.md, T-18, section 5.6).
-- Needs 26 (stage), 27 (job board) and 29. Additive and safe to run twice: ONE new table, new functions and new triggers.
-- No existing function, trigger or policy is replaced or dropped, and no order rule changes. Discord posts are untouched.
--
--   notifications                 one row per message for one person (RLS: you read only your own; nobody writes directly)
--   notify(user, kind, title, body, link, order)   internal: adds a row (skips suspended people and a missing person)
--   notify_admins(...)            internal: the owner and every admin who has the Orders permission
--   my_notifications(limit)       the caller's latest messages + the unread count
--   notifications_read(ids)       marks the given messages (or all of them when ids is empty) as read
--   orders_notify                 trigger: when an order's STAGE changes (26 keeps the stage right) it tells the right people
--   applications_notify           trigger: an application accepted or declined tells the booster
--
-- WHO GETS WHAT
--   new open job (stage becomes open)     boosters of the team who play that game (the same people the job board shows it to)
--   application accepted / declined       that booster
--   proof sent (proof_review)             owner and admins with the Orders permission
--   proof sent back (changes_requested)   the assigned booster
--   done, please confirm                  the buyer, only when they ordered with an account (a guest has the order link)
--   payout recorded (paid_out)            the assigned booster
--   problem reported (disputed)           owner and admins with the Orders permission
-- PRIVACY: a booster's message names the job by its job number (J-XXXXXX) and game only: never the customer, the contacts or
-- the order code. The buyer's message links to their own order. A notification failing never blocks an order action: the
-- triggers catch every error.
do $$ begin
  if to_regprocedure('public.job_member(public.orders, uuid)') is null then raise exception 'Run 27_job_board.sql first'; end if;
  if to_regprocedure('public.order_stage_sync(uuid)') is null then raise exception 'Run 26_order_stage.sql first'; end if;
  if to_regprocedure('public.order_tick(uuid)') is null then raise exception 'Run 29_confirm_and_payout_gate.sql first'; end if;
end $$;

-- ═══ 1. table ═══════════════════════════════════════════════════
create table if not exists public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  kind       text not null check (char_length(kind) between 1 and 40),
  title      text not null check (char_length(title) between 1 and 120),
  body       text check (body is null or char_length(body) <= 300),
  link       text check (link is null or (char_length(link) <= 200 and left(link, 1) = '/')),
  order_id   uuid references public.orders(id) on delete set null,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
create index if not exists notifications_user on public.notifications(user_id, created_at desc);
create index if not exists notifications_unread on public.notifications(user_id) where read_at is null;
alter table public.notifications enable row level security;
drop policy if exists "notifications own read" on public.notifications;
create policy "notifications own read" on public.notifications for select to authenticated using (user_id = auth.uid());
revoke all on public.notifications from anon, authenticated;
grant select on public.notifications to authenticated;   -- reading goes through RLS; writing only through the functions below

-- ═══ 2. internal helpers ═════════════════════════════════════════
create or replace function public.notify(p_user uuid, p_kind text, p_title text, p_body text, p_link text, p_order uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null or public.is_suspended(p_user) then return; end if;
  insert into public.notifications(user_id, kind, title, body, link, order_id) values (p_user, p_kind, left(p_title, 120), left(p_body, 300), p_link, p_order);
end $$;
revoke all on function public.notify(uuid, text, text, text, text, uuid) from public, anon, authenticated;

create or replace function public.notify_admins(p_kind text, p_title text, p_body text, p_link text, p_order uuid)
returns void language plpgsql security definer set search_path = public, auth as $$
declare r record;
begin
  for r in select pr.user_id from public.platform_roles pr join auth.users u on u.id = pr.user_id
            where u.email_confirmed_at is not null and (pr.role = 'owner' or (pr.role = 'admin' and 'orders' = any(pr.perms))) loop
    perform public.notify(r.user_id, p_kind, p_title, p_body, p_link, p_order);
  end loop;
end $$;
revoke all on function public.notify_admins(text, text, text, text, uuid) from public, anon, authenticated;

-- ═══ 3. the bell ═════════════════════════════════════════════════
create or replace function public.my_notifications(p_limit int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); lim int := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  if uid is null then return jsonb_build_object('unread', 0, 'items', '[]'::jsonb); end if;
  return jsonb_build_object(
    'unread', (select count(*) from public.notifications where user_id = uid and read_at is null),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'link', n.link,
                'created_at', n.created_at, 'read', n.read_at is not null) order by n.created_at desc)
              from (select * from public.notifications where user_id = uid order by created_at desc limit lim) n), '[]'::jsonb));
end $$;

create or replace function public.notifications_read(p_ids uuid[] default null) returns integer
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); n int;
begin
  if uid is null then raise exception 'Sign in first'; end if;
  update public.notifications set read_at = now()
   where user_id = uid and read_at is null and (p_ids is null or cardinality(p_ids) = 0 or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.my_notifications(int), public.notifications_read(uuid[]) from public, anon;
grant execute on function public.my_notifications(int), public.notifications_read(uuid[]) to authenticated;

-- ═══ 4. who hears about a stage change ═══════════════════════════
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
    elsif new.stage = 'paid_out' then
      perform public.notify(new.assigned_to, 'paid_out', 'Payout recorded', 'Job ' || jr || ' has been paid out.', '/jobs/', new.id);
    elsif new.stage = 'disputed' then
      perform public.notify_admins('dispute', 'A problem was reported', 'Order ' || new.code || ' has an open problem report.', '/dashboard/', new.id);
    end if;
  exception when others then
    null;   -- a notification must never block an order action
  end;
  return null;
end $$;
drop trigger if exists orders_notify on public.orders;
create trigger orders_notify after update on public.orders for each row
  when (old.stage is distinct from new.stage) execute function public.orders_notify();

create or replace function public.applications_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  begin
    select * into o from public.orders where id = new.order_id;
    if new.status = 'accepted' then
      perform public.notify(new.booster_id, 'job_accepted', 'You got the job', 'Job ' || public.job_ref(o.id) || ' is yours. Open My jobs to start.', '/jobs/', o.id);
    elsif new.status = 'declined' then
      perform public.notify(new.booster_id, 'job_declined', 'Application declined', 'Job ' || public.job_ref(o.id) || ' went another way.', '/jobs/', o.id);
    end if;
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists applications_notify on public.order_applications;
create trigger applications_notify after update of status on public.order_applications for each row
  when (old.status is distinct from new.status) execute function public.applications_notify();

select 'notifications ready' as result;

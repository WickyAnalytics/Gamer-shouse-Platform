-- 10 · Roles and permissions (v8, Phase 1)
-- Run once after 01–09. Safe to run again. Needs nothing else.
--
-- Platform roles: owner · admin (with a permission set) · support (chats, sees orders) · client (no row = client).
-- Team roles stay in team_members: owner/admin = team leader, booster. A solo booster is a team with type = 'solo'.
-- Every check is in the database: has_perm(), is_owner(), is_platform_admin(), is_team_admin(), RLS policies below.
-- is_platform_admin() now means "owner, or an admin with every permission" (the Full admin preset), so all v1–v7
-- functions keep working for them. Admins with fewer permissions get exactly their areas through the policies and
-- functions in part 4. The owner e-mail from platform_admins becomes the Owner.

-- ═══ 1. tables ════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.platform_roles (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  role       text not null check (role in ('owner', 'admin', 'support')),
  perms      text[] not null default '{}',
  preset     text,
  granted_by uuid references auth.users(id) on delete set null,
  granted_at timestamptz not null default now(),
  constraint platform_roles_perms_known check (perms <@ array['catalog','orders','routing','payments','payouts','chat','users','teams','discounts','content','settings','ai_agent','reports']::text[])
);
-- Invites for people who have no account yet: applied when they confirm that e-mail address.
create table if not exists public.role_invites (
  email      text primary key check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  role       text not null check (role in ('admin', 'support')),
  perms      text[] not null default '{}',
  preset     text,
  invited_by uuid references auth.users(id) on delete set null,
  invited_at timestamptz not null default now()
);
create table if not exists public.team_invites (
  team_id    uuid not null references public.teams(id) on delete cascade,
  email      text not null check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  role       text not null check (role in ('admin', 'booster')),
  display_name text,
  invited_by uuid references auth.users(id) on delete set null,
  invited_at timestamptz not null default now(),
  primary key (team_id, email)
);
-- Suspension lives in its own table: profiles can be edited by their owner, this cannot.
create table if not exists public.account_status (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  suspended_at timestamptz not null default now(),
  reason       text,
  suspended_by uuid references auth.users(id) on delete set null
);
create table if not exists public.audit_log (
  id          bigserial primary key,
  at          timestamptz not null default now(),
  actor       uuid,
  actor_email text,
  action      text not null,
  target_type text,
  target_id   text,
  before      jsonb,
  after       jsonb,
  note        text
);
create index if not exists audit_log_at on public.audit_log(at desc);
create index if not exists audit_log_target on public.audit_log(target_type, target_id);

alter table public.teams add column if not exists type text not null default 'team';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'teams_type_check') then
    alter table public.teams add constraint teams_type_check check (type in ('team', 'solo')); end if; end $$;

create table if not exists public.booster_applications (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id) on delete cascade,
  games         text[] not null default '{}',
  rank          text check (char_length(rank) <= 200),
  experience    text check (char_length(experience) <= 2000),
  discord       text check (char_length(discord) <= 80),
  mode          text not null check (mode in ('solo', 'join')),
  team_id       uuid references public.teams(id) on delete set null,
  note          text check (char_length(note) <= 1000),
  status        text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  decided_by    uuid references auth.users(id) on delete set null,
  decided_at    timestamptz,
  decision_note text check (char_length(decision_note) <= 1000),
  result_team   uuid references public.teams(id) on delete set null,
  created_at    timestamptz not null default now()
);
create unique index if not exists booster_app_one_pending on public.booster_applications(user_id) where status = 'pending';

-- ═══ 2. core checks ═══════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.perm_list() returns text[] language sql immutable as $$
  select array['catalog','orders','routing','payments','payouts','chat','users','teams','discounts','content','settings','ai_agent','reports']::text[] $$;

create or replace function public.preset_perms(p text) returns text[] language sql immutable as $$
  select case p when 'full' then public.perm_list()
                when 'orders' then array['orders','routing','chat','discounts']
                when 'finance' then array['payments','payouts','reports']
                when 'support' then array['chat','orders']
                else null end $$;

create or replace function public.jwt_claim(k text) returns text language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> k, nullif(current_setting('request.jwt.claim.' || k, true), '')) $$;

create or replace function public.mfa_required() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select value = 'on' from public.platform_secrets where key = 'mfa_required'), false) $$;

-- Two-factor rule: when switched on, owners, admins and team leaders need a session that passed TOTP (aal2).
-- The Discord bot runs with the service role (the person is identified by their linked Discord account).
create or replace function public.mfa_ok() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(not public.mfa_required() or public.jwt_claim('aal') = 'aal2' or public.jwt_claim('role') = 'service_role', false) $$;

create or replace function public.is_suspended(u uuid default auth.uid()) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.account_status where user_id = u) $$;

-- The caller's active platform role (null = client). Needs a confirmed e-mail and no suspension. 2FA not checked here.
create or replace function public.my_platform_role() returns text language sql stable security definer set search_path = public, auth as $$
  select r.role from public.platform_roles r join auth.users u on u.id = r.user_id
  where r.user_id = auth.uid() and u.email_confirmed_at is not null and not public.is_suspended(r.user_id) $$;

create or replace function public.is_owner() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.my_platform_role() = 'owner' and public.mfa_ok(), false) $$;

create or replace function public.has_perm(p text) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(case public.my_platform_role()
    when 'owner' then public.mfa_ok()
    when 'admin' then public.mfa_ok() and exists (select 1 from public.platform_roles where user_id = auth.uid() and p = any(perms))
    when 'support' then p in ('chat')
    else false end, false) $$;

-- Who may look at orders (read only): anyone with an order-related permission, and support agents.
create or replace function public.can_view_orders() returns boolean language sql stable security definer set search_path = public as $$
  select public.has_perm('orders') or public.has_perm('routing') or public.has_perm('payments') or public.has_perm('reports') or public.has_perm('chat') $$;

-- v1–v7 meaning kept: full power over everything = owner, or admin holding every permission.
create or replace function public.is_platform_admin() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.is_owner() or (public.my_platform_role() = 'admin' and public.mfa_ok()
    and (select perms from public.platform_roles where user_id = auth.uid()) @> public.perm_list()), false) $$;

create or replace function public.is_team_staff(t uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_platform_admin() or (not public.is_suspended()
    and exists (select 1 from public.team_members where team_id = t and user_id = auth.uid())) $$;

create or replace function public.is_team_admin(t uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_platform_admin() or (not public.is_suspended() and public.mfa_ok()
    and exists (select 1 from public.team_members where team_id = t and user_id = auth.uid() and role in ('owner', 'admin'))) $$;

create or replace function public.team_role(t uuid) returns text language sql stable security definer set search_path = public as $$
  select case when public.is_platform_admin() then 'owner'
              when public.is_suspended() then null
              else (select role from public.team_members where team_id = t and user_id = auth.uid()) end $$;

-- ═══ 3. audit log ═════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.audit(p_action text, p_type text, p_id text, p_before jsonb, p_after jsonb, p_note text default null) returns void
language plpgsql security definer set search_path = public, auth as $$
declare a uuid := auth.uid();
begin
  insert into public.audit_log(actor, actor_email, action, target_type, target_id, before, after, note)
  values (a, (select email from auth.users where id = a), p_action, p_type, p_id, p_before, p_after,
          coalesce(p_note, case when a is null then 'database / system' when public.jwt_claim('role') = 'service_role' then 'via Discord' end));
end $$;

-- Generic row trigger. TG_ARGV[0] = action prefix, TG_ARGV[1] = id column. Secrets are never copied in.
create or replace function public.audit_row() returns trigger language plpgsql security definer set search_path = public as $$
declare b jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end; n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
        idc text := coalesce(tg_argv[1], 'id');
begin
  if tg_table_name = 'platform_secrets' then
    b := case when b is not null then jsonb_build_object('key', b->>'key', 'value', '(hidden)') end;
    n := case when n is not null then jsonb_build_object('key', n->>'key', 'value', case when n->>'key' ~ '(secret|token)' then '(hidden)' else n->>'value' end) end;
  end if;
  if tg_table_name = 'booster_private' then
    b := case when b is not null then b - 'payout_method' - 'email' || jsonb_build_object('payout_method', '(hidden)') end;
    n := case when n is not null then n - 'payout_method' - 'email' || jsonb_build_object('payout_method', '(hidden)') end;
  end if;
  if tg_op = 'UPDATE' and b = n then return new; end if;
  perform public.audit(tg_argv[0] || '.' || lower(tg_op), tg_table_name, coalesce(n, b) ->> idc, b, n);
  return coalesce(new, old);
end $$;

do $$
declare t record;
begin
  for t in select * from (values
      ('platform_roles', 'role', 'user_id'), ('role_invites', 'role_invite', 'email'), ('team_invites', 'team_invite', 'email'),
      ('account_status', 'suspension', 'user_id'), ('team_members', 'team_member', 'user_id'), ('platform_secrets', 'settings', 'key'),
      ('discount_codes', 'money.discount', 'id'), ('payout_batches', 'money.payout_batch', 'id'), ('payout_lines', 'money.payout_line', 'batch_id'),
      ('order_shares', 'money.share', 'order_id'), ('booster_private', 'money.payout_method', 'booster_id')) v(tbl, act, idc)
  loop
    execute format('drop trigger if exists audit_%1$s on public.%1$I', t.tbl);
    execute format('create trigger audit_%1$s after insert or update or delete on public.%1$I for each row execute function public.audit_row(%2$L, %3$L)', t.tbl, t.act, t.idc);
  end loop;
end $$;
-- money on orders: only payment, total and the house cut
create or replace function public.audit_order_money() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.audit('money.order', 'orders', new.code,
    jsonb_build_object('payment_status', old.payment_status, 'total', old.total, 'status', old.status),
    jsonb_build_object('payment_status', new.payment_status, 'total', new.total, 'status', new.status));
  return new;
end $$;
drop trigger if exists audit_order_money on public.orders;
create trigger audit_order_money after update on public.orders for each row
  when (old.payment_status is distinct from new.payment_status or old.total is distinct from new.total) execute function public.audit_order_money();
create or replace function public.audit_team_money() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.audit('money.house_percent', 'teams', new.id::text, jsonb_build_object('house_percent', old.house_percent), jsonb_build_object('house_percent', new.house_percent));
  return new;
end $$;
drop trigger if exists audit_team_money on public.teams;
create trigger audit_team_money after update on public.teams for each row when (old.house_percent is distinct from new.house_percent) execute function public.audit_team_money();

-- ═══ 4. permissions in the existing tables and functions ══════════════════════════════════════════════════════
-- Extra permissive policies: Postgres ORs them with the v1–v7 ones, so nothing that worked stops working.
alter table public.platform_roles enable row level security;
alter table public.role_invites enable row level security;
alter table public.team_invites enable row level security;
alter table public.account_status enable row level security;
alter table public.audit_log enable row level security;
alter table public.booster_applications enable row level security;
revoke all on public.platform_roles, public.role_invites, public.team_invites, public.account_status, public.audit_log, public.booster_applications from anon, authenticated;
grant select on public.platform_roles, public.role_invites, public.team_invites, public.account_status, public.audit_log, public.booster_applications to authenticated;
revoke all on sequence public.audit_log_id_seq from anon, authenticated;

drop policy if exists "roles read" on public.platform_roles;
create policy "roles read" on public.platform_roles for select using (user_id = auth.uid() or public.has_perm('users'));
drop policy if exists "role invites read" on public.role_invites;
create policy "role invites read" on public.role_invites for select using (public.has_perm('users'));
drop policy if exists "team invites read" on public.team_invites;
create policy "team invites read" on public.team_invites for select using (public.is_team_admin(team_id) or public.has_perm('teams'));
drop policy if exists "status read" on public.account_status;
create policy "status read" on public.account_status for select using (user_id = auth.uid() or public.has_perm('users'));
drop policy if exists "audit owner read" on public.audit_log;
create policy "audit owner read" on public.audit_log for select using (public.is_owner());
drop policy if exists "applications read" on public.booster_applications;
create policy "applications read" on public.booster_applications for select using (
  user_id = auth.uid() or public.has_perm('teams') or public.has_perm('users') or (mode = 'join' and team_id is not null and public.is_team_admin(team_id)));
-- (no insert/update/delete policies: these tables change only through the functions below)

-- catalog (games, categories, services) and content (site texts, reviews, FAQ, boosters showcase)
create or replace function public.item_perm(k text) returns text language sql immutable as $$
  select case when k in ('site', 'profile', 'review', 'faq', 'member') then 'content' else 'catalog' end $$;
drop policy if exists "items perm read" on public.items;
create policy "items perm read" on public.items for select using (public.has_perm('catalog') or public.has_perm('content'));
drop policy if exists "items perm insert" on public.items;
create policy "items perm insert" on public.items for insert with check (public.has_perm(public.item_perm(kind)));
drop policy if exists "items perm update" on public.items;
create policy "items perm update" on public.items for update using (public.has_perm(public.item_perm(kind))) with check (public.has_perm(public.item_perm(kind)));
drop policy if exists "items perm delete" on public.items;
create policy "items perm delete" on public.items for delete using (public.has_perm(public.item_perm(kind)));
drop policy if exists "site perm insert" on storage.objects;
create policy "site perm insert" on storage.objects for insert with check (bucket_id = 'site' and (public.has_perm('catalog') or public.has_perm('content') or public.has_perm('teams')));
drop policy if exists "site perm update" on storage.objects;
create policy "site perm update" on storage.objects for update using (bucket_id = 'site' and (public.has_perm('catalog') or public.has_perm('content') or public.has_perm('teams')));

-- orders, history, chat
drop policy if exists "orders perm read" on public.orders;
create policy "orders perm read" on public.orders for select using (public.can_view_orders());
drop policy if exists "orders perm update" on public.orders;
create policy "orders perm update" on public.orders for update using (public.has_perm('orders') or public.has_perm('payments')) with check (public.has_perm('orders') or public.has_perm('payments'));
drop policy if exists "events perm read" on public.order_events;
create policy "events perm read" on public.order_events for select using (public.can_view_orders());
-- order_messages policies already follow the orders policies (they check that the order is visible)

-- Admins who are not team staff may only change the fields their permissions cover.
create or replace function public.orders_perm_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.jwt_claim('role') = 'service_role' or public.is_platform_admin()
     or public.is_team_staff(old.team_id) or (old.fulfil_team is not null and public.is_team_staff(old.fulfil_team)) then return new; end if;
  if new.payment_status is distinct from old.payment_status and not public.has_perm('payments') then raise exception 'You need the Payments permission to change payment'; end if;
  if (new.status is distinct from old.status or new.archived is distinct from old.archived or new.assigned_to is distinct from old.assigned_to
      or new.assigned_name is distinct from old.assigned_name or new.staff_notes is distinct from old.staff_notes) and not public.has_perm('orders') then
    raise exception 'You need the Orders permission to change this order'; end if;
  return new;
end $$;
drop trigger if exists orders_zz_perm_guard on public.orders;
create trigger orders_zz_perm_guard before update on public.orders for each row execute function public.orders_perm_guard();

-- v4 orders_guard, with "or has the Orders permission" for cancel / archive
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
begin
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  new.total := old.total; new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at; new.client_id := old.client_id;
  if coalesce(current_setting('app.confirm', true), '') <> '1' then new.client_confirmed_at := old.client_confirmed_at; end if;
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and coalesce(current_setting('app.confirm', true), '') <> '1' and not (public.is_team_admin(old.team_id) or public.has_perm('orders')) then
    if new.archived is distinct from old.archived or (new.status = 'cancelled' and old.status <> 'cancelled') then
      raise exception 'Only an admin can cancel or archive orders';
    end if;
    if not routing and not public.is_team_staff(old.team_id) and old.fulfil_team is null and not public.has_perm('payments') then
      raise exception 'Accept this order first';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;

-- v4 route_order, with the Routing permission for take / pass / unassign
create or replace function public.route_order(p_order uuid, p_action text, p_team uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  perform set_config('app.routing', '1', true);
  if p_action in ('take', 'pass', 'unassign') then
    if not (public.is_team_admin(o.team_id) or public.has_perm('routing')) then raise exception 'Only the owner can take or pass orders'; end if;
    if p_action = 'take' then
      update public.orders set fulfil_team = o.team_id where id = o.id;
    elsif p_action = 'pass' then
      if p_team is null or not exists (select 1 from public.teams where id = p_team) then raise exception 'Choose a team'; end if;
      update public.orders set fulfil_team = p_team, requested_team = coalesce(requested_team, p_team) where id = o.id;
    else
      update public.orders set fulfil_team = null, assigned_to = null, assigned_name = null where id = o.id;
    end if;
  elsif p_action = 'accept' then
    if o.fulfil_team is not null then raise exception 'This order already has a team'; end if;
    if o.requested_team is null or not public.is_team_staff(o.requested_team) then raise exception 'This order was not requested from your team'; end if;
    update public.orders set fulfil_team = o.requested_team where id = o.id;
  elsif p_action = 'decline' then
    if not ((o.fulfil_team is null and o.requested_team is not null and public.is_team_staff(o.requested_team))
         or (o.fulfil_team is not null and o.status = 'pending' and public.is_team_staff(o.fulfil_team))) then
      raise exception 'You can only decline orders that are waiting for your team'; end if;
    update public.orders set fulfil_team = null, requested_team = null, assigned_to = null, assigned_name = null where id = o.id;
  else
    raise exception 'Unknown action';
  end if;
end $$;

-- discounts
drop policy if exists "discount perm all" on public.discount_codes;
create policy "discount perm all" on public.discount_codes for all using (public.has_perm('discounts')) with check (public.has_perm('discounts'));

-- teams, members, boosters
drop policy if exists "teams perm read" on public.teams;
create policy "teams perm read" on public.teams for select using (public.has_perm('teams'));
drop policy if exists "members perm read" on public.team_members;
create policy "members perm read" on public.team_members for select using (public.has_perm('teams') or public.has_perm('users'));

-- payouts and reports (read). Writing payouts stays with team leaders and full admins until Phase 7.
drop policy if exists "boosters perm read" on public.boosters;
create policy "boosters perm read" on public.boosters for select using (public.has_perm('payouts') or public.has_perm('reports'));
drop policy if exists "booster private perm read" on public.booster_private;
create policy "booster private perm read" on public.booster_private for select using (public.has_perm('payouts'));
drop policy if exists "batches perm read" on public.payout_batches;
create policy "batches perm read" on public.payout_batches for select using (public.has_perm('payouts') or public.has_perm('reports'));
drop policy if exists "lines perm read" on public.payout_lines;
create policy "lines perm read" on public.payout_lines for select using (public.has_perm('payouts') or public.has_perm('reports'));
drop policy if exists "shares perm read" on public.order_shares;
create policy "shares perm read" on public.order_shares for select using (public.has_perm('payouts') or public.has_perm('reports'));

-- Privacy fix: in v4 ANY team member could read EVERY profile (all clients). Now: yourself, people on your teams,
-- clients whose orders your team handles, and admins with the Users permission.
create or replace function public.can_see_profile(u uuid) returns boolean language sql stable security definer set search_path = public as $$
  select u = auth.uid() or public.is_platform_admin() or public.has_perm('users')
    or exists (select 1 from public.team_members a join public.team_members b on a.team_id = b.team_id where a.user_id = auth.uid() and b.user_id = u)
    or exists (select 1 from public.orders o where o.client_id = u and (public.is_team_staff(o.team_id) or (o.fulfil_team is not null and public.is_team_staff(o.fulfil_team))))
    or (public.can_view_orders() and exists (select 1 from public.orders o where o.client_id = u)) $$;
drop policy if exists "profile own read" on public.profiles;
create policy "profile own read" on public.profiles for select using (public.can_see_profile(user_id));

-- settings / reports functions from 06–08, now permission based
create or replace function public.set_discord_bot(p_url text, p_secret text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if coalesce(trim(p_url), '') = '' then delete from public.platform_secrets where key in ('functions_url', 'sync_secret'); return; end if;
  if p_url !~ '^https://' or char_length(coalesce(p_secret, '')) < 12 then raise exception 'Use the https:// function URL and a secret of at least 12 characters'; end if;
  insert into public.platform_secrets(key, value) values ('functions_url', trim(p_url)), ('sync_secret', p_secret)
    on conflict (key) do update set value = excluded.value;
end $$;
create or replace function public.discord_bot_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  return jsonb_build_object('enabled', public.bot_enabled(), 'url', (select value from public.platform_secrets where key = 'functions_url'));
end $$;
create or replace function public.turnstile_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  return public.turnstile_config() || jsonb_build_object('has_secret', exists (select 1 from public.platform_secrets where key = 'turnstile_secret'),
    'passes_24h', (select count(*) from public.captcha_passes where created_at > now() - interval '24 hours'));
end $$;
create or replace function public.set_turnstile(p_site_key text, p_secret text, p_forms boolean, p_auth boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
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
create or replace function public.set_team_house(p_team uuid, p_percent numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission'; end if;
  if p_percent < 0 or p_percent > 100 then raise exception 'Percent must be 0 to 100'; end if;
  update public.teams set house_percent = p_percent where id = p_team;
end $$;
create or replace function public.platform_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('reports') or public.has_perm('payouts')) then raise exception 'You need the Reports permission'; end if;
  return jsonb_build_object(
    'teams', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'slug', t.slug, 'listed', t.listed, 'is_host', t.is_host, 'house_percent', t.house_percent, 'type', t.type,
        'members', (select count(*) from public.team_members m where m.team_id = t.id),
        'boosters', (select count(*) from public.boosters b where b.team_id = t.id and b.active),
        'orders', (select count(*) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id),
        'open_orders', (select count(*) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status in ('pending', 'in_progress') and not o.archived),
        'revenue', (select coalesce(sum(o.total), 0) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status = 'completed'),
        'unpaid_clients', (select coalesce(sum(o.total), 0) from public.orders o where coalesce(o.fulfil_team, o.team_id) = t.id and o.status = 'completed' and o.payment_status = 'unpaid'),
        'paid_out', (select coalesce(sum(l.net), 0) from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where pb.team_id = t.id)) order by t.created_at) from public.teams t), '[]'::jsonb),
    'orders_total', (select count(*) from public.orders),
    'clients', (select count(*) from public.profiles where account_type = 'client'),
    'admins', coalesce((select jsonb_agg(u.email || ' (' || r.role || ')' order by r.role desc, u.email) from public.platform_roles r join auth.users u on u.id = r.user_id), '[]'::jsonb));
end $$;
-- teams: v3 save_team / delete_team with the Teams permission
create or replace function public.save_team(p_id uuid, p_name text, p_tagline text, p_description text, p_logo text, p_games text[], p_invite text, p_listed boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare h uuid; host_admin boolean; base text; s text; n int := 1; v uuid; g text[];
begin
  select id into h from public.teams where is_host limit 1;
  host_admin := public.has_perm('teams') or (h is not null and public.is_team_admin(h));
  if p_id is null then
    if not host_admin then raise exception 'Only the owner can add teams'; end if;
  elsif not (host_admin or public.is_team_admin(p_id)) then
    raise exception 'Admins only';
  end if;
  if coalesce(trim(p_name),'') = '' or char_length(p_name) > 80 then raise exception 'Team name is required (max 80 characters)'; end if;
  if char_length(coalesce(p_tagline,'')) > 160 or char_length(coalesce(p_description,'')) > 2000 or char_length(coalesce(p_logo,'')) > 600 or char_length(coalesce(p_invite,'')) > 300 then
    raise exception 'Some text is too long'; end if;
  if coalesce(p_invite,'') <> '' and p_invite !~* '^https://' then raise exception 'The Discord invite must start with https://'; end if;
  select coalesce(array_agg(left(trim(x), 60)) filter (where trim(x) <> ''), '{}') into g from unnest(coalesce(p_games, '{}')) x;
  if p_id is null then
    base := left(trim(both '-' from regexp_replace(lower(p_name), '[^a-z0-9]+', '-', 'g')), 30);
    if char_length(base) < 2 then base := 'team'; end if;
    s := base;
    while exists (select 1 from public.teams where slug = s) loop n := n + 1; s := left(base, 26) || '-' || n; end loop;
    insert into public.teams(slug, name, code_prefix, tagline, description, logo, games, discord_invite, listed)
    values (s, trim(p_name), 'ORD', nullif(trim(p_tagline),''), nullif(trim(p_description),''), nullif(trim(p_logo),''), g, nullif(trim(p_invite),''), coalesce(p_listed, true))
    returning id into v;
    insert into public.team_secrets(team_id) values (v) on conflict do nothing;
    return v;
  end if;
  update public.teams set name = trim(p_name), tagline = nullif(trim(p_tagline),''), description = nullif(trim(p_description),''), logo = nullif(trim(p_logo),''),
    games = g, discord_invite = nullif(trim(p_invite),''), listed = case when host_admin then coalesce(p_listed, listed) else listed end
  where id = p_id;
  return p_id;
end $$;
create or replace function public.delete_team(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.has_perm('teams') or public.is_team_admin((select id from public.teams where is_host limit 1))) then raise exception 'Only the owner can delete teams'; end if;
  if exists (select 1 from public.teams where id = p_id and is_host) then raise exception 'The main team cannot be deleted'; end if;
  perform set_config('app.routing', '1', true);
  update public.orders set fulfil_team = null, requested_team = null where fulfil_team = p_id or requested_team = p_id;
  delete from public.teams where id = p_id;
end $$;

-- Suspended people can't place orders or chat.
create or replace function public.block_suspended() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and public.is_suspended() and public.jwt_claim('role') <> 'service_role' then raise exception 'This account is suspended. Contact support'; end if;
  return new;
end $$;
drop trigger if exists orders_block_suspended on public.orders;
create trigger orders_block_suspended before insert on public.orders for each row execute function public.block_suspended();
drop trigger if exists messages_block_suspended on public.order_messages;
create trigger messages_block_suspended before insert on public.order_messages for each row execute function public.block_suspended();

-- The Discord bot (07) still reads platform_admins: keep it in step with owners and full admins.
create or replace function public.sync_platform_admins() returns void language plpgsql security definer set search_path = public, auth as $$
begin
  delete from public.platform_admins p where not exists (
    select 1 from public.platform_roles r join auth.users u on u.id = r.user_id
    where lower(u.email) = p.email and (r.role = 'owner' or (r.role = 'admin' and r.perms @> public.perm_list())) and not public.is_suspended(r.user_id));
  insert into public.platform_admins(email)
    select lower(u.email) from public.platform_roles r join auth.users u on u.id = r.user_id
    where (r.role = 'owner' or (r.role = 'admin' and r.perms @> public.perm_list())) and not public.is_suspended(r.user_id) and u.email is not null
  on conflict do nothing;
end $$;
create or replace function public.sync_platform_admins_trg() returns trigger language plpgsql security definer set search_path = public as $$
begin perform public.sync_platform_admins(); return null; end $$;
drop trigger if exists sync_platform_admins on public.platform_roles;
create trigger sync_platform_admins after insert or update or delete on public.platform_roles for each statement execute function public.sync_platform_admins_trg();
drop trigger if exists sync_platform_admins on public.account_status;
create trigger sync_platform_admins after insert or update or delete on public.account_status for each statement execute function public.sync_platform_admins_trg();

-- There is always at least one Owner.
create or replace function public.keep_an_owner() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.platform_roles where role = 'owner') then raise exception 'There must always be at least one Owner'; end if;
  return null;
end $$;
drop trigger if exists keep_an_owner on public.platform_roles;
create trigger keep_an_owner after update or delete on public.platform_roles for each statement execute function public.keep_an_owner();
create or replace function public.owner_not_suspended() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.platform_roles where user_id = new.user_id and role = 'owner') then raise exception 'An Owner cannot be suspended. Transfer ownership first'; end if;
  return new;
end $$;
drop trigger if exists owner_not_suspended on public.account_status;
create trigger owner_not_suspended before insert or update on public.account_status for each row execute function public.owner_not_suspended();

-- ═══ 5. seed: v7 platform admins become roles ═════════════════════════════════════════════════════════════════
do $$
declare owner_email text := 'mostafa_hussien350@yahoo.com';
begin
  if not exists (select 1 from public.platform_roles where role = 'owner') then
    insert into public.platform_roles(user_id, role, perms, preset)
      select u.id, 'owner', public.perm_list(), 'full' from auth.users u where lower(u.email) = owner_email
      on conflict (user_id) do update set role = 'owner', perms = excluded.perms, preset = 'full';
    -- no account with that e-mail: the first v7 platform admin that has an account becomes Owner
    if not exists (select 1 from public.platform_roles where role = 'owner') then
      insert into public.platform_roles(user_id, role, perms, preset)
        select u.id, 'owner', public.perm_list(), 'full' from public.platform_admins p join auth.users u on lower(u.email) = p.email order by p.email limit 1
        on conflict (user_id) do nothing;
    end if;
  end if;
  -- the other v7 platform admins keep full power as Admins with every permission
  insert into public.platform_roles(user_id, role, perms, preset)
    select u.id, 'admin', public.perm_list(), 'full' from public.platform_admins p join auth.users u on lower(u.email) = p.email
    on conflict (user_id) do nothing;
  insert into public.role_invites(email, role, perms, preset)
    select p.email, 'admin', public.perm_list(), 'full' from public.platform_admins p
    where not exists (select 1 from auth.users u where lower(u.email) = p.email) and p.email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
    on conflict do nothing;
end $$;

-- ═══ 6. what the website calls ════════════════════════════════════════════════════════════════════════════════
create or replace function public.my_access() returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
declare r public.platform_roles; leader boolean; full_perms text[];
begin
  if auth.uid() is null then return jsonb_build_object('role', null, 'perms', '[]'::jsonb); end if;
  select * into r from public.platform_roles where user_id = auth.uid();
  leader := exists (select 1 from public.team_members where user_id = auth.uid() and role in ('owner', 'admin'));
  full_perms := case r.role when 'owner' then public.perm_list() when 'admin' then r.perms when 'support' then array['chat'] else '{}' end;
  return jsonb_build_object(
    'role', public.my_platform_role(), 'stored_role', r.role, 'perms', to_jsonb(full_perms),
    'active_perms', to_jsonb(array(select p from unnest(public.perm_list()) p where public.has_perm(p))),
    'full_admin', public.is_platform_admin(), 'owner', public.is_owner(), 'can_view_orders', public.can_view_orders(),
    'team_leader', leader, 'suspended', public.is_suspended(),
    'mfa_required', public.mfa_required(), 'aal', public.jwt_claim('aal'), 'mfa_ok', public.mfa_ok(),
    'needs_mfa', (r.role in ('owner', 'admin') or leader),
    'email_confirmed', exists (select 1 from auth.users where id = auth.uid() and email_confirmed_at is not null),
    'application', (select to_jsonb(a) - 'decided_by' from public.booster_applications a where a.user_id = auth.uid() order by created_at desc limit 1));
end $$;

-- Users search for the Team & roles page (Users permission, or the owner).
create or replace function public.admin_users(p_q text default '', p_filter text default 'all', p_limit int default 50) returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare q text := lower(trim(coalesce(p_q, '')));
begin
  if not public.has_perm('users') then raise exception 'You need the Users permission'; end if;
  return coalesce((select jsonb_agg(x order by x->>'role_order', x->>'email') from (
    select jsonb_build_object('id', u.id, 'email', u.email, 'confirmed', u.email_confirmed_at is not null, 'created_at', u.created_at,
      'last_sign_in_at', u.last_sign_in_at,
      'name', p.display_name, 'discord', p.discord, 'account_type', p.account_type,
      'role', r.role, 'perms', coalesce(to_jsonb(r.perms), '[]'::jsonb), 'preset', r.preset, 'role_order', case r.role when 'owner' then '0' when 'admin' then '1' when 'support' then '2' else '3' end,
      'suspended', s.user_id is not null, 'suspended_reason', s.reason,
      'mfa', exists (select 1 from auth.mfa_factors f where f.user_id = u.id and f.status = 'verified'),
      'teams', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'role', m.role, 'type', t.type)) from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = u.id), '[]'::jsonb),
      'orders', (select count(*) from public.orders o where o.client_id = u.id)) x
    from auth.users u left join public.profiles p on p.user_id = u.id left join public.platform_roles r on r.user_id = u.id left join public.account_status s on s.user_id = u.id
    where (q = '' or lower(u.email) like '%' || q || '%' or lower(coalesce(p.display_name, '')) like '%' || q || '%' or lower(coalesce(p.discord, '')) like '%' || q || '%')
      and (p_filter = 'all' or (p_filter = 'staff' and r.role is not null) or (p_filter = 'suspended' and s.user_id is not null)
           or (p_filter = 'boosters' and exists (select 1 from public.team_members m where m.user_id = u.id)))
    order by (r.role is null), u.created_at desc
    limit least(greatest(coalesce(p_limit, 50), 1), 200)) t), '[]'::jsonb);
end $$;

-- Grant, change or remove a platform role. Admin roles: owner only. Support: owner or the Users permission.
create or replace function public.set_platform_role(p_user uuid, p_role text, p_perms text[] default null, p_preset text default null) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare cur public.platform_roles; perms text[];
begin
  if p_user = auth.uid() then raise exception 'You cannot change your own role'; end if;
  if p_role not in ('admin', 'support', 'client') then raise exception 'Unknown role. To make someone Owner use Transfer ownership'; end if;
  select * into cur from public.platform_roles where user_id = p_user;
  if cur.role = 'owner' then raise exception 'An Owner can only stop being Owner by transferring ownership'; end if;
  if (p_role = 'admin' or cur.role = 'admin') and not public.is_owner() then raise exception 'Only the Owner can grant, change or remove Admins'; end if;
  if not (public.is_owner() or public.has_perm('users')) then raise exception 'You need the Users permission'; end if;
  if not exists (select 1 from auth.users where id = p_user and email_confirmed_at is not null) then raise exception 'That account has not confirmed its e-mail yet'; end if;
  if p_role = 'client' then delete from public.platform_roles where user_id = p_user; return public.my_access(); end if;
  perms := case when p_role = 'support' then array['chat'] else coalesce(public.preset_perms(p_preset), p_perms, '{}') end;
  if not perms <@ public.perm_list() then raise exception 'Unknown permission'; end if;
  insert into public.platform_roles(user_id, role, perms, preset, granted_by) values (p_user, p_role, perms, case when public.preset_perms(p_preset) is not null then p_preset else 'custom' end, auth.uid())
    on conflict (user_id) do update set role = excluded.role, perms = excluded.perms, preset = excluded.preset, granted_by = excluded.granted_by, granted_at = now();
  return (select to_jsonb(r) from public.platform_roles r where user_id = p_user);
end $$;

-- Invite by e-mail. If the account exists the role is granted now, otherwise when they sign up and confirm.
create or replace function public.invite_platform_role(p_email text, p_role text, p_perms text[] default null, p_preset text default null) returns text
language plpgsql security definer set search_path = public, auth as $$
declare e text := lower(trim(coalesce(p_email, ''))); u uuid;
begin
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That e-mail address does not look right'; end if;
  if p_role not in ('admin', 'support') then raise exception 'Unknown role'; end if;
  if p_role = 'admin' and not public.is_owner() then raise exception 'Only the Owner can invite Admins'; end if;
  if not (public.is_owner() or public.has_perm('users')) then raise exception 'You need the Users permission'; end if;
  select id into u from auth.users where lower(email) = e and email_confirmed_at is not null;
  if u is not null then perform public.set_platform_role(u, p_role, p_perms, p_preset); return 'granted'; end if;
  insert into public.role_invites(email, role, perms, preset, invited_by)
    values (e, p_role, case when p_role = 'support' then array['chat'] else coalesce(public.preset_perms(p_preset), p_perms, '{}') end, coalesce(p_preset, 'custom'), auth.uid())
    on conflict (email) do update set role = excluded.role, perms = excluded.perms, preset = excluded.preset, invited_by = excluded.invited_by, invited_at = now();
  return 'invited';
end $$;
create or replace function public.cancel_platform_invite(p_email text) returns void language plpgsql security definer set search_path = public as $$
declare r text;
begin
  select role into r from public.role_invites where email = lower(trim(p_email));
  if r = 'admin' and not public.is_owner() then raise exception 'Only the Owner can cancel Admin invites'; end if;
  if not (public.is_owner() or public.has_perm('users')) then raise exception 'You need the Users permission'; end if;
  delete from public.role_invites where email = lower(trim(p_email));
end $$;

-- Team leaders invite boosters (or co-leaders) by e-mail, even before they have an account.
create or replace function public.invite_team_member(p_team uuid, p_email text, p_role text, p_name text default null) returns text
language plpgsql security definer set search_path = public, auth as $$
declare e text := lower(trim(coalesce(p_email, ''))); u uuid;
begin
  if not (public.is_team_admin(p_team) or public.has_perm('teams')) then raise exception 'Only the team leader can invite members'; end if;
  if p_role not in ('admin', 'booster') then raise exception 'Unknown role'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That e-mail address does not look right'; end if;
  if exists (select 1 from public.teams where id = p_team and type = 'solo') then raise exception 'A solo booster has no team members. Approve them into a team instead'; end if;
  select id into u from auth.users where lower(email) = e and email_confirmed_at is not null;
  if u is not null then
    insert into public.team_members(team_id, user_id, role, display_name)
      values (p_team, u, p_role, left(coalesce(nullif(trim(p_name), ''), (select display_name from public.profiles where user_id = u), split_part(e, '@', 1)), 60))
      on conflict (team_id, user_id) do update set role = case when team_members.role = 'owner' then 'owner' else excluded.role end;
    update public.profiles set account_type = 'team' where user_id = u;
    return 'added';
  end if;
  insert into public.team_invites(team_id, email, role, display_name, invited_by) values (p_team, e, p_role, nullif(trim(p_name), ''), auth.uid())
    on conflict (team_id, email) do update set role = excluded.role, display_name = excluded.display_name, invited_by = excluded.invited_by, invited_at = now();
  return 'invited';
end $$;
create or replace function public.cancel_team_invite(p_team uuid, p_email text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_team_admin(p_team) or public.has_perm('teams')) then raise exception 'Only the team leader can do this'; end if;
  delete from public.team_invites where team_id = p_team and email = lower(trim(p_email));
end $$;
-- v1 remove_team_member, also allowed with the Teams permission
create or replace function public.remove_team_member(p_team uuid, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r text;
begin
  if not (public.is_team_admin(p_team) or public.has_perm('teams')) then raise exception 'Admins only'; end if;
  select role into r from public.team_members where team_id = p_team and user_id = p_user;
  if r = 'owner' and ((public.team_role(p_team) <> 'owner' and not public.has_perm('teams')) or (select count(*) from public.team_members where team_id = p_team and role = 'owner') <= 1) then
    raise exception 'Owners can only be removed by another owner, and a team always keeps one owner'; end if;
  delete from public.team_members where team_id = p_team and user_id = p_user;
end $$;

-- Invites are applied when the person confirms the invited e-mail address (never before: someone else could type it).
create or replace function public.apply_invites() returns trigger language plpgsql security definer set search_path = public, auth as $$
declare i record;
begin
  if new.email_confirmed_at is null or new.email is null then return new; end if;
  for i in select * from public.role_invites where email = lower(new.email) loop
    insert into public.platform_roles(user_id, role, perms, preset, granted_by) values (new.id, i.role, i.perms, i.preset, i.invited_by) on conflict (user_id) do nothing;
    delete from public.role_invites where email = i.email;
  end loop;
  for i in select * from public.team_invites where email = lower(new.email) loop
    insert into public.team_members(team_id, user_id, role, display_name)
      values (i.team_id, new.id, i.role, left(coalesce(i.display_name, split_part(new.email, '@', 1)), 60)) on conflict do nothing;
    delete from public.team_invites where team_id = i.team_id and email = i.email;
  end loop;
  return new;
exception when others then return new;   -- never block a sign-in
end $$;
drop trigger if exists apply_invites on auth.users;
create trigger apply_invites after insert or update of email_confirmed_at on auth.users for each row execute function public.apply_invites();

create or replace function public.set_suspended(p_user uuid, p_on boolean, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_user = auth.uid() then raise exception 'You cannot suspend yourself'; end if;
  if not (public.is_owner() or public.has_perm('users')) then raise exception 'You need the Users permission'; end if;
  if exists (select 1 from public.platform_roles where user_id = p_user and role = 'admin') and not public.is_owner() then raise exception 'Only the Owner can suspend an Admin'; end if;
  if p_on then insert into public.account_status(user_id, reason, suspended_by) values (p_user, left(nullif(trim(p_reason), ''), 300), auth.uid())
    on conflict (user_id) do update set reason = excluded.reason, suspended_by = excluded.suspended_by, suspended_at = now();
  else delete from public.account_status where user_id = p_user; end if;
end $$;

-- Ownership transfer: type the new owner's e-mail to confirm. You become a Full admin.
create or replace function public.transfer_ownership(p_user uuid, p_confirm text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare e text;
begin
  if not public.is_owner() then raise exception 'Only the Owner can transfer ownership'; end if;
  if p_user = auth.uid() then raise exception 'You are already the Owner'; end if;
  select lower(email) into e from auth.users where id = p_user and email_confirmed_at is not null;
  if e is null then raise exception 'That account has not confirmed its e-mail yet'; end if;
  if lower(trim(coalesce(p_confirm, ''))) <> e then raise exception 'Type the new owner''s e-mail address exactly to confirm'; end if;
  if public.is_suspended(p_user) then raise exception 'That account is suspended'; end if;
  insert into public.platform_roles(user_id, role, perms, preset, granted_by) values (p_user, 'owner', public.perm_list(), 'full', auth.uid())
    on conflict (user_id) do update set role = 'owner', perms = excluded.perms, preset = 'full', granted_by = excluded.granted_by, granted_at = now();
  update public.platform_roles set role = 'admin', perms = public.perm_list(), preset = 'full', granted_by = p_user, granted_at = now() where user_id = auth.uid();
  perform public.audit('role.transfer_ownership', 'platform_roles', p_user::text, jsonb_build_object('owner', auth.uid()), jsonb_build_object('owner', p_user));
end $$;

-- Owner turns the two-factor rule on (only from a session that already passed 2FA, so nobody locks themselves out).
create or replace function public.set_mfa_required(p_on boolean) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Only the Owner can change this'; end if;
  if p_on and coalesce(public.jwt_claim('aal'), '') <> 'aal2' then raise exception 'Set up two-factor sign-in for yourself and sign in with a code first'; end if;
  insert into public.platform_secrets(key, value) values ('mfa_required', case when p_on then 'on' else 'off' end) on conflict (key) do update set value = excluded.value;
  return public.my_access();
end $$;

-- ═══ 7. booster applications ══════════════════════════════════════════════════════════════════════════════════
create or replace function public.apply_as_booster(p_games text[], p_rank text, p_experience text, p_discord text, p_mode text, p_team_code text default null, p_note text default null) returns uuid
language plpgsql security definer set search_path = public, auth as $$
declare t uuid; v_id uuid; g text[];
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not exists (select 1 from auth.users where id = auth.uid() and email_confirmed_at is not null) then raise exception 'Confirm your e-mail address first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if p_mode not in ('solo', 'join') then raise exception 'Choose solo or joining a team'; end if;
  if exists (select 1 from public.booster_applications where user_id = auth.uid() and status = 'pending') then raise exception 'You already have an application waiting. We will get back to you'; end if;
  if (select count(*) from public.booster_applications where user_id = auth.uid() and created_at > now() - interval '1 day') >= 3 then raise exception 'Too many applications today. Try again tomorrow'; end if;
  select coalesce(array_agg(left(trim(x), 60)) filter (where trim(x) <> ''), '{}') into g from unnest(coalesce(p_games, '{}')) x;
  if cardinality(g) = 0 or cardinality(g) > 20 then raise exception 'Pick the games you play (up to 20)'; end if;
  if coalesce(trim(p_discord), '') = '' then raise exception 'Add your Discord username so we can talk'; end if;
  if char_length(coalesce(p_rank, '')) > 200 or char_length(coalesce(p_experience, '')) > 2000 or char_length(coalesce(p_note, '')) > 1000 or char_length(p_discord) > 80 then raise exception 'Some text is too long'; end if;
  if p_mode = 'join' then
    select team_id into t from public.team_codes where code = upper(trim(coalesce(p_team_code, '')));
    if t is null then raise exception 'That team code was not found. Ask your team leader for it'; end if;
  end if;
  insert into public.booster_applications(user_id, games, rank, experience, discord, mode, team_id, note)
    values (auth.uid(), g, nullif(trim(p_rank), ''), nullif(trim(p_experience), ''), trim(p_discord), p_mode, t, nullif(trim(p_note), '')) returning booster_applications.id into v_id;
  perform public.audit('booster_application.create', 'booster_applications', v_id::text, null, jsonb_build_object('mode', p_mode, 'team_id', t, 'games', g));
  return v_id;
end $$;

create or replace function public.withdraw_booster_application() returns void language plpgsql security definer set search_path = public as $$
begin update public.booster_applications set status = 'withdrawn', decided_at = now() where user_id = auth.uid() and status = 'pending'; end $$;

create or replace function public.booster_applications_list(p_status text default 'pending') returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'user_id', a.user_id, 'email', u.email, 'name', p.display_name, 'games', a.games, 'rank', a.rank,
      'experience', a.experience, 'discord', a.discord, 'mode', a.mode, 'team_id', a.team_id, 'team_name', t.name, 'note', a.note, 'status', a.status,
      'decision_note', a.decision_note, 'decided_at', a.decided_at, 'created_at', a.created_at) order by a.created_at desc)
    from public.booster_applications a join auth.users u on u.id = a.user_id left join public.profiles p on p.user_id = a.user_id left join public.teams t on t.id = a.team_id
    where (p_status = 'all' or a.status = p_status)
      and (public.has_perm('teams') or public.has_perm('users') or (a.mode = 'join' and a.team_id is not null and public.is_team_admin(a.team_id)))), '[]'::jsonb);
end $$;

-- Approve: solo → a new team of type 'solo' with this person as its leader; join → booster in the chosen team.
-- An admin with the Teams permission may also put a "solo" applicant into a team (p_team), or a "join" one into another team.
create or replace function public.review_booster_application(p_id uuid, p_decision text, p_team uuid default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare a public.booster_applications; target uuid; nm text; base text; s text; n int := 1; solo boolean;
begin
  select * into a from public.booster_applications where id = p_id for update;
  if not found then raise exception 'Application not found'; end if;
  if a.status <> 'pending' then raise exception 'This application was already %', a.status; end if;
  if not (public.has_perm('teams') or (a.mode = 'join' and a.team_id is not null and public.is_team_admin(a.team_id) and p_team is null)) then
    raise exception 'Only an admin with the Teams permission, or the leader of the team they asked to join, can decide'; end if;
  if p_decision not in ('approve', 'reject') then raise exception 'Approve or reject'; end if;
  if p_decision = 'reject' then
    update public.booster_applications set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000) where id = p_id;
    perform public.audit('booster_application.reject', 'booster_applications', p_id::text, null, jsonb_build_object('note', p_note));
    return jsonb_build_object('status', 'rejected');
  end if;
  if public.is_suspended(a.user_id) then raise exception 'That account is suspended'; end if;
  select left(coalesce(nullif(display_name, ''), split_part((select email from auth.users where id = a.user_id), '@', 1)), 60) into nm from public.profiles where user_id = a.user_id;
  nm := coalesce(nm, 'Booster');
  target := coalesce(p_team, case when a.mode = 'join' then a.team_id end);
  solo := target is null;
  if solo then
    select team_id into target from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = a.user_id and t.type = 'solo' limit 1;
    if target is null then
      base := left(trim(both '-' from regexp_replace(lower(nm), '[^a-z0-9]+', '-', 'g')), 30); if char_length(base) < 2 then base := 'booster'; end if;
      s := base; while exists (select 1 from public.teams where slug = s) loop n := n + 1; s := left(base, 26) || '-' || n; end loop;
      insert into public.teams(slug, name, code_prefix, games, listed, type) values (s, nm, 'ORD', a.games, false, 'solo') returning id into target;
      insert into public.team_secrets(team_id) values (target) on conflict do nothing;
    end if;
    insert into public.team_members(team_id, user_id, role, display_name) values (target, a.user_id, 'owner', nm) on conflict (team_id, user_id) do update set role = 'owner';
  else
    if not exists (select 1 from public.teams where id = target and type = 'team') then raise exception 'Choose a team (not a solo booster)'; end if;
    insert into public.team_members(team_id, user_id, role, display_name) values (target, a.user_id, 'booster', nm) on conflict (team_id, user_id) do nothing;
  end if;
  update public.profiles set account_type = 'team', discord = coalesce(discord, a.discord) where user_id = a.user_id;
  update public.booster_applications set status = 'approved', decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(trim(p_note), ''), 1000), result_team = target where id = p_id;
  perform public.audit('booster_application.approve', 'booster_applications', p_id::text, null, jsonb_build_object('team', target, 'solo', solo));
  return jsonb_build_object('status', 'approved', 'team', target, 'solo', solo);
end $$;

-- ═══ 8. grants (Supabase gives new functions to everyone by default, so be explicit) ═══════════════════════════
revoke all on function public.audit(text, text, text, jsonb, jsonb, text), public.audit_row(), public.audit_order_money(), public.audit_team_money(),
  public.sync_platform_admins(), public.sync_platform_admins_trg(), public.keep_an_owner(), public.owner_not_suspended(), public.apply_invites(),
  public.block_suspended(), public.orders_perm_guard() from public, anon, authenticated;
revoke all on function public.my_access(), public.admin_users(text, text, int), public.set_platform_role(uuid, text, text[], text),
  public.invite_platform_role(text, text, text[], text), public.cancel_platform_invite(text), public.invite_team_member(uuid, text, text, text),
  public.cancel_team_invite(uuid, text), public.set_suspended(uuid, boolean, text), public.transfer_ownership(uuid, text), public.set_mfa_required(boolean),
  public.apply_as_booster(text[], text, text, text, text, text, text), public.withdraw_booster_application(), public.booster_applications_list(text),
  public.review_booster_application(uuid, text, uuid, text) from public, anon;
grant execute on function public.my_access(), public.admin_users(text, text, int), public.set_platform_role(uuid, text, text[], text),
  public.invite_platform_role(text, text, text[], text), public.cancel_platform_invite(text), public.invite_team_member(uuid, text, text, text),
  public.cancel_team_invite(uuid, text), public.set_suspended(uuid, boolean, text), public.transfer_ownership(uuid, text), public.set_mfa_required(boolean),
  public.apply_as_booster(text[], text, text, text, text, text, text), public.withdraw_booster_application(), public.booster_applications_list(text),
  public.review_booster_application(uuid, text, uuid, text) to authenticated;
grant execute on function public.has_perm(text), public.is_owner(), public.can_view_orders(), public.my_platform_role(), public.mfa_ok(), public.mfa_required(),
  public.is_suspended(uuid), public.perm_list(), public.preset_perms(text), public.jwt_claim(text), public.item_perm(text), public.can_see_profile(uuid),
  public.is_platform_admin(), public.is_team_admin(uuid), public.is_team_staff(uuid), public.team_role(uuid) to anon, authenticated;

select 'Roles ready. Owner: ' || coalesce((select string_agg(u.email, ', ') from public.platform_roles r join auth.users u on u.id = r.user_id where r.role = 'owner'), 'NONE YET, see docs/ROLES.md') as result;

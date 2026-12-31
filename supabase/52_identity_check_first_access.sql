-- 52_identity_check_first_access.sql  (owner's decisions of 2026-12-31)
-- 1. FIRST ACCESS. A new paid job shows to Legendary boosters first; the others see it (and get the bell) 10 minutes after the
--    payment. If no Legendary booster could take it, it opens for everybody at once. The minutes are a setting (0 = off).
-- 2. IDENTITY CHECK. New boosters and sellers send an ID and a selfie once. Before an admin has approved them they take no job,
--    make no custom link and show no offer. Everybody who is a booster, seller or admin when this file first runs is exempt.
--    Only the owner and admins with the Members (users) permission see the photos and decide, never about themselves. The photos
--    are deleted after the decision; the result stays (name, country, kind of document, who decided and when).
-- Needs 51. Safe to run twice (the second run exempts nobody). No table, column, policy or row is removed.

do $$ begin
  if to_regprocedure('public.payout_list()') is null then raise exception 'Run 51_auto_start_pause_paylist.sql first'; end if;
end $$;

-- ═══ 1. tables ═════════════════════════════════════════════════════════

alter table public.job_settings add column if not exists first_access_minutes int not null default 10 check (first_access_minutes between 0 and 120);

create table if not exists public.identity_settings (
  id int primary key check (id = 1), required boolean not null default true, started_at timestamptz not null default now()
);
create table if not exists public.identity_checks (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  status       text not null check (status in ('none', 'pending', 'verified', 'refused', 'exempt')),
  real_name    text check (char_length(real_name) <= 120),
  country      text check (char_length(country) <= 60),
  doc_type     text check (doc_type in ('passport', 'id_card', 'driving_licence')),
  doc_paths    text[],
  selfie_path  text,
  tries        int not null default 0,
  submitted_at timestamptz,
  decided_at   timestamptz,
  decided_by   uuid,
  decided_by_name text,
  note         text check (char_length(note) <= 500)
);
alter table public.identity_settings enable row level security;
alter table public.identity_checks enable row level security;
revoke all on public.identity_settings, public.identity_checks from anon, authenticated;   -- only through the functions below

-- first run only: the people of today are exempt (owner's decision)
do $$ begin
  if not exists (select 1 from public.identity_settings) then
    insert into public.identity_checks(user_id, status, note)
      select u, 'exempt', 'Was here before the identity check' from (select user_id as u from public.team_members union select user_id from public.sellers union select user_id from public.platform_roles) x
       where exists (select 1 from auth.users a where a.id = x.u) on conflict (user_id) do nothing;
    insert into public.identity_settings(id) values (1);
  end if;
end $$;

create or replace function public.can_verify() returns boolean
language sql stable security definer set search_path = public as $$ select auth.uid() is not null and public.has_perm('users') $$;

-- off (the check is switched off) · exempt · none · pending · verified · refused
create or replace function public.identity_state(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when not coalesce((select required from public.identity_settings where id = 1), false) then 'off'
              when exists (select 1 from public.platform_roles r where r.user_id = p_user and r.role = 'owner') then 'exempt'
              else coalesce((select status from public.identity_checks where user_id = p_user), 'none') end $$;
create or replace function public.identity_ok(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$ select public.identity_state(p_user) in ('off', 'exempt', 'verified') $$;
-- who has something to verify for: boosters, sellers, and people who applied to be one
create or replace function public.identity_role(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select nullif(concat_ws(' and ',
    case when exists (select 1 from public.team_members where user_id = p_user) or exists (select 1 from public.booster_applications where user_id = p_user and status = 'pending') then 'booster' end,
    case when exists (select 1 from public.sellers where user_id = p_user) or exists (select 1 from public.seller_applications where user_id = p_user and status = 'pending') then 'seller' end), '') $$;

-- ═══ 2. private photos ═════════════════════════════════════════════════

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('id-checks', 'id-checks', false, 8388608, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- a file is "<my user id>/<doc|selfie>/<name>"; nobody can read back what they sent
create or replace function public.identity_can_upload(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and not public.is_suspended()
     and p_name ~ ('^' || auth.uid()::text || '/(doc|selfie)/[A-Za-z0-9._-]{1,120}$')
     and public.identity_state(auth.uid()) in ('none', 'refused') and public.identity_role(auth.uid()) is not null
     and (select count(*) from storage.objects s where s.bucket_id = 'id-checks' and s.name like auth.uid()::text || '/%') < 12 $$;
-- photos of a check that waits can't be deleted; everything else may go
create or replace function public.identity_can_delete(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_verify() and not exists (select 1 from public.identity_checks c where c.status = 'pending' and (p_name = any(c.doc_paths) or p_name = c.selfie_path)) $$;
drop policy if exists "id checks insert" on storage.objects;
create policy "id checks insert" on storage.objects for insert to authenticated with check (bucket_id = 'id-checks' and public.identity_can_upload(name));
drop policy if exists "id checks read" on storage.objects;
create policy "id checks read" on storage.objects for select to authenticated using (bucket_id = 'id-checks' and public.can_verify());
drop policy if exists "id checks delete" on storage.objects;
create policy "id checks delete" on storage.objects for delete to authenticated using (bucket_id = 'id-checks' and public.identity_can_delete(name));

-- ═══ 3. send, look, decide ═════════════════════════════════════════════

create or replace function public.my_identity() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.identity_checks;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into c from public.identity_checks where user_id = auth.uid();
  return jsonb_build_object('state', public.identity_state(auth.uid()), 'role', public.identity_role(auth.uid()), 'submitted_at', c.submitted_at, 'decided_at', c.decided_at,
    'note', case when c.status in ('refused', 'none') then c.note end);
end $$;

create or replace function public.identity_submit(p_name text, p_country text, p_doc_type text, p_docs text[], p_selfie text, p_adult boolean) returns void
language plpgsql security definer set search_path = public as $$
declare c public.identity_checks; st text; p text; r record; nm text := left(trim(coalesce(p_name, '')), 120); ct text := left(trim(coalesce(p_country, '')), 60); me text := auth.uid()::text;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if public.identity_role(auth.uid()) is null then raise exception 'Only boosters and sellers verify their identity'; end if;
  insert into public.identity_checks(user_id, status) values (auth.uid(), 'none') on conflict (user_id) do nothing;
  select * into c from public.identity_checks where user_id = auth.uid() for update;
  st := public.identity_state(auth.uid());
  if st = 'pending' then raise exception 'You already sent your documents. An admin will answer soon'; end if;
  if st not in ('none', 'refused') then raise exception 'You don''t need to verify'; end if;
  if c.tries >= 5 and c.submitted_at > now() - interval '1 day' then raise exception 'You sent documents too often. Try again tomorrow, or contact us'; end if;
  if p_adult is not true then raise exception 'You must be 18 or older'; end if;
  if char_length(nm) < 4 or nm !~ '\s' then raise exception 'Write your full name as it is on the document'; end if;
  if char_length(ct) < 2 then raise exception 'Write your country'; end if;
  if p_doc_type is null or p_doc_type not in ('passport', 'id_card', 'driving_licence') then raise exception 'Pick the kind of document'; end if;
  if coalesce(cardinality(p_docs), 0) not between 1 and 2 then raise exception 'Add a photo of the front of your document (and the back, if it has one)'; end if;
  if p_selfie is null then raise exception 'Add a selfie with your document in your hand'; end if;
  foreach p in array p_docs || p_selfie loop
    if p is null or p !~ ('^' || me || '/(doc|selfie)/[A-Za-z0-9._-]{1,120}$') then raise exception 'That photo is not yours'; end if;
    if not exists (select 1 from storage.objects s where s.bucket_id = 'id-checks' and s.name = p) then raise exception 'Photo upload not found. Try again'; end if;
  end loop;
  update public.identity_checks set status = 'pending', real_name = nm, country = ct, doc_type = p_doc_type, doc_paths = p_docs, selfie_path = p_selfie,
    tries = case when c.submitted_at > now() - interval '1 day' then c.tries + 1 else 1 end, submitted_at = now(), decided_at = null, decided_by = null, decided_by_name = null, note = null
   where user_id = auth.uid();
  for r in select pr.user_id from public.platform_roles pr where pr.role = 'owner' or (pr.role = 'admin' and 'users' = any(pr.perms)) loop
    perform public.notify(r.user_id, 'identity_sent', 'Identity to check', 'A ' || public.identity_role(auth.uid()) || ' sent an ID and a selfie.', '/roles/?tab=verify', null);
  end loop;
end $$;

create or replace function public.identity_list() returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.can_verify() then raise exception 'You need the Members permission'; end if;
  return (with p as (
    select u.id, u.email, coalesce((select m.display_name from public.team_members m where m.user_id = u.id limit 1), (select s.display_name from public.sellers s where s.user_id = u.id), split_part(u.email, '@', 1)) as name,
           public.identity_role(u.id) as role, public.identity_state(u.id) as state, c.*
      from auth.users u left join public.identity_checks c on c.user_id = u.id
     where c.user_id is not null or exists (select 1 from public.team_members m where m.user_id = u.id) or exists (select 1 from public.sellers s where s.user_id = u.id)),
   j as (select p.*, jsonb_build_object('user_id', id, 'email', email, 'name', name, 'role', role, 'status', coalesce(status, 'none'), 'real_name', real_name, 'country', country, 'doc_type', doc_type,
           'submitted_at', submitted_at, 'decided_at', decided_at, 'by', decided_by_name, 'note', note, 'own', id = auth.uid()) as x from p)
  select jsonb_build_object('required', (select required from public.identity_settings where id = 1), 'can_switch', public.is_owner(),
    'pending', coalesce((select jsonb_agg(x order by submitted_at) from j where status = 'pending'), '[]'::jsonb),
    'missing', coalesce((select jsonb_agg(x order by name) from j where role is not null and coalesce(status, 'none') in ('none', 'refused') and state <> 'exempt'), '[]'::jsonb),
    'done', coalesce((select jsonb_agg(x order by decided_at desc nulls last, name) from (select * from j where status in ('verified', 'exempt') order by decided_at desc nulls last, name limit 200) d), '[]'::jsonb),
    -- photos nobody needs any more; the page deletes them
    'files_left', coalesce((select jsonb_agg(f.name) from (select s.name from storage.objects s
        where s.bucket_id = 'id-checks' and public.identity_can_delete(s.name)
          and (s.created_at < now() - interval '1 hour' or exists (select 1 from public.identity_checks c where c.user_id::text = split_part(s.name, '/', 1) and c.decided_at >= s.created_at)) limit 100) f), '[]'::jsonb)));
end $$;

-- the photos of one person who waits; every look is written down
create or replace function public.identity_open(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.identity_checks;
begin
  if not public.can_verify() then raise exception 'You need the Members permission'; end if;
  select * into c from public.identity_checks where user_id = p_user and status = 'pending';
  if not found then raise exception 'This person is not waiting for a check'; end if;
  if p_user = auth.uid() then raise exception 'Another admin has to check you'; end if;
  perform public.audit('identity.opened', 'user', p_user::text, null, null, null);
  return jsonb_build_object('docs', to_jsonb(c.doc_paths), 'selfie', c.selfie_path);
end $$;

-- returns the photos to delete
create or replace function public.identity_decide(p_user uuid, p_ok boolean, p_note text default null) returns text[]
language plpgsql security definer set search_path = public as $$
declare c public.identity_checks; n text := left(nullif(trim(coalesce(p_note, '')), ''), 500);
begin
  if not public.can_verify() then raise exception 'You need the Members permission'; end if;
  if p_user = auth.uid() then raise exception 'Another admin has to check you'; end if;
  if p_ok is null then raise exception 'Approve or refuse'; end if;
  select * into c from public.identity_checks where user_id = p_user for update;
  if not found or c.status <> 'pending' then raise exception 'This person is not waiting for a check'; end if;
  if not p_ok and (n is null or char_length(n) < 5) then raise exception 'Write why (at least 5 letters). The person reads it'; end if;
  update public.identity_checks set status = case when p_ok then 'verified' else 'refused' end, doc_paths = null, selfie_path = null,
    decided_at = now(), decided_by = auth.uid(), decided_by_name = public.chat_staff_name(), note = n where user_id = p_user;
  perform public.audit(case when p_ok then 'identity.verified' else 'identity.refused' end, 'user', p_user::text, null, null, n);
  perform public.notify(p_user, 'identity_answer', case when p_ok then 'You are verified' else 'Your documents were not accepted' end,
    case when p_ok then 'Thank you. You can take jobs and sell now.' else left(n, 200) || ' · Please send them again.' end, '/me/verify/', null);
  return c.doc_paths || c.selfie_path;
end $$;

-- asks somebody who is verified or exempt to verify (again)
create or replace function public.identity_ask(p_user uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare n text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if not public.can_verify() then raise exception 'You need the Members permission'; end if;
  if p_user = auth.uid() then raise exception 'Another admin has to ask you'; end if;
  if exists (select 1 from public.platform_roles where user_id = p_user and role = 'owner') then raise exception 'The owner does not verify'; end if;
  if n is null or char_length(n) < 5 then raise exception 'Write why (at least 5 letters). The person reads it'; end if;
  update public.identity_checks set status = 'none', note = n, decided_at = null, decided_by = null, decided_by_name = null where user_id = p_user and status in ('verified', 'exempt');
  if not found then raise exception 'This person has nothing to verify again'; end if;
  perform public.audit('identity.asked', 'user', p_user::text, null, null, n);
  perform public.notify(p_user, 'identity_needed', 'Please verify your identity', left(n, 200) || ' · Send your ID and a selfie to take new jobs.', '/me/verify/', null);
end $$;

create or replace function public.identity_require(p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Only the owner can switch the identity check on or off'; end if;
  if p_on is null then raise exception 'On or off'; end if;
  update public.identity_settings set required = p_on where id = 1;
  perform public.audit('identity.required', 'identity_settings', '1', null, jsonb_build_object('required', p_on), null);
end $$;

-- a new booster or seller is told what to do
create or replace function public.identity_welcome() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    if public.identity_state(new.user_id) in ('none', 'refused') then
      perform public.notify(new.user_id, 'identity_needed', 'Please verify your identity', 'Send your ID and a selfie once. After an admin approved them you can start.', '/me/verify/', null); end if;
  exception when others then null;   -- a message must never block joining
  end;
  return null;
end $$;
drop trigger if exists identity_welcome on public.team_members;
create trigger identity_welcome after insert on public.team_members for each row execute function public.identity_welcome();
drop trigger if exists identity_welcome on public.sellers;
create trigger identity_welcome after insert on public.sellers for each row execute function public.identity_welcome();

-- ═══ 4. no job, link or offer without it ═══════════════════════════════

-- every way an order can get a booster ends in this one change
create or replace function public.orders_identity_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'market' and public.jwt_claim('role') is not null and not public.identity_ok(new.assigned_to) then
    raise exception 'This booster is not verified yet (ID and selfie). See Members, Verification'; end if;
  return new;
end $$;
drop trigger if exists orders_identity_guard on public.orders;
create trigger orders_identity_guard before update of assigned_to on public.orders for each row
  when (new.assigned_to is not null and new.assigned_to is distinct from old.assigned_to) execute function public.orders_identity_guard();

create or replace function public.custom_offer_create(p_title text, p_description text, p_game text, p_price numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.custom_offers;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if public.is_suspended() then raise exception 'This account is suspended'; end if;
  if not exists (select 1 from public.team_members where user_id = auth.uid() and role = 'booster') then raise exception 'Only boosters can make custom links'; end if;
  if not public.identity_ok(auth.uid()) then raise exception 'Verify your identity first: send your ID and a selfie once'; end if;   -- 52
  if char_length(trim(coalesce(p_title, ''))) < 3 or char_length(p_title) > 120 then raise exception 'Give the service a title (3 to 120 letters)'; end if;
  if char_length(coalesce(p_description, '')) > 2000 or char_length(coalesce(p_game, '')) > 120 then raise exception 'Some text is too long'; end if;
  if p_price is null or p_price < 1 or p_price > 5000 then raise exception 'The price must be between $1 and $5000'; end if;
  if (select count(*) from public.custom_offers where booster_id = auth.uid() and status = 'open' and expires_at > now()) >= 20 then
    raise exception 'You have 20 open links. Cancel one first'; end if;
  insert into public.custom_offers(booster_id, title, description, game, price)
    values (auth.uid(), trim(p_title), nullif(trim(p_description), ''), nullif(trim(p_game), ''), round(p_price, 2)) returning * into o;
  return jsonb_build_object('id', o.id, 'token', o.token, 'expires_at', o.expires_at);
end $$;

create or replace function public.seller_save_listing(p_id uuid, p_category uuid, p_title text, p_description text, p_price numeric, p_stock int,
  p_min_qty int default 1, p_max_qty int default null, p_delivery_minutes int default null, p_region text default null, p_status text default 'active') returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.market_listings; v uuid;
begin
  if (public.my_seller_row()).user_id is null then raise exception 'Only active sellers can list offers'; end if;
  if not exists (select 1 from public.market_categories c join public.market_games g on g.slug = c.game where c.id = p_category and c.active and g.active) then
    raise exception 'Pick a game and category'; end if;
  if char_length(trim(coalesce(p_title, ''))) not between 3 and 120 then raise exception 'The title needs 3 to 120 characters'; end if;
  if char_length(coalesce(p_description, '')) > 3000 then raise exception 'The description is too long'; end if;
  if p_price is null or p_price <= 0 or p_price > 100000 then raise exception 'Set a price above 0'; end if;
  if p_stock is null or p_stock < 0 or p_stock > 1000000 then raise exception 'Stock must be 0 or more'; end if;
  if coalesce(p_min_qty, 1) < 1 or (p_max_qty is not null and p_max_qty < coalesce(p_min_qty, 1)) then raise exception 'Check the minimum and maximum quantity'; end if;
  if p_delivery_minutes is not null and p_delivery_minutes not between 1 and 43200 then raise exception 'Delivery time must be between 1 minute and 30 days'; end if;
  if p_status not in ('active', 'paused') then raise exception 'An offer is active or paused'; end if;
  if (select count(*) from public.market_listings where seller_id = auth.uid() and status <> 'removed') >= 500 and p_id is null then raise exception 'You have too many offers. Remove some first'; end if;
  if p_status = 'active' and not public.identity_ok(auth.uid()) then   -- 52
    raise exception 'Verify your identity first (ID and selfie). Until then you can save the offer as paused'; end if;
  if p_id is null then
    insert into public.market_listings(seller_id, category_id, title, description, price, stock, min_qty, max_qty, delivery_minutes, region, status)
      values (auth.uid(), p_category, trim(p_title), nullif(trim(p_description), ''), round(p_price, 2), p_stock, coalesce(p_min_qty, 1), p_max_qty,
              p_delivery_minutes, nullif(left(trim(p_region), 30), ''), p_status) returning id into v;
  else
    select * into l from public.market_listings where id = p_id and seller_id = auth.uid() and status <> 'removed' for update;
    if not found then raise exception 'Offer not found'; end if;
    update public.market_listings set category_id = p_category, title = trim(p_title), description = nullif(trim(p_description), ''), price = round(p_price, 2),
      stock = p_stock, min_qty = coalesce(p_min_qty, 1), max_qty = p_max_qty, delivery_minutes = p_delivery_minutes, region = nullif(left(trim(p_region), 30), ''),
      -- an offer an admin hid stays hidden until an admin shows it again
      status = case when l.status = 'hidden' then 'hidden' else p_status end, updated_at = now()
    where id = p_id returning id into v;
  end if;
  return v;
end $$;

create or replace function public.market_listing_live(l public.market_listings) returns boolean
language sql stable security definer set search_path = public as $$
  select l.status = 'active' and l.stock > 0
     and exists (select 1 from public.sellers s where s.user_id = l.seller_id and s.status = 'active' and not public.is_suspended(s.user_id))
     and public.identity_ok(l.seller_id)   -- 52
     and exists (select 1 from public.market_categories c join public.market_games g on g.slug = c.game
                 where c.id = l.category_id and c.active and g.active) $$;

-- ═══ 5. Legendary first ════════════════════════════════════════════════

-- until when only Legendary boosters see this job; null = it is open for everybody
create or replace function public.job_first_until(o public.orders) returns timestamptz
language sql stable security definer set search_path = public as $$
  select x.t from (select o.paid_at + make_interval(mins => s.first_access_minutes) as t from public.job_settings s where s.id = 1 and s.first_access_minutes > 0) x
   where x.t > now() and exists (select 1 from public.booster_ranks b join public.booster_profiles p on p.user_id = b.user_id
     where b.rank = 'legendary' and b.user_id is distinct from o.client_id and public.job_member(o, b.user_id) and public.job_game_ok(p.games, o)
       and public.identity_ok(b.user_id) and public.job_active_count(b.user_id) < public.job_max_for(b.user_id)) $$;

create or replace function public.job_apply_problem(o public.orders, p_user uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare g text[]; n int; mx int;
begin
  if p_user is null then return 'Sign in first'; end if;
  if public.is_suspended(p_user) then return 'This account is suspended'; end if;
  if not public.identity_ok(p_user) then return 'Verify your identity first: send your ID and a selfie once'; end if;   -- 52
  if o.kind = 'market' then return 'Marketplace orders are delivered by their seller'; end if;
  if o.client_id = p_user then return 'You placed this order, so you can''t take it as a job'; end if;   -- 46
  if not public.job_member(o, p_user) then return 'Only approved boosters of the team can take this job'; end if;
  if not public.job_is_open(o) then return 'This job is no longer open'; end if;
  if public.booster_rank_of(p_user) <> 'legendary' and public.job_first_until(o) is not null then   -- 52
    return 'Legendary boosters get new jobs first. This one opens for you in a few minutes'; end if;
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

create or replace function public.job_board() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); g text[]; n int; mx int;
begin
  perform public.job_booster_check();
  select games into g from public.booster_profiles where user_id = uid;
  n := public.job_active_count(uid); mx := public.job_max_for(uid);
  return jsonb_build_object('mode', public.job_mode_for(uid), 'games', to_jsonb(coalesce(g, '{}')), 'active', n, 'max', mx,
    'rank', public.booster_rank_of(uid), 'first_minutes', (select first_access_minutes from public.job_settings where id = 1), 'identity', public.identity_state(uid),   -- 52
    'jobs', coalesce((select jsonb_agg(public.job_public(o) || jsonb_build_object(
        'applicants', (select count(*) from public.order_applications a where a.order_id = o.id and a.status = 'applied'),
        'application_id', (select a.id from public.order_applications a where a.order_id = o.id and a.booster_id = uid and a.status = 'applied'),
        'first_until', public.job_first_until(o),
        'problem', public.job_apply_problem(o, uid)) order by o.created_at)
      from public.orders o
     where o.status = 'pending' and o.assigned_to is null and public.job_is_open(o) and public.job_member(o, uid)
       and public.job_game_ok(g, o)
       and (public.booster_rank_of(uid) = 'legendary' or public.job_first_until(o) is null)), '[]'::jsonb));
end $$;

create or replace function public.orders_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare later timestamptz; r record; g text[]; gm text := coalesce(nullif(new.game_name, ''), nullif(new.game, ''), 'a custom request'); jr text := public.job_ref(new.id);
begin
  begin
    if new.kind = 'market' or new.stage is null then return null; end if;
    if new.stage not in ('open', 'applied') then   -- 52: taken before the others were told
      delete from public.notifications where order_id = new.id and kind = 'job_open' and created_at > now(); end if;
    if new.stage = 'open' and coalesce(old.stage, '') not in ('open', 'applied') and public.job_is_open(new) then
      later := public.job_first_until(new);   -- 52: Legendary boosters hear about it first
      for r in select distinct m.user_id, bp.games from public.team_members m join public.booster_profiles bp on bp.user_id = m.user_id
                where m.team_id in (new.team_id, new.fulfil_team) loop
        if public.job_member(new, r.user_id) and public.job_game_ok(r.games, new) then
          if later is not null and public.booster_rank_of(r.user_id) <> 'legendary' then
            insert into public.notifications(user_id, kind, title, body, link, order_id, created_at)
              select r.user_id, 'job_open', left('New job: ' || gm, 120), 'Job ' || jr || ' is open. Apply from the job board.', '/jobs/', new.id, later where not public.is_suspended(r.user_id);
            continue;
          end if;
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

create or replace function public.my_notifications(p_limit int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); lim int := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  if uid is null then return jsonb_build_object('unread', 0, 'items', '[]'::jsonb); end if;
  return jsonb_build_object(
    'unread', (select count(*) from public.notifications where user_id = uid and read_at is null and created_at <= now()),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'link', n.link,
                'created_at', n.created_at, 'read', n.read_at is not null) order by n.created_at desc)
              from (select * from public.notifications where user_id = uid and created_at <= now() order by created_at desc limit lim) n), '[]'::jsonb));
end $$;

create or replace function public.notifications_read(p_ids uuid[] default null) returns integer
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); n int;
begin
  if uid is null then raise exception 'Sign in first'; end if;
  update public.notifications set read_at = now()
   where user_id = uid and read_at is null and created_at <= now() and (p_ids is null or cardinality(p_ids) = 0 or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.job_settings_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return (select jsonb_build_object('assignment_mode', s.assignment_mode, 'max_active_jobs', s.max_active_jobs, 'updated_at', s.updated_at, 'protection_days', s.protection_days, 'first_access_minutes', s.first_access_minutes,
                                    'can_edit', public.has_perm('settings'))
            from public.job_settings s where s.id = 1);
end $$;

create or replace function public.job_first_access_save(p_minutes int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('settings') then raise exception 'You need the Settings permission'; end if;
  if p_minutes is null or p_minutes not between 0 and 120 then raise exception 'First access must be 0 to 120 minutes'; end if;
  select to_jsonb(s) into before from public.job_settings s where id = 1;
  update public.job_settings set first_access_minutes = p_minutes, updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('job_settings', 'job_settings', '1', before, (select to_jsonb(s) from public.job_settings s where id = 1));
  return public.job_settings_get();
end $$;

revoke all on function public.identity_state(uuid), public.identity_ok(uuid), public.identity_role(uuid), public.identity_welcome(), public.orders_identity_guard(),
  public.job_first_until(public.orders) from public, anon, authenticated;
revoke all on function public.can_verify(), public.identity_can_upload(text), public.identity_can_delete(text), public.my_identity(), public.identity_submit(text, text, text, text[], text, boolean),
  public.identity_list(), public.identity_open(uuid), public.identity_decide(uuid, boolean, text), public.identity_ask(uuid, text), public.identity_require(boolean),
  public.job_first_access_save(int) from public, anon;
grant execute on function public.can_verify(), public.identity_can_upload(text), public.identity_can_delete(text), public.my_identity(), public.identity_submit(text, text, text, text[], text, boolean),
  public.identity_list(), public.identity_open(uuid), public.identity_decide(uuid, boolean, text), public.identity_ask(uuid, text), public.identity_require(boolean),
  public.job_first_access_save(int) to authenticated;

notify pgrst, 'reload schema';

select '52 ready: identity check for new boosters and sellers (' || (select count(*) from public.identity_checks where status = 'exempt') || ' people exempt), Legendary first for '
  || (select first_access_minutes from public.job_settings where id = 1) || ' minutes' as result;

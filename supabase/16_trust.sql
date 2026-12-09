-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
-- v8 Phase 6A: trust. Verified reviews, public team and booster profiles, disputes, legal pages.
--   • reviews: written by the client of a completed order (verified), or made by an admin from a chat or by hand.
--     Published / pending / hidden / removed (never deleted from the website: "removed" can be restored).
--     Admins moderate and reply; team leaders reply to and highlight their own team's reviews. Averages in SQL.
--   • booster_profiles: each booster's public page (photo, banner, bio, games, gallery, views). Stats and
--     ratings come from orders and reviews, never typed by hand.
--   • teams: banner, gallery and views for the team page; leaders edit their own team's page.
--   • disputes: the client opens one from the order → a Support inbox chat with the order attached →
--     staff resolve it (full refund, partial refund, redo, reject). The amount waits for the ledger (Phase 7).
--   • pages: legal pages and the House Guarantee as admin-editable items (kind 'page').
-- Safe to run more than once. Run after 15_chat_menu_bot.sql.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$ begin
  if to_regprocedure('public.has_perm(text)') is null or to_regclass('public.chat_threads') is null or to_regprocedure('public.chat_bot(uuid,text)') is null then
    raise exception 'Run 10_roles.sql, 14_support_chat.sql and 15_chat_menu_bot.sql first';
  end if;
end $$;

-- ═══ 1. settings ═════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.trust_settings (
  id            int primary key default 1 check (id = 1),
  review_hold   boolean not null default false,                                   -- new client reviews wait for approval
  review_days   int not null default 90 check (review_days between 1 and 3650),  -- how long after completion a review can be written
  dispute_days  int not null default 14 check (dispute_days between 1 and 365),  -- how long after completion a dispute can be opened
  updated_at    timestamptz not null default now(),
  updated_by    uuid
);
insert into public.trust_settings(id) values (1) on conflict (id) do nothing;
alter table public.trust_settings enable row level security;
drop policy if exists "trust settings read" on public.trust_settings;
create policy "trust settings read" on public.trust_settings for select using (true);   -- no secrets: windows and the hold switch
revoke all on public.trust_settings from anon, authenticated; grant select on public.trust_settings to anon, authenticated;

-- a new item kind: 'page' (legal pages, the House Guarantee). Pages are content (like reviews and FAQ).
alter table public.items drop constraint if exists items_kind_check;
alter table public.items add constraint items_kind_check check (kind in ('site', 'game', 'category', 'service', 'member', 'review', 'faq', 'page'));
create or replace function public.item_perm(k text) returns text language sql immutable as $$
  select case when k in ('site', 'profile', 'review', 'faq', 'member', 'page') then 'content' else 'catalog' end $$;

-- ═══ 2. profiles ═════════════════════════════════════════════════════════════════════════════════════════
alter table public.teams add column if not exists banner text;
alter table public.teams add column if not exists gallery text[] not null default '{}';
alter table public.teams add column if not exists views bigint not null default 0;

create table if not exists public.booster_profiles (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  slug        text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$'),
  display_name text not null check (char_length(display_name) between 1 and 60),
  avatar      text check (avatar is null or char_length(avatar) <= 500),
  banner      text check (banner is null or char_length(banner) <= 500),
  bio         text not null default '' check (char_length(bio) <= 2000),
  games       text[] not null default '{}',
  roles       text not null default '' check (char_length(roles) <= 200),        -- classes / roles they play
  rank        text not null default '' check (char_length(rank) <= 120),
  region      text not null default '' check (char_length(region) <= 60),
  gallery     text[] not null default '{}',                                        -- picture / video links
  visible     boolean not null default true,
  views       bigint not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
alter table public.booster_profiles enable row level security;
drop policy if exists "booster profiles public read" on public.booster_profiles;
create policy "booster profiles public read" on public.booster_profiles for select
  using (visible and exists (select 1 from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = booster_profiles.user_id and (t.listed or t.type = 'solo')));
drop policy if exists "booster profiles own or staff read" on public.booster_profiles;
create policy "booster profiles own or staff read" on public.booster_profiles for select
  using (user_id = auth.uid() or public.has_perm('teams') or public.has_perm('users')
         or exists (select 1 from public.team_members m where m.user_id = booster_profiles.user_id and public.is_team_admin(m.team_id)));
-- read through booster_profile / boosters_public / team_profile (which leave out the user id); written by save_my_booster_profile
revoke all on public.booster_profiles from anon, authenticated;

-- one counted view per visitor (hashed IP) per profile per day
create table if not exists public.profile_hits (
  kind text not null check (kind in ('team', 'booster')), ref uuid not null, ip_hash text not null, day date not null default current_date,
  primary key (kind, ref, ip_hash, day));
alter table public.profile_hits enable row level security;   -- no policies: only profile_view writes it
revoke all on public.profile_hits from anon, authenticated;

-- ═══ 3. reviews ══════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.reviews (
  id             uuid primary key default gen_random_uuid(),
  source         text not null check (source in ('order', 'chat', 'admin', 'import')),
  order_id       uuid references public.orders(id) on delete set null,
  chat_thread_id uuid references public.chat_threads(id) on delete set null,
  client_id      uuid references auth.users(id) on delete set null,
  author_name    text not null check (char_length(author_name) between 1 and 60),
  rating         int not null check (rating between 1 and 5),
  body           text not null check (char_length(body) between 1 and 2000),
  game           text check (game is null or char_length(game) <= 80),
  service_id     uuid,
  service_title  text check (service_title is null or char_length(service_title) <= 160),
  team_id        uuid references public.teams(id) on delete set null,
  booster_id     uuid references auth.users(id) on delete set null,
  verified       boolean not null default false,       -- written by the client of a completed order
  status         text not null default 'published' check (status in ('pending', 'published', 'hidden', 'removed')),
  featured_home  boolean not null default false,       -- shown first on the homepage (admins)
  featured_team  boolean not null default false,       -- highlighted on the team page (team leaders)
  reply          text check (reply is null or char_length(reply) <= 1000),
  reply_by       text,
  reply_at       timestamptz,
  import_key     text unique,                          -- the old homepage review (items.id) it was copied from
  created_by     uuid,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create unique index if not exists reviews_one_per_order on public.reviews(order_id) where source = 'order' and order_id is not null;
create index if not exists reviews_team on public.reviews(team_id, status);
create index if not exists reviews_booster on public.reviews(booster_id, status);
alter table public.reviews enable row level security;
drop policy if exists "reviews public read" on public.reviews;
create policy "reviews public read" on public.reviews for select using (status = 'published');
drop policy if exists "reviews own read" on public.reviews;
create policy "reviews own read" on public.reviews for select using (client_id is not null and client_id = auth.uid());
drop policy if exists "reviews staff read" on public.reviews;
create policy "reviews staff read" on public.reviews for select using (public.has_perm('content') or (team_id is not null and public.is_team_admin(team_id)));
-- read through reviews_public / team_profile / booster_profile / reviews_admin, which never return client_id
revoke all on public.reviews from anon, authenticated;

-- copy the old homepage reviews (items kind 'review') once
insert into public.reviews(source, author_name, rating, body, game, service_title, status, import_key, created_at)
select 'import', left(coalesce(nullif(trim(i.data->>'author'), ''), 'Customer'), 60),
       least(5, greatest(1, coalesce(nullif(regexp_replace(coalesce(i.data->>'rating', ''), '[^0-9]', '', 'g'), '')::int, 5))),
       left(coalesce(nullif(trim(i.data->>'text'), ''), '★'), 2000), left(nullif(trim(i.data->>'game'), ''), 80), left(nullif(trim(i.data->>'service'), ''), 160),
       case when i.visible then 'published' else 'hidden' end, i.id::text, i.created_at
  from public.items i where i.kind = 'review'
on conflict (import_key) do nothing;

-- ═══ 4. disputes ═════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.disputes (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references public.orders(id) on delete cascade,
  client_id    uuid references auth.users(id) on delete set null,
  thread_id    uuid references public.chat_threads(id) on delete set null,
  reason       text not null check (reason in ('not_started', 'not_finished', 'not_as_described', 'account_problem', 'payment', 'other')),
  details      text not null check (char_length(details) between 1 and 2000),
  status       text not null default 'open' check (status in ('open', 'resolved', 'rejected')),
  resolution   text check (resolution in ('full_refund', 'partial_refund', 'redo', 'reject')),
  amount       numeric check (amount is null or amount >= 0),     -- refund amount (for the ledger, Phase 7)
  note         text check (note is null or char_length(note) <= 1000),
  resolved_by  uuid,
  resolved_name text,
  resolved_at  timestamptz,
  ledger_done  boolean not null default false,                      -- Phase 7 books the amount and sets this
  created_at   timestamptz not null default now()
);
create unique index if not exists disputes_one_open on public.disputes(order_id) where status = 'open';
alter table public.disputes enable row level security;
drop policy if exists "disputes own read" on public.disputes;
create policy "disputes own read" on public.disputes for select using (client_id is not null and client_id = auth.uid());
drop policy if exists "disputes staff read" on public.disputes;
create policy "disputes staff read" on public.disputes for select using (public.has_perm('orders') or public.has_perm('payments') or public.has_perm('chat')
  or exists (select 1 from public.orders o where o.id = disputes.order_id and public.is_team_admin(coalesce(o.fulfil_team, o.team_id))));
-- read through track_order (the client) and disputes_admin (staff)
revoke all on public.disputes from anon, authenticated;

-- ═══ 5. helpers ══════════════════════════════════════════════════════════════════════════════════════════
-- "Gina Lopez" → "Gina L."
create or replace function public.short_name(p text) returns text language sql immutable as $$
  select left(case when array_length(regexp_split_to_array(trim(coalesce(p, '')), '\s+'), 1) > 1
    then split_part(trim(p), ' ', 1) || ' ' || upper(left(regexp_replace(trim(p), '^\S+\s+', ''), 1)) || '.'
    else coalesce(nullif(trim(p), ''), 'Customer') end, 60) $$;

-- may the caller act as the client of this order? (signed in as its client; or, for a guest order, holding its code)
create or replace function public.order_client_ok(o public.orders) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(case when o.client_id is not null then o.client_id = auth.uid() else true end, false) $$;

create or replace function public.slugify(p text) returns text language sql immutable as $$
  select left(trim(both '-' from regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', '-', 'g')), 40) $$;

-- a review as the public sees it (never the client id, e-mail or order code)
create or replace function public.review_json(r public.reviews) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'rating', r.rating, 'body', r.body, 'author', r.author_name, 'game', r.game, 'service_id', r.service_id, 'service', r.service_title,
    'team', (select jsonb_build_object('slug', t.slug, 'name', t.name) from public.teams t where t.id = r.team_id and (t.listed or t.type = 'solo')),
    'booster', (select jsonb_build_object('slug', b.slug, 'name', b.display_name) from public.booster_profiles b where b.user_id = r.booster_id and b.visible),
    'verified', r.verified, 'source', r.source, 'featured_home', r.featured_home, 'featured_team', r.featured_team,
    'reply', r.reply, 'reply_by', r.reply_by, 'reply_at', r.reply_at, 'at', r.created_at) $$;

-- ═══ 6. public reads ═════════════════════════════════════════════════════════════════════════════════════
-- published reviews (newest first; homepage-featured first) and the averages, all from SQL
create or replace function public.reviews_public(p_limit int default 200) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'items', coalesce((select jsonb_agg(public.review_json(r) order by r.featured_home desc, r.created_at desc)
                        from (select * from public.reviews where status = 'published' order by featured_home desc, created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) r), '[]'::jsonb),
    'site', (select jsonb_build_object('avg', round(avg(rating)::numeric, 2), 'count', count(*), 'verified', count(*) filter (where verified)) from public.reviews where status = 'published'),
    'teams', coalesce((select jsonb_object_agg(team_id, jsonb_build_object('avg', a, 'count', n)) from (
               select team_id, round(avg(rating)::numeric, 2) a, count(*) n from public.reviews where status = 'published' and team_id is not null group by team_id) x), '{}'::jsonb)) $$;

-- shared stats for a set of orders
create or replace function public.orders_stats(p_ids uuid[]) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'completed', count(*) filter (where o.status = 'completed'),
    'avg_hours', round((avg(extract(epoch from (o.completed_at - o.created_at)) / 3600.0) filter (where o.status = 'completed' and o.completed_at is not null))::numeric, 1),
    'response_minutes', round((avg(extract(epoch from (fe.at - o.created_at)) / 60.0) filter (where fe.at is not null))::numeric, 0))
  from public.orders o
  left join lateral (select min(e.at) as at from public.order_events e where e.order_id = o.id and e.kind in ('status', 'assigned') and e.at > o.created_at) fe on true
  where o.id = any(p_ids) $$;

create or replace function public.team_profile(p_slug text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t public.teams; ids uuid[];
begin
  select * into t from public.teams where slug = lower(trim(p_slug));
  if not found or not (t.listed or t.type = 'solo' or public.is_team_staff(t.id) or public.has_perm('teams')) then return null; end if;
  select coalesce(array_agg(id), '{}') into ids from public.orders where coalesce(fulfil_team, team_id) = t.id and not coalesce(imported, false);
  return jsonb_build_object(
    'team', jsonb_build_object('id', t.id, 'slug', t.slug, 'name', t.name, 'type', t.type, 'tagline', t.tagline, 'description', t.description, 'logo', t.logo, 'banner', t.banner,
      'gallery', to_jsonb(t.gallery), 'games', to_jsonb(t.games), 'discord_invite', t.discord_invite, 'listed', t.listed, 'views', t.views, 'is_host', t.is_host),
    'members', coalesce((select jsonb_agg(jsonb_build_object('slug', b.slug, 'name', b.display_name, 'avatar', b.avatar, 'roles', b.roles, 'games', to_jsonb(b.games),
                  'leader', m.role in ('owner', 'admin')) order by (m.role in ('owner', 'admin')) desc, b.display_name)
                 from public.team_members m join public.booster_profiles b on b.user_id = m.user_id and b.visible where m.team_id = t.id), '[]'::jsonb),
    'stats', public.orders_stats(ids),
    'rating', (select jsonb_build_object('avg', round(avg(rating)::numeric, 2), 'count', count(*)) from public.reviews where team_id = t.id and status = 'published'),
    'reviews', coalesce((select jsonb_agg(public.review_json(r) order by r.featured_team desc, r.created_at desc)
                 from (select * from public.reviews where team_id = t.id and status = 'published' order by featured_team desc, created_at desc limit 60) r), '[]'::jsonb),
    'can_edit', public.is_team_admin(t.id) or public.has_perm('teams'));
end $$;

create or replace function public.booster_profile(p_slug text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b public.booster_profiles; ids uuid[];
begin
  select * into b from public.booster_profiles where slug = lower(trim(p_slug));
  if not found then return null; end if;
  if not (b.visible and exists (select 1 from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = b.user_id and (t.listed or t.type = 'solo')))
     and not coalesce(b.user_id = auth.uid() or public.has_perm('teams') or public.has_perm('users'), false) then return null; end if;   -- coalesce: auth.uid() is null for visitors
  select coalesce(array_agg(distinct o.id), '{}') into ids from public.orders o
   where not coalesce(o.imported, false) and (o.assigned_to = b.user_id or exists (select 1 from public.order_shares s where s.order_id = o.id and s.booster_id = b.user_id));
  return jsonb_build_object(
    'booster', jsonb_build_object('slug', b.slug, 'name', b.display_name, 'avatar', b.avatar, 'banner', b.banner, 'bio', b.bio, 'games', to_jsonb(b.games), 'roles', b.roles,
      'rank', b.rank, 'region', b.region, 'gallery', to_jsonb(b.gallery), 'views', b.views, 'visible', b.visible, 'since', b.created_at),
    'teams', coalesce((select jsonb_agg(jsonb_build_object('slug', t.slug, 'name', t.name, 'type', t.type, 'logo', t.logo, 'leader', m.role in ('owner', 'admin')))
               from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = b.user_id and (t.listed or t.type = 'solo')), '[]'::jsonb),
    'stats', public.orders_stats(ids),
    'rating', (select jsonb_build_object('avg', round(avg(rating)::numeric, 2), 'count', count(*)) from public.reviews where booster_id = b.user_id and status = 'published'),
    'reviews', coalesce((select jsonb_agg(public.review_json(r) order by r.created_at desc)
                 from (select * from public.reviews where booster_id = b.user_id and status = 'published' order by created_at desc limit 60) r), '[]'::jsonb),
    'mine', coalesce(b.user_id = auth.uid(), false));
end $$;

-- every visible booster (for the "Our boosters" list and the review pickers)
create or replace function public.boosters_public() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('slug', b.slug, 'name', b.display_name, 'avatar', b.avatar, 'games', to_jsonb(b.games), 'roles', b.roles,
           'teams', (select jsonb_agg(t.slug) from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = b.user_id and (t.listed or t.type = 'solo')),
           'rating', (select round(avg(rating)::numeric, 2) from public.reviews r where r.booster_id = b.user_id and r.status = 'published'),
           'reviews', (select count(*) from public.reviews r where r.booster_id = b.user_id and r.status = 'published')) order by b.display_name), '[]'::jsonb)
  from public.booster_profiles b
  where b.visible and exists (select 1 from public.team_members m join public.teams t on t.id = m.team_id where m.user_id = b.user_id and (t.listed or t.type = 'solo')) $$;

-- count a profile view (once per visitor per day)
create or replace function public.profile_view(p_kind text, p_slug text) returns void language plpgsql security definer set search_path = public as $$
declare ref uuid; ip text := coalesce(public.chat_req_ip(), public.chat_hash(coalesce(auth.uid()::text, 'anon'))); n int;
begin
  if p_kind = 'team' then select id into ref from public.teams where slug = lower(trim(p_slug)) and (listed or type = 'solo');
  elsif p_kind = 'booster' then select user_id into ref from public.booster_profiles where slug = lower(trim(p_slug)) and visible;
  else return; end if;
  if ref is null then return; end if;
  delete from public.profile_hits where day < current_date - 2;
  insert into public.profile_hits(kind, ref, ip_hash) values (p_kind, ref, ip) on conflict do nothing;
  get diagnostics n = row_count;
  if n = 0 then return; end if;
  if p_kind = 'team' then update public.teams set views = views + 1 where id = ref;
  else update public.booster_profiles set views = views + 1 where user_id = ref; end if;
end $$;

-- ═══ 7. profile editing ══════════════════════════════════════════════════════════════════════════════════
create or replace function public.my_booster_profile() returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
declare b public.booster_profiles;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not exists (select 1 from public.team_members where user_id = auth.uid()) then return jsonb_build_object('allowed', false); end if;
  select * into b from public.booster_profiles where user_id = auth.uid();
  return jsonb_build_object('allowed', true, 'profile', case when b.user_id is null then null else to_jsonb(b) - 'user_id' end,
    -- the team's name for this booster first: the profile name may still be the e-mail prefix (04_accounts.sql)
    'suggested_name', coalesce((select nullif(trim(display_name), '') from public.team_members where user_id = auth.uid() order by created_at limit 1),
                               (select nullif(trim(display_name), '') from public.profiles where user_id = auth.uid())));
end $$;

create or replace function public.save_my_booster_profile(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare b public.booster_profiles; nm text := left(trim(coalesce(p->>'display_name', '')), 60); sl text; x text; gal text[]; urls_ok boolean;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not exists (select 1 from public.team_members where user_id = auth.uid()) then raise exception 'Only boosters and team members have a public profile'; end if;
  if nm = '' then raise exception 'Write the name clients will see'; end if;
  sl := public.slugify(coalesce(nullif(trim(p->>'slug'), ''), nm));
  if char_length(sl) < 3 then sl := sl || '-' || left(replace(auth.uid()::text, '-', ''), 6); end if;
  if exists (select 1 from public.booster_profiles where slug = sl and user_id <> auth.uid()) or exists (select 1 from public.teams where slug = sl) then
    raise exception 'The link name "%" is taken. Pick another one', sl; end if;
  gal := array(select left(trim(g), 500) from jsonb_array_elements_text(coalesce(p->'gallery', '[]')) g where trim(g) <> '' limit 12);
  -- only https:// links (or our own storage paths) for pictures
  foreach x in array gal || array[coalesce(nullif(trim(p->>'avatar'), ''), 'https://x'), coalesce(nullif(trim(p->>'banner'), ''), 'https://x')] loop
    if x !~* '^https://' then raise exception 'Pictures must be https:// links'; end if;
  end loop;
  insert into public.booster_profiles as bp(user_id, slug, display_name, avatar, banner, bio, games, roles, rank, region, gallery, visible)
  values (auth.uid(), sl, nm, nullif(trim(p->>'avatar'), ''), nullif(trim(p->>'banner'), ''), left(coalesce(p->>'bio', ''), 2000),
          array(select left(trim(g), 60) from jsonb_array_elements_text(coalesce(p->'games', '[]')) g where trim(g) <> '' limit 20),
          left(coalesce(p->>'roles', ''), 200), left(coalesce(p->>'rank', ''), 120), left(coalesce(p->>'region', ''), 60), gal, coalesce((p->>'visible')::boolean, true))
  on conflict (user_id) do update set slug = excluded.slug, display_name = excluded.display_name, avatar = excluded.avatar, banner = excluded.banner, bio = excluded.bio,
    games = excluded.games, roles = excluded.roles, rank = excluded.rank, region = excluded.region, gallery = excluded.gallery, visible = excluded.visible, updated_at = now()
  returning * into b;
  return to_jsonb(b) - 'user_id';
end $$;

-- staff can hide a booster's page (e.g. a bad picture)
create or replace function public.set_booster_profile_visible(p_slug text, p_visible boolean) returns void language plpgsql security definer set search_path = public as $$
declare b public.booster_profiles;
begin
  select * into b from public.booster_profiles where slug = lower(trim(p_slug));
  if not found then raise exception 'Profile not found'; end if;
  if not (public.has_perm('teams') or public.has_perm('users') or exists (select 1 from public.team_members m where m.user_id = b.user_id and public.is_team_admin(m.team_id))) then
    raise exception 'Not allowed'; end if;
  update public.booster_profiles set visible = p_visible, updated_at = now() where user_id = b.user_id;
  perform public.audit('booster_profile_visible', 'booster_profiles', b.slug, jsonb_build_object('visible', b.visible), jsonb_build_object('visible', p_visible));
end $$;

-- team leaders edit their own team's page (names, games, listing and money stay with save_team / the Teams permission)
create or replace function public.save_team_profile(p_team uuid, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare t public.teams; gal text[]; x text;
begin
  select * into t from public.teams where id = p_team;
  if not found then raise exception 'Team not found'; end if;
  if not (public.is_team_admin(p_team) or public.has_perm('teams')) then raise exception 'Only the team leader can edit this page'; end if;
  gal := array(select left(trim(g), 500) from jsonb_array_elements_text(coalesce(p->'gallery', to_jsonb(t.gallery))) g where trim(g) <> '' limit 12);
  foreach x in array gal || array[coalesce(nullif(trim(p->>'banner'), ''), 'https://x')] loop
    if x !~* '^https://' then raise exception 'Pictures must be https:// links'; end if;
  end loop;
  update public.teams set tagline = case when p ? 'tagline' then left(nullif(trim(p->>'tagline'), ''), 160) else tagline end,
    description = case when p ? 'description' then left(nullif(trim(p->>'description'), ''), 3000) else description end,
    logo = case when p ? 'logo' then left(nullif(trim(p->>'logo'), ''), 500) else logo end,
    banner = case when p ? 'banner' then left(nullif(trim(p->>'banner'), ''), 500) else banner end,
    discord_invite = case when p ? 'discord_invite' then left(nullif(trim(p->>'discord_invite'), ''), 300) else discord_invite end,
    gallery = gal where id = p_team;
  perform public.audit('team_profile', 'teams', p_team::text, null, p);
end $$;

-- ═══ 8. writing reviews ══════════════════════════════════════════════════════════════════════════════════
-- the client of a completed order (signed in, or a guest with the order code)
create or replace function public.submit_review(p_code text, p_rating int, p_body text, p_booster text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; s public.trust_settings; r public.reviews; b text := left(trim(coalesce(p_body, '')), 2000); bid uuid; svc uuid; nm text;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found or not public.order_client_ok(o) then raise exception 'Order not found'; end if;
  select * into s from public.trust_settings where id = 1;
  if o.status <> 'completed' then raise exception 'You can review an order once it is completed'; end if;
  if o.completed_at < now() - make_interval(days => s.review_days) then raise exception 'This order is too old to review'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick 1 to 5 stars'; end if;
  if char_length(b) < 3 then raise exception 'Write a few words about the service'; end if;
  if exists (select 1 from public.reviews where order_id = o.id and source = 'order') then raise exception 'You already reviewed this order'; end if;
  -- the booster: the one the client picked if they worked on it, else the assigned one
  if coalesce(p_booster, '') <> '' then
    select bp.user_id into bid from public.booster_profiles bp where bp.slug = lower(trim(p_booster))
      and (bp.user_id = o.assigned_to or exists (select 1 from public.order_shares sh where sh.order_id = o.id and sh.booster_id = bp.user_id));
  end if;
  bid := coalesce(bid, o.assigned_to);
  begin svc := (o.items->0->>'id')::uuid; exception when others then svc := null; end;
  nm := public.short_name(coalesce(nullif(trim(o.customer_name), ''), (select display_name from public.profiles where user_id = o.client_id)));   -- the name they typed at checkout
  insert into public.reviews(source, order_id, client_id, author_name, rating, body, game, service_id, service_title, team_id, booster_id, verified, status, created_by)
  values ('order', o.id, o.client_id, nm, p_rating, b, o.game_name, svc, left(o.items->0->>'title', 160), coalesce(o.fulfil_team, o.team_id), bid, true,
          case when s.review_hold then 'pending' else 'published' end, auth.uid())
  returning * into r;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Customer', 'review', p_rating || ' stars');
  return public.review_json(r) || jsonb_build_object('status', r.status);
end $$;

-- staff turn a client's words from a chat (a message, or the end-of-chat rating note) into a review
create or replace function public.review_from_chat(p_thread uuid, p_body text, p_rating int, p_team uuid default null, p_booster text default null,
                                                   p_game text default null, p_author text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; r public.reviews; bid uuid; o public.orders; b text := left(trim(coalesce(p_body, '')), 2000);
begin
  if not (public.has_perm('content') or public.has_perm('chat')) then raise exception 'You need the Content or Chat permission'; end if;
  select * into t from public.chat_threads where id = p_thread;
  if not found then raise exception 'Chat not found'; end if;
  if char_length(b) < 3 then raise exception 'Write the review text'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick 1 to 5 stars'; end if;
  -- the words must come from this chat (a client message or the rating note), so reviews stay the client's own words
  if not exists (select 1 from public.chat_messages m where m.thread_id = t.id and m.role = 'client' and position(lower(b) in lower(m.body)) > 0)
     and position(lower(b) in lower(coalesce(t.rating_note, ''))) = 0 then
    raise exception 'Use the client''s own words from this chat (you can shorten them)'; end if;
  if coalesce(p_booster, '') <> '' then select user_id into bid from public.booster_profiles where slug = lower(trim(p_booster)); end if;
  select * into o from public.orders where id = t.order_id;
  insert into public.reviews(source, chat_thread_id, order_id, client_id, author_name, rating, body, game, team_id, booster_id, verified, status, created_by)
  values ('chat', t.id, t.order_id, t.client_id, public.short_name(coalesce(nullif(trim(p_author), ''), t.guest_name)), p_rating, b,
          coalesce(nullif(trim(p_game), ''), o.game_name, (select data->>'name' from public.items where kind = 'game' and data->>'slug' = t.game limit 1)),
          coalesce(p_team, o.fulfil_team, o.team_id), coalesce(bid, o.assigned_to),
          -- verified when this client has a completed order with us
          exists (select 1 from public.orders x where x.status = 'completed' and ((t.client_id is not null and x.client_id = t.client_id) or (t.guest_email is not null and lower(x.email) = t.guest_email))),
          'published', auth.uid())
  returning * into r;
  insert into public.chat_events(thread_id, kind, actor_id, detail) values (t.id, 'review_made', auth.uid(), jsonb_build_object('review', r.id));
  perform public.audit('review_from_chat', 'reviews', r.id::text, null, to_jsonb(r) - 'client_id');
  return public.review_json(r) || jsonb_build_object('status', r.status);
end $$;

-- admins add or edit reviews by hand (not verified). Client-written reviews keep their words: only moderation and replies.
create or replace function public.admin_review_save(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.reviews; old public.reviews; bid uuid; rid uuid := nullif(p->>'id', '')::uuid; tm uuid := nullif(p->>'team_id', '')::uuid;
begin
  if not public.has_perm('content') then raise exception 'You need the Content permission'; end if;
  if coalesce(trim(p->>'author'), '') = '' or coalesce(trim(p->>'body'), '') = '' then raise exception 'Write the name and the review'; end if;
  if coalesce((p->>'rating')::int, 0) not between 1 and 5 then raise exception 'Pick 1 to 5 stars'; end if;
  if coalesce(p->>'booster', '') <> '' then select user_id into bid from public.booster_profiles where slug = lower(trim(p->>'booster')); end if;
  if rid is null then
    insert into public.reviews(source, author_name, rating, body, game, service_title, team_id, booster_id, status, created_by)
    values ('admin', left(trim(p->>'author'), 60), (p->>'rating')::int, left(trim(p->>'body'), 2000), left(nullif(trim(p->>'game'), ''), 80),
            left(nullif(trim(p->>'service'), ''), 160), tm, bid, 'published', auth.uid()) returning * into r;
    perform public.audit('review_add', 'reviews', r.id::text, null, to_jsonb(r) - 'client_id');
  else
    select * into old from public.reviews where reviews.id = rid;
    if not found then raise exception 'Review not found'; end if;
    update public.reviews set
      author_name = case when source in ('admin', 'import') then left(trim(p->>'author'), 60) else author_name end,
      body = case when source in ('admin', 'import') then left(trim(p->>'body'), 2000) else body end,
      rating = case when source in ('admin', 'import') then (p->>'rating')::int else rating end,
      game = left(nullif(trim(p->>'game'), ''), 80), service_title = coalesce(left(nullif(trim(p->>'service'), ''), 160), service_title),
      team_id = tm, booster_id = coalesce(bid, case when p ? 'booster' and coalesce(p->>'booster', '') = '' then null else booster_id end), updated_at = now()
    where reviews.id = rid returning * into r;
    perform public.audit('review_edit', 'reviews', r.id::text, to_jsonb(old) - 'client_id', to_jsonb(r) - 'client_id');
  end if;
  return public.review_json(r) || jsonb_build_object('status', r.status);
end $$;

-- publish / hold / hide / remove / restore. Nothing is deleted from the website, so a slip can be undone.
create or replace function public.review_moderate(p_id uuid, p_status text) returns void language plpgsql security definer set search_path = public as $$
declare r public.reviews;
begin
  if not public.has_perm('content') then raise exception 'You need the Content permission'; end if;
  if p_status not in ('pending', 'published', 'hidden', 'removed') then raise exception 'Unknown status'; end if;
  select * into r from public.reviews where id = p_id for update;
  if not found then raise exception 'Review not found'; end if;
  update public.reviews set status = p_status, featured_home = case when p_status = 'published' then featured_home else false end, updated_at = now() where id = p_id;
  perform public.audit('review_' || p_status, 'reviews', p_id::text, jsonb_build_object('status', r.status), jsonb_build_object('status', p_status));
end $$;

-- a public reply: admins on any review, team leaders on their team's
create or replace function public.review_reply(p_id uuid, p_text text) returns void language plpgsql security definer set search_path = public as $$
declare r public.reviews; who text;
begin
  select * into r from public.reviews where id = p_id;
  if not found then raise exception 'Review not found'; end if;
  if not (public.has_perm('content') or (r.team_id is not null and public.is_team_admin(r.team_id))) then raise exception 'Not allowed'; end if;
  who := case when public.has_perm('content') then (select name from public.teams where is_host limit 1)
              else (select name from public.teams where id = r.team_id) end;
  update public.reviews set reply = left(nullif(trim(p_text), ''), 1000), reply_by = case when nullif(trim(p_text), '') is null then null else who end,
    reply_at = case when nullif(trim(p_text), '') is null then null else now() end, updated_at = now() where id = p_id;
  perform public.audit('review_reply', 'reviews', p_id::text, jsonb_build_object('reply', r.reply), jsonb_build_object('reply', p_text));
end $$;

-- highlight: 'team' by that team's leaders (or admins), 'home' by admins
create or replace function public.review_feature(p_id uuid, p_where text, p_on boolean) returns void language plpgsql security definer set search_path = public as $$
declare r public.reviews;
begin
  select * into r from public.reviews where id = p_id;
  if not found then raise exception 'Review not found'; end if;
  if r.status <> 'published' and p_on then raise exception 'Publish the review first'; end if;
  if p_where = 'team' then
    if not (public.has_perm('content') or (r.team_id is not null and public.is_team_admin(r.team_id))) then raise exception 'Only this team''s leaders can highlight it'; end if;
    update public.reviews set featured_team = p_on, updated_at = now() where id = p_id;
  elsif p_where = 'home' then
    if not public.has_perm('content') then raise exception 'You need the Content permission'; end if;
    update public.reviews set featured_home = p_on, updated_at = now() where id = p_id;
  else raise exception 'Unknown place'; end if;
end $$;

-- the review list for staff: admins see everything; team leaders see their teams' reviews
create or replace function public.reviews_admin(p_status text default 'all', p_q text default '', p_team uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare q text := lower(trim(coalesce(p_q, ''))); adm boolean := public.has_perm('content');
begin
  if not adm and not exists (select 1 from public.team_members m where m.user_id = auth.uid() and public.is_team_admin(m.team_id)) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(public.review_json(r) || jsonb_build_object('status', r.status, 'team_id', r.team_id,
            'order_code', case when adm then (select code from public.orders where id = r.order_id) end, 'thread_id', case when adm then r.chat_thread_id end,
            'can_edit', adm and r.source in ('admin', 'import'), 'can_moderate', adm,
            'can_feature_team', adm or (r.team_id is not null and public.is_team_admin(r.team_id)), 'booster_slug', (select slug from public.booster_profiles where user_id = r.booster_id))
           order by r.created_at desc)
    from (select * from public.reviews r
           where (adm or (r.team_id is not null and public.is_team_admin(r.team_id)))
             and (p_status = 'all' or r.status = p_status) and (p_team is null or r.team_id = p_team)
             and (q = '' or lower(concat_ws(' ', r.author_name, r.body, r.game, r.service_title)) like '%' || q || '%')
           order by r.created_at desc limit 500) r), '[]'::jsonb);
end $$;

create or replace function public.trust_settings_save(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare before jsonb;
begin
  if not public.has_perm('content') then raise exception 'You need the Content permission'; end if;
  select to_jsonb(s) into before from public.trust_settings s where id = 1;
  update public.trust_settings set review_hold = coalesce((p->>'review_hold')::boolean, review_hold), review_days = coalesce((p->>'review_days')::int, review_days),
    dispute_days = coalesce((p->>'dispute_days')::int, dispute_days), updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public.audit('trust_settings', 'trust_settings', '1', before, (select to_jsonb(s) from public.trust_settings s where id = 1));
end $$;

-- ═══ 9. disputes ═════════════════════════════════════════════════════════════════════════════════════════
-- the client reports a problem with an order → a Support inbox chat (waiting for a human) with the order attached.
-- Returns the chat and, for this browser, its key so the chat window can open it.
create or replace function public.open_dispute(p_code text, p_reason text, p_details text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders; s public.trust_settings; d public.disputes; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
        th public.chat_threads; det text := left(trim(coalesce(p_details, '')), 2000); lbl text;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found or not public.order_client_ok(o) then raise exception 'Order not found'; end if;
  select * into s from public.trust_settings where id = 1;
  if o.status = 'cancelled' then raise exception 'This order was cancelled. Message us on Discord if something is wrong'; end if;
  if o.status = 'completed' and o.completed_at < now() - make_interval(days => s.dispute_days) then
    raise exception 'Problems must be reported within % days of completion. Message us on Discord', s.dispute_days; end if;
  if p_reason not in ('not_started', 'not_finished', 'not_as_described', 'account_problem', 'payment', 'other') then raise exception 'Pick what went wrong'; end if;
  if char_length(det) < 10 then raise exception 'Tell us what happened (a few sentences)'; end if;
  if exists (select 1 from public.disputes where order_id = o.id and status = 'open') then raise exception 'A problem report for this order is already open. We will reply in the chat'; end if;
  lbl := case p_reason when 'not_started' then 'not started' when 'not_finished' then 'not finished' when 'not_as_described' then 'not as described'
                       when 'account_problem' then 'account problem' when 'payment' then 'payment' else 'other' end;
  insert into public.chat_threads(client_id, guest_name, guest_email, token_hash, order_id, game, status, waiting_since, handoff_reason, page, ip_hash)
  values (o.client_id, left(o.customer_name, 80), lower(left(o.email, 160)), public.chat_hash(tok), o.id, o.game, 'waiting', now(), left('dispute: ' || lbl, 80),
          '#/track/' || o.code, public.chat_req_ip())
  returning * into th;
  insert into public.disputes(order_id, client_id, thread_id, reason, details) values (o.id, o.client_id, th.id, p_reason, det) returning * into d;
  insert into public.chat_messages(thread_id, role, author_id, author_name, body) values (th.id, 'client', auth.uid(), coalesce(o.customer_name, 'Client'), det);
  insert into public.chat_messages(thread_id, role, body, meta) values (th.id, 'system',
    'Problem report for order ' || o.code || ' (' || lbl || '). An admin has been notified. Usual reply time: ' || (select reply_time from public.chat_settings where id = 1) || '.',
    jsonb_build_object('kind', 'dispute', 'dispute', d.id));
  insert into public.chat_events(thread_id, kind, detail) values (th.id, 'dispute_opened', jsonb_build_object('dispute', d.id, 'reason', p_reason));
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Customer', 'dispute', 'Problem reported: ' || lbl);
  update public.chat_threads set unread_staff = 2, last_message_at = now() where id = th.id;
  perform public.chat_ping(th.id);
  return jsonb_build_object('dispute', d.id, 'thread', th.id, 'token', tok);
end $$;

create or replace function public.disputes_admin(p_status text default 'open') returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_perm('orders') or public.has_perm('payments') or public.has_perm('chat')) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'order', o.code, 'order_id', o.id, 'game', o.game_name, 'total', o.total, 'payment', o.payment_status,
           'order_status', o.status, 'client', o.customer_name, 'reason', d.reason, 'details', d.details, 'status', d.status, 'resolution', d.resolution,
           'amount', d.amount, 'note', d.note, 'resolved_name', d.resolved_name, 'resolved_at', d.resolved_at, 'thread', d.thread_id, 'at', d.created_at,
           'team', (select name from public.teams where id = coalesce(o.fulfil_team, o.team_id)), 'booster', o.assigned_name) order by d.created_at desc)
    from public.disputes d join public.orders o on o.id = d.order_id where p_status = 'all' or d.status = p_status), '[]'::jsonb);
end $$;

-- resolve: refunds need the Payments permission, "redo" needs Orders. The amount waits for the booster ledger (Phase 7).
create or replace function public.resolve_dispute(p_id uuid, p_resolution text, p_amount numeric default null, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare d public.disputes; o public.orders; nm text := public.chat_staff_name(); msg text;
begin
  select * into d from public.disputes where id = p_id for update;
  if not found then raise exception 'Dispute not found'; end if;
  if d.status <> 'open' then raise exception 'This dispute is already closed'; end if;
  select * into o from public.orders where id = d.order_id for update;
  if p_resolution in ('full_refund', 'partial_refund') and not public.has_perm('payments') then raise exception 'Refunds need the Payments permission'; end if;
  if p_resolution = 'redo' and not public.has_perm('orders') then raise exception 'A redo needs the Orders permission'; end if;
  if p_resolution = 'reject' and not (public.has_perm('orders') or public.has_perm('payments')) then raise exception 'You need the Orders or Payments permission'; end if;
  if p_resolution not in ('full_refund', 'partial_refund', 'redo', 'reject') then raise exception 'Pick a decision'; end if;
  if p_resolution = 'partial_refund' and (p_amount is null or p_amount <= 0 or p_amount >= coalesce(o.total, 0)) then raise exception 'A partial refund is more than 0 and less than the order total'; end if;
  update public.disputes set status = case when p_resolution = 'reject' then 'rejected' else 'resolved' end, resolution = p_resolution,
    amount = case p_resolution when 'full_refund' then o.total when 'partial_refund' then round(p_amount, 2) end,
    note = left(nullif(trim(p_note), ''), 1000), resolved_by = auth.uid(), resolved_name = nm, resolved_at = now() where id = p_id returning * into d;
  -- the order follows the decision (through the usual order rules and triggers)
  if p_resolution = 'full_refund' and o.payment_status = 'paid' then update public.orders set payment_status = 'refunded' where id = o.id; end if;
  if p_resolution = 'redo' and o.status = 'completed' then update public.orders set status = 'in_progress' where id = o.id; end if;
  msg := case p_resolution when 'full_refund' then 'We will refund the full amount ($' || coalesce(o.total, 0) || ').'
              when 'partial_refund' then 'We will refund $' || d.amount || '.'
              when 'redo' then 'Your order will be done again. The team has been told.'
              else 'After checking, we could not accept this request.' end;
  if d.thread_id is not null then
    insert into public.chat_messages(thread_id, role, author_name, body, meta) values (d.thread_id, 'system', null,
      'Problem report closed: ' || msg || coalesce(' ' || nullif(trim(p_note), ''), ''), jsonb_build_object('kind', 'dispute_closed', 'dispute', d.id));
    update public.chat_threads set unread_client = unread_client + 1, last_message_at = now() where id = d.thread_id;
  end if;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, nm, 'dispute', 'Problem report: ' || replace(p_resolution, '_', ' ') || coalesce(' $' || d.amount, ''));
  perform public.audit('dispute_' || p_resolution, 'disputes', p_id::text, null, jsonb_build_object('order', o.code, 'amount', d.amount, 'note', p_note));
end $$;

-- ═══ 10. the order page knows about reviews and disputes ═════════════════════════════════════════════════
create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'game', o.game_name, 'category', o.category,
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
  from public.orders o join public.teams t on t.id = o.team_id
  left join public.teams ft on ft.id = o.fulfil_team
  left join public.teams rt on rt.id = o.requested_team
  where o.code = upper(trim(p_code)) limit 1 $$;

-- ═══ 11. storage: boosters upload their own pictures to site/boosters/<their id>/… ═══════════════════════
do $$ begin
  if to_regclass('storage.objects') is not null then
    execute 'drop policy if exists "booster pictures insert" on storage.objects';
    execute $p$create policy "booster pictures insert" on storage.objects for insert with check (bucket_id = 'site' and (storage.foldername(name))[1] = 'boosters'
      and (storage.foldername(name))[2] = auth.uid()::text and exists (select 1 from public.team_members m where m.user_id = auth.uid()))$p$;
    execute 'drop policy if exists "booster pictures update" on storage.objects';
    execute $p$create policy "booster pictures update" on storage.objects for update using (bucket_id = 'site' and (storage.foldername(name))[1] = 'boosters'
      and (storage.foldername(name))[2] = auth.uid()::text)$p$;
  end if;
end $$;

-- ═══ 12. default pages (our own wording, hidden until the admin reviews them and presses Show) ═══════════
insert into public.items(team_id, kind, data, visible, sort_order)
select (select id from public.teams where is_host limit 1), 'page', jsonb_build_object('slug', x.slug, 'title', x.title, 'body', x.body, 'footer', true), false, x.n
from (values
  (1, 'guarantee', 'The House Guarantee', E'## Your order is protected\n\n- **Full refund before work starts.** If nobody has started on your order, you can cancel and get all your money back.\n- **Partial refund if a job is not finished.** If we cannot finish what you ordered, you get back the part we did not deliver.\n- **Account safety.** Boosters play by hand, never change your account details and never share your login. Piloted logins are stored encrypted and deleted when the order ends.\n- **Privacy.** We never share your name, e-mail or account with anyone outside your order.\n\n## How to use it\n\nOpen your order (Track order) and press **Report a problem**. Tell us what happened. A person from our team answers in the chat and decides with you: a full or partial refund, a redo, or an explanation.'),
  (2, 'terms', 'Terms of Service', E'## Draft: please review before publishing\n\nThese terms explain how orders work on this site.\n\n## Orders\n\nPrices are confirmed by our system when you order. Work starts after the order is accepted and, where required, paid.\n\n## Your account\n\nFor piloted orders you give us temporary access to your game account. Do not log in while a booster is playing unless the booster agrees.\n\n## Refunds\n\nSee the Refund Policy.'),
  (3, 'refund', 'Refund Policy', E'## Draft: please review before publishing\n\n- Before work starts: full refund.\n- Work started but not finished: refund of the part not delivered.\n- Finished work: no refund, unless the result is not what was ordered.\n\nReport a problem from your order page within the time shown there.'),
  (4, 'privacy', 'Privacy Policy', E'## Draft: please review before publishing\n\nWe keep your name, e-mail, Discord name and order details to deliver your order and answer you. Piloted logins are encrypted and deleted when the order ends. Chats can be deleted on request. We do not sell your data.'),
  (5, 'cookies', 'Cookie Policy', E'## Draft: please review before publishing\n\nThis site stores a few small items in your browser to keep you signed in, remember your cart and your chat. We do not use advertising cookies.'),
  (6, 'booster-code', 'Booster Code of Conduct', E'## Draft: please review before publishing\n\n- Play by hand. No cheats, bots or third-party tools.\n- Never change account details, never message the client''s friends, never share a login.\n- Keep all talk with clients inside the order chat.\n- Report problems to your team leader straight away.')
) as x(n, slug, title, body)
where exists (select 1 from public.teams where is_host)
  and not exists (select 1 from public.items i where i.kind = 'page' and i.data->>'slug' = x.slug);

-- ═══ 13. who may call what ═══════════════════════════════════════════════════════════════════════════════
do $$ declare f text; begin
  foreach f in array array['reviews_public(int)', 'team_profile(text)', 'booster_profile(text)', 'boosters_public()', 'profile_view(text,text)',
                           'submit_review(text,int,text,text)', 'open_dispute(text,text,text)', 'track_order(text)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
  foreach f in array array['my_booster_profile()', 'save_my_booster_profile(jsonb)', 'set_booster_profile_visible(text,boolean)', 'save_team_profile(uuid,jsonb)',
                           'review_from_chat(uuid,text,int,uuid,text,text,text)', 'admin_review_save(jsonb)', 'review_moderate(uuid,text)', 'review_reply(uuid,text)',
                           'review_feature(uuid,text,boolean)', 'reviews_admin(text,text,uuid)', 'trust_settings_save(jsonb)', 'disputes_admin(text)',
                           'resolve_dispute(uuid,text,numeric,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['order_client_ok(public.orders)', 'review_json(public.reviews)', 'orders_stats(uuid[])'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

select 'Reviews, profiles and disputes ready' as result;

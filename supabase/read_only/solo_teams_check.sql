-- READ ONLY: only SELECT. Safe to paste in Supabase -> SQL Editor -> Run. It changes nothing.
-- Shows, on live data, everything the Phase 1 "solo booster" step needs (MVP_CORE_FLOW_PLAN.md section 2.2).
-- The result is ONE cell named "report" (the SQL Editor shows only the last result). Copy that cell and send it back.
-- E-mails are shortened (first 3 letters + domain) on purpose.
with host as (select id, slug from public.teams where is_host limit 1),
solo as (select id, slug, name, listed, created_at from public.teams where type = 'solo'),
sm as (
  select m.team_id, m.role, m.display_name, left(u.email, 3) || '***@' || split_part(u.email, '@', 2) as email
  from public.team_members m join auth.users u on u.id = m.user_id where m.team_id in (select id from solo)),
ord as (
  select s.id as team_id,
    count(*) filter (where o.team_id = s.id) as placed_on_solo_slug,
    count(*) filter (where o.requested_team = s.id) as requested,
    count(*) filter (where o.fulfil_team = s.id) as fulfil
  from solo s left join public.orders o on s.id in (o.team_id, o.requested_team, o.fulfil_team) group by s.id),
ord_status as (
  select s.id as team_id, o.status, o.payment_status, count(*) as n
  from solo s join public.orders o on s.id in (o.team_id, o.requested_team, o.fulfil_team) group by s.id, o.status, o.payment_status),
cat as (
  select s.id as team_id,
    (select count(*) from public.items i where i.team_id = s.id) as items,
    (select count(*) from public.items i where i.team_id = s.id and i.visible) as items_visible,
    (select count(*) from public.discount_codes d where d.team_id = s.id) as discount_codes,
    (select count(*) from public.discount_codes d where d.team_id = s.id and d.active) as discount_codes_active,
    (select count(*) from public.runs r where r.team_id = s.id) as runs,
    (select count(*) from public.runs r where r.team_id = s.id and r.visible and r.status <> 'cancelled') as runs_visible
  from solo s),
host_leaders as (
  select left(u.email, 3) || '***@' || split_part(u.email, '@', 2) as email, m.role as team_role, pr.role as platform_role, pr.perms
  from public.team_members m join host h on h.id = m.team_id join auth.users u on u.id = m.user_id
  left join public.platform_roles pr on pr.user_id = m.user_id where m.role in ('owner', 'admin'))
select jsonb_pretty(jsonb_build_object(
  'teams_by_type', (select coalesce(jsonb_object_agg(type, n), '{}') from (select type, count(*) n from public.teams group by type) x),
  'solo_teams', (select count(*) from solo),
  'solo_team_details', (select coalesce(jsonb_agg(jsonb_build_object(
      'slug', s.slug, 'name', s.name, 'listed', s.listed, 'created', s.created_at::date,
      'members', (select coalesce(jsonb_agg(jsonb_build_object('role', m.role, 'name', m.display_name, 'email', m.email)), '[]') from sm m where m.team_id = s.id),
      'orders', (select jsonb_build_object('placed_on_this_slug', o.placed_on_solo_slug, 'requested_from_it', o.requested, 'routed_to_it', o.fulfil) from ord o where o.team_id = s.id),
      'orders_by_status', (select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'payment', x.payment_status, 'n', x.n)), '[]') from ord_status x where x.team_id = s.id),
      'catalog', (select to_jsonb(c) - 'team_id' from cat c where c.team_id = s.id)
    ) order by s.created_at), '[]') from solo s),
  'host_team_leaders_and_their_platform_role', (select coalesce(jsonb_agg(to_jsonb(h)), '[]') from host_leaders h),
  'platform_staff', (select coalesce(jsonb_agg(jsonb_build_object('role', role, 'perms', perms)), '[]') from public.platform_roles)
)) as report;

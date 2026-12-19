-- Run on live 2026-12-18 (owner's report). 35 later removed its change and 37 brings it back: no need to run this again.
-- 28_discord_assignment_mode.sql: the Discord "Start" button follows the assignment mode (Phase 3, decision D8).
-- OPTIONAL and needs the owner's written OK before it runs on live: it changes what a Discord button does.
-- Needs 27. Safe to run twice. Re-creates one function (same signature); no Edge Function code changes, so nothing has
-- to be pasted into the Supabase dashboard.
--
-- Who can press the Discord buttons did not change: only platform admins and team leaders (since 19). Plain boosters
-- never could, so the Discord button was never a booster's "claim".
--
-- What changes for "Start" (everything else is 19's discord_order_action, word for word):
--   * 'apply' mode (the default): on an order nobody is assigned to, Start answers
--     "Boosters apply on the website ..." and changes nothing. The admin picks a booster on the website; the booster then
--     presses Start on the website (or the leader presses Start in Discord, which now keeps that booster).
--   * 'first_come' mode: as before, the leader who presses Start takes and starts an open order.
--   * Both modes: Start on an order that already has a booster keeps that booster. Before, the leader who pressed Start
--     replaced the assigned booster with themselves.
-- Why not "Start = apply" in Discord: only leaders and admins can press it, and they assign directly on the website, so an
-- application from a leader would be an extra step with no use.
do $$ begin
  if to_regprocedure('public.apply_for_job(uuid, text)') is null then raise exception 'Run 27_job_board.sql first'; end if;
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
    if public.order_awaits_payment(o) then return jsonb_build_object('ok', false, 'error', 'Not paid yet. Work starts only after payment. Press "Mark paid" once the client has paid, then Start.'); end if;
    -- 28: boosters apply on the website and an admin picks one (unless the owner chose first come, first served)
    if o.assigned_to is null and o.status = 'pending' and public.job_mode() = 'apply' then
      return jsonb_build_object('ok', false, 'error', 'Boosters apply on the website (Jobs page) and an admin picks one. Open this order on the website to accept a booster; then the booster presses Start.');
    end if;
    -- 28: keep the booster who has the order
    update public.orders set status = 'in_progress', assigned_to = coalesce(o.assigned_to, uid),
      assigned_name = case when o.assigned_to is null then nm else o.assigned_name end
     where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;

-- same grants as 19: only the Edge Function (service role) calls it
revoke execute on function public.discord_order_action(uuid, text, text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.discord_order_action(uuid, text, text) to service_role;
  end if;
end $$;

select 'Discord Start follows the assignment mode ("' || public.job_mode() || '")' as result;

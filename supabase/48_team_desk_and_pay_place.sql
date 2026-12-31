-- 48_team_desk_and_pay_place.sql  (roles and routing, phase 4)
-- 1. Team leaders get a list of their own team's orders (team_orders): reference, service, stage, booster. They stop reading
--    order rows, so the client's name, e-mail, Discord, notes, chat, payments and prices never reach them.
--    The Team hub stays open to them, read only, without the client, the price and the house share.
-- 2. One place to pay a booster: an order with a split is paid in the Team hub, an order without one with "Pay booster".
-- 3. The bell tells only the people who can open the Booster applications page about a new application.
-- Admins, support, boosters and clients read what they read before. The Discord buttons do not change.
-- Needs 47. Safe to run twice. No table, column, policy, trigger or row is removed.

do $$ begin
  if to_regprocedure('public.order_client_must(public.orders)') is null then
    raise exception 'Run 47_buyer_key_and_booster_privacy.sql first'; end if;
end $$;

-- ═══ 1. team leaders ═══════════════════════════════════════════════════

-- Being in a team no longer opens an order row: only an order permission, or being its client, does. The policies stay and
-- ask this function. order_messages, order_events, disputes and payments look through the order row, so they close with it.
create or replace function public.order_booster_own_job(p_id uuid, p_team uuid, p_fulfil uuid, p_req uuid, p_assigned uuid, p_client uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is null or public.can_view_orders() or coalesce(p_client = auth.uid(), false) $$;

-- proof and payout screenshots: the people who check or pay, the Payments permission, the booster of the job
create or replace function public.closeout_visible(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_close_orders() or public.can_pay_out() or exists (
    select 1 from public.orders o where o.id = p_order and auth.uid() is not null
      and (o.assigned_to = auth.uid() or public.has_perm('payments')
           or exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payee_user = auth.uid()))) $$;

create or replace function public.proof_can_read(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    public.can_close_orders() or public.can_pay_out()
    or exists (select 1 from public.orders o where o.id = public.proof_path_order(p_name, 'work')
                 and (o.assigned_to = auth.uid() or public.has_perm('payments')))
    or exists (select 1 from public.order_closeout c where c.order_id = public.proof_path_order(p_name, 'payout') and c.payee_user = auth.uid())) $$;

-- the game login: its hint and who opened it
create or replace function public.order_login_status(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; l public.order_logins;
begin
  select * into o from public.orders where id = p_order; if not found then raise exception 'Order not found'; end if;
  if not (public.has_perm('orders') or (o.assigned_to = auth.uid() and not public.is_suspended() and public.job_active(o))) then
    raise exception 'Not allowed'; end if;
  select * into l from public.order_logins where order_id = o.id;
  return jsonb_build_object('has', l.secret_id is not null, 'hint', case when l.secret_id is not null then l.login_hint end, 'deleted_at', l.deleted_at,
    'can_view', l.secret_id is not null and o.status = 'in_progress' and o.assigned_to = auth.uid(),
    'views', (select coalesce(jsonb_agg(jsonb_build_object('name', v.viewer_name, 'at', v.viewed_at) order by v.id desc), '[]'::jsonb) from public.order_login_views v where v.order_id = o.id));
end $$;

-- The orders of the teams the caller leads. An order belongs to the team that does it, else to the team the client chose,
-- else to the team of the site. A fixed list of fields; the only buttons are the ones that move an order between teams.
create or replace function public.team_orders(p_limit int default 500) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare mine uuid[];
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select coalesce(array_agg(m.team_id), '{}') into mine from public.team_members m
   where m.user_id = auth.uid() and m.role in ('owner', 'admin') and public.is_team_admin(m.team_id);
  if cardinality(mine) = 0 then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'ref', public.job_ref(o.id), 'game', o.game, 'game_name', o.game_name, 'category', o.category,
             'lines', public.job_lines(o), 'stage', o.stage, 'archived', o.archived, 'created_at', o.created_at, 'completed_at', o.completed_at,
             'booster', o.assigned_name, 'team_id', coalesce(o.fulfil_team, o.requested_team, o.team_id), 'accepted', o.fulfil_team is not null,
             'actions', to_jsonb(array(select a from unnest(public.order_staff_actions(o)) a where a in ('take', 'pass', 'accept', 'decline'))))
           order by o.created_at desc)
    from public.orders o where o.id in (select x.id from public.orders x
           where x.kind <> 'market' and coalesce(x.fulfil_team, x.requested_team, x.team_id) = any(mine)
           order by x.created_at desc limit least(greatest(coalesce(p_limit, 500), 1), 2000))), '[]'::jsonb);
end $$;

-- the hub: a leader without the Payouts or Reports permission reads who worked and what they earn, not the client or the price
create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w boolean := public.has_perm('payouts') or public.has_perm('reports');   -- 48: w = sees the client and the price
begin
  if not (public.is_team_admin(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', case when w then o.code else public.job_ref(o.id) end, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', case when w then o.customer_name end, 'service', coalesce(o.items->0->>'title', ''), 'total', case when w then o.total end, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', case when w then o.house_percent end,
      'locked', o.split_locked_at is not null, 'hold', public.order_hub_problem(o), 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', case when w then o.orig_price end, 'fx_rate', case when w then o.fx_rate end,
      'imported', o.imported, 'notes', case when w then o.notes end, 'game_rule', (select jsonb_build_object('mode', i.data->>'split_mode', 'leftover', i.data->>'split_leftover', 'seats', i.data->>'split_seats') from public.items i where i.team_id = o.team_id and i.kind = 'game' and i.data->>'slug' = o.game limit 1), 'house', case when w then coalesce(o.house_percent, (select tt.house_percent from public.teams tt where tt.id = p_team), 0) end,
      'shares', coalesce((select jsonb_agg(jsonb_build_object('booster_id', s.booster_id, 'name', b.name, 'done', s.done, 'manual', s.manual_amount, 'note', s.note,
          'share', round(coalesce(s.paid_amount, c.b_share), 4), 'full', c.b_full, 'paid', s.batch_id is not null, 'paid_at', s.paid_at) order by b.name)
        from public.order_shares s join public.boosters b on b.id = s.booster_id
        left join lateral (select * from public.calc_shares(o.id) cc where cc.b_id = s.booster_id) c on true
        where s.order_id = o.id
          and (b.user_id = auth.uid() or not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team))), '[]'::jsonb)) as x   -- 34:
    from public.orders o
    where coalesce(o.fulfil_team, o.team_id) = p_team and o.status in ('in_progress', 'completed') and (w or o.kind <> 'market')
      and (not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team) or public.order_mine(o.id))                        -- 34:
    order by coalesce(o.completed_at, o.created_at) desc limit greatest(least(coalesce(p_limit, 400), 2000), 1)) q), '[]'::jsonb);
end $$;

-- ═══ 2. one place to pay ═══════════════════════════════════════════════

-- "Pay booster" (record_payout, its button, and the reason shown when it is closed) asks this function
create or replace function public.order_payout_problem(o public.orders) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from public.order_shares s where s.order_id = o.id and s.batch_id is not null) then
    return 'This order was already paid in a Team hub batch';
  end if;
  -- 48: several people can be in a split, so it is paid there
  if exists (select 1 from public.order_shares s where s.order_id = o.id) then
    return 'This order has a split, so it is paid in the Team hub. To pay it here, remove everybody from the split first';
  end if;
  return public.order_payout_rule(o);
end $$;

-- the booster's own numbers do not depend on where they are paid
create or replace function public.my_earnings(p_limit int default 100) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object(
    'balance', coalesce((select sum(amount) from public.ledger_entries where user_id = uid), 0),
    'earned', coalesce((select sum(amount) from public.ledger_entries where user_id = uid and kind in ('earning', 'reversal')), 0),
    'paid', coalesce(-(select sum(amount) from public.ledger_entries where user_id = uid and kind = 'payout'), 0),
    -- 47, 48: booked and payable now, and booked but held (the client has not confirmed, a report or a refund is open)
    'ready', coalesce((select sum(q.net) from (select x.order_id, sum(x.amount) as net from public.ledger_entries x where x.user_id = uid group by x.order_id) q
                         join public.orders o on o.id = q.order_id where q.net > 0 and public.order_payout_rule(o) is null), 0),
    'waiting', coalesce((select sum(q.net) from (select x.order_id, sum(x.amount) as net from public.ledger_entries x where x.user_id = uid group by x.order_id) q
                         join public.orders o on o.id = q.order_id where q.net > 0 and public.order_payout_rule(o) is not null), 0),
    'entries', coalesce((select jsonb_agg(public.ledger_entry_json(x) order by x.created_at desc)
                           from (select * from public.ledger_entries where user_id = uid order by created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x), '[]'::jsonb));
end $$;

-- ═══ 3. booster applications ═══════════════════════════════════════════

-- 38 and 42 also told the leaders of the team, but the page is for the Teams permission
create or replace function public.booster_application_notify() returns trigger
language plpgsql security definer set search_path = public, auth as $$
declare r record;
begin
  if auth.uid() is not null and auth.uid() <> new.user_id then return null; end if;   -- an admin is adding them
  begin
    for r in
      select pr.user_id as id from public.platform_roles pr join auth.users u on u.id = pr.user_id
       where u.email_confirmed_at is not null and (pr.role = 'owner' or (pr.role = 'admin' and pr.perms && array['teams', 'users']))
    loop
      perform public.notify(r.id, 'booster_application', 'New booster application',
        'Somebody applied to be a booster. Open it to approve or decline.', '/roles/?tab=apps', null);
    end loop;
  exception when others then
    null;   -- a notification must never block an application
  end;
  return null;
end $$;

revoke all on function public.team_orders(int) from public, anon;
grant execute on function public.team_orders(int) to authenticated;

notify pgrst, 'reload schema';

select 'roles phase 4 ready: team desk for leaders, one place to pay a booster' as result;

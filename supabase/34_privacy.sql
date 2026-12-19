-- 34_privacy.sql: Phase 9, the Team hub no longer shows boosters other people's orders (SEC-15, SEC-17).
-- Needs 06 (payouts), 10 (roles), 18 and 27 (plain booster rules). Safe to run twice. No table, column or row changes.
--
-- What changes, for a PLAIN booster only (team member, not a leader, no Orders/Payments/Payouts/Reports permission):
--   team_ledger   lists only their own orders (assigned to them, or with a share of theirs), with only their own share
--   order_shares  only their own rows can be read
--   join_order    only on an order assigned to them or where they already have a share (owner's choice 2026-12-19)
-- Owners, admins, leaders and permission holders see and do what they did before. Discord is not touched.

-- true = this signed-in person must be limited to their own orders
create or replace function public.ledger_narrow(p_team uuid, p_fulfil uuid, p_req uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.order_plain_booster(p_team, p_fulfil, p_req)
     and not (public.has_perm('payouts') or public.has_perm('reports') or public.has_perm('orders') or public.has_perm('payments')) $$;

-- do I work on this order?
create or replace function public.order_mine(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.orders o where o.id = p_order and o.assigned_to = auth.uid())
      or exists (select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id
                  where s.order_id = p_order and b.user_id = auth.uid()) $$;

create or replace function public.share_visible(p_order uuid, p_booster uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.boosters b where b.id = p_booster and b.user_id = auth.uid())
      or exists (select 1 from public.orders o where o.id = p_order
                  and not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team)) $$;

revoke all on function public.ledger_narrow(uuid, uuid, uuid), public.order_mine(uuid), public.share_visible(uuid, uuid) from public, anon;
grant execute on function public.ledger_narrow(uuid, uuid, uuid), public.order_mine(uuid), public.share_visible(uuid, uuid) to authenticated, service_role;

-- SEC-17: RESTRICTIVE, so it narrows "shares read" (06) and "shares perm read" (10), which stay as they are
drop policy if exists "shares boosters see own only" on public.order_shares;
create policy "shares boosters see own only" on public.order_shares as restrictive for select to authenticated
  using (public.share_visible(order_id, booster_id));

-- SEC-15: 06's team_ledger; the two lines marked "34:" are the only change
create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_team_staff(p_team) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', o.code, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', o.customer_name, 'service', coalesce(o.items->0->>'title', ''), 'total', o.total, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', o.house_percent,
      'locked', o.split_locked_at is not null, 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', o.orig_price, 'fx_rate', o.fx_rate,
      'imported', o.imported, 'notes', o.notes, 'game_rule', (select jsonb_build_object('mode', i.data->>'split_mode', 'leftover', i.data->>'split_leftover', 'seats', i.data->>'split_seats') from public.items i where i.team_id = o.team_id and i.kind = 'game' and i.data->>'slug' = o.game limit 1), 'house', coalesce(o.house_percent, (select tt.house_percent from public.teams tt where tt.id = p_team), 0),
      'shares', coalesce((select jsonb_agg(jsonb_build_object('booster_id', s.booster_id, 'name', b.name, 'done', s.done, 'manual', s.manual_amount, 'note', s.note,
          'share', round(coalesce(s.paid_amount, c.b_share), 4), 'full', c.b_full, 'paid', s.batch_id is not null, 'paid_at', s.paid_at) order by b.name)
        from public.order_shares s join public.boosters b on b.id = s.booster_id
        left join lateral (select * from public.calc_shares(o.id) cc where cc.b_id = s.booster_id) c on true
        where s.order_id = o.id
          and (b.user_id = auth.uid() or not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team))), '[]'::jsonb)) as x   -- 34:
    from public.orders o
    where coalesce(o.fulfil_team, o.team_id) = p_team and o.status in ('in_progress', 'completed')
      and (not public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team) or public.order_mine(o.id))                        -- 34:
    order by coalesce(o.completed_at, o.created_at) desc limit greatest(least(coalesce(p_limit, 400), 2000), 1)) q), '[]'::jsonb);
end $$;

-- 06's join_order; the check marked "34:" is the only change
create or replace function public.join_order(p_order uuid, p_done numeric) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); bid uuid;
begin
  select id into bid from public.boosters where team_id = t and user_id = auth.uid() and active;
  if bid is null then raise exception 'You are not on this team''s booster list'; end if;
  if exists (select 1 from public.orders o where o.id = p_order                                                                     -- 34:
              and public.ledger_narrow(o.team_id, o.fulfil_team, o.requested_team) and not public.order_mine(o.id)) then
    raise exception 'This order is not assigned to you. Ask a team admin to add you to it.';
  end if;
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized'; end if;
  insert into public.order_shares(order_id, booster_id, done) values (p_order, bid, greatest(coalesce(p_done, 0), 0))
    on conflict (order_id, booster_id) do update set done = excluded.done where public.order_shares.batch_id is null;
end $$;

select 'privacy ready' as result;

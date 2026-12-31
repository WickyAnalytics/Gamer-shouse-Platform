-- 46_roles_money_and_permissions.sql: roles, phase 1 (money and permissions). Needs 01 to 45. Safe to run twice.
-- No table, column, order or payment is changed or deleted. Functions are re-created from their newest copy; every changed line says "46".
--
--   1. Money needs the money permission: splits, finalizing, fees, payout batches and history imports need Payouts (a team leader
--      could do them). "Paid" and "Unpaid" in Discord need Payments, like the website. Team leaders keep reading their hub.
--   2. Nobody acts on their own job: the booster, a share holder, the client or the seller of an order can't accept, assign, check
--      proof, send back, confirm for the buyer, or record a payout on it. The owner can, with a written reason (5+ letters),
--      which goes into the order history and the audit log. A client can never be the booster of their own order.
--   3. Boosters don't buy: an active booster can't get a new order, on any path. Owner and admins still can (test orders).
--   4. A refund decided on a marketplace order opens a waiting refund, and the seller can't be paid for that sale meanwhile.
--   5. The Payouts permission can read orders and open every team's hub.
do $$ begin
  if to_regprocedure('public.order_use_points(text, integer)') is null then raise exception 'Run 45_points_at_checkout.sql first'; end if;
end $$;

-- ═══ helpers ═══════════════════════════════════════════════════════════
create or replace function public.is_active_booster(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_user is not null and not public.is_suspended(p_user)
     and exists (select 1 from public.team_members m where m.user_id = p_user and m.role = 'booster') $$;

-- what the caller is on this order: null when they have no part in it. p_target = the booster the action is about.
create or replace function public.order_own_role(p_order uuid, p_target uuid default null) returns text
language sql stable security definer set search_path = public as $$
  select case
    when auth.uid() is null then null
    when o.client_id = auth.uid() then 'the client'
    when o.assigned_to = auth.uid() or p_target = auth.uid()
      or exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payee_user = auth.uid()) then 'the booster'
    when exists (select 1 from public.order_shares s join public.boosters b on b.id = s.booster_id where s.order_id = o.id and b.user_id = auth.uid()) then 'one of the boosters'
    when exists (select 1 from public.market_deals d where d.order_id = o.id and d.seller_id = auth.uid()) then 'the seller' end
  from public.orders o where o.id = p_order $$;

-- stops staff from deciding about their own job. The owner passes with a reason, unless p_strict.
create or replace function public.order_self_deal(p_order uuid, p_action text, p_reason text, p_target uuid default null, p_strict boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; me text := public.order_own_role(p_order, p_target); why text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  if me is null then return; end if;
  if not public.is_owner() then raise exception 'You are % of this order, so another admin has to % it', me, p_action; end if;
  if p_strict then raise exception 'You are % of this order. Use Assign and write a reason', me; end if;
  if why is null or char_length(why) < 5 then
    raise exception 'You are % of this order. As the owner you can % it, but write the reason in the note first (at least 5 letters)', me, p_action; end if;
  select * into o from public.orders where id = p_order;
  perform public.admin_order_event(o, 'own_job', 'The owner decided about their own order (as ' || me || ', to ' || p_action || ' it): ' || why);
  perform public.audit('order.own_job', 'orders', o.code, null, jsonb_build_object('action', p_action, 'as', me), why);
  perform set_config('app.self_ok', p_order::text, true);   -- read by orders_own_job below
end $$;
revoke all on function public.is_active_booster(uuid), public.order_own_role(uuid, uuid), public.order_self_deal(uuid, text, text, uuid, boolean) from public, anon, authenticated;

-- ═══ whoever writes the order (website, Discord, a direct API call), these two rules hold ═══
create or replace function public.orders_own_job() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.self_ok', true), '') = new.id::text then return new; end if;
  if new.assigned_to = new.client_id then raise exception 'The client of an order can''t be its booster'; end if;
  if new.assigned_to = auth.uid() and public.has_perm('orders') then
    raise exception 'You can''t give a job to yourself. Another admin assigns it (the owner can use Assign with a reason)'; end if;
  return new;
end $$;
drop trigger if exists orders_own_job on public.orders;
create trigger orders_own_job before update of assigned_to on public.orders for each row
  when (new.assigned_to is not null and new.assigned_to is distinct from old.assigned_to) execute function public.orders_own_job();

create or replace function public.shares_not_client() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.orders o join public.boosters b on b.id = new.booster_id where o.id = new.order_id and o.client_id = b.user_id) then
    raise exception 'The client of an order can''t be paid for it'; end if;
  return new;
end $$;
drop trigger if exists shares_not_client on public.order_shares;
create trigger shares_not_client before insert on public.order_shares for each row execute function public.shares_not_client();

-- boosters don't buy. The name sorts after orders_chat_client (14), which sets the real client of an order made in a chat.
create or replace function public.orders_no_booster_buyer() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.client_id is null or coalesce(new.imported, false) then return new; end if;
  if public.is_active_booster(new.client_id)
     and not exists (select 1 from public.platform_roles r where r.user_id = new.client_id and r.role in ('owner', 'admin')) then
    raise exception 'Booster accounts can''t buy. To place an order, use a separate client account'; end if;
  return new;
end $$;
drop trigger if exists orders_no_booster_buyer on public.orders;
create trigger orders_no_booster_buyer before insert on public.orders for each row execute function public.orders_no_booster_buyer();
revoke all on function public.orders_own_job(), public.shares_not_client(), public.orders_no_booster_buyer() from public, anon, authenticated;

-- ═══ Payouts reads the orders it pays ═══
create or replace function public.can_view_orders() returns boolean language sql stable security definer set search_path = public as $$
  select public.has_perm('orders') or public.has_perm('routing') or public.has_perm('payments') or public.has_perm('reports') or public.has_perm('chat')
      or public.has_perm('payouts') $$;   -- 46
drop policy if exists "teams payouts read" on public.teams;
create policy "teams payouts read" on public.teams for select using (public.has_perm('payouts'));

-- ═══ the functions, from their newest copy ═══

-- orders_perm_guard (22, with the 46 lines marked)
create or replace function public.orders_perm_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.jwt_claim('role') = 'service_role' or public.is_platform_admin()
     or public.is_team_staff(old.team_id) or (old.fulfil_team is not null and public.is_team_staff(old.fulfil_team))
     or coalesce(current_setting('app.market', true), '') = '1' or coalesce(current_setting('app.custom_link', true), '') = '1' then return new; end if;   -- 46
  if new.payment_status is distinct from old.payment_status and not public.has_perm('payments') then raise exception 'You need the Payments permission to change payment'; end if;
  if (new.status is distinct from old.status or new.archived is distinct from old.archived or new.assigned_to is distinct from old.assigned_to
      or new.assigned_name is distinct from old.assigned_name or new.staff_notes is distinct from old.staff_notes) and not public.has_perm('orders') then
    raise exception 'You need the Orders permission to change this order'; end if;
  return new;
end $$;

-- custom_offer_accept (43, with the 46 lines marked)
create or replace function public.custom_offer_accept(p_token text, p_name text, p_discord text, p_email text) returns text
language plpgsql security definer set search_path = public as $$
declare o public.custom_offers; t public.teams; ft uuid; ord public.orders; c text; n int := 0; share numeric; nm text;
begin
  if coalesce(trim(p_name), '') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if coalesce(trim(p_discord), '') = '' and coalesce(trim(p_email), '') = '' then raise exception 'Add a Discord username or an email so we can reach you'; end if;
  if char_length(coalesce(p_discord, '')) > 120 or char_length(coalesce(p_email, '')) > 160 then raise exception 'Some text is too long'; end if;
  if coalesce(p_email, '') <> '' and p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email address doesn''t look right'; end if;
  select * into o from public.custom_offers where token = p_token and char_length(coalesce(p_token, '')) = 32 for update;
  if not found then raise exception 'This link is not valid'; end if;
  if o.status = 'taken' then raise exception 'This link was already used'; end if;
  if o.status = 'cancelled' or o.expires_at <= now() then raise exception 'This link is no longer open. Ask your booster for a new one'; end if;
  if public.is_suspended(o.booster_id) then raise exception 'This booster is not available'; end if;
  select * into t from public.teams where is_host;
  if not found then raise exception 'The site is not ready for orders'; end if;
  -- the booster must be in the host team, or in a team that can fulfil the order
  if exists (select 1 from public.team_members where team_id = t.id and user_id = o.booster_id) then ft := null;
  else
    select team_id into ft from public.team_members where user_id = o.booster_id and role = 'booster' order by created_at limit 1;
    if ft is null then raise exception 'This booster is not available'; end if;
  end if;
  share := (select custom_link_share_percent from public.job_settings where id = 1);
  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, fulfil_team, game, game_name, category, customer_name, discord, email, items, total, subtotal,
                                notes, payment_plan, source, share_base, share_percent, house_percent)
      values (auth.uid(), c, t.id, ft, null, o.game, 'Custom service', trim(p_name), nullif(trim(p_discord), ''), nullif(trim(p_email), ''),
              jsonb_build_array(jsonb_build_object('title', o.title, 'category', 'Custom service', 'qty', 1, 'price', o.price, 'opts', coalesce(o.description, ''))),
              o.price, o.price, 'Custom link from the booster', 'upfront', 'Custom link', share, share, 100 - share)
      returning * into ord;
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  perform set_config('app.custom_link', '1', true);    -- 46: this failed for a client who was signed in
  perform public.order_assign_to(ord, o.booster_id, 'Custom link');
  perform set_config('app.custom_link', '', true);
  update public.custom_offers set status = 'taken', order_id = ord.id where id = o.id;
  perform public.notify(o.booster_id, 'custom_link', 'Your custom link was opened', coalesce(trim(p_name), 'A client') || ' ordered "' || o.title || '". The job starts when they have paid.', null, ord.id);
  return c;
end $$;

-- orders_guard (45, with the 46 lines marked)
create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
        market boolean := coalesce(current_setting('app.market', true), '') = '1';
        pts boolean := coalesce(current_setting('app.points', true), '') = '1';   -- 45: the points functions may change the total of an unpaid order
begin
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  if not pts then new.total := old.total; new.points_used := old.points_used; new.points_value := old.points_value; end if;
  new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at; new.client_id := old.client_id;
  new.kind := old.kind;
  if coalesce(current_setting('app.confirm', true), '') <> '1' then new.client_confirmed_at := old.client_confirmed_at; end if;
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and not market and not pts and coalesce(current_setting('app.confirm', true), '') <> '1' and not (public.is_team_admin(old.team_id) or public.has_perm('orders')) then
    if new.archived is distinct from old.archived or (new.status = 'cancelled' and old.status <> 'cancelled') then
      raise exception 'Only an admin can cancel or archive orders';
    end if;
    if not routing and not public.is_team_staff(old.team_id) and old.fulfil_team is null and not public.has_perm('payments') and not public.has_perm('payouts')
       and coalesce(current_setting('app.custom_link', true), '') <> '1' then   -- 46: finalizing a split, and a signed-in client taking a custom link (assigned by a checked function)
      raise exception 'Accept this order first';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;

-- review_order_proof: nobody checks the proof of their own job (20, with the 46 lines marked)
create or replace function public.review_order_proof(p_order uuid, p_checked boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_close_orders() then raise exception 'Only an admin can check proof and complete orders'; end if;
  perform public.order_self_deal(p_order, 'check', n);   -- 46
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if p_checked then
    if not found or c.work_state = 'none' then raise exception 'The booster has not sent proof yet'; end if;
    if c.checked then raise exception 'Already checked'; end if;
    if c.work_state = 'sent_back' then raise exception 'You sent this proof back. Wait for new proof from the booster'; end if;
    if o.status <> 'in_progress' then raise exception 'Only orders in progress can be completed'; end if;
    update public.order_closeout set checked = true, work_state = 'checked', checked_by = auth.uid(), checked_by_name = nm, checked_at = now(),
      review_note = coalesce(n, review_note), updated_at = now() where order_id = o.id;
    perform set_config('app.finish', '1', true);
    update public.orders set status = 'completed' where id = o.id;
    perform set_config('app.finish', '', true);
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      values (o.id, o.team_id, nm, 'review', 'Checked the proof and completed the order' || coalesce(': ' || n, ''));
    perform public.audit('order.checked', 'orders', o.code, jsonb_build_object('checked', false), jsonb_build_object('checked', true), n);
  else
    if not found or not c.checked then raise exception 'This order is not checked'; end if;
    if c.payout_sent then raise exception 'The booster was already paid for this order, so "Checked" stays on'; end if;
    update public.order_closeout set checked = false, work_state = 'submitted', review_note = coalesce(n, review_note), updated_at = now() where order_id = o.id;
    if o.status = 'completed' then
      perform set_config('app.finish', '1', true);
      update public.orders set status = 'in_progress' where id = o.id;
      perform set_config('app.finish', '', true);
    end if;
    insert into public.order_events(order_id, team_id, actor_name, kind, detail)
      values (o.id, o.team_id, nm, 'review', 'Removed "Checked": the order is back in progress' || coalesce(': ' || n, ''));
    perform public.audit('order.checked', 'orders', o.code, jsonb_build_object('checked', true), jsonb_build_object('checked', false), n);
  end if;
end $$;

-- send_back_proof (20, with the 46 lines marked)
create or replace function public.send_back_proof(p_order uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; t public.teams; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_close_orders() then raise exception 'Only an admin can review proof'; end if;
  perform public.order_self_deal(p_order, 'send back', n);   -- 46
  if n is null then raise exception 'Write what the booster needs to fix'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if not found or c.work_state <> 'submitted' then raise exception 'There is no proof waiting for a check'; end if;
  update public.order_closeout set work_state = 'sent_back', review_note = n, updated_at = now() where order_id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, nm, 'review', 'Sent the proof back: ' || n);
  select * into t from public.teams where id = o.team_id;
  perform public.discord_post(coalesce(o.fulfil_team, o.team_id),
    public.order_embed(o, t, '↩️ ' || o.code || ' · Proof sent back to ' || coalesce(c.payee_name, 'the booster') || ': ' || left(n, 150), 16096779, false));
end $$;

-- record_payout (29, with the 46 lines marked)
create or replace function public.record_payout(p_order uuid, p_paths text[], p_amount numeric default null, p_method text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; files text[]; p text; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000); m text := left(nullif(trim(coalesce(p_method, '')), ''), 80);
begin
  if not public.can_pay_out() then raise exception 'You need the Payouts permission to record a payment'; end if;
  perform public.order_self_deal(p_order, 'pay', n);   -- 46
  if p_amount is not null and p_amount < 0 then raise exception 'The amount can''t be negative'; end if;
  perform public.order_tick(p_order);   -- 29: a protection period that has ended confirms the order first
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if not found or not c.checked or o.status <> 'completed' then raise exception 'Tick "Checked" first. Payment comes after the work is checked'; end if;
  if c.payout_sent then raise exception 'Payment was already recorded for this order'; end if;
  -- 29 (decision D9): the buyer confirmed, or the protection period ended with no open dispute
  if public.order_payout_problem(o) is not null then raise exception '%', public.order_payout_problem(o); end if;
  files := public.proof_files(o, p_paths, 'payout');
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (o.id, 'payout', p, n, auth.uid(), nm);
  end loop;
  update public.order_closeout set payout_sent = true, payout_by = auth.uid(), payout_by_name = nm, payout_at = now(),
    payout_amount = round(p_amount, 2), payout_method = m, payout_note = n, updated_at = now() where order_id = o.id;
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, nm, 'payout', 'Payment sent to ' || coalesce(c.payee_name, 'the booster')
            || coalesce(' · $' || round(p_amount, 2)::text, '') || coalesce(' · ' || m, '') || coalesce(' · ' || n, ''));
  perform public.audit('money.payout_sent', 'orders', o.code, jsonb_build_object('payout_sent', false),
    jsonb_build_object('payout_sent', true, 'payee', c.payee_user, 'amount', round(p_amount, 2), 'method', m), n);
end $$;

-- admin_confirm_for_buyer (the bulk one calls this one) (39, with the 46 lines marked)
create or replace function public.admin_confirm_for_buyer(p_order uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; why text;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to confirm for the buyer'; end if;
  perform public.order_self_deal(p_order, 'confirm', p_reason);   -- 46
  why := public.admin_reason(p_reason, 'why you confirm for the buyer');
  o := public.admin_order_lock(p_order);
  if public.order_has_open_dispute(o.id) then raise exception 'The client reported a problem with this order. Decide the report first'; end if;
  perform public.assert_stage(o.id, array['awaiting_customer']);
  perform set_config('app.confirm', '1', true);
  perform set_config('app.admin_confirm', why, true);       -- orders_audit writes the history line with this reason
  update public.orders set client_confirmed_at = now() where id = o.id and client_confirmed_at is null;
  perform set_config('app.confirm', '', true);
  perform set_config('app.admin_confirm', '', true);
  perform public.audit('order.confirm_for_buyer', 'orders', o.code, null, jsonb_build_object('confirmed', true), left(why, 200));
end $$;

-- admin_assign (27, with the 46 lines marked)
create or replace function public.admin_assign(p_order uuid, p_user uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; r text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to assign orders'; end if;
  perform public.order_self_deal(p_order, 'assign', r, p_user);   -- 46: nobody assigns themselves, or their own order
  o := public.admin_order_lock(p_order);
  if o.archived then raise exception 'This order is archived'; end if;
  if o.status not in ('pending', 'in_progress') then raise exception 'Only pending or running orders can be assigned'; end if;
  if p_user is null then
    update public.orders set assigned_to = null, assigned_name = null, status = 'pending' where id = o.id;   -- back on the open list
    perform public.admin_order_event(o, 'assign', 'Unassigned' || case when o.status = 'in_progress' then ' (back to pending)' else '' end || coalesce(' · ' || r, ''));
    return;
  end if;
  perform public.order_assign_to(o, p_user, r);
  perform set_config('app.self_ok', '', true);   -- 46
end $$;

-- accept_application (27, with the 46 lines marked)
create or replace function public.accept_application(p_application uuid) returns void
language plpgsql security definer set search_path = public as $$
declare a public.order_applications; o public.orders;
begin
  if not public.has_perm('orders') then raise exception 'You need the Orders permission to accept boosters'; end if;
  select * into a from public.order_applications where id = p_application;
  if not found then raise exception 'Application not found'; end if;
  perform public.order_self_deal(a.order_id, 'assign', null, a.booster_id, true);   -- 46: not even the owner here: use Assign with a reason
  o := public.admin_order_lock(a.order_id);
  select * into a from public.order_applications where id = p_application for update;
  if a.status <> 'applied' then raise exception 'This application is already %', a.status; end if;
  perform public.job_accept_core(o, a, 'application accepted');
end $$;

-- job_apply_problem (27, with the 46 lines marked)
create or replace function public.job_apply_problem(o public.orders, p_user uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare g text[]; n int; mx int;
begin
  if p_user is null then return 'Sign in first'; end if;
  if public.is_suspended(p_user) then return 'This account is suspended'; end if;
  if o.kind = 'market' then return 'Marketplace orders are delivered by their seller'; end if;
  if o.client_id = p_user then return 'You placed this order, so you can''t take it as a job'; end if;   -- 46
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

-- set_order_split (06, with the 46 lines marked)
create or replace function public.set_order_split(p_order uuid, p_runs numeric, p_seats int, p_mode text, p_leftover text, p_house numeric, p_run_type text, p_source text) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order);
begin
  if t is null or not public.has_perm('payouts') then raise exception 'You need the Payouts permission to edit the split'; end if;   -- 46
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized. Re-open it first.'; end if;
  if coalesce(p_runs, 0) <= 0 then raise exception 'Runs must be above 0'; end if;
  perform set_config('app.split', '1', true);
  update public.orders set runs = p_runs, seats = greatest(coalesce(p_seats, 0), 0), split_mode = coalesce(p_mode, 'seats'), leftover_mode = coalesce(p_leftover, 'finishers'),
    house_percent = p_house, run_type = nullif(trim(coalesce(p_run_type,'')), ''), source = nullif(trim(coalesce(p_source,'')), '') where id = p_order;
end $$;

-- save_shares (06, with the 46 lines marked)
create or replace function public.save_shares(p_order uuid, p_shares jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); r jsonb;
begin
  if t is null or not public.has_perm('payouts') then raise exception 'You need the Payouts permission to edit the split'; end if;   -- 46
  if exists (select 1 from public.orders where id = p_order and split_locked_at is not null) then raise exception 'This split is finalized. Re-open it first.'; end if;
  delete from public.order_shares where order_id = p_order and batch_id is null;
  for r in select * from jsonb_array_elements(coalesce(p_shares, '[]'::jsonb)) loop
    if not exists (select 1 from public.boosters where id = (r->>'booster_id')::uuid and team_id = t) then raise exception 'That booster is not on this team'; end if;
    insert into public.order_shares(order_id, booster_id, done, manual_amount, note)
    values (p_order, (r->>'booster_id')::uuid, greatest(coalesce((r->>'done')::numeric, 0), 0), nullif(r->>'manual', '')::numeric, nullif(r->>'note', ''))
    on conflict (order_id, booster_id) do update set done = excluded.done, manual_amount = excluded.manual_amount, note = excluded.note;
  end loop;
end $$;

-- lock_split (39, with the 46 lines marked)
create or replace function public.lock_split(p_order uuid, p_lock boolean) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid := public.order_team(p_order); o public.orders; why text;
begin
  if t is null or not public.has_perm('payouts') then raise exception 'You need the Payouts permission to finalize a split'; end if;   -- 46
  perform set_config('app.split', '1', true);
  if p_lock then
    if not exists (select 1 from public.order_shares where order_id = p_order) then raise exception 'Add at least one booster first'; end if;
    perform public.order_tick(p_order);                     -- 39: a protection period that has ended confirms first
    select * into o from public.orders where id = p_order for update;
    why := public.order_hub_problem(o);                     -- 39: the payout rule
    if why is not null then raise exception '%', why; end if;
    update public.orders set split_locked_at = now() where id = p_order and split_locked_at is null;
  else
    if exists (select 1 from public.order_shares where order_id = p_order and batch_id is not null) then raise exception 'Part of this order is already paid out'; end if;
    update public.orders set split_locked_at = null where id = p_order;
  end if;
end $$;

-- make_payout_batch (39, with the 46 lines marked)
create or replace function public.make_payout_batch(p_team uuid, p_boosters uuid[], p_fx numeric, p_fee_percent numeric, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare bid uuid := gen_random_uuid(); bcode text; seq int; res jsonb; skipped jsonb; why text;
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission to pay out'; end if;   -- 46
  if coalesce(p_fx, 0) <= 0 then raise exception 'Enter the exchange rate (1 USD = ? local currency)'; end if;
  perform public.order_tick(null);      -- 39: protection periods that have ended confirm first
  -- 39: hold the orders, so "Pay booster" can't pay one of them at the same moment
  perform 1 from public.orders o where o.id in (select s.order_id from public.order_shares s join public.boosters b on b.id = s.booster_id
                                                where s.batch_id is null and b.team_id = p_team) order by o.id for update;
  create temporary table if not exists _owed(order_id uuid, booster_id uuid, amount numeric, runs numeric) on commit drop;
  truncate _owed;
  insert into _owed select s.order_id, s.booster_id, round(c.b_share, 4), least(s.done, o.runs)
    from public.order_shares s join public.orders o on o.id = s.order_id join public.boosters b on b.id = s.booster_id
    cross join lateral public.calc_shares(o.id) c
    where c.b_id = s.booster_id and o.split_locked_at is not null and s.batch_id is null and b.team_id = p_team and coalesce(o.fulfil_team, o.team_id) = p_team
      and (p_boosters is null or s.booster_id = any(p_boosters))
      and public.order_hub_problem(o) is null;   -- 39: the payout rule
  -- 39: what was left out, and why
  select coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'reason', q.reason) order by q.code), '[]'::jsonb) into skipped from (
    select distinct o.code, public.order_hub_problem(o) as reason
      from public.order_shares s join public.orders o on o.id = s.order_id join public.boosters b on b.id = s.booster_id
     where o.split_locked_at is not null and s.batch_id is null and b.team_id = p_team and coalesce(o.fulfil_team, o.team_id) = p_team
       and (p_boosters is null or s.booster_id = any(p_boosters))) q
   where q.reason is not null;
  -- 46: nobody pays themselves, or an order they placed (the owner may, with a written note)
  if exists (select 1 from _owed w join public.orders o2 on o2.id = w.order_id join public.boosters b2 on b2.id = w.booster_id
              where b2.user_id = auth.uid() or public.order_own_role(o2.id) is not null) then
    if not (public.is_owner() and char_length(trim(coalesce(p_note, ''))) >= 5) then
      raise exception 'This payout includes your own work or an order you placed. Another admin must pay it (the owner can, with a written note)'; end if;
    perform public.audit('money.payout_own', 'payout_batches', coalesce(bcode, 'new batch'), null, null, left(p_note, 200));
    perform public.admin_order_event(o3, 'own_job', 'The owner paid their own work: ' || left(p_note, 200)) from public.orders o3 where o3.id in (select w.order_id from _owed w) and public.order_own_role(o3.id) is not null;
  end if;
  if not exists (select 1 from _owed where amount > 0) then
    select string_agg((x.v->>'code') || ': ' || (x.v->>'reason'), ' · ') into why from (select v from jsonb_array_elements(skipped) v limit 3) x;
    if why is null then raise exception 'Nothing to pay. Finalize some orders first.'; end if;
    raise exception 'Nothing to pay. Not payable yet: %', why;
  end if;
  select count(*) + 1 into seq from public.payout_batches where code like 'PAY-' || to_char(now(), 'YYYYMMDD') || '-%';
  bcode := 'PAY-' || to_char(now(), 'YYYYMMDD') || '-' || lpad(seq::text, 4, '0');
  insert into public.payout_batches(id, team_id, code, fx_rate, note, created_by) values (bid, p_team, bcode, p_fx, nullif(trim(coalesce(p_note, '')), ''), auth.uid());
  insert into public.payout_lines(batch_id, booster_id, gross, fee, net, runs, orders)
    select bid, booster_id, round(sum(amount), 2), round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), round(sum(amount), 2) - round(sum(amount) * coalesce(p_fee_percent, 0) / 100, 2), sum(runs), count(*)
    from _owed group by booster_id having sum(amount) > 0;
  update public.order_shares s set batch_id = bid, paid_at = now(), paid_amount = w.amount from _owed w where s.order_id = w.order_id and s.booster_id = w.booster_id;
  select jsonb_build_object('id', bid, 'code', bcode, 'lines', (select count(*) from public.payout_lines where batch_id = bid), 'gross', (select sum(gross) from public.payout_lines where batch_id = bid), 'skipped', skipped) into res;
  return res;
end $$;

-- bulk_assign (06, with the 46 lines marked)
create or replace function public.bulk_assign(p_orders uuid[], p_boosters uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare o record; b uuid; n int := 0;
begin
  for o in select id, runs, coalesce(fulfil_team, team_id) as t from public.orders where id = any(p_orders) and split_locked_at is null loop
    if not public.has_perm('payouts') then raise exception 'You need the Payouts permission to edit the split'; end if;   -- 46
    foreach b in array p_boosters loop
      if not exists (select 1 from public.boosters where id = b and team_id = o.t) then raise exception 'That booster is not on this team'; end if;
      insert into public.order_shares(order_id, booster_id, done) values (o.id, b, o.runs) on conflict (order_id, booster_id) do update set done = excluded.done where public.order_shares.batch_id is null;
    end loop;
    n := n + 1;
  end loop;
  return n;
end $$;

-- set_line_fee (06, with the 46 lines marked)
create or replace function public.set_line_fee(p_batch uuid, p_booster uuid, p_fee numeric) returns void
language plpgsql security definer set search_path = public as $$
declare t uuid;
begin
  select team_id into t from public.payout_batches where id = p_batch;
  if t is null or not public.has_perm('payouts') then raise exception 'You need the Payouts permission to change a fee'; end if;   -- 46
  update public.payout_lines set fee = greatest(coalesce(p_fee, 0), 0), net = gross - greatest(coalesce(p_fee, 0), 0) where batch_id = p_batch and booster_id = p_booster;
end $$;

-- discord_order_action (39, with the 46 lines marked)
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
    if public.order_full_refund(o) then return jsonb_build_object('ok', false, 'error', 'This order is being refunded (or was refunded), so work can''t start on it.'); end if;   -- 39:
    if public.order_awaits_payment(o) then return jsonb_build_object('ok', false, 'error', 'Not paid yet. Work starts only after payment. Press "Mark paid" once the client has paid, then Start.'); end if;
    -- 37 (as 28): boosters apply on the website and an admin picks one (unless the owner chose first come, first served)
    if o.assigned_to is null and o.status = 'pending' and public.job_mode() = 'apply' then
      return jsonb_build_object('ok', false, 'error', 'Boosters apply on the website (Jobs page) and an admin picks one. Open this order on the website to accept a booster; then the booster presses Start.');
    end if;
    if o.assigned_to is null and public.has_perm('orders') then return jsonb_build_object('ok', false, 'error', 'An admin can''t give a job to themselves. Assign a booster on the website first.'); end if;   -- 46
    -- 37 (as 28): keep the booster who has the order
    update public.orders set status = 'in_progress', assigned_to = coalesce(o.assigned_to, uid),
      assigned_name = case when o.assigned_to is null then nm else o.assigned_name end
     where id = o.id and status = 'pending';
  elsif p_action = 'done' then update public.orders set status = 'completed' where id = o.id and status = 'in_progress';
  elsif p_action = 'reopen' then update public.orders set status = 'pending', assigned_to = null, assigned_name = null where id = o.id and status in ('in_progress','completed','cancelled');
  elsif p_action = 'cancel' then update public.orders set status = 'cancelled' where id = o.id and status in ('pending','in_progress');
  elsif p_action in ('paid', 'unpaid') and not public.has_perm('payments') then
    return jsonb_build_object('ok', false, 'error', 'Only an admin with the Payments permission can mark an order paid or unpaid.');   -- 46: same rule as the website
  elsif p_action = 'paid' then update public.orders set payment_status = 'paid' where id = o.id;
  elsif p_action = 'unpaid' then update public.orders set payment_status = 'unpaid' where id = o.id;
  elsif p_action = 'archive' then update public.orders set archived = true where id = o.id and status in ('completed','cancelled');
  else return jsonb_build_object('ok', false, 'error', 'Unknown action.'); end if;
  return jsonb_build_object('ok', true, 'actor', nm);
end $$;

-- market_record_payout (22, with the 46 lines marked)
create or replace function public.market_record_payout(p_seller uuid, p_method text, p_reference text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare amt numeric; pid uuid;
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission'; end if;
  if p_seller = auth.uid() and not (public.is_owner() and char_length(trim(coalesce(p_note, ''))) >= 5) then raise exception 'You cannot record your own payout. Another admin must do it (the owner can, with a written note)'; end if;   -- 46
  perform 1 from public.market_deals where seller_id = p_seller and state = 'completed' and payout_id is null for update;
  -- 46: a sale with a refund waiting is not payable yet
  select coalesce(sum(d.seller_amount), 0) into amt from public.market_deals d where d.seller_id = p_seller and d.state = 'completed' and d.payout_id is null
     and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending');
  if amt <= 0 then raise exception 'Nothing to pay this seller yet'; end if;
  insert into public.seller_payouts(seller_id, amount, method, reference, note, created_by)
    values (p_seller, amt, left(nullif(trim(p_method), ''), 40), left(nullif(trim(p_reference), ''), 200), left(nullif(trim(p_note), ''), 1000), auth.uid()) returning id into pid;
  update public.market_deals d set payout_id = pid, updated_at = now() where d.seller_id = p_seller and d.state = 'completed' and d.payout_id is null
     and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending');
  perform public.audit('market.payout', 'seller_payouts', pid::text, null, jsonb_build_object('seller', p_seller, 'amount', amt, 'reference', p_reference), left(p_note, 200));   -- 46
  return jsonb_build_object('id', pid, 'amount', amt);
end $$;

-- market_admin_complete (22, with the 46 lines marked)
create or replace function public.market_admin_complete(p_order uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare d public.market_deals;
begin
  if not public.can_close_orders() then raise exception 'Only an admin with the Orders permission can do this'; end if;
  select * into d from public.market_deals where order_id = p_order for update;
  perform public.order_self_deal(p_order, 'complete', p_note);   -- 46
  if exists (select 1 from public.refunds r where r.order_id = p_order and r.status = 'pending') then raise exception 'A refund is waiting for this order. Finish or cancel it first'; end if;   -- 46
  if not found or d.state not in ('paid', 'delivered') then raise exception 'Only paid or delivered marketplace orders can be completed'; end if;
  update public.market_deals set state = 'completed', completed_at = now(), completed_how = 'admin', updated_at = now() where order_id = p_order;
  perform public.market_order_status(p_order, 'completed', 'Completed by an admin' || coalesce(': ' || left(nullif(trim(p_note), ''), 300), ''));
end $$;

-- resolve_dispute (39, with the 46 lines marked)
create or replace function public.resolve_dispute(p_id uuid, p_resolution text, p_amount numeric default null, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare d public.disputes; o public.orders; nm text := public.chat_staff_name(); msg text; refunding boolean; pend public.refunds;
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
  -- 39: a refund decision moves no money and no longer marks the order refunded: it opens a waiting refund in the Refunds
  -- tab. Marketplace orders are not handled there, so they keep the old behaviour.
  refunding := p_resolution in ('full_refund', 'partial_refund') and o.kind <> 'market';
  if refunding then
    if o.payment_status = 'unpaid' then raise exception 'Nothing was paid for this order, so there is nothing to refund. Mark it paid first, or decide Redo or Reject'; end if;
    if o.payment_status = 'refunded' and p_resolution = 'partial_refund' then raise exception 'This order is already fully refunded. Decide Full refund or Reject'; end if;
    if o.payment_status = 'paid' then
      if exists (select 1 from public.refunds r where r.order_id = o.id and r.status = 'done') then
        raise exception 'A refund was already recorded for this order, and only one can be recorded here. Send any extra money by hand, then decide Redo or Reject'; end if;
      select * into pend from public.refunds r where r.order_id = o.id and r.status = 'pending' for update;
      if pend.id is not null and (pend.partial or p_resolution = 'partial_refund') then
        raise exception 'Another refund is already waiting for this order. Cancel it in the Refunds tab first, then decide'; end if;
    end if;
  end if;
  update public.disputes set status = case when p_resolution = 'reject' then 'rejected' else 'resolved' end, resolution = p_resolution,
    amount = case p_resolution when 'full_refund' then o.total when 'partial_refund' then round(p_amount, 2) end,
    note = left(nullif(trim(p_note), ''), 1000), resolved_by = auth.uid(), resolved_name = nm, resolved_at = now() where id = p_id returning * into d;
  -- 46: a marketplace refund opens a waiting refund too (it used to mark the order refunded with nothing in the Refunds tab).
  -- The order becomes refunded when an admin records the money as sent. Until then the seller can't be paid for this sale.
  if p_resolution in ('full_refund', 'partial_refund') and o.kind = 'market' and o.payment_status = 'paid' then
    if exists (select 1 from public.market_deals md where md.order_id = o.id and md.payout_id is not null) then
      raise exception 'The seller was already paid for this order. Settle it with the seller first, then decide Redo or Reject'; end if;
    if exists (select 1 from public.refunds x where x.order_id = o.id and x.status in ('pending', 'done')) then
      raise exception 'A refund is already recorded for this order. Look at the Refunds tab first'; end if;
    insert into public.refunds(order_id, dispute_id, amount, reason, method, requested_by, partial)
    values (o.id, d.id, case when p_resolution = 'partial_refund' then d.amount else coalesce((select pp.paid_amount from public.payments pp
              where pp.order_id = o.id and pp.status = 'paid' order by pp.paid_at desc nulls last limit 1), o.total) end,
            'Problem report decided: ' || replace(p_resolution, '_', ' '), 'manual', auth.uid(), p_resolution = 'partial_refund');
    perform public.admin_order_event(o, 'refund', 'Refund requested (by hand): the problem report was decided');
  end if;
  -- the order follows the decision (through the usual order rules and triggers)
  if refunding and o.payment_status = 'paid' then
    if pend.id is not null then update public.refunds set dispute_id = d.id where id = pend.id;          -- already asked from the tab
    else perform public.refund_request(o.id, 'Problem report decided: ' || replace(p_resolution, '_', ' '), d.id); end if;
  elsif refunding then
    update public.disputes set ledger_done = true where id = d.id;                                    -- the money is already back
  end if;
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

-- market_tick (22, with the 46 lines marked)
create or replace function public.market_tick() returns void language plpgsql security definer set search_path = public as $$
declare st public.market_settings; d record;
begin
  select * into st from public.market_settings where id = 1;
  for d in select md.order_id from public.market_deals md join public.orders o on o.id = md.order_id
           where md.state = 'awaiting_payment' and o.payment_status = 'unpaid' and md.created_at < now() - make_interval(hours => st.unpaid_hours)
           for update of md skip locked loop
    perform public.market_order_status(d.order_id, 'cancelled', 'Cancelled: not paid in time');
  end loop;
  for d in select md.order_id from public.market_deals md
           where md.state = 'delivered' and md.release_after <= now()
             and not exists (select 1 from public.disputes x where x.order_id = md.order_id and x.status = 'open')
             and not exists (select 1 from public.refunds r where r.order_id = md.order_id and r.status = 'pending')   -- 46
           for update skip locked loop
    update public.market_deals set state = 'completed', completed_at = now(), completed_how = 'auto', updated_at = now() where order_id = d.order_id;
    perform public.market_order_status(d.order_id, 'completed', 'Completed: protection period ended with no dispute');
  end loop;
end $$;

-- my_seller (22, with the 46 lines marked)
create or replace function public.my_seller() returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.sellers; st public.market_settings;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  perform public.market_tick();
  select * into s from public.sellers where user_id = auth.uid();
  select * into st from public.market_settings where id = 1;
  return jsonb_build_object(
    'application', (select jsonb_build_object('id', id, 'status', status, 'decision_note', decision_note, 'created_at', created_at, 'decided_at', decided_at)
                    from public.seller_applications where user_id = auth.uid() order by created_at desc limit 1),
    'seller', case when s.user_id is null then null else jsonb_build_object('display_name', s.display_name, 'slug', s.slug, 'status', s.status,
      'status_reason', s.status_reason, 'payout_method', s.payout_method, 'payout_details', s.payout_details, 'created_at', s.created_at,
      'commission_percent', coalesce(s.commission_percent, st.commission_percent)) end,
    'protection_days', st.protection_days,
    'listings', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'category_id', l.category_id, 'category', c.name, 'game', c.game, 'game_name', g.name,
        'unit', c.unit, 'title', l.title, 'description', l.description, 'price', l.price, 'stock', l.stock, 'min_qty', l.min_qty, 'max_qty', l.max_qty,
        'delivery_minutes', l.delivery_minutes, 'region', l.region, 'status', l.status, 'hidden_reason', l.hidden_reason, 'updated_at', l.updated_at)
        order by l.updated_at desc)
      from public.market_listings l join public.market_categories c on c.id = l.category_id join public.market_games g on g.slug = c.game
      where l.seller_id = auth.uid() and l.status <> 'removed'), '[]'::jsonb),
    'balance', jsonb_build_object(
      'pending', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals where seller_id = auth.uid() and state = 'completed' and payout_id is null
                   and not exists (select 1 from public.refunds r where r.order_id = market_deals.order_id and r.status = 'pending')), 0)   -- 46
     ,
      'paid_out', coalesce((select sum(amount) from public.seller_payouts where seller_id = auth.uid()), 0)));
end $$;

-- market_sellers_admin (22, with the 46 lines marked)
create or replace function public.market_sellers_admin() returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare pay boolean := public.has_perm('payouts');
begin
  if not (pay or public.has_perm('users')) then raise exception 'You need the Payouts or Users permission'; end if;
  perform public.market_tick();
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', s.user_id, 'name', s.display_name, 'slug', s.slug, 'email', u.email, 'status', s.status,
      'status_reason', s.status_reason, 'commission_percent', s.commission_percent, 'created_at', s.created_at,
      'payout_method', case when pay then s.payout_method end, 'payout_details', case when pay then s.payout_details end,
      'offers', (select count(*) from public.market_listings l where l.seller_id = s.user_id and l.status = 'active'),
      'sales', (select count(*) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed'),
      'pending', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state in ('paid', 'delivered')), 0),
      'available', coalesce((select sum(seller_amount) from public.market_deals d where d.seller_id = s.user_id and d.state = 'completed' and d.payout_id is null
                   and not exists (select 1 from public.refunds r where r.order_id = d.order_id and r.status = 'pending')), 0)   -- 46
     ,
      'paid_out', coalesce((select sum(amount) from public.seller_payouts p where p.seller_id = s.user_id), 0))
      order by s.display_name)
    from public.sellers s join auth.users u on u.id = s.user_id), '[]'::jsonb);
end $$;

-- import_ledger (06, with the 46 lines marked)
create or replace function public.import_ledger(p_team uuid, p_game text, p_rows jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.teams; r jsonb; s jsonb; oid uuid; bid uuid; n int := 0; skipped int := 0; seq int; gname text; key text; usd numeric; d timestamptz; cur text; fx numeric;
begin
  if not public.has_perm('payouts') then raise exception 'You need the Payouts permission to import history'; end if;   -- 46
  select * into t from public.teams where id = p_team;
  select coalesce(data->>'name', p_game) into gname from public.items where team_id = p_team and kind = 'game' and data->>'slug' = p_game limit 1;
  perform set_config('app.import', '1', true); perform set_config('app.split', '1', true);
  select coalesce(max((substring(code from '-H(\d+)$'))::int), 0) into seq from public.orders where team_id = p_team and code ~ '-H\d+$';
  for r in select * from jsonb_array_elements(p_rows) loop
    cur := upper(coalesce(nullif(r->>'currency', ''), 'USD')); fx := coalesce(nullif(r->>'rate', '')::numeric, 1);
    usd := round(coalesce((r->>'price')::numeric, 0) * fx, 2);
    d := coalesce(nullif(r->>'date', '')::timestamptz, now());
    key := concat_ws('|', r->>'date', r->>'ref', r->>'service', r->>'price', r->>'buyer', r->>'runs');
    if exists (select 1 from public.orders where team_id = p_team and import_key = key) then skipped := skipped + 1; continue; end if;
    seq := seq + 1; oid := gen_random_uuid();
    insert into public.orders(id, code, team_id, fulfil_team, game, game_name, customer_name, items, total, notes, payment_plan, status, payment_status, runs, seats, run_type, source, currency, orig_price, fx_rate,
        imported, import_key, created_at, completed_at, paid_at, assigned_name)
      values (oid, t.code_prefix || '-H' || lpad(seq::text, 4, '0'), p_team, p_team, p_game, gname, coalesce(nullif(r->>'buyer', ''), 'Imported'),
        jsonb_build_array(jsonb_build_object('title', coalesce(nullif(r->>'service', ''), 'Imported order'), 'qty', coalesce((r->>'runs')::numeric, 1), 'price', round(usd / greatest(coalesce((r->>'runs')::numeric, 1), 1), 2))),
        usd, nullif(concat_ws(' · ', nullif(r->>'ref', ''), nullif(r->>'note', '')), ''), 'after', 'completed', 'paid', greatest(coalesce((r->>'runs')::numeric, 1), 1), greatest(coalesce((r->>'seats')::int, 0), 0),
        nullif(r->>'run_type', ''), nullif(r->>'source', ''), cur, (r->>'price')::numeric, fx, true, key, d, d, d, nullif(r->>'source', ''));
    for s in select * from jsonb_array_elements(coalesce(r->'shares', '[]'::jsonb)) loop
      insert into public.boosters(team_id, name) values (p_team, trim(s->>'name')) on conflict do nothing;
      select id into bid from public.boosters where team_id = p_team and lower(name) = lower(trim(s->>'name'));
      insert into public.order_shares(order_id, booster_id, done) values (oid, bid, coalesce((s->>'done')::numeric, 0)) on conflict do nothing;
    end loop;
    if coalesce((r->>'lock')::boolean, false) and exists (select 1 from public.order_shares where order_id = oid) then update public.orders set split_locked_at = now() where id = oid; end if;
    n := n + 1;
  end loop;
  return jsonb_build_object('imported', n, 'skipped', skipped);
end $$;

-- order_staff_actions (39, with the 46 lines marked)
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
  if job and o.status = 'pending' and not public.order_awaits_payment(o) and starter and not public.order_full_refund(o) then a := array_append(a, 'start_job'); end if;   -- 39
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
  if payer and checked and o.status = 'completed' and not c.payout_sent and public.order_payout_problem(o) is null then a := array_append(a, 'record_payout'); end if;   -- 29: payout gate
  if c.order_id is not null and (closer or payer or lead or o.assigned_to = uid) then a := array_append(a, 'view_proof'); end if;

  -- admin buttons (admin_mark_paid, admin_assign, admin_cancel, admin_reopen, admin_archive, admin_unarchive)
  if pay_p and o.kind <> 'market' and o.status <> 'cancelled' and o.payment_status = 'unpaid' then a := array_append(a, 'mark_paid'); end if;
  if orders_p and o.kind <> 'market' and not o.archived and live then a := array_append(a, 'assign'); end if;
  if orders_p and o.kind <> 'market' and live then a := array_append(a, 'cancel'); end if;
  if orders_p and o.kind <> 'market' and o.status in ('completed', 'cancelled')
     and not (o.assigned_to is not null and (public.order_awaits_payment(o) or public.order_full_refund(o))) then a := array_append(a, 'reopen'); end if;   -- 39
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
  -- 39: confirm on the buyer's behalf (admin_confirm_for_buyer: Orders permission, waiting for the client, no open dispute)
  if orders_p and o.kind <> 'market' and public.order_stage_of(o) = 'awaiting_customer' and not public.order_has_open_dispute(o.id) then
    a := array_append(a, 'confirm_for_buyer'); end if;
  -- 46: no buttons for deciding about your own job (the owner keeps them, and writes a reason)
  if (closer or payer) and not public.is_owner() and public.order_own_role(o.id) is not null then
    a := array(select x from unnest(a) x where x not in ('assign', 'accept_application', 'check_proof', 'uncheck_proof', 'send_back_proof', 'record_payout', 'confirm_for_buyer')); end if;
  -- 46: taking a free job for yourself is an assignment, so other admins don't get the Start button for it
  if orders_p and not public.is_owner() and o.assigned_to is null then a := array_remove(a, 'start_job'); end if;
  return a;
end $$;

-- team_balances (39, with the 46 lines marked)
create or replace function public.team_balances(p_team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team) or public.has_perm('payouts');   -- 46: the person who pays sees how to pay
begin
  if not (public.is_team_staff(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'active', b.active, 'user_id', b.user_id, 'linked', b.user_id is not null,
      'email', case when adm or b.user_id = auth.uid() then bp.email end, 'payout_method', case when adm or b.user_id = auth.uid() then bp.payout_method end,
      'owed', coalesce(w.owed, 0), 'pending', coalesce(w.pending, 0), 'owed_runs', coalesce(w.owed_runs, 0), 'pending_runs', coalesce(w.pending_runs, 0),
      'paid_gross', coalesce(p.gross, 0), 'paid_fee', coalesce(p.fee, 0), 'paid_net', coalesce(p.net, 0), 'paid_runs', coalesce(p.runs, 0), 'batches', coalesce(p.batches, 0),
      'last_paid', p.last_paid) order by b.active desc, b.name)
    from public.boosters b
    left join public.booster_private bp on bp.booster_id = b.id
    left join lateral (
      select sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then c.b_share end) as owed,   -- 39
             sum(case when o.split_locked_at is null then c.b_share end) as pending,
             sum(case when o.split_locked_at is not null and s.batch_id is null and public.order_hub_problem(o) is null then least(s.done, o.runs) end) as owed_runs,
             sum(case when o.split_locked_at is null then least(s.done, o.runs) end) as pending_runs
      from public.order_shares s join public.orders o on o.id = s.order_id
      cross join lateral public.calc_shares(o.id) c
      where s.booster_id = b.id and c.b_id = b.id and s.batch_id is null and not public.order_full_refund(o)
        and not exists (select 1 from public.order_closeout x where x.order_id = o.id and x.payout_sent)) w on true
    left join lateral (
      select sum(l.gross) as gross, sum(l.fee) as fee, sum(l.net) as net, sum(l.runs) as runs, count(*) as batches, max(pb.created_at) as last_paid
      from public.payout_lines l join public.payout_batches pb on pb.id = l.batch_id where l.booster_id = b.id) p on true
    where b.team_id = p_team and (adm or b.user_id = auth.uid())), '[]'::jsonb);
end $$;

-- team_batches (06, with the 46 lines marked)
create or replace function public.team_batches(p_team uuid, p_limit int default 60) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare adm boolean := public.is_team_admin(p_team) or public.has_perm('payouts');   -- 46: the person who pays sees how to pay
begin
  if not (public.is_team_staff(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(jsonb_build_object('id', pb.id, 'code', pb.code, 'fx_rate', pb.fx_rate, 'note', pb.note, 'created_at', pb.created_at,
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('booster_id', l.booster_id, 'name', b.name, 'gross', l.gross, 'fee', l.fee, 'net', l.net, 'runs', l.runs, 'orders', l.orders, 'local', round(l.net * pb.fx_rate, 2)) order by b.name), '[]'::jsonb)
                from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and (adm or b.user_id = auth.uid()))) order by pb.created_at desc)
    from (select * from public.payout_batches where team_id = p_team order by created_at desc limit greatest(least(coalesce(p_limit, 60), 300), 1)) pb
    where adm or exists (select 1 from public.payout_lines l join public.boosters b on b.id = l.booster_id where l.batch_id = pb.id and b.user_id = auth.uid())), '[]'::jsonb);
end $$;

-- team_ledger (39, with the 46 lines marked)
create or replace function public.team_ledger(p_team uuid, p_limit int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.is_team_staff(p_team) or public.has_perm('payouts') or public.has_perm('reports')) then raise exception 'Not allowed'; end if;   -- 46
  return coalesce((select jsonb_agg(x order by (x->>'sort') desc) from (
    select jsonb_build_object('id', o.id, 'code', o.code, 'sort', coalesce(o.completed_at, o.created_at), 'created_at', o.created_at, 'completed_at', o.completed_at,
      'game', o.game, 'game_name', o.game_name, 'customer', o.customer_name, 'service', coalesce(o.items->0->>'title', ''), 'total', o.total, 'status', o.status, 'payment_status', o.payment_status,
      'runs', o.runs, 'seats', o.seats, 'split_mode', o.split_mode, 'leftover_mode', o.leftover_mode, 'house_percent', o.house_percent,
      'locked', o.split_locked_at is not null, 'hold', public.order_hub_problem(o), 'run_type', o.run_type, 'source', o.source, 'currency', o.currency, 'orig_price', o.orig_price, 'fx_rate', o.fx_rate,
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

select 'roles phase 1 ready: money needs its permission, nobody decides on their own job, boosters can''t buy' as result;

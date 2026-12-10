-- 20_closeout.sql: only an admin ends an order, and only after checking a proof screenshot (george, 2026-12-10).
-- Numbered 20 on purpose: 19 is reserved for the "payment before service" change being built in parallel.
-- Additive and safe to run twice: two new tables, one new private Storage bucket, new functions, two new triggers.
-- Nothing is dropped, renamed or deleted, and no existing data is changed.
--
-- The flow:
--   1. The booster works the job (Start work, as before).
--   2. The booster presses "Send proof" and uploads one or more screenshots of the finished work (private bucket order-proofs).
--      The order stays "In progress" and shows "Proof sent, waiting for admin check".
--   3. An admin looks at the screenshots, talks to the client and the booster, then either
--        * ticks "Checked"  -> the order becomes Completed (this is the ONLY way an order becomes Completed now), or
--        * presses "Send back" with a note -> the booster fixes it and sends new proof.
--   4. An admin pays the booster outside the site, then ticks "Payment sent" and must upload a screenshot of that payment.
--   Every step records who and when (order_closeout, order_proofs, order history, and the owner's audit log for money).
--
-- Who is "an admin" here:
--   * check / send back / complete: the owner, a full admin, or an admin with the Orders permission
--   * payment sent:                 the owner, a full admin, or an admin with the Payouts permission
--   Team leaders and plain boosters can no longer mark an order Completed (also not through the Discord "Done" button).
--   The SQL Editor (the database itself) can still change a status by hand for repairs.
--
-- Marketplace sellers (not built yet): order_closeout.payee_kind already allows 'seller', so a seller's item delivery can use
-- the same proof -> Checked -> Payment sent steps later without a new table.

-- ── who may do what ──
create or replace function public.can_close_orders() returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.is_platform_admin() or public.has_perm('orders')) $$;

create or replace function public.can_pay_out() returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.is_platform_admin() or public.has_perm('payouts')) $$;

-- ── tables (read through policies, written only by the functions below) ──
create table if not exists public.order_closeout (
  order_id        uuid primary key references public.orders(id) on delete restrict,   -- an order with proof or a payout can't be hard-deleted
  payee_kind      text not null default 'booster' check (payee_kind in ('booster', 'seller')),
  payee_user      uuid,
  payee_name      text,
  work_state      text not null default 'none' check (work_state in ('none', 'submitted', 'sent_back', 'checked')),
  submitted_at    timestamptz,
  submitted_by    uuid,
  review_note     text,
  checked         boolean not null default false,
  checked_by      uuid,
  checked_by_name text,
  checked_at      timestamptz,
  payout_sent     boolean not null default false,
  payout_by       uuid,
  payout_by_name  text,
  payout_at       timestamptz,
  payout_amount   numeric check (payout_amount is null or payout_amount >= 0),
  payout_currency text not null default 'USD',
  payout_method   text,
  payout_note     text,
  updated_at      timestamptz not null default now()
);

create table if not exists public.order_proofs (
  id       bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete restrict,
  kind     text not null check (kind in ('work', 'payout')),
  path     text not null unique,                 -- file in the private bucket order-proofs: <order id>/<kind>/<file>
  note     text,
  by_user  uuid,
  by_name  text,
  at       timestamptz not null default now()
);
create index if not exists order_proofs_order on public.order_proofs(order_id, at);

-- who may read the closeout of an order: admins who check or pay, the team staff of the order, and the booster on it.
-- (Plain boosters only see their own jobs anyway: the restrictive "orders booster scope" policy from 18 applies inside.)
create or replace function public.closeout_visible(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_close_orders() or public.can_pay_out() or exists (
    select 1 from public.orders o where o.id = p_order and auth.uid() is not null
      and (o.assigned_to = auth.uid() or public.order_is_lead(o.team_id, o.fulfil_team)
           or exists (select 1 from public.order_closeout c where c.order_id = o.id and c.payee_user = auth.uid()))) $$;

alter table public.order_closeout enable row level security;
alter table public.order_proofs enable row level security;
revoke all on public.order_closeout, public.order_proofs from anon, authenticated;
grant select on public.order_closeout, public.order_proofs to authenticated;
revoke all on sequence public.order_proofs_id_seq from anon, authenticated;
drop policy if exists "closeout read" on public.order_closeout;
create policy "closeout read" on public.order_closeout for select to authenticated using (public.closeout_visible(order_id));
drop policy if exists "proofs read" on public.order_proofs;
create policy "proofs read" on public.order_proofs for select to authenticated
  using (public.closeout_visible(order_id) and (kind = 'work' or public.can_close_orders() or public.can_pay_out()
         or exists (select 1 from public.order_closeout c where c.order_id = order_proofs.order_id and c.payee_user = auth.uid())));

-- ── private Storage bucket for the screenshots (images only, 8 MB each) ──
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('order-proofs', 'order-proofs', false, 8388608, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- the order id from a file name "<order id>/<kind>/<file>", or null if the name is not in that shape
create or replace function public.proof_path_order(p_name text, p_kind text) returns uuid
language sql immutable set search_path = public as $$
  select case when p_name ~ ('^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' || p_kind || '/[A-Za-z0-9._-]{1,120}$')
              then split_part(p_name, '/', 1)::uuid end $$;

create or replace function public.proof_can_upload(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    exists (select 1 from public.orders o where o.id = public.proof_path_order(p_name, 'work') and not o.archived and o.status = 'in_progress'
              and (o.assigned_to = auth.uid() or public.order_is_lead(o.team_id, o.fulfil_team) or public.can_close_orders()))
    or (public.can_pay_out() and exists (select 1 from public.orders o where o.id = public.proof_path_order(p_name, 'payout'))) ) $$;

create or replace function public.proof_can_read(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    public.can_close_orders() or public.can_pay_out()
    or exists (select 1 from public.orders o where o.id = public.proof_path_order(p_name, 'work')
                 and (o.assigned_to = auth.uid() or public.order_is_lead(o.team_id, o.fulfil_team)))
    or exists (select 1 from public.order_closeout c where c.order_id = public.proof_path_order(p_name, 'payout') and c.payee_user = auth.uid())) $$;

-- upload and view only; no update or delete policy, so a screenshot can't be swapped or removed from the website
drop policy if exists "order proofs insert" on storage.objects;
create policy "order proofs insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'order-proofs' and public.proof_can_upload(name));
drop policy if exists "order proofs read" on storage.objects;
create policy "order proofs read" on storage.objects for select to authenticated
  using (bucket_id = 'order-proofs' and public.proof_can_read(name));

-- ── the guard: Completed only through the admin's "Checked" ──
create or replace function public.orders_finish_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare c public.order_closeout;
begin
  if new.status is not distinct from old.status or coalesce(current_setting('app.finish', true), '') = '1' then return new; end if;
  -- the database itself (SQL Editor, migrations): allowed, so the owner can still repair data by hand. The Discord bot and
  -- payment webhooks run as service_role and are NOT the database itself.
  if auth.uid() is null and coalesce(public.jwt_claim('role'), '') <> 'service_role' then return new; end if;
  if new.status = 'completed' then
    raise exception 'Only an admin can complete an order. The booster sends a proof screenshot, then an admin ticks "Checked".';
  end if;
  if old.status = 'completed' then
    select * into c from public.order_closeout where order_id = old.id;
    if found and c.checked then
      if public.jwt_claim('role') = 'service_role' or (auth.uid() is not null and not public.can_close_orders()) then
        raise exception 'Only an admin can reopen an order that an admin checked';
      end if;
      update public.order_closeout set checked = false, work_state = 'submitted', updated_at = now() where order_id = old.id;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail)
        values (old.id, old.team_id, coalesce(public.chat_staff_name(), 'System'), 'review', 'Reopened: "Checked" was removed');
    end if;
  end if;
  return new;
end $$;
drop trigger if exists orders_zzzzz_finish_guard on public.orders;
-- runs after 19's orders_zzzz_pay_first, so "not paid yet" is the message people see first
create trigger orders_zzzzz_finish_guard before update on public.orders for each row execute function public.orders_finish_guard();

-- an order with proof or payment screenshots is evidence: archive it instead of deleting it (friendly message for the
-- "on delete restrict" rule above; orders without any proof can still be deleted as before)
create or replace function public.orders_keep_proof() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.order_closeout where order_id = old.id) or exists (select 1 from public.order_proofs where order_id = old.id) then
    raise exception 'Order % has proof or payment screenshots, so it can''t be deleted. Archive it instead.', old.code;
  end if;
  return old;
end $$;
drop trigger if exists orders_keep_proof on public.orders;
create trigger orders_keep_proof before delete on public.orders for each row execute function public.orders_keep_proof();

-- ── checks used by the functions ──
create or replace function public.proof_files(o public.orders, p_paths text[], p_kind text) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare p text; out text[] := '{}';
begin
  if p_paths is null or cardinality(p_paths) = 0 then raise exception 'Add at least one screenshot'; end if;
  if cardinality(p_paths) > 10 then raise exception 'Up to 10 screenshots at a time'; end if;
  foreach p in array p_paths loop
    if public.proof_path_order(p, p_kind) is distinct from o.id then raise exception 'That screenshot does not belong to order %', o.code; end if;
    if not exists (select 1 from storage.objects s where s.bucket_id = 'order-proofs' and s.name = p) then raise exception 'Screenshot upload not found. Try again'; end if;
    if exists (select 1 from public.order_proofs x where x.path = p) then raise exception 'That screenshot was already sent'; end if;
    out := out || p;
  end loop;
  return out;
end $$;

-- ── booster: send proof (replaces "Mark completed") ──
create or replace function public.submit_job_proof(p_order uuid, p_paths text[], p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; t public.teams; files text[]; p text; nm text;
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.can_close_orders() then perform public.job_check(o); end if;
  if o.status = 'pending' then raise exception 'Press Start work first'; end if;
  if o.status <> 'in_progress' then raise exception 'Proof can only be sent for orders in progress'; end if;
  if o.assigned_to is distinct from auth.uid() and not public.order_is_lead(o.team_id, o.fulfil_team) then
    raise exception 'Only the booster working on this order can send proof'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if found and c.checked then raise exception 'An admin already checked this order'; end if;
  files := public.proof_files(o, p_paths, 'work');
  nm := public.job_name(o);
  foreach p in array files loop
    insert into public.order_proofs(order_id, kind, path, note, by_user, by_name) values (o.id, 'work', p, n, auth.uid(), nm);
  end loop;
  insert into public.order_closeout(order_id, payee_user, payee_name, work_state, submitted_at, submitted_by)
    values (o.id, coalesce(o.assigned_to, auth.uid()), coalesce(o.assigned_name, nm), 'submitted', now(), auth.uid())
  on conflict (order_id) do update set work_state = 'submitted', submitted_at = now(), submitted_by = auth.uid(), review_note = null,
    payee_user = excluded.payee_user, payee_name = excluded.payee_name, updated_at = now();
  insert into public.order_events(order_id, team_id, actor_name, kind, detail)
    values (o.id, o.team_id, nm, 'proof', 'Sent ' || cardinality(files) || ' proof screenshot' || case when cardinality(files) > 1 then 's' else '' end
            || ' for admin check' || coalesce(': ' || n, ''));
  select * into t from public.teams where id = o.team_id;
  perform public.discord_post(coalesce(o.fulfil_team, o.team_id),
    public.order_embed(o, t, '📸 ' || o.code || ' · Proof sent by ' || coalesce(nm, 'the booster') || ' · waiting for admin check', 3900150, false));
end $$;

-- the old "Mark completed" button: no longer completes anything. Same name and arguments, so old pages get a clear message.
create or replace function public.complete_job(p_order uuid, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  raise exception 'Mark completed has changed: press "Send proof" and upload a screenshot of the finished work. An admin checks it and completes the order.';
end $$;

-- ── admin: tick or untick "Checked" ──
create or replace function public.review_order_proof(p_order uuid, p_checked boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_close_orders() then raise exception 'Only an admin can check proof and complete orders'; end if;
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

-- ── admin: send the proof back to the booster ──
create or replace function public.send_back_proof(p_order uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; t public.teams; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000);
begin
  if not public.can_close_orders() then raise exception 'Only an admin can review proof'; end if;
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

-- ── admin: tick "Payment sent" (a screenshot of the payment is required) ──
create or replace function public.record_payout(p_order uuid, p_paths text[], p_amount numeric default null, p_method text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.order_closeout; files text[]; p text; nm text := public.chat_staff_name();
        n text := left(nullif(trim(coalesce(p_note, '')), ''), 1000); m text := left(nullif(trim(coalesce(p_method, '')), ''), 80);
begin
  if not public.can_pay_out() then raise exception 'You need the Payouts permission to record a payment'; end if;
  if p_amount is not null and p_amount < 0 then raise exception 'The amount can''t be negative'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  select * into c from public.order_closeout where order_id = o.id for update;
  if not found or not c.checked or o.status <> 'completed' then raise exception 'Tick "Checked" first. Payment comes after the work is checked'; end if;
  if c.payout_sent then raise exception 'Payment was already recorded for this order'; end if;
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

-- ── reads for the dashboard ──
-- one order: the closeout and its screenshots (only what the caller may see)
create or replace function public.order_closeout_get(p_order uuid) returns jsonb
language sql stable security invoker set search_path = public as $$
  select jsonb_build_object(
    'closeout', (select to_jsonb(c) from public.order_closeout c where c.order_id = p_order),
    'proofs', coalesce((select jsonb_agg(jsonb_build_object('kind', x.kind, 'path', x.path, 'note', x.note, 'by_name', x.by_name, 'at', x.at) order by x.at, x.id)
                        from public.order_proofs x where x.order_id = p_order), '[]'::jsonb),
    'can_check', public.can_close_orders(),
    'can_pay', public.can_pay_out()) $$;

-- all visible orders: the state for the badges on the order cards
create or replace function public.closeout_states() returns table(order_id uuid, work_state text, checked boolean, payout_sent boolean)
language sql stable security invoker set search_path = public as $$
  select c.order_id, c.work_state, c.checked, c.payout_sent from public.order_closeout c $$;

-- ── grants ──
revoke all on function public.can_close_orders(), public.can_pay_out(), public.closeout_visible(uuid), public.proof_path_order(text, text),
  public.proof_can_upload(text), public.proof_can_read(text), public.orders_finish_guard(), public.orders_keep_proof(), public.proof_files(public.orders, text[], text),
  public.submit_job_proof(uuid, text[], text), public.complete_job(uuid, text), public.review_order_proof(uuid, boolean, text),
  public.send_back_proof(uuid, text), public.record_payout(uuid, text[], numeric, text, text), public.order_closeout_get(uuid),
  public.closeout_states() from public, anon;
grant execute on function public.can_close_orders(), public.can_pay_out(), public.closeout_visible(uuid), public.proof_path_order(text, text),
  public.proof_can_upload(text), public.proof_can_read(text),
  public.submit_job_proof(uuid, text[], text), public.complete_job(uuid, text), public.review_order_proof(uuid, boolean, text),
  public.send_back_proof(uuid, text), public.record_payout(uuid, text[], numeric, text, text), public.order_closeout_get(uuid),
  public.closeout_states() to authenticated;
revoke all on function public.orders_finish_guard(), public.orders_keep_proof(), public.proof_files(public.orders, text[], text) from authenticated;

select 'Admin check and payout ready' as result;

-- ════════════════════════════════════════════════════════════════════
--  Gamer's House · ACCOUNTS & WORKFLOW (run ONCE, after 01 and 03; safe to re-run)
--   • Client accounts (sign-up page) + profiles. Three roles: admin (owner/admin), team (members), client.
--   • Orders placed while signed in belong to that client ("My orders").
--   • Team sets the status, the CLIENT confirms the job is done, the TEAM marks payment.
--   • Discord stays optional: with no webhook nothing is sent.
-- ════════════════════════════════════════════════════════════════════
create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text, discord text, account_type text not null default 'client' check (account_type in ('client','team')),
  created_at timestamptz not null default now());
alter table public.profiles enable row level security;
drop policy if exists "profile own read" on public.profiles;
drop policy if exists "profile own write" on public.profiles;
drop policy if exists "profile own update" on public.profiles;
create policy "profile own read" on public.profiles for select using (user_id = auth.uid() or exists (select 1 from public.team_members m where m.user_id = auth.uid()) or public.is_platform_admin());
create policy "profile own write" on public.profiles for insert with check (user_id = auth.uid());
create policy "profile own update" on public.profiles for update using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update on public.profiles to authenticated;

create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(user_id, display_name, discord, account_type)
  values (new.id, left(coalesce(nullif(new.raw_user_meta_data->>'name',''), split_part(new.email,'@',1)), 80), left(nullif(new.raw_user_meta_data->>'discord',''), 80),
          case when new.raw_user_meta_data->>'account_type' = 'team' then 'team' else 'client' end)
  on conflict (user_id) do nothing;
  return new;
exception when others then return new;   -- never block a sign-up
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();
insert into public.profiles(user_id, display_name) select id, left(split_part(email,'@',1), 80) from auth.users on conflict do nothing;

alter table public.orders add column if not exists client_id uuid references auth.users(id) on delete set null;
alter table public.orders add column if not exists client_confirmed_at timestamptz;
create index if not exists orders_client on public.orders(client_id);

drop function if exists public.create_order(text,text,text,text,text,jsonb,text,text,text);
create or replace function public.create_order(p_team text, p_game text, p_name text, p_discord text, p_email text, p_items jsonb, p_notes text, p_plan text, p_team_req text default null)
returns text language plpgsql security definer set search_path = public as $$
declare t public.teams; gname text; lines jsonb; tot numeric; c text; n int := 0; rt uuid; cats text;
begin
  select * into t from public.teams where slug = p_team;
  if not found then raise exception 'Unknown team'; end if;
  if coalesce(trim(p_name),'') = '' or char_length(p_name) > 120 then raise exception 'Please enter your name'; end if;
  if coalesce(trim(p_discord),'') = '' and coalesce(trim(p_email),'') = '' then raise exception 'Add a Discord username or an email so we can reach you'; end if;
  if char_length(coalesce(p_discord,'')) > 120 or char_length(coalesce(p_email,'')) > 160 or char_length(coalesce(p_notes,'')) > 3000 then raise exception 'Some text is too long'; end if;
  if coalesce(p_email,'') <> '' and p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email address doesn''t look right'; end if;
  if p_plan is null or p_plan not in ('upfront','after') then p_plan := 'after'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 100 then raise exception 'Your order is empty'; end if;
  if jsonb_array_length(p_items) = 0 and char_length(coalesce(trim(p_notes),'')) < 5 then raise exception 'Please describe what you need'; end if;
  if (select count(*) from public.orders where team_id = t.id and created_at > now() - interval '1 minute') >= 30 then raise exception 'We are receiving a lot of orders right now. Please try again in a minute'; end if;
  if coalesce(p_team_req,'') <> '' then
    select id into rt from public.teams where slug = p_team_req and listed;
    if rt is null then raise exception 'That team is not available. Pick another team, or leave it to us'; end if;
  end if;

  -- prices and titles come from OUR catalog, never from the browser
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.data->>'title', 'category', s.data->>'category', 'qty', q.qty,
           'price', case when s.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then regexp_replace(s.data->>'price','[^0-9.]','','g')::numeric end,
           'unit', s.data->>'unit')), '[]'::jsonb)
    into lines
    from (select (x->>'id')::uuid as id, least(greatest(coalesce((x->>'qty')::int, 1), 1), 99) as qty from jsonb_array_elements(p_items) x) q
    join public.items s on s.id = q.id and s.team_id = t.id and s.kind = 'service' and s.visible;
  if jsonb_array_length(lines) = 0 and jsonb_array_length(p_items) > 0 then raise exception 'Those services are no longer available. Please refresh the page'; end if;
  tot := coalesce((select sum((l->>'price')::numeric * (l->>'qty')::int) from jsonb_array_elements(lines) l where l->>'price' is not null), 0);
  select string_agg(distinct nullif(l->>'category',''), ', ') into cats from jsonb_array_elements(lines) l;
  select data->>'name' into gname from public.items where team_id = t.id and kind = 'game' and data->>'slug' = p_game limit 1;

  loop
    c := t.code_prefix || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    begin
      insert into public.orders(client_id, code, team_id, game, game_name, category, requested_team, customer_name, discord, email, items, total, notes, payment_plan)
      values (auth.uid(), c, t.id, p_game, gname, left(cats, 300), rt, trim(p_name), nullif(trim(p_discord),''), nullif(trim(p_email),''), lines, tot, nullif(trim(p_notes),''), p_plan);
      exit;
    exception when unique_violation then
      n := n + 1; if n > 5 then raise; end if;
    end;
  end loop;
  return c;
end $$;

create or replace function public.orders_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); an text; t public.teams; tn text; oldn text;
begin
  select * into t from public.teams where id = new.team_id;
  select display_name into an from public.team_members where user_id = actor order by (team_id = new.team_id) desc limit 1;
  an := coalesce(an, case when actor is null then 'System' when public.is_platform_admin() then 'Owner' else 'Staff' end);
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'created', 'Order placed');
    if new.requested_team is not null then
      select name into tn from public.teams where id = new.requested_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Customer', 'team', 'Client chose team ' || coalesce(tn, '?'));
    end if;
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🆕 New order ' || new.code || ' · Pending', 16096779, true));
    if new.requested_team is not null and new.requested_team <> new.team_id then
      perform public.discord_post(new.requested_team, public.order_embed(new, t, '🆕 A client requested your team · ' || new.code, 16096779, true));
    end if;
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'status', initcap(replace(old.status,'_',' ')) || ' → ' || initcap(replace(new.status,'_',' ')));
    perform public.discord_post(new.team_id, public.order_embed(new, t,
      case new.status
        when 'in_progress' then '🛠️ ' || new.code || ' · In progress' || coalesce(' · ' || new.assigned_name, '')
        when 'completed'   then '✅ ' || new.code || ' · Work completed' || coalesce(' · by ' || new.assigned_name, '') || case when new.payment_status = 'unpaid' then ' · awaiting payment' else '' end
        when 'cancelled'   then '🚫 ' || new.code || ' · Cancelled by ' || an
        else '↩️ ' || new.code || ' · Back to Pending' end,
      case new.status when 'in_progress' then 3900150 when 'completed' then 2278750 when 'cancelled' then 7041664 else 16096779 end, false));
  end if;
  if new.payment_status is distinct from old.payment_status then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'payment', initcap(old.payment_status) || ' → ' || initcap(new.payment_status));
    perform public.discord_post(new.team_id, public.order_embed(new, t, '💰 ' || new.code || ' · Payment: ' || initcap(new.payment_status), 11032055, false));
  end if;
  if new.assigned_name is distinct from old.assigned_name then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'assigned', 'Assigned to ' || coalesce(new.assigned_name, 'nobody'));
  end if;
  if new.archived is distinct from old.archived then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'archive', case when new.archived then 'Archived' else 'Restored from archive' end);
  end if;
  if new.client_confirmed_at is distinct from old.client_confirmed_at and new.client_confirmed_at is not null then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, 'Client', 'confirmed', 'Client confirmed the job is done');
    perform public.discord_post(new.team_id, public.order_embed(new, t, '🎉 ' || new.code || ' · Client confirmed the job is done' || case when new.payment_status <> 'paid' then ' · payment still due' else '' end, 2278750, false));
  end if;
  -- team routing: assigned / passed / taken / declined
  if new.fulfil_team is distinct from old.fulfil_team or new.requested_team is distinct from old.requested_team then
    if new.fulfil_team is not null then
      select name into tn from public.teams where id = new.fulfil_team;
      insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team: ' || coalesce(tn, '?') || ' will do this order');
      perform public.discord_post(new.team_id, public.order_embed(new, t, '📨 ' || new.code || ' · Team ' || coalesce(tn, '?') || ' takes this order', 10181046, false));
      if new.fulfil_team <> new.team_id then
        perform public.discord_post(new.fulfil_team, public.order_embed(new, t, '📨 ' || new.code || ' · Assigned to your team', 10181046, true));
      end if;
    elsif old.fulfil_team is not null or old.requested_team is not null then
      select name into oldn from public.teams where id = coalesce(old.fulfil_team, old.requested_team);
      if new.requested_team is null then
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team ' || coalesce(oldn, '?') || ' passed on this order. The owner decides');
        perform public.discord_post(new.team_id, public.order_embed(new, t, '↩️ ' || new.code || ' · Team ' || coalesce(oldn, '?') || ' passed. Needs a team', 16096779, false));
      else
        insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (new.id, new.team_id, an, 'team', 'Team removed from this order');
      end if;
    end if;
  end if;
  return null;
end $$;

create or replace function public.orders_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare routing boolean := coalesce(current_setting('app.routing', true), '') = '1';
begin
  -- these never change after creation
  new.id := old.id; new.code := old.code; new.team_id := old.team_id; new.game := old.game; new.game_name := old.game_name; new.category := old.category;
  new.customer_name := old.customer_name; new.discord := old.discord; new.email := old.email; new.items := old.items;
  new.total := old.total; new.notes := old.notes; new.payment_plan := old.payment_plan; new.created_at := old.created_at; new.client_id := old.client_id;
  if coalesce(current_setting('app.confirm', true), '') <> '1' then new.client_confirmed_at := old.client_confirmed_at; end if;
  -- team routing only changes through route_order()
  if not routing then new.fulfil_team := old.fulfil_team; new.requested_team := old.requested_team; end if;
  if auth.uid() is not null and coalesce(current_setting('app.confirm', true), '') <> '1' and not public.is_team_admin(old.team_id) then
    -- money and the archive belong to the owner / admins of the main team
    if new.archived is distinct from old.archived or (new.status = 'cancelled' and old.status <> 'cancelled') then
      raise exception 'Only an admin can cancel or archive orders';
    end if;
    -- a team that was only asked must accept first
    if not routing and not public.is_team_staff(old.team_id) and old.fulfil_team is null then
      raise exception 'Accept this order first';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'completed' and old.status <> 'completed' then new.completed_at := now(); end if;
  if new.status <> 'completed' and old.status = 'completed' then new.completed_at := null; end if;
  if new.payment_status = 'paid' and old.payment_status <> 'paid' then new.paid_at := now(); end if;
  return new;
end $$;

create or replace function public.track_order(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'game', o.game_name, 'category', o.category,
    'team', coalesce(ft.name, rt.name, t.name), 'team_confirmed', (o.fulfil_team is not null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('title', i->>'title', 'qty', i->'qty', 'price', i->'price')), '[]'::jsonb) from jsonb_array_elements(o.items) i),
    'total', o.total, 'status', o.status, 'payment_status', o.payment_status, 'payment_plan', o.payment_plan,
    'assigned_name', o.assigned_name, 'created_at', o.created_at, 'completed_at', o.completed_at, 'client_confirmed_at', o.client_confirmed_at, 'mine', (o.client_id is not null and o.client_id = auth.uid()))
  from public.orders o join public.teams t on t.id = o.team_id
  left join public.teams ft on ft.id = o.fulfil_team
  left join public.teams rt on rt.id = o.requested_team
  where o.code = upper(trim(p_code)) limit 1 $$;

-- ── 6. team routing: the owner takes / passes, a team accepts / declines ──
create or replace function public.route_order(p_order uuid, p_action text, p_team uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  perform set_config('app.routing', '1', true);
  if p_action in ('take', 'pass', 'unassign') then
    if not public.is_team_admin(o.team_id) then raise exception 'Only the owner can take or pass orders'; end if;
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

-- the client confirms the job is done (signed-in owner of the order, or anyone holding the order code for guest orders)
create or replace function public.confirm_order(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = upper(trim(p_code));
  if not found then raise exception 'Order not found'; end if;
  if o.client_id is not null and o.client_id is distinct from auth.uid() then raise exception 'Sign in with the account that placed this order'; end if;
  if o.status <> 'completed' then raise exception 'The team has not marked this order completed yet'; end if;
  if o.client_confirmed_at is not null then return; end if;
  perform set_config('app.confirm', '1', true);
  update public.orders set client_confirmed_at = now() where id = o.id;
end $$;

-- everything a signed-in client has ordered
create or replace function public.my_orders() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(public.track_order(o.code) order by o.created_at desc), '[]'::jsonb)
  from public.orders o where o.client_id = auth.uid() and auth.uid() is not null $$;

-- a signed-in client attaches an earlier guest order (by its code) to the account
create or replace function public.claim_order(p_code text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  update public.orders set client_id = auth.uid() where code = upper(trim(p_code)) and client_id is null;
  if not found then raise exception 'That order is not available to claim'; end if;
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.team_role(uuid), public.is_team_staff(uuid), public.is_team_admin(uuid), public.is_platform_admin() to anon, authenticated;
grant execute on function public.create_order(text,text,text,text,text,jsonb,text,text,text), public.track_order(text), public.confirm_order(text) to anon, authenticated;
grant execute on function public.my_orders(), public.claim_order(text) to authenticated;
grant execute on function public.set_team_webhook(uuid,text), public.webhook_status(uuid), public.test_discord(uuid), public.update_team_settings(uuid,text,text),
  public.add_team_member(uuid,text,text,text), public.remove_team_member(uuid,uuid),
  public.route_order(uuid,text,uuid), public.save_team(uuid,text,text,text,text,text[],text,boolean), public.delete_team(uuid) to authenticated;

select 'Accounts & workflow ready' as result;

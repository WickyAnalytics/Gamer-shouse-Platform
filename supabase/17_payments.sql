-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
-- v8 Phase 6B: online payments. PayPal and crypto (NOWPayments); paying by hand on Discord stays.
--   • payment_settings: which methods are on, test or live mode, the site address to come back to, texts.
--     No secrets here: the PayPal and NOWPayments keys are Edge Function secrets.
--   • payments: one row per attempt. The amount is copied from the order's total (calculated by the database
--     at checkout), never from the browser. Only the `payments` Edge Function (service role) can mark a
--     payment paid, and only after PayPal (signed webhook or capture answer) or NOWPayments (signed IPN)
--     confirms the same amount in USD. Then the order's payment status becomes "paid" through the usual
--     order rules, so the Discord message, order events and payouts work as before.
--   • payment_events: what each provider told us (for support and disputes).
-- Safe to run more than once. Run after 16_trust.sql.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$ begin
  if to_regprocedure('public.has_perm(text)') is null or to_regprocedure('public.order_client_ok(public.orders)') is null then
    raise exception 'Run 10_roles.sql and 16_trust.sql first';
  end if;
end $$;

-- ═══ 1. settings ═════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.payment_settings (
  id           int primary key default 1 check (id = 1),
  paypal_on    boolean not null default false,
  paypal_mode  text not null default 'sandbox' check (paypal_mode in ('sandbox', 'live')),
  crypto_on    boolean not null default false,
  crypto_mode  text not null default 'sandbox' check (crypto_mode in ('sandbox', 'live')),
  manual_on    boolean not null default true,
  manual_text  text not null default 'Pay by hand: message us on Discord and we will send you the payment details.' check (char_length(manual_text) <= 600),
  paypal_note  text not null default '' check (char_length(paypal_note) <= 300),
  crypto_note  text not null default 'Bitcoin, Ethereum, USDT and many more. The price is in US dollars; you pay the same value in crypto.' check (char_length(crypto_note) <= 300),
  site_url     text check (site_url is null or site_url ~* '^https://[^\s]+$'),
  updated_at   timestamptz not null default now(),
  updated_by   uuid
);
insert into public.payment_settings(id) values (1) on conflict (id) do nothing;
alter table public.payment_settings enable row level security;
drop policy if exists "payment settings staff read" on public.payment_settings;
create policy "payment settings staff read" on public.payment_settings for select using (public.has_perm('payments'));
revoke all on public.payment_settings from anon, authenticated;
grant select on public.payment_settings to authenticated;   -- the policy above limits it to the Payments permission

-- ═══ 2. payments and their events ════════════════════════════════════════════════════════════════════════
create table if not exists public.payments (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references public.orders(id) on delete cascade,
  client_id     uuid,                              -- copied from the order (for the "own read" policy)
  provider      text not null check (provider in ('paypal', 'crypto')),
  mode          text not null check (mode in ('sandbox', 'live')),
  status        text not null default 'created' check (status in ('created', 'pending', 'paid', 'partial', 'failed', 'expired', 'cancelled', 'refunded')),
  amount        numeric(12,2) not null check (amount > 0),   -- what the order costs (orders.total when the attempt started)
  currency      text not null default 'USD' check (currency = 'USD'),
  paid_amount   numeric(12,2),
  provider_ref  text,                              -- PayPal order id / NOWPayments invoice id
  provider_txn  text,                              -- PayPal capture id / NOWPayments payment id
  pay_url       text,                              -- where the client approves the payment
  ticket_hash   text,                              -- one-time key the browser hands to the Edge Function
  ticket_until  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  paid_at       timestamptz
);
create unique index if not exists payments_ref_uniq on public.payments(provider, provider_ref) where provider_ref is not null;
create index if not exists payments_order_idx on public.payments(order_id, created_at desc);
alter table public.payments enable row level security;
drop policy if exists "payments own read" on public.payments;
create policy "payments own read" on public.payments for select using (client_id is not null and client_id = auth.uid());
drop policy if exists "payments staff read" on public.payments;
create policy "payments staff read" on public.payments for select using (public.has_perm('payments')
  or exists (select 1 from public.orders o where o.id = payments.order_id and public.is_team_admin(coalesce(o.fulfil_team, o.team_id))));
revoke all on public.payments from anon, authenticated;   -- read through order_payments / payments_admin

create table if not exists public.payment_events (
  id          bigserial primary key,
  payment_id  uuid references public.payments(id) on delete cascade,
  provider    text not null,
  kind        text not null check (char_length(kind) <= 80),
  detail      jsonb not null default '{}'::jsonb,
  at          timestamptz not null default now()
);
create index if not exists payment_events_payment_idx on public.payment_events(payment_id, at);
alter table public.payment_events enable row level security;
drop policy if exists "payment events staff read" on public.payment_events;
create policy "payment events staff read" on public.payment_events for select using (public.has_perm('payments'));
revoke all on public.payment_events from anon, authenticated;

-- ═══ 3. what the website may know ════════════════════════════════════════════════════════════════════════
create or replace function public.payment_config() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('paypal', s.paypal_on and s.site_url is not null, 'crypto', s.crypto_on and s.site_url is not null, 'manual', s.manual_on,
    'manual_text', s.manual_text, 'paypal_note', s.paypal_note, 'crypto_note', s.crypto_note,
    'test', (s.paypal_on and s.paypal_mode = 'sandbox') or (s.crypto_on and s.crypto_mode = 'sandbox'))
  from public.payment_settings s where id = 1 $$;

-- can this order be paid online right now? (the browser only hides buttons; payment_start checks again)
create or replace function public.order_payable(o public.orders) returns boolean language sql stable security definer set search_path = public as $$
  select o.payment_status = 'unpaid' and o.status in ('pending', 'in_progress', 'completed') and coalesce(o.total, 0) > 0
     and not coalesce(o.imported, false) $$;

-- the order page: payment buttons and this order's payment attempts (no provider data, no ids of other people)
create or replace function public.order_payments(p_code text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders; s public.payment_settings;
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, '')));
  if not found or not public.order_client_ok(o) then raise exception 'Order not found'; end if;
  select * into s from public.payment_settings where id = 1;
  return jsonb_build_object(
    'can_pay', public.order_payable(o), 'amount', o.total, 'currency', 'USD', 'config', public.payment_config(),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'provider', p.provider, 'status', p.status, 'amount', p.amount, 'paid_amount', p.paid_amount,
                   'test', p.mode = 'sandbox', 'at', p.created_at, 'paid_at', p.paid_at) order by p.created_at desc)
                 from (select * from public.payments where order_id = o.id order by created_at desc limit 10) p), '[]'::jsonb));
end $$;

-- ═══ 4. starting a payment (the client) ══════════════════════════════════════════════════════════════════
-- Returns a payment id and a one-time key (valid 10 minutes). The browser gives both to the `payments` Edge
-- Function, which asks PayPal / NOWPayments for a checkout page and sends the client there.
create or replace function public.payment_start(p_code text, p_provider text) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders; s public.payment_settings; p public.payments; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) for update;
  if not found or not public.order_client_ok(o) then raise exception 'Order not found'; end if;
  select * into s from public.payment_settings where id = 1;
  if p_provider not in ('paypal', 'crypto') then raise exception 'Pick a payment method'; end if;
  if (p_provider = 'paypal' and not s.paypal_on) or (p_provider = 'crypto' and not s.crypto_on) or s.site_url is null then
    raise exception 'This payment method is switched off. Message us on Discord to pay'; end if;
  if o.payment_status = 'paid' then raise exception 'This order is already paid'; end if;
  if not public.order_payable(o) then raise exception 'This order can''t be paid online. Message us on Discord'; end if;
  if (select count(*) from public.payments where order_id = o.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many payment attempts. Please wait a little or message us on Discord'; end if;
  -- older unfinished attempts for this order are closed, so only one can be paid
  update public.payments set status = 'cancelled', updated_at = now() where order_id = o.id and status in ('created', 'pending') and provider_txn is null;
  insert into public.payments(order_id, client_id, provider, mode, amount, ticket_hash, ticket_until)
  values (o.id, o.client_id, p_provider, case when p_provider = 'paypal' then s.paypal_mode else s.crypto_mode end, o.total,
          public.chat_hash(tok), now() + interval '10 minutes')
  returning * into p;
  insert into public.payment_events(payment_id, provider, kind) values (p.id, p_provider, 'started');
  return jsonb_build_object('payment', p.id, 'ticket', tok);
end $$;

-- ═══ 5. the Edge Function's side (service role only) ═════════════════════════════════════════════════════
-- uses the one-time key once and returns what the function needs to create the checkout
create or replace function public.payment_claim(p_payment uuid, p_ticket text) returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.payments; o public.orders; s public.payment_settings;
begin
  update public.payments set ticket_hash = null, ticket_until = null, updated_at = now()
   where id = p_payment and ticket_hash = public.chat_hash(p_ticket) and ticket_until > now() and status = 'created'
  returning * into p;
  if not found then raise exception 'payment link expired'; end if;
  select * into o from public.orders where id = p.order_id;
  if not public.order_payable(o) or o.total <> p.amount then
    update public.payments set status = 'cancelled' where id = p.id; raise exception 'order not payable'; end if;
  select * into s from public.payment_settings where id = 1;
  return jsonb_build_object('payment', p.id, 'provider', p.provider, 'mode', p.mode, 'amount', to_char(p.amount, 'FM999999990.00'), 'currency', p.currency,
    'code', o.code, 'game', coalesce(o.game_name, 'Order'), 'site_url', s.site_url);
end $$;

-- the provider's checkout was created
create or replace function public.payment_opened(p_payment uuid, p_ref text, p_url text) returns void language plpgsql security definer set search_path = public as $$
begin
  update public.payments set provider_ref = left(p_ref, 200), pay_url = left(p_url, 1000), status = 'pending', updated_at = now() where id = p_payment and status = 'created';
  insert into public.payment_events(payment_id, provider, kind, detail) select id, provider, 'opened', jsonb_build_object('ref', left(p_ref, 200)) from public.payments where id = p_payment;
end $$;

-- the provider told us something (after the Edge Function checked the signature or asked the provider itself).
-- p_status: paid | partial | pending | failed | expired | cancelled | refunded.
-- "paid" counts only when the amount and currency match the order; otherwise it is kept as "partial".
create or replace function public.payment_record(p_provider text, p_payment uuid, p_ref text, p_status text, p_txn text, p_amount numeric, p_currency text, p_detail jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.payments; o public.orders; st text := p_status; ev text;
begin
  if p_status not in ('paid', 'partial', 'pending', 'failed', 'expired', 'cancelled', 'refunded') then raise exception 'bad status'; end if;
  if p_payment is not null then select * into p from public.payments where id = p_payment and provider = p_provider for update; end if;
  if p.id is null and p_ref is not null then select * into p from public.payments where provider = p_provider and provider_ref = p_ref for update; end if;
  if p.id is null and p_txn is not null then select * into p from public.payments where provider = p_provider and provider_txn = p_txn for update; end if;
  if p.id is null then
    insert into public.payment_events(payment_id, provider, kind, detail) values (null, p_provider, 'unknown_payment', coalesce(p_detail, '{}') || jsonb_build_object('ref', p_ref));
    return jsonb_build_object('ok', false, 'reason', 'unknown payment');
  end if;
  if p_ref is not null and p.provider_ref is not null and p.provider_ref <> p_ref then raise exception 'reference mismatch'; end if;
  if st = 'paid' and (p_amount is null or upper(coalesce(p_currency, '')) <> p.currency or round(p_amount, 2) < p.amount) then st := 'partial'; end if;
  insert into public.payment_events(payment_id, provider, kind, detail)
  values (p.id, p_provider, st, coalesce(p_detail, '{}') || jsonb_build_object('amount', p_amount, 'currency', p_currency, 'txn', p_txn));
  -- a paid or refunded payment does not go back to pending/failed because of a late message
  if p.status in ('paid', 'refunded') and st not in ('refunded') then return jsonb_build_object('ok', true, 'status', p.status, 'ignored', true); end if;
  if p.status = 'refunded' then return jsonb_build_object('ok', true, 'status', p.status, 'ignored', true); end if;
  update public.payments set status = st, provider_txn = coalesce(left(p_txn, 200), provider_txn), provider_ref = coalesce(provider_ref, left(p_ref, 200)),
    paid_amount = case when st in ('paid', 'partial') then round(p_amount, 2) else paid_amount end,
    paid_at = case when st = 'paid' then now() else paid_at end, updated_at = now()
   where id = p.id returning * into p;
  select * into o from public.orders where id = p.order_id for update;
  if st = 'paid' and o.payment_status = 'unpaid' then
    update public.orders set payment_status = 'paid' where id = o.id;   -- order rules, Discord message, events and payouts follow
    ev := 'Paid online (' || case p.provider when 'paypal' then 'PayPal' else 'crypto' end || case when p.mode = 'sandbox' then ', TEST' else '' end || ') $' || p.paid_amount;
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Payments', 'payment', ev);
  elsif st = 'paid' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Payments', 'payment',
      'A second online payment of $' || p.paid_amount || ' arrived for an order that is already ' || o.payment_status || '. Refund one of them in ' || case p.provider when 'paypal' then 'PayPal' else 'NOWPayments' end || '.');
  elsif st = 'refunded' and o.payment_status = 'paid' and not exists (select 1 from public.payments where order_id = o.id and status = 'paid' and id <> p.id) then
    update public.orders set payment_status = 'refunded' where id = o.id;
  elsif st = 'partial' then
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Payments', 'payment',
      'Online payment received but it does not match the order total ($' || coalesce(p_amount::text, '?') || ' ' || coalesce(p_currency, '') || ' of $' || p.amount || '). Check it before starting.');
  end if;
  return jsonb_build_object('ok', true, 'status', st, 'order', o.code);
end $$;

-- where to send the client back after the provider's page
create or replace function public.payment_back(p_payment uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', o.code, 'site_url', s.site_url, 'provider', p.provider, 'mode', p.mode, 'status', p.status, 'ref', p.provider_ref,
    'amount', to_char(p.amount, 'FM999999990.00'))
  from public.payments p join public.orders o on o.id = p.order_id cross join public.payment_settings s where p.id = p_payment and s.id = 1 $$;

-- ═══ 6. staff ════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.payment_settings_get() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  return (select to_jsonb(s) - 'updated_by' from public.payment_settings s where id = 1);
end $$;

create or replace function public.payment_settings_save(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare before jsonb; s public.payment_settings; url text := nullif(rtrim(trim(coalesce(p->>'site_url', '')), '/'), '');
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  if url is not null and url !~* '^https://[^\s]+$' then raise exception 'The site address must start with https://'; end if;
  if url is not null and position('#' in url) > 0 then raise exception 'Leave out the # part of the site address'; end if;
  select to_jsonb(x) into before from public.payment_settings x where id = 1;
  update public.payment_settings set
    paypal_on = coalesce((p->>'paypal_on')::boolean, paypal_on), paypal_mode = coalesce(p->>'paypal_mode', paypal_mode),
    crypto_on = coalesce((p->>'crypto_on')::boolean, crypto_on), crypto_mode = coalesce(p->>'crypto_mode', crypto_mode),
    manual_on = coalesce((p->>'manual_on')::boolean, manual_on), manual_text = coalesce(left(p->>'manual_text', 600), manual_text),
    paypal_note = coalesce(left(p->>'paypal_note', 300), paypal_note), crypto_note = coalesce(left(p->>'crypto_note', 300), crypto_note),
    site_url = case when p ? 'site_url' then url else site_url end, updated_at = now(), updated_by = auth.uid()
  where id = 1 returning * into s;
  if (s.paypal_on or s.crypto_on) and s.site_url is null then raise exception 'Write your site address first (where clients come back after paying)'; end if;
  perform public.audit('payment_settings', 'payment_settings', '1', before, to_jsonb(s));
  return to_jsonb(s) - 'updated_by';
end $$;

create or replace function public.payments_admin(p_status text default 'all', p_q text default '') returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q text := upper(trim(coalesce(p_q, '')));
begin
  if not public.has_perm('payments') then raise exception 'You need the Payments permission'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'order', o.code, 'client', o.customer_name, 'provider', p.provider, 'mode', p.mode, 'status', p.status,
           'amount', p.amount, 'paid_amount', p.paid_amount, 'ref', p.provider_ref, 'txn', p.provider_txn, 'at', p.created_at, 'paid_at', p.paid_at,
           'order_payment', o.payment_status,
           'events', (select jsonb_agg(jsonb_build_object('kind', e.kind, 'at', e.at) order by e.at) from public.payment_events e where e.payment_id = p.id))
           order by p.created_at desc)
    from (select * from public.payments x where (p_status = 'all' or x.status = p_status)
           and (q = '' or exists (select 1 from public.orders oo where oo.id = x.order_id and oo.code like '%' || q || '%') or upper(coalesce(x.provider_ref, '')) = q or upper(coalesce(x.provider_txn, '')) = q)
           order by x.created_at desc limit 300) p
    join public.orders o on o.id = p.order_id), '[]'::jsonb);
end $$;

-- ═══ 7. who may call what ════════════════════════════════════════════════════════════════════════════════
do $$ declare f text; begin
  foreach f in array array['payment_config()', 'order_payments(text)', 'payment_start(text,text)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
  foreach f in array array['payment_settings_get()', 'payment_settings_save(jsonb)', 'payments_admin(text,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['payment_claim(uuid,text)', 'payment_opened(uuid,text,text)', 'payment_record(text,uuid,text,text,text,numeric,text,jsonb)', 'payment_back(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
  execute 'revoke all on function public.order_payable(public.orders) from public, anon, authenticated';
end $$;

select 'Online payments ready' as result;

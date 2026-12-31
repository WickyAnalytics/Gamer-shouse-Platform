-- 55_test_payments_admins_only.sql
-- In TEST (sandbox) mode anybody with a free PayPal test account could "pay" an order: the order became really paid and work started,
-- with no money. Now test payments are only for the owner and admins with the Payments permission, on orders they place themselves:
--   * everybody else does not see the online pay buttons while a method is in test mode (they see the "pay by hand" text),
--   * the database refuses to start a test payment for anybody else's order,
--   * a test payment that arrives anyway never marks an order paid; it is written on the order.
-- LIVE mode works exactly as before. Needs 54. Safe to run twice. Nothing is removed.

do $$ begin
  if to_regprocedure('public.refunds_market_share()') is null then raise exception 'Run 54_market_partial_refunds.sql first'; end if;
end $$;

create or replace function public.payment_tester(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_user is not null and exists (select 1 from public.platform_roles r where r.user_id = p_user and (r.role = 'owner' or (r.role = 'admin' and 'payments' = any(r.perms)))) $$;
revoke all on function public.payment_tester(uuid) from public, anon, authenticated;

create or replace function public.payment_config() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('paypal', s.paypal_on and s.site_url is not null and (s.paypal_mode = 'live' or t.ok), 'crypto', s.crypto_on and s.site_url is not null and (s.crypto_mode = 'live' or t.ok), 'manual', s.manual_on,
    'manual_text', s.manual_text, 'paypal_note', s.paypal_note, 'crypto_note', s.crypto_note,
    'test', t.ok and ((s.paypal_on and s.paypal_mode = 'sandbox') or (s.crypto_on and s.crypto_mode = 'sandbox')))
  from public.payment_settings s, (select public.payment_tester(auth.uid()) as ok) t where id = 1 $$;

create or replace function public.payment_start(p_code text, p_provider text) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders; s public.payment_settings; p public.payments; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  select * into o from public.orders where code = upper(trim(coalesce(p_code, ''))) for update;
  if not found or not public.order_client_ok(o) then raise exception 'Order not found'; end if;
  select * into s from public.payment_settings where id = 1;
  if p_provider not in ('paypal', 'crypto') then raise exception 'Pick a payment method'; end if;
  if (p_provider = 'paypal' and not s.paypal_on) or (p_provider = 'crypto' and not s.crypto_on) or s.site_url is null then
    raise exception 'This payment method is switched off. Message us on Discord to pay'; end if;
  if (case when p_provider = 'paypal' then s.paypal_mode else s.crypto_mode end) = 'sandbox' and not public.payment_tester(o.client_id) then   -- 55
    raise exception 'Online payment is being tested and is not open yet. Message us on Discord to pay'; end if;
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
  if st = 'paid' and p.mode = 'sandbox' and not public.payment_tester(o.client_id) then   -- 55: test money never pays a client's order
    insert into public.order_events(order_id, team_id, actor_name, kind, detail) values (o.id, o.team_id, 'Payments', 'payment', 'A TEST payment arrived (no real money). The order stays unpaid.');
  elsif st = 'paid' and o.payment_status = 'unpaid' then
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

notify pgrst, 'reload schema';

select '55 ready: test payments only for the owner and Payments admins. PayPal is ' || case when paypal_on then 'ON' else 'off' end || ' in ' || paypal_mode || ' mode. Orders of clients paid with test money: '
  || (select count(*) from public.payments p join public.orders o on o.id = p.order_id where p.mode = 'sandbox' and p.status = 'paid' and not public.payment_tester(o.client_id)) as result
  from public.payment_settings where id = 1;

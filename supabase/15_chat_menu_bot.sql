-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
-- v8 Phase 5.1: free menu bot for the support chat (no Claude API key, no Edge Function)
--   • The client picks first: talk to a human, or get instant answers.
--   • Instant answers: a numbered menu (tap a button or type 1, 2, 3 …), answers from the FAQ and the
--     knowledge base, services and prices from the catalog, upcoming runs, order tracking by code.
--   • Free text is matched against the FAQ, the knowledge base and the catalog. After three misses in a row the
--     chat goes to a human. Handoff topics (refund, ban, …) still go to a human straight away.
--   • Everything is edited in Support → Agent settings: mode, "ask first", the menu and every bot sentence.
--   • The Claude AI from Phase 5 stays as an option. When it is on but out of hours or over budget, the menu bot
--     answers instead (if the mode allows it).
-- Safe to run more than once. Run after 14_support_chat.sql.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$ begin
  if to_regclass('public.chat_settings') is null or to_regprocedure('public.chat_do_handoff(uuid,text,text)') is null then
    raise exception 'Run 14_support_chat.sql first';
  end if;
end $$;

-- ═══ 1. defaults (our own words; every one can be changed in Agent settings) ═════════════════════════════
create or replace function public.chat_bot_default_menu() returns jsonb language sql immutable as $$
  select '[
    {"label": "Prices and services", "label_ar": "الأسعار والخدمات", "action": "services"},
    {"label": "Track my order", "label_ar": "تتبع طلبي", "action": "track"},
    {"label": "Upcoming raid runs", "label_ar": "الرحلات القادمة", "action": "runs"},
    {"label": "How do I pay?", "label_ar": "كيف أدفع؟", "action": "payment"},
    {"label": "Is my account safe?", "label_ar": "هل حسابي آمن؟", "action": "answer",
     "answer": "Our boosters play by hand, with no cheats or bots, and never change your account details. For piloted orders your login is stored encrypted: only the booster working on your order can open it while the order is in progress, and it is deleted when the order is finished.",
     "answer_ar": "يلعب المعززون لدينا يدويًا بدون غش أو برامج، ولا يغيّرون بيانات حسابك أبدًا. في الطلبات التي نلعب فيها على حسابك تُحفظ بيانات الدخول مشفّرة، ولا يفتحها إلا المعزز المكلّف بطلبك أثناء التنفيذ، وتُحذف عند انتهاء الطلب."},
    {"label": "How long does it take?", "label_ar": "كم يستغرق الطلب؟", "action": "answer",
     "answer": "Every service shows its usual time (ETA) on its page. Most orders start soon after you confirm and pay. For an exact start time, choose Talk to a human.",
     "answer_ar": "كل خدمة تعرض مدتها المعتادة في صفحتها. معظم الطلبات تبدأ بعد التأكيد والدفع بوقت قصير. لمعرفة وقت بدء محدد اختر التحدث مع موظف."},
    {"label": "Common questions", "label_ar": "أسئلة شائعة", "action": "faq"},
    {"label": "Talk to a human", "label_ar": "التحدث مع موظف", "action": "human"}
  ]'::jsonb $$;

create or replace function public.chat_bot_defaults() returns jsonb language sql immutable as $$
  select '{
    "choose":       {"en": "Thanks, {name}! How would you like to continue?", "ar": "شكرًا {name}! كيف تحب أن نكمل؟"},
    "choose_human": {"en": "Talk to a human", "ar": "التحدث مع موظف"},
    "choose_bot":   {"en": "Get instant answers", "ar": "إجابات فورية"},
    "menu":         {"en": "How can I help? Tap a button or type its number.", "ar": "كيف أساعدك؟ اضغط على زر أو اكتب رقمه."},
    "more":         {"en": "Anything else? Tap a button or type its number.", "ar": "هل تحتاج شيئًا آخر؟ اضغط على زر أو اكتب رقمه."},
    "menu_back":    {"en": "Main menu", "ar": "القائمة الرئيسية"},
    "not_understood": {"en": "Sorry, I did not get that. Tap a button or type its number.", "ar": "عذرًا، لم أفهم. اضغط على زر أو اكتب رقمه."},
    "offer_human":  {"en": "I could not find an answer to that. Would you like a human to help?", "ar": "لم أجد إجابة لذلك. هل تريد مساعدة من موظف؟"},
    "ask_game":     {"en": "Which game? Tap one, or type what you need (for example: mythic raid).", "ar": "أي لعبة؟ اختر واحدة، أو اكتب ما تحتاجه (مثلًا: mythic raid)."},
    "pick_service": {"en": "Here is what I found. Type a number to see it.", "ar": "هذا ما وجدته. اكتب رقمًا لعرضه."},
    "no_results":   {"en": "I found nothing for that. Try other words, or talk to a human.", "ar": "لم أجد شيئًا. جرّب كلمات أخرى أو تحدث مع موظف."},
    "service":      {"en": "Here it is. Open it to pick your options and see the exact price.", "ar": "تفضل. افتحها لاختيار الخيارات ومعرفة السعر الدقيق."},
    "ask_code":     {"en": "Type your order code (it looks like GH-3F9A27C1).", "ar": "اكتب رقم طلبك (يشبه GH-3F9A27C1)."},
    "pick_order":   {"en": "Your latest orders. Tap one, or type an order code.", "ar": "آخر طلباتك. اختر واحدًا أو اكتب رقم الطلب."},
    "order_status": {"en": "Order {code}: {status}, {payment}.", "ar": "الطلب {code}: {status}، {payment}."},
    "order_link":   {"en": "Open the tracking page to see order {code}.", "ar": "افتح صفحة التتبع لرؤية الطلب {code}."},
    "runs":         {"en": "Next runs (shown in your own time):", "ar": "الرحلات القادمة (بتوقيتك المحلي):"},
    "no_runs":      {"en": "No runs are scheduled right now. A human can plan one with you.", "ar": "لا توجد رحلات مجدولة حاليًا. يمكن لموظف ترتيب واحدة لك."},
    "faq":          {"en": "Common questions. Type a number:", "ar": "أسئلة شائعة. اكتب رقمًا:"},
    "no_faq":       {"en": "There are no saved questions yet. Type your question, or talk to a human.", "ar": "لا توجد أسئلة محفوظة بعد. اكتب سؤالك أو تحدث مع موظف."},
    "payment":      {"en": "How payment works:", "ar": "طريقة الدفع:"},
    "payment_none": {"en": "We confirm the price with you first, then you pay with one of the methods shown at checkout.", "ar": "نؤكد السعر معك أولًا، ثم تدفع بإحدى الطرق الظاهرة عند إتمام الطلب."}
  }'::jsonb $$;

-- ═══ 2. new columns ═══════════════════════════════════════════════════════════════════════════════════════
-- bot: what answers when the Claude AI is not answering. 'menu' = the free menu bot, 'off' = the team only.
alter table public.chat_settings add column if not exists bot text not null default 'menu';
alter table public.chat_settings add column if not exists ask_first boolean not null default true;
alter table public.chat_settings add column if not exists menu jsonb not null default public.chat_bot_default_menu();
alter table public.chat_settings add column if not exists bot_texts jsonb not null default '{}';   -- only the sentences the admin changed
do $$ begin
  alter table public.chat_settings add constraint chat_settings_bot_check check (bot in ('menu', 'off'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.chat_settings add constraint chat_settings_menu_check check (jsonb_typeof(menu) = 'array' and jsonb_array_length(menu) <= 12);
exception when duplicate_object then null; end $$;
alter table public.chat_threads add column if not exists bot_state jsonb not null default '{}';

-- ═══ 3. helpers (internal: no one can call them through the API) ═════════════════════════════════════════
create or replace function public.chat_bot_t(p_key text, p_lang text) returns text language sql stable security definer set search_path = public as $$
  select coalesce(nullif(s.bot_texts->p_key->>coalesce(p_lang, 'en'), ''), nullif(s.bot_texts->p_key->>'en', ''),
                  public.chat_bot_defaults()->p_key->>coalesce(p_lang, 'en'), public.chat_bot_defaults()->p_key->>'en', p_key)
  from public.chat_settings s where s.id = 1 $$;

create or replace function public.chat_bot_label(p_item jsonb, p_lang text) returns text language sql immutable as $$
  select left(coalesce(case when p_lang = 'ar' then nullif(trim(p_item->>'label_ar'), '') end, nullif(trim(p_item->>'label'), ''), 'Option'), 60) $$;

-- the main menu as buttons: [{n:"1", label:"…"}, …]
create or replace function public.chat_bot_menu_choices(p_lang text) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('n', i::text, 'label', public.chat_bot_label(m, p_lang)) order by i), '[]'::jsonb)
  from public.chat_settings s, jsonb_array_elements(s.menu) with ordinality as x(m, i) where s.id = 1 $$;

-- the bot says something (as the assistant), optionally with buttons and cards, and remembers where it is
create or replace function public.chat_bot_say(p_thread uuid, p_body text, p_choices jsonb, p_cards jsonb, p_state jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into public.chat_messages(thread_id, role, author_name, body, meta)
    values (p_thread, 'ai', (select agent_name from public.chat_settings where id = 1), left(p_body, 4000),
            jsonb_build_object('bot', true, 'choices', coalesce(p_choices, '[]'::jsonb), 'cards', coalesce(p_cards, '[]'::jsonb)));
  update public.chat_threads set bot_state = coalesce(p_state, '{}'), unread_client = unread_client + 1, last_message_at = now(), updated_at = now()
   where id = p_thread;
end $$;

create or replace function public.chat_bot_menu(p_thread uuid, p_lang text, p_key text default 'menu', p_prefix text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.chat_bot_say(p_thread, concat_ws(E'\n\n', p_prefix, public.chat_bot_t(p_key, p_lang)), public.chat_bot_menu_choices(p_lang), null,
    jsonb_build_object('step', 'menu', 'miss', 0));
end $$;

-- best FAQ / knowledge-base answer for free text. Words of 3+ letters; a hit in the question counts double.
create or replace function public.chat_bot_match(p_text text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare host uuid := public.chat_host(); words text[]; best jsonb; nw int;
begin
  words := array(select distinct w from regexp_split_to_table(lower(regexp_replace(coalesce(p_text, ''), '[[:punct:]؟،]', ' ', 'g')), '\s+') w
                 where char_length(w) >= 3 and w not in ('the', 'and', 'for', 'you', 'your', 'how', 'what', 'can', 'does', 'with', 'are', 'this', 'that',
                   'have', 'want', 'need', 'please', 'hello', 'there', 'from', 'about', 'much', 'any', 'will', 'who', 'why', 'when', 'where', 'which', 'its',
                   'hey', 'thanks', 'thank', 'some', 'get', 'would', 'could', 'should', 'into', 'our', 'out', 'was', 'but', 'not', 'all',
                   'هل', 'ما', 'كيف', 'في', 'من', 'على', 'عن', 'أريد', 'اريد', 'ممكن', 'لو', 'هذا', 'هذه', 'التي', 'الذي', 'مرحبا', 'شكرا')
                 limit 12);
  nw := cardinality(words);
  if nw = 0 then return null; end if;
  select jsonb_build_object('q', z.q, 'a', z.a, 'score', z.score) into best from (
    select q, a,
      (select count(*) from unnest(words) w where lower(q) like '%' || w || '%') * 2 + (select count(*) from unnest(words) w where lower(a) like '%' || w || '%') as score,
      (select count(*) from unnest(words) w where lower(q) like '%' || w || '%') as qh
    from (select f.data->>'question' as q, f.data->>'answer' as a from public.items f where f.team_id = host and f.kind = 'faq' and f.visible
          union all select k.question, k.answer from public.chat_kb k where k.visible) src
    where coalesce(q, '') <> '' and coalesce(a, '') <> '') z
  where z.qh >= 1 and (z.score >= 3 or z.qh >= least(nw, 2))
  order by z.score desc limit 1;
  return best;
end $$;

-- catalog search (visible services of the main team), best matches first
create or replace function public.chat_bot_services(p_q text, p_game text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare host uuid := public.chat_host(); words text[];
begin
  words := array(select w from regexp_split_to_table(lower(left(coalesce(p_q, ''), 120)), '\s+') w where char_length(w) >= 2 limit 8);
  return coalesce((select jsonb_agg(z.x order by z.score desc, z.hot desc, z.so) from (
    select jsonb_build_object('id', r.id, 'title', r.data->>'title', 'game', g.data->>'name', 'game_slug', r.data->>'game') as x,
           (select count(*) from unnest(words) w where lower(concat_ws(' ', r.data->>'title', r.data->>'category', r.data->>'summary', r.data->>'tags', g.data->>'name')) like '%' || w || '%') as score,
           coalesce(r.data->>'hot', '') = 'true' as hot, r.sort_order as so
      from public.items r join public.items g on g.team_id = r.team_id and g.kind = 'game' and g.visible and g.data->>'slug' = r.data->>'game'
     where r.team_id = host and r.kind = 'service' and r.visible
       and (coalesce(p_game, '') = '' or r.data->>'game' = p_game)
       and (cardinality(words) = 0 or exists (select 1 from unnest(words) w where lower(concat_ws(' ', r.data->>'title', r.data->>'category', r.data->>'summary', r.data->>'tags', g.data->>'name')) like '%' || w || '%'))
     order by 2 desc, 3 desc, 4
     limit 9) z), '[]'::jsonb);
end $$;

-- show a list of services as numbered buttons
create or replace function public.chat_bot_list_services(p_thread uuid, p_lang text, p_list jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if jsonb_array_length(coalesce(p_list, '[]')) = 0 then
    perform public.chat_bot_say(p_thread, public.chat_bot_t('no_results', p_lang), public.chat_bot_menu_choices(p_lang), null, jsonb_build_object('step', 'menu', 'miss', 0));
    return;
  end if;
  perform public.chat_bot_say(p_thread, public.chat_bot_t('pick_service', p_lang),
    (select jsonb_agg(jsonb_build_object('n', i::text, 'label', left(concat_ws(' · ', x->>'title', x->>'game'), 70)) order by i) from jsonb_array_elements(p_list) with ordinality as l(x, i))
      || jsonb_build_array(jsonb_build_object('n', '0', 'label', public.chat_bot_t('menu_back', p_lang))),
    null, jsonb_build_object('step', 'svc', 'ids', (select jsonb_agg(x->'id') from jsonb_array_elements(p_list) x)));
end $$;

-- one service as a card with its starting price (the exact price is made on the service page / at checkout)
create or replace function public.chat_bot_service_card(p_thread uuid, p_lang text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare host uuid := public.chat_host(); r public.items; g public.items; price text; has_opts boolean;
begin
  select * into r from public.items where id = p_id and team_id = host and kind = 'service' and visible;
  if not found then perform public.chat_bot_menu(p_thread, p_lang, 'not_understood'); return; end if;
  select * into g from public.items where team_id = host and kind = 'game' and visible and data->>'slug' = r.data->>'game';
  if not found then perform public.chat_bot_menu(p_thread, p_lang, 'not_understood'); return; end if;
  has_opts := coalesce(trim(r.data->>'options'), '') <> '';
  price := case when r.data->>'price' ~ '^\s*\$?\d+(\.\d+)?\s*$' then regexp_replace(r.data->>'price', '[^0-9.]', '', 'g') end;
  perform public.chat_bot_say(p_thread, public.chat_bot_t('service', p_lang) || E'\n\n' || public.chat_bot_t('more', p_lang), public.chat_bot_menu_choices(p_lang),
    jsonb_build_array(jsonb_build_object('type', 'service', 'id', r.id, 'title', r.data->>'title', 'game', g.data->>'name', 'game_slug', r.data->>'game',
      'price', price::numeric, 'from', has_opts, 'unit', r.data->>'unit', 'eta', r.data->>'eta', 'summary', left(r.data->>'summary', 200))),
    jsonb_build_object('step', 'menu', 'miss', 0));
end $$;

-- track an order by its code. Details only for the client's own order (account, or the same e-mail as the chat);
-- any other code only gets a link to the public tracking page, which asks for the code itself.
create or replace function public.chat_bot_track(p_thread uuid, p_lang text, p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; o public.orders; oc text := upper(trim(coalesce(p_code, ''))); em text; st text; pay text;
begin
  select * into t from public.chat_threads where id = p_thread;
  em := lower(coalesce(t.guest_email, ''));
  select * into o from public.orders where code = oc;
  if found and coalesce((t.client_id is not null and o.client_id = t.client_id) or (o.client_id is null and em <> '' and lower(coalesce(o.email, '')) = em), false) then
    st := case o.status when 'pending' then case when p_lang = 'ar' then 'قيد الانتظار' else 'waiting to start' end
                        when 'in_progress' then case when p_lang = 'ar' then 'قيد التنفيذ' else 'in progress' end
                        when 'completed' then case when p_lang = 'ar' then 'مكتمل' else 'completed' end
                        else case when p_lang = 'ar' then 'ملغي' else 'cancelled' end end;
    pay := case o.payment_status when 'paid' then case when p_lang = 'ar' then 'مدفوع' else 'paid' end
                                 when 'refunded' then case when p_lang = 'ar' then 'مسترد' else 'refunded' end
                                 else case when p_lang = 'ar' then 'غير مدفوع' else 'not paid yet' end end;
    if t.order_id is null then update public.chat_threads set order_id = o.id where id = t.id; end if;
    perform public.chat_bot_say(p_thread, replace(replace(replace(public.chat_bot_t('order_status', p_lang), '{code}', o.code), '{status}', st), '{payment}', pay)
      || E'\n\n' || public.chat_bot_t('more', p_lang), public.chat_bot_menu_choices(p_lang),
      jsonb_build_array(jsonb_build_object('type', 'order', 'code', o.code)), jsonb_build_object('step', 'menu', 'miss', 0));
  else
    perform public.chat_bot_say(p_thread, replace(public.chat_bot_t('order_link', p_lang), '{code}', oc) || E'\n\n' || public.chat_bot_t('more', p_lang),
      public.chat_bot_menu_choices(p_lang), jsonb_build_array(jsonb_build_object('type', 'order', 'code', oc)), jsonb_build_object('step', 'menu', 'miss', 0));
  end if;
end $$;

-- run one menu item
create or replace function public.chat_bot_item(p_thread uuid, p_lang text, p_item jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; host uuid := public.chat_host(); a text := p_item->>'action'; games jsonb; ords jsonb; runs jsonb; faq jsonb; site jsonb; txt text;
begin
  select * into t from public.chat_threads where id = p_thread;
  if a = 'human' then
    update public.chat_threads set bot_state = '{}' where id = p_thread;
    perform public.chat_do_handoff(p_thread, 'client asked for a human', 'client');

  elsif a = 'services' then
    select jsonb_agg(jsonb_build_object('slug', g.data->>'slug', 'name', g.data->>'name') order by g.sort_order, g.data->>'name') into games
      from (select * from public.items where team_id = host and kind = 'game' and visible
              and exists (select 1 from public.items r where r.team_id = host and r.kind = 'service' and r.visible and r.data->>'game' = items.data->>'slug')
            order by sort_order limit 12) g;
    perform public.chat_bot_say(p_thread, public.chat_bot_t('ask_game', p_lang),
      coalesce((select jsonb_agg(jsonb_build_object('n', i::text, 'label', left(x->>'name', 60)) order by i) from jsonb_array_elements(games) with ordinality as l(x, i)), '[]'::jsonb)
        || jsonb_build_array(jsonb_build_object('n', '0', 'label', public.chat_bot_t('menu_back', p_lang))),
      null, jsonb_build_object('step', 'game', 'games', coalesce((select jsonb_agg(x->'slug') from jsonb_array_elements(games) x), '[]'::jsonb)));

  elsif a = 'track' then
    if t.client_id is not null then
      select jsonb_agg(jsonb_build_object('code', o.code, 'game', o.game_name, 'status', o.status) order by o.created_at desc) into ords
        from (select * from public.orders where client_id = t.client_id order by created_at desc limit 5) o;
    end if;
    if jsonb_array_length(coalesce(ords, '[]')) > 0 then
      perform public.chat_bot_say(p_thread, public.chat_bot_t('pick_order', p_lang),
        (select jsonb_agg(jsonb_build_object('n', i::text, 'label', left(concat_ws(' · ', x->>'code', x->>'game', replace(x->>'status', '_', ' ')), 70)) order by i) from jsonb_array_elements(ords) with ordinality as l(x, i))
          || jsonb_build_array(jsonb_build_object('n', '0', 'label', public.chat_bot_t('menu_back', p_lang))),
        null, jsonb_build_object('step', 'code', 'codes', (select jsonb_agg(x->'code') from jsonb_array_elements(ords) x)));
    else
      perform public.chat_bot_say(p_thread, public.chat_bot_t('ask_code', p_lang), jsonb_build_array(jsonb_build_object('n', '0', 'label', public.chat_bot_t('menu_back', p_lang))),
        null, jsonb_build_object('step', 'code'));
    end if;

  elsif a = 'runs' then
    select jsonb_agg(jsonb_build_object('type', 'run', 'id', r.id, 'title', r.title, 'game_slug', r.game, 'starts_at', r.starts_at, 'seats_left', r.seats_total - r.seats_taken,
             'price', coalesce(r.sale_price, r.price)) order by r.starts_at nulls last) into runs
      from (select * from public.runs where visible and status in ('scheduled', 'full') and (starts_at is null or starts_at > now())
              and (coalesce(t.game, '') = '' or game = t.game or not exists (select 1 from public.runs r2 where r2.visible and r2.status in ('scheduled', 'full') and r2.game = t.game and (r2.starts_at is null or r2.starts_at > now())))
            order by starts_at nulls last limit 5) r;
    if runs is null then
      perform public.chat_bot_menu(p_thread, p_lang, 'more', public.chat_bot_t('no_runs', p_lang));
    else
      perform public.chat_bot_say(p_thread, public.chat_bot_t('runs', p_lang) || E'\n\n' || public.chat_bot_t('more', p_lang), public.chat_bot_menu_choices(p_lang), runs,
        jsonb_build_object('step', 'menu', 'miss', 0));
    end if;

  elsif a = 'payment' then
    select data into site from public.items where team_id = host and kind = 'site' limit 1;
    txt := concat_ws(E'\n',
      case when jsonb_typeof(site->'payment_methods') = 'array' and jsonb_array_length(site->'payment_methods') > 0
           then (select string_agg('• ' || x, E'\n') from jsonb_array_elements_text(site->'payment_methods') x) end,
      nullif(trim(site->>'payment_note'), ''));
    perform public.chat_bot_menu(p_thread, p_lang, 'more',
      case when coalesce(trim(p_item->>case when p_lang = 'ar' then 'answer_ar' else 'answer' end), '') <> '' then p_item->>case when p_lang = 'ar' then 'answer_ar' else 'answer' end
           when txt <> '' then public.chat_bot_t('payment', p_lang) || E'\n' || txt
           else public.chat_bot_t('payment_none', p_lang) end);

  elsif a = 'faq' then
    select jsonb_agg(x order by o1, o2) into faq from (
      select jsonb_build_object('s', 'f', 'id', f.id, 'q', f.data->>'question') as x, 0 as o1, f.sort_order as o2 from public.items f
       where f.team_id = host and f.kind = 'faq' and f.visible and coalesce(f.data->>'question', '') <> ''
      union all
      select jsonb_build_object('s', 'k', 'id', k.id, 'q', k.question), 1, k.sort_order from public.chat_kb k where k.visible
      order by 2, 3 limit 9) z;
    if faq is null then
      perform public.chat_bot_menu(p_thread, p_lang, 'more', public.chat_bot_t('no_faq', p_lang));
    else
      perform public.chat_bot_say(p_thread, public.chat_bot_t('faq', p_lang),
        (select jsonb_agg(jsonb_build_object('n', i::text, 'label', left(x->>'q', 80)) order by i) from jsonb_array_elements(faq) with ordinality as l(x, i))
          || jsonb_build_array(jsonb_build_object('n', '0', 'label', public.chat_bot_t('menu_back', p_lang))),
        null, jsonb_build_object('step', 'faq', 'refs', (select jsonb_agg(x - 'q') from jsonb_array_elements(faq) x)));
    end if;

  else  -- 'answer': a fixed text written by the admin
    perform public.chat_bot_menu(p_thread, p_lang, 'more',
      coalesce(case when p_lang = 'ar' then nullif(trim(p_item->>'answer_ar'), '') end, nullif(trim(p_item->>'answer'), ''), public.chat_bot_t('not_understood', p_lang)));
  end if;
end $$;

-- free text: menu words, "human", an order code, a FAQ / knowledge-base answer, or a catalog search. Returns true when handled.
create or replace function public.chat_bot_free(p_thread uuid, p_lang text, p_text text, p_game text default null) returns boolean
language plpgsql security definer set search_path = public as $$
declare x text := lower(trim(coalesce(p_text, ''))); m jsonb; svc jsonb;
begin
  if x ~ '^(menu|main menu|start|options|help|القائمة|قائمة|البداية|مساعدة)$' then perform public.chat_bot_menu(p_thread, p_lang); return true; end if;
  if x ~ '(^|[^a-z])(human|person|agent|admin|staff|operator|real person|someone)($|[^a-z])' or x ~ '(موظف|بشري|انسان|إنسان|شخص حقيقي|الدعم)' then
    update public.chat_threads set bot_state = '{}' where id = p_thread;
    perform public.chat_do_handoff(p_thread, 'client asked for a human', 'client'); return true;
  end if;
  if upper(trim(p_text)) ~ '^[A-Z]{2,6}-[A-Z0-9]{4,12}$' then perform public.chat_bot_track(p_thread, p_lang, p_text); return true; end if;
  m := public.chat_bot_match(p_text);
  if m is not null then
    perform public.chat_bot_menu(p_thread, p_lang, 'more', (m->>'q') || E'\n' || (m->>'a')); return true;
  end if;
  svc := public.chat_bot_services(p_text, p_game);
  if jsonb_array_length(svc) > 0 and char_length(x) >= 3 then perform public.chat_bot_list_services(p_thread, p_lang, svc); return true; end if;
  return false;
end $$;

-- nothing matched: 1st miss → the menu again, 2nd → offer a human, 3rd → hand over
create or replace function public.chat_bot_miss(p_thread uuid, p_lang text) returns void
language plpgsql security definer set search_path = public as $$
declare n int := coalesce(((select bot_state from public.chat_threads where id = p_thread)->>'miss')::int, 0) + 1;
begin
  insert into public.chat_events(thread_id, kind, detail) values (p_thread, 'bot_miss', jsonb_build_object('n', n));
  if n >= 3 then
    update public.chat_threads set bot_state = '{}' where id = p_thread;
    perform public.chat_do_handoff(p_thread, 'the menu bot could not help', 'bot');
  elsif n = 2 then
    perform public.chat_bot_say(p_thread, public.chat_bot_t('offer_human', p_lang),
      jsonb_build_array(jsonb_build_object('n', '1', 'label', public.chat_bot_t('choose_human', p_lang)), jsonb_build_object('n', '2', 'label', public.chat_bot_t('menu_back', p_lang))),
      null, jsonb_build_object('step', 'choose', 'miss', n));
  else
    perform public.chat_bot_say(p_thread, public.chat_bot_t('not_understood', p_lang), public.chat_bot_menu_choices(p_lang), null, jsonb_build_object('step', 'menu', 'miss', n));
  end if;
end $$;

-- the menu bot's answer to one client message
create or replace function public.chat_bot(p_thread uuid, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; st jsonb; step text; lang text; x text; num int; arr jsonb; ref jsonb; ans record; nm text;
begin
  select * into t from public.chat_threads where id = p_thread;
  select * into s from public.chat_settings where id = 1;
  st := coalesce(t.bot_state, '{}'); step := coalesce(st->>'step', 'new'); lang := coalesce(t.lang, 'en');
  -- "1", "1.", "١" (Arabic digits) all mean 1
  x := regexp_replace(translate(trim(coalesce(p_body, '')), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[.)\s]+$', '');
  num := case when x ~ '^\d{1,2}$' then x::int end;

  if step = 'new' then
    if s.ask_first then
      nm := coalesce(nullif(split_part(trim(coalesce(t.guest_name, '')), ' ', 1), ''), case when lang = 'ar' then 'بك' else 'there' end);
      perform public.chat_bot_say(p_thread, replace(public.chat_bot_t('choose', lang), '{name}', nm),
        jsonb_build_array(jsonb_build_object('n', '1', 'label', public.chat_bot_t('choose_human', lang)), jsonb_build_object('n', '2', 'label', public.chat_bot_t('choose_bot', lang))),
        null, jsonb_build_object('step', 'choose', 'q', left(p_body, 500), 'miss', 0));
      return;
    end if;
    if num is null and public.chat_bot_free(p_thread, lang, p_body, t.game) then return; end if;
    step := 'menu';
    if num is null then perform public.chat_bot_menu(p_thread, lang); return; end if;
  end if;

  if step = 'choose' then
    if num = 1 then
      update public.chat_threads set bot_state = '{}' where id = p_thread;
      perform public.chat_do_handoff(p_thread, 'client asked for a human', 'client'); return;
    elsif num = 2 then
      -- answer the first question if we can, otherwise show the menu
      if coalesce(st->>'q', '') <> '' and public.chat_bot_free(p_thread, lang, st->>'q', t.game) then return; end if;
      perform public.chat_bot_menu(p_thread, lang); return;
    end if;
    if public.chat_bot_free(p_thread, lang, p_body, t.game) then return; end if;
    perform public.chat_bot_miss(p_thread, lang); return;
  end if;

  if num = 0 then perform public.chat_bot_menu(p_thread, lang); return; end if;

  if step = 'game' and num is not null then
    arr := st->'games';
    if num between 1 and jsonb_array_length(coalesce(arr, '[]')) then
      perform public.chat_bot_list_services(p_thread, lang, public.chat_bot_services('', arr->>(num - 1))); return;
    end if;
  elsif step = 'game' then
    perform public.chat_bot_list_services(p_thread, lang, public.chat_bot_services(p_body, null)); return;

  elsif step = 'svc' and num is not null then
    arr := st->'ids';
    if num between 1 and jsonb_array_length(coalesce(arr, '[]')) then
      perform public.chat_bot_service_card(p_thread, lang, (arr->>(num - 1))::uuid); return;
    end if;

  elsif step = 'code' then
    arr := st->'codes';
    if num is not null and num between 1 and jsonb_array_length(coalesce(arr, '[]')) then
      perform public.chat_bot_track(p_thread, lang, arr->>(num - 1)); return;
    end if;
    if upper(x) ~ '^[A-Z]{2,6}-[A-Z0-9]{4,12}$' then perform public.chat_bot_track(p_thread, lang, x); return; end if;

  elsif step = 'faq' and num is not null then
    arr := st->'refs';
    if num between 1 and jsonb_array_length(coalesce(arr, '[]')) then
      ref := arr->(num - 1);
      if ref->>'s' = 'f' then
        select data->>'question' as q, data->>'answer' as a into ans from public.items where id = (ref->>'id')::uuid and kind = 'faq' and visible;
      else
        select question as q, answer as a into ans from public.chat_kb where id = (ref->>'id')::uuid and visible;
      end if;
      if ans.q is not null then perform public.chat_bot_menu(p_thread, lang, 'more', ans.q || E'\n' || coalesce(ans.a, '')); return; end if;
    end if;
  end if;

  -- the main menu (also any step where a number did not fit there)
  if num is not null and num between 1 and jsonb_array_length(s.menu) and step in ('menu', 'new') then
    perform public.chat_bot_item(p_thread, lang, s.menu->(num - 1)); return;
  end if;
  if num is null and public.chat_bot_free(p_thread, lang, p_body, t.game) then return; end if;
  perform public.chat_bot_miss(p_thread, lang);
end $$;

-- ═══ 4. the client side: chat_post and chat_config now know the menu bot ════════════════════════════════
create or replace function public.chat_config() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('agent_name', s.agent_name, 'avatar', s.avatar, 'welcome', s.welcome, 'reply_time', s.reply_time,
    'wait_minutes', s.wait_minutes, 'ai', x.ai, 'bot', case when x.ai then 'ai' else s.bot end, 'ask_first', s.ask_first,
    'captcha', public.captcha_required())
  from public.chat_settings s,
       lateral (select s.ai_on and s.budget_usd > 0 and public.chat_in_hours(s.hours, s.timezone) and public.chat_month_cost() < s.budget_usd as ai) x
  where s.id = 1 $$;

-- same as in 14, plus: when the Claude AI is not answering, the menu bot answers (mode 'menu'), otherwise a human
create or replace function public.chat_post(p_thread uuid, p_token text, p_body text, p_page jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.chat_threads; s public.chat_settings; b text := left(trim(coalesce(p_body, '')), 2000); ip text := public.chat_req_ip(); mid bigint;
        hit text; ai boolean; tk uuid; cv numeric; ord public.orders; bot boolean := false;
begin
  t := public.chat_auth(p_thread, p_token);
  select * into s from public.chat_settings where id = 1;
  if b = '' then raise exception 'Write a message first'; end if;
  if t.ai_ticket is not null and t.ai_ticket_at > now() - interval '90 seconds' then raise exception 'One moment, the answer is still coming'; end if;
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client') >= s.limit_thread then
    raise exception 'This chat is very long. Please start a new chat or contact us on Discord'; end if;
  -- 8 a minute for the paid AI; 20 for the free menu bot and the team (tapping buttons is quick)
  if (select count(*) from public.chat_messages where thread_id = t.id and role = 'client' and created_at > now() - interval '1 minute') >= (case when s.ai_on then 8 else 20 end) then
    raise exception 'Slow down a little. Try again in a minute'; end if;
  if ip is not null then
    delete from public.chat_hits where at < now() - interval '1 day';
    if (select count(*) from public.chat_hits where ip_hash = ip and at > now() - interval '1 hour') >= s.limit_ip_hour then
      raise exception 'Too many messages from your connection. Please try again later'; end if;
    insert into public.chat_hits(ip_hash) values (ip);
  end if;

  insert into public.chat_messages(thread_id, role, author_id, author_name, body)
    values (t.id, 'client', auth.uid(), coalesce(t.guest_name, 'Client'), b) returning id into mid;
  cv := case when p_page ? 'cart' then public.chat_cart_value(p_page->'cart') end;
  if coalesce(p_page->>'order', '') <> '' and t.order_id is null then
    select * into ord from public.orders where code = upper(trim(p_page->>'order'))
      and ((client_id is not null and client_id = auth.uid()) or (client_id is null and t.guest_email is not null and lower(coalesce(email, '')) = t.guest_email));
  end if;
  update public.chat_threads set unread_staff = unread_staff + 1, last_message_at = now(), updated_at = now(),
    status = case when status = 'resolved' then 'ai' else status end, rating = case when status = 'resolved' then null else rating end,
    bot_state = case when status = 'resolved' then '{}' else bot_state end,
    game = coalesce(nullif(left(p_page->>'game', 60), ''), game), page = coalesce(nullif(left(p_page->>'page', 200), ''), page),
    cart = case when p_page ? 'cart' and jsonb_typeof(p_page->'cart') = 'array' then p_page->'cart' else cart end,
    cart_value = coalesce(cv, cart_value), order_id = coalesce(order_id, ord.id),
    lang = case when b ~ '[ء-ي]' then 'ar' when b ~ '[A-Za-z]{3,}' then 'en' else coalesce(lang, 'en') end   -- digits alone keep the language
  where id = t.id returning * into t;

  hit := public.chat_topic_hit(b, s.handoff_topics);
  if t.status = 'ai' and hit is not null then perform public.chat_do_handoff(t.id, 'topic: ' || hit, 'topic'); end if;
  select * into t from public.chat_threads where id = t.id;
  ai := t.status = 'ai' and s.ai_on and s.budget_usd > 0 and public.chat_in_hours(s.hours, s.timezone) and public.chat_month_cost() < s.budget_usd;
  if t.status = 'ai' and not ai then
    if s.bot = 'menu' then
      perform public.chat_bot(t.id, b); bot := true;
    else
      perform public.chat_do_handoff(t.id, case when not s.ai_on then 'assistant is off' when s.budget_usd <= 0 then 'AI budget is 0'
        when public.chat_month_cost() >= s.budget_usd then 'AI monthly budget used up' else 'outside AI hours' end, 'auto');
    end if;
  end if;
  if ai then
    tk := gen_random_uuid();
    update public.chat_threads set ai_ticket = tk, ai_ticket_at = now() where id = t.id;
  end if;
  return jsonb_build_object('id', mid, 'ai', ai, 'ticket', tk, 'bot', bot);
end $$;

-- ═══ 5. admin: save the bot settings ═══════════════════════════════════════════════════════════════════
-- p: {mode: 'ai' | 'menu' | 'off', ask_first, menu: [{label, label_ar, action, answer, answer_ar}], bot_texts: {key: {en, ar}}}
create or replace function public.chat_bot_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare before jsonb; s public.chat_settings; m jsonb; new_menu jsonb := '[]'; texts jsonb := '{}'; k text; v jsonb; mode text := p->>'mode';
begin
  if not public.has_perm('ai_agent') then raise exception 'You need the AI agent permission'; end if;
  if mode is not null and mode not in ('ai', 'menu', 'off') then raise exception 'Pick Claude AI, Menu bot or Team only'; end if;
  select to_jsonb(x) into before from public.chat_settings x where id = 1;
  if jsonb_typeof(p->'menu') = 'array' then
    if jsonb_array_length(p->'menu') > 12 then raise exception 'The menu can have at most 12 buttons'; end if;
    for m in select * from jsonb_array_elements(p->'menu') loop
      if coalesce(trim(m->>'label'), '') = '' then raise exception 'Every menu button needs a name'; end if;
      if coalesce(m->>'action', '') not in ('answer', 'services', 'track', 'runs', 'payment', 'faq', 'human') then raise exception 'Unknown menu action: %', m->>'action'; end if;
      if m->>'action' = 'answer' and coalesce(trim(m->>'answer'), '') = '' then raise exception 'Write the answer for "%"', left(m->>'label', 40); end if;
      new_menu := new_menu || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('label', left(trim(m->>'label'), 60), 'label_ar', left(nullif(trim(m->>'label_ar'), ''), 60),
        'action', m->>'action', 'answer', left(nullif(trim(m->>'answer'), ''), 2000), 'answer_ar', left(nullif(trim(m->>'answer_ar'), ''), 2000))));
    end loop;
  end if;
  if jsonb_typeof(p->'bot_texts') = 'object' then
    for k, v in select * from jsonb_each(p->'bot_texts') loop
      if not (public.chat_bot_defaults() ? k) then continue; end if;
      if coalesce(trim(v->>'en'), '') = '' and coalesce(trim(v->>'ar'), '') = '' then continue; end if;
      texts := texts || jsonb_build_object(k, jsonb_strip_nulls(jsonb_build_object('en', left(nullif(trim(v->>'en'), ''), 600), 'ar', left(nullif(trim(v->>'ar'), ''), 600))));
    end loop;
  end if;
  update public.chat_settings set
    ai_on = case mode when 'ai' then true when 'menu' then false when 'off' then false else ai_on end,
    bot = case mode when 'off' then 'off' when 'menu' then 'menu' when 'ai' then coalesce(nullif(p->>'fallback', ''), bot) else bot end,
    ask_first = coalesce((p->>'ask_first')::boolean, ask_first),
    menu = case when jsonb_typeof(p->'menu') = 'array' then new_menu else chat_settings.menu end,
    bot_texts = case when jsonb_typeof(p->'bot_texts') = 'object' then texts else bot_texts end,
    updated_at = now(), updated_by = auth.uid()
  where id = 1 returning * into s;
  perform public.audit('chat_bot_settings', 'chat_settings', '1', before - 'prices', to_jsonb(s) - 'prices');
  return jsonb_build_object('mode', case when s.ai_on then 'ai' else s.bot end, 'ask_first', s.ask_first, 'menu', s.menu, 'bot_texts', s.bot_texts);
end $$;

-- ═══ 6. who may call what ═══════════════════════════════════════════════════════════════════════════════
do $$ declare f text; begin
  foreach f in array array['chat_bot_t(text,text)', 'chat_bot_label(jsonb,text)', 'chat_bot_menu_choices(text)', 'chat_bot_say(uuid,text,jsonb,jsonb,jsonb)',
    'chat_bot_menu(uuid,text,text,text)', 'chat_bot_match(text)', 'chat_bot_services(text,text)', 'chat_bot_list_services(uuid,text,jsonb)',
    'chat_bot_service_card(uuid,text,uuid)', 'chat_bot_track(uuid,text,text)', 'chat_bot_item(uuid,text,jsonb)', 'chat_bot_free(uuid,text,text,text)',
    'chat_bot_miss(uuid,text)', 'chat_bot(uuid,text)', 'chat_bot_default_menu()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
revoke all on function public.chat_bot_defaults() from public, anon;
grant execute on function public.chat_bot_defaults() to authenticated;      -- the default sentences (no secrets) for the editor
revoke all on function public.chat_bot_save(jsonb) from public, anon;
grant execute on function public.chat_bot_save(jsonb) to authenticated;     -- checks ai_agent inside
revoke all on function public.chat_config() from public;
grant execute on function public.chat_config() to anon, authenticated;
revoke all on function public.chat_post(uuid, text, text, jsonb) from public;
grant execute on function public.chat_post(uuid, text, text, jsonb) to anon, authenticated;

select 'Menu bot ready' as result;

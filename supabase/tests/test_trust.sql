-- Phase 6A (16_trust.sql): reviews, profiles, disputes, pages. Privacy and permission checks included.
-- Local test database only (see run.sh). Each check raises on failure. Everything is rolled back at the end.
\set ON_ERROR_STOP 1
begin;
-- 47: guests act with the key of their order (the site sends it as a header), never with the code alone
select set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false);
create schema if not exists tt; grant usage on schema tt to anon, authenticated, service_role;
create or replace function tt.expect_error(q text, pattern text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* pattern then return; end if; raise exception 'expected error /%/ for [%], got: %', pattern, q, sqlerrm; end;
  raise exception 'expected error /%/ for [%], but it worked', pattern, q;
end $$;
create or replace function tt.ok(cond boolean, what text) returns void language plpgsql as $$ begin if cond is not true then raise exception 'check failed: %', what; end if; end $$;
create or replace function tt.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', uid, 'aal', 'aal2')::text, false); set role authenticated; end $$;
create or replace function tt.as_anon(ip text default '10.2.0.1') returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', false); perform set_config('request.headers', json_build_object('x-forwarded-for', ip, 'x-order-key', 'guest-key-0000000000000000000000000000000000000000')::text, false); set role anon; end $$;
create or replace function tt.sql() returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', '', false); perform set_config('request.headers', '{"x-order-key":"guest-key-0000000000000000000000000000000000000000"}', false); end $$;
create or replace function tt.u(n text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-' || lpad(n, 12, '0'))::uuid $$;
grant execute on all functions in schema tt to anon, authenticated, service_role;
create table tt.box (k text primary key, v text); grant all on tt.box to anon, authenticated, service_role;
create or replace function tt.v(k text) returns text language sql stable as $$ select v from tt.box where box.k = $1 $$;
create or replace function tt.put(k text, v text) returns void language sql as $$ insert into tt.box values (k, v) on conflict (k) do update set v = excluded.v $$;
grant execute on function tt.v(text), tt.put(text, text) to anon, authenticated, service_role;

-- people: d1/d2 clients, dl leader of team "Raiders", db booster in Raiders, dx booster in the host team,
-- dc admin with content, dp admin with payments, dh support agent (chat), dn a client with no team
insert into auth.users(id, email) values (tt.u('d1'), 'tc1@x.test'), (tt.u('d2'), 'tc2@x.test'), (tt.u('d1e'), 'lead@x.test'), (tt.u('db'), 'boost@x.test'),
  (tt.u('d3'), 'hostboost@x.test'), (tt.u('dc'), 'content@x.test'), (tt.u('dd'), 'pay@x.test'), (tt.u('dee'), 'agent@x.test'), (tt.u('df'), 'nobody@x.test');
insert into public.platform_roles(user_id, role, perms) values (tt.u('dc'), 'admin', '{content}'), (tt.u('dd'), 'admin', '{payments,orders}'), (tt.u('dee'), 'support', '{}');
insert into public.teams(id, slug, name, code_prefix, listed, type) values (tt.u('a7'), 'raiders', 'Raiders', 'RD', true, 'team');
insert into public.team_members(team_id, user_id, role, display_name) values (tt.u('a7'), tt.u('d1e'), 'owner', 'Lead'), (tt.u('a7'), tt.u('db'), 'booster', 'Boo'),
  ((select id from public.teams where is_host limit 1), tt.u('d3'), 'booster', 'Hosty');
-- older "pay after" orders (pay-first is tested in test_pay_first.sql)
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders disable trigger orders_pay_first_new; end if; end $$;
insert into public.orders(id, code, team_id, fulfil_team, customer_name, email, client_id, items, total, status, payment_status, assigned_to, assigned_name, game_name, payment_plan) values
  (tt.u('f1'), 'RD-DONE0001', tt.u('a7'), tt.u('a7'), 'Clara Client', 'tc1@x.test', tt.u('d1'), '[{"title":"Raid Clear","qty":1,"price":40}]', 40, 'pending', 'paid', tt.u('db'), 'Boo', 'WoW', 'after'),
  (tt.u('f2'), 'RD-GUEST001', tt.u('a7'), tt.u('a7'), 'Gus Guest', 'gus@x.test', null, '[{"title":"Raid Clear","qty":1,"price":40}]', 40, 'pending', 'unpaid', tt.u('db'), 'Boo', 'WoW', 'after'),
  (tt.u('f3'), 'RD-OPEN0001', tt.u('a7'), tt.u('a7'), 'Clara Client', 'tc1@x.test', tt.u('d1'), '[]', 25, 'in_progress', 'paid', tt.u('db'), 'Boo', 'WoW', 'after'),
  (tt.u('f4'), 'GH-CANCEL01', (select id from public.teams where is_host limit 1), null, 'Clara', 'tc1@x.test', tt.u('d1'), '[]', 10, 'cancelled', 'unpaid', null, null, 'WoW', 'after');
update public.orders set status = 'completed' where id in (tt.u('f1'), tt.u('f2'));
do $$ begin if exists (select 1 from pg_trigger where tgname = 'orders_pay_first_new') then alter table public.orders enable trigger orders_pay_first_new; end if; end $$;
insert into public.order_events(order_id, team_id, actor_name, kind, detail, at) values (tt.u('f1'), tt.u('a7'), 'Lead', 'assigned', 'x', now() + interval '30 minutes');
update public.trust_settings set review_hold = false, review_days = 90, dispute_days = 14;
delete from net.calls;

-- 1. nobody reads the tables directly; RPCs only
select tt.as_anon();
select tt.expect_error($q$select * from public.reviews$q$, 'permission denied');
select tt.expect_error($q$select * from public.disputes$q$, 'permission denied');
select tt.expect_error($q$select * from public.booster_profiles$q$, 'permission denied');
select tt.expect_error($q$select public.review_moderate(gen_random_uuid(), 'hidden')$q$, 'permission denied');
select tt.expect_error($q$select public.resolve_dispute(gen_random_uuid(), 'full_refund')$q$, 'permission denied');
select tt.as_user(tt.u('d2'));
select tt.expect_error($q$select * from public.reviews$q$, 'permission denied');

-- 2. booster profiles: only team members; https pictures; unique link names
select tt.as_user(tt.u('df'));
select tt.expect_error($q$select public.save_my_booster_profile('{"display_name":"Me"}')$q$, 'Only boosters');
select tt.ok((public.my_booster_profile()->>'allowed')::boolean = false, 'non-member: no profile');
select tt.as_user(tt.u('db'));
select tt.expect_error($q$select public.save_my_booster_profile('{"display_name":"Boo","avatar":"http://evil.test/a.png"}')$q$, 'https');
select tt.expect_error($q$select public.save_my_booster_profile('{"display_name":"Boo","slug":"raiders"}')$q$, 'taken');
select public.save_my_booster_profile('{"display_name":"Boo the Tank","slug":"boo-tank","bio":"Main tank since 2010","games":["WoW","AION 2"],"avatar":"https://cdn.test/boo.png","gallery":["https://cdn.test/1.png"]}');
select tt.as_user(tt.u('d3'));
select public.save_my_booster_profile('{"display_name":"Hosty"}');
select tt.expect_error($q$select public.save_my_booster_profile('{"display_name":"X","slug":"boo-tank"}')$q$, 'taken');

-- 3. reviews by the client of a completed order
select tt.as_user(tt.u('d2'));
select tt.expect_error($q$select public.submit_review('RD-DONE0001', 5, 'great')$q$, 'Order not found');          -- someone else's order
select tt.as_user(tt.u('d1'));
select tt.expect_error($q$select public.submit_review('RD-OPEN0001', 5, 'great')$q$, 'once it is completed');
select tt.expect_error($q$select public.submit_review('RD-DONE0001', 9, 'great')$q$, '1 to 5');
select tt.ok((public.track_order('RD-DONE0001')->>'can_review')::boolean and public.track_order('RD-DONE0001')->'boosters' @> '[{"slug":"boo-tank"}]', 'order page offers a review with the booster');
select tt.put('r1', public.submit_review('RD-DONE0001', 5, 'Fast clear, friendly tank', 'boo-tank')::text);
select tt.ok((tt.v('r1')::jsonb->>'verified')::boolean and tt.v('r1')::jsonb->>'author' = 'Clara C.' and tt.v('r1')::jsonb->'booster'->>'slug' = 'boo-tank'
  and tt.v('r1')::jsonb->'team'->>'slug' = 'raiders', 'verified review, short name, team and booster');
select tt.expect_error($q$select public.submit_review('RD-DONE0001', 4, 'again')$q$, 'already reviewed');
select tt.ok(not (public.track_order('RD-DONE0001')->>'can_review')::boolean and public.track_order('RD-DONE0001')->'review'->>'rating' = '5', 'order page shows the review');
-- a guest with the order code
select tt.as_anon();
select tt.put('r2', public.submit_review('rd-guest001', 3, 'Okay, a bit slow')::text);
select tt.ok(tt.v('r2')::jsonb->>'author' = 'Gus G.', 'guest review by code');
-- public list: no client ids, e-mails or order codes; averages in SQL
select tt.put('pub', public.reviews_public()::text);
select tt.ok(tt.v('pub')::jsonb->'site'->>'avg' = '4.00' and (tt.v('pub')::jsonb->'site'->>'count')::int = 2, 'site average 4.00 from 2 reviews');
select tt.ok(tt.v('pub') not like '%' || tt.u('d1')::text || '%' and tt.v('pub') not like '%tc1@x.test%' and tt.v('pub') not like '%RD-DONE%', 'public list has no client data');
select tt.ok(tt.v('pub')::jsonb->'teams'->(tt.u('a7')::text)->>'count' = '2', 'team average');
-- another client can't see the review state of someone else's order
select tt.as_user(tt.u('d2'));
select tt.ok(not (public.track_order('RD-DONE0001') ?| array['review', 'can_review', 'items', 'total', 'boosters']) and (public.track_order('RD-DONE0001')->>'limited')::boolean, 'other client sees the small view only');   -- 47

-- 4. hold new reviews for approval
reset role; select tt.sql(); update public.trust_settings set review_hold = true;
update public.orders set status = 'completed' where id = tt.u('f3');
select tt.as_user(tt.u('d1'));
select tt.ok(public.submit_review('RD-OPEN0001', 1, 'Never again, very slow')->>'status' = 'pending', 'held for approval');
select tt.ok((public.reviews_public()->'site'->>'count')::int = 2, 'pending not public');

-- 5. moderation: content admins only; team leaders reply and highlight their own team's reviews
select tt.as_user(tt.u('d1e'));
select tt.expect_error(format($q$select public.review_moderate('%s', 'hidden')$q$, tt.v('r1')::jsonb->>'id'), 'Content permission');
select tt.ok(jsonb_array_length(public.reviews_admin()) = 3, 'leader sees the team''s reviews (pending too)');
select tt.ok(public.reviews_admin()->0->>'order_code' is null, 'leader does not see order codes');
select public.review_feature((tt.v('r1')::jsonb->>'id')::uuid, 'team', true);
select tt.expect_error(format($q$select public.review_feature('%s', 'home', true)$q$, tt.v('r1')::jsonb->>'id'), 'Content permission');
select public.review_reply((tt.v('r1')::jsonb->>'id')::uuid, 'Thanks Clara!');
select tt.as_anon();
select tt.ok(public.team_profile('raiders')->'reviews'->0->>'id' = tt.v('r1')::jsonb->>'id' and public.team_profile('raiders')->'reviews'->0->>'reply_by' = 'Raiders'
  and (public.team_profile('raiders')->'reviews'->0->>'featured_team')::boolean, 'highlighted first, with the team''s reply');
select tt.as_user(tt.u('d3'));   -- a booster of another team can't highlight
select tt.expect_error(format($q$select public.review_feature('%s', 'team', false)$q$, tt.v('r1')::jsonb->>'id'), 'Not allowed|Only this team');
select tt.as_user(tt.u('dc'));
select tt.ok(jsonb_array_length(public.reviews_admin('pending')) = 1, 'admin sees pending');
select public.review_moderate((public.reviews_admin('pending')->0->>'id')::uuid, 'published');
select public.review_moderate((tt.v('r2')::jsonb->>'id')::uuid, 'removed');
select tt.ok((public.reviews_public()->'site'->>'count')::int = 2 and public.reviews_public()::text not like '%a bit slow%', 'removed review gone from the site');
select public.review_moderate((tt.v('r2')::jsonb->>'id')::uuid, 'published');
select tt.ok((public.reviews_public()->'site'->>'count')::int = 3, 'and restored (undo)');
-- admin edits: client words stay, admin-made ones can change
select public.admin_review_save(jsonb_build_object('id', tt.v('r1')::jsonb->>'id', 'author', 'Hacker', 'body', 'changed words', 'rating', 1, 'team_id', tt.u('a7')));
reset role; select tt.sql();
select tt.ok((select body = 'Fast clear, friendly tank' and rating = 5 and author_name = 'Clara C.' from public.reviews where id = (tt.v('r1')::jsonb->>'id')::uuid), 'client words cannot be edited');
select tt.as_user(tt.u('dc'));
select tt.put('r3', public.admin_review_save('{"author":"Sam","body":"Great service","rating":5,"game":"AION 2"}')::text);
select tt.ok(not (tt.v('r3')::jsonb->>'verified')::boolean and tt.v('r3')::jsonb->>'source' = 'admin', 'admin review is not verified');
select public.review_feature((tt.v('r3')::jsonb->>'id')::uuid, 'home', true);
select tt.ok(public.reviews_public()->'items'->0->>'id' = tt.v('r3')::jsonb->>'id', 'homepage-featured first');
reset role; select tt.sql();
select tt.ok((select count(*) from public.audit_log where action like 'review_%') >= 4, 'review changes audited');

-- 6. reviews from a chat must be the client's own words
reset role; select tt.sql();
insert into public.chat_threads(id, client_id, guest_name, guest_email, token_hash, order_id, status, rating, rating_note) values
  (tt.u('c9'), tt.u('d1'), 'Clara Client', 'tc1@x.test', 'x', tt.u('f1'), 'resolved', 5, 'Loved the stream, booster was polite');
insert into public.chat_messages(thread_id, role, author_name, body) values (tt.u('c9'), 'client', 'Clara', 'Honestly the best carry I had this season, thank you!');
select tt.as_user(tt.u('d2'));
select tt.expect_error(format($q$select public.review_from_chat('%s', 'best carry', 5)$q$, tt.u('c9')), 'Content or Chat');
select tt.as_user(tt.u('dee'));   -- support agent (chat)
select tt.expect_error(format($q$select public.review_from_chat('%s', 'Five stars, perfect site', 5)$q$, tt.u('c9')), 'own words');
select tt.put('r4', public.review_from_chat(tt.u('c9'), 'the best carry I had this season', 5)::text);
select tt.ok(tt.v('r4')::jsonb->>'source' = 'chat' and (tt.v('r4')::jsonb->>'verified')::boolean and tt.v('r4')::jsonb->>'author' = 'Clara C.'
  and tt.v('r4')::jsonb->'team'->>'slug' = 'raiders', 'chat review: verified client with a completed order, team from the order');
select tt.ok(public.review_from_chat(tt.u('c9'), 'Loved the stream', 4)->>'body' = 'Loved the stream', 'from the end-of-chat note');

-- 7. profiles: stats from orders, ratings from reviews, views once per visitor per day
select tt.as_anon('10.2.0.9');
select tt.put('bp', public.booster_profile('boo-tank')::text);
select tt.ok((tt.v('bp')::jsonb->'stats'->>'completed')::int = 3 and (tt.v('bp')::jsonb->'rating'->>'count')::int >= 3 and tt.v('bp')::jsonb->'teams' @> '[{"slug":"raiders"}]', 'booster stats, rating, team');
select tt.ok(tt.v('bp') not like '%' || tt.u('db')::text || '%' and not (tt.v('bp')::jsonb ? 'user_id'), 'no user id on the public page');
select tt.ok((public.team_profile('raiders')->'stats'->>'response_minutes')::int = 30 and public.team_profile('raiders')->'members' @> '[{"slug":"boo-tank"}]'
  and not (public.team_profile('raiders')->>'can_edit')::boolean, 'team stats (first response 30 min), members, visitors cannot edit');
select public.profile_view('booster', 'boo-tank'); select public.profile_view('booster', 'boo-tank');
select tt.as_anon('10.2.0.10'); select public.profile_view('booster', 'boo-tank');
select tt.ok((public.booster_profile('boo-tank')->'booster'->>'views')::int = 2, 'two visitors = 2 views');
select tt.ok(jsonb_array_length(public.boosters_public()) = 2, 'booster list');
-- hiding: by the team leader; hidden pages are not public
select tt.as_user(tt.u('d1e'));
select tt.ok((public.team_profile('raiders')->>'can_edit')::boolean, 'leader can edit the team page');
select public.save_team_profile(tt.u('a7'), '{"tagline":"Mythic raid team","banner":"https://cdn.test/b.png","gallery":["https://cdn.test/g.png"]}');
select tt.expect_error(format($q$select public.save_team_profile('%s', '{"banner":"javascript:alert(1)"}')$q$, tt.u('a7')), 'https');
select public.set_booster_profile_visible('boo-tank', false);
select tt.as_anon();
select tt.ok(public.booster_profile('boo-tank') is null and public.team_profile('raiders')->>'members' = '[]' and public.team_profile('raiders')->'team'->>'tagline' = 'Mythic raid team', 'hidden booster page; team page saved');
select tt.as_user(tt.u('d3'));
select tt.expect_error($q$select public.save_team_profile((select id from public.teams where slug = 'raiders'), '{"tagline":"hacked"}')$q$, 'Only the team leader');
select tt.expect_error($q$select public.set_booster_profile_visible('boo-tank', true)$q$, 'Not allowed');

-- 8. disputes: from the order page into the Support inbox
select tt.as_user(tt.u('d2'));
select tt.expect_error($q$select public.open_dispute('RD-DONE0001', 'other', 'This is not my order but let me try')$q$, 'Order not found');
select tt.as_user(tt.u('d1'));
select tt.expect_error($q$select public.open_dispute('GH-CANCEL01', 'other', 'cancelled order problem here')$q$, 'cancelled');
select tt.expect_error($q$select public.open_dispute('RD-DONE0001', 'other', 'short')$q$, 'what happened');
select tt.put('dsp', public.open_dispute('RD-DONE0001', 'not_finished', 'Only 6 of 8 bosses were done, please check.')::text);
select tt.ok(length(tt.v('dsp')::jsonb->>'token') = 64, 'chat key for this browser');
select tt.expect_error($q$select public.open_dispute('RD-DONE0001', 'other', 'another one about the same order')$q$, 'already open');
select tt.ok(public.track_order('RD-DONE0001')->'dispute'->>'status' = 'open' and not (public.track_order('RD-DONE0001')->>'can_dispute')::boolean, 'order page shows the open report');
select tt.ok((public.chat_thread((tt.v('dsp')::jsonb->>'thread')::uuid, tt.v('dsp')::jsonb->>'token')->>'status') = 'waiting', 'client reads the dispute chat; waiting for a human');
reset role; select tt.sql();
select tt.ok((select order_id = tt.u('f1') and handoff_reason = 'dispute: not finished' from public.chat_threads where id = (tt.v('dsp')::jsonb->>'thread')::uuid), 'inbox chat with the order attached');
select tt.ok((select count(*) from net.calls) = 0 or (select bool_and(body::text not like '%6 of 8%') from net.calls), 'ping has no client words');
-- resolve: the agent can't refund; finance can
select tt.as_user(tt.u('dee'));
select tt.ok(public.disputes_admin()->0->>'order' = 'RD-DONE0001', 'support agent sees open disputes');
select tt.expect_error(format($q$select public.resolve_dispute('%s', 'full_refund')$q$, tt.v('dsp')::jsonb->>'dispute'), 'Payments permission');
select tt.as_user(tt.u('dd'));
select tt.expect_error(format($q$select public.resolve_dispute('%s', 'partial_refund', 99)$q$, tt.v('dsp')::jsonb->>'dispute'), 'less than the order total');
select public.resolve_dispute((tt.v('dsp')::jsonb->>'dispute')::uuid, 'partial_refund', 10, 'Two bosses missing');
reset role; select tt.sql();
select tt.ok((select status = 'resolved' and amount = 10 and not ledger_done from public.disputes where id = (tt.v('dsp')::jsonb->>'dispute')::uuid), 'partial refund recorded for the ledger');
select tt.ok((select body like 'Problem report closed: We will refund $10.%' from public.chat_messages where thread_id = (tt.v('dsp')::jsonb->>'thread')::uuid order by id desc limit 1), 'client told in the chat');
select tt.ok((select count(*) from public.audit_log where action = 'dispute_partial_refund') = 1, 'audited');
-- full refund: a waiting refund; the order is refunded only when the money is recorded as sent (39)
select tt.as_user(tt.u('d1'));
select tt.put('dsp2', public.open_dispute('RD-OPEN0001', 'not_as_described', 'The run was not the difficulty I ordered.')::text);
select tt.as_user(tt.u('dd'));
select public.resolve_dispute((tt.v('dsp2')::jsonb->>'dispute')::uuid, 'full_refund');
reset role; select tt.sql();
select tt.ok((select payment_status from public.orders where id = tt.u('f3')) = 'paid' and (select count(*) from public.refunds where order_id = tt.u('f3') and status = 'pending') = 1, 'full refund → a waiting refund, order still paid');
select tt.put('rf', (select id::text from public.refunds where order_id = tt.u('f3') and status = 'pending'));
select tt.as_user(tt.u('dd'));
select public.refund_complete(tt.v('rf')::uuid, 'sent');
reset role; select tt.sql();
select tt.ok((select payment_status from public.orders where id = tt.u('f3')) = 'refunded', 'recorded → order refunded');

-- 9. pages exist (hidden drafts) and the old homepage reviews are copied once
select tt.ok((select count(*) from public.items where kind = 'page' and not visible) >= 6, 'six draft pages, hidden');
insert into public.items(team_id, kind, data, visible) values ((select id from public.teams where is_host limit 1), 'review', '{"author":"Old Timer","text":"Since v7","rating":"4"}', true);
\ir ../16_trust.sql
\ir ../16_trust.sql
select tt.ok((select count(*) from public.reviews where source = 'import' and author_name = 'Old Timer' and rating = 4 and status = 'published') = 1, 'old review copied once');

reset role; select tt.sql();
rollback;

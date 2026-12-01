-- pgTAP tests for chat retention (20261201000001_chat_retention.sql):
-- fixture chats go 5 days after the fixture, club chat messages after 30 days.
-- Everything runs in a transaction and is rolled back.
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

-- ------------------------------------------------------------------ test data
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000ca1', 'cr-admin@test.dev', '{"gender":"male","first_name":"Rita","surname":"Retain"}'),
  ('00000000-0000-0000-0000-000000000cb1', 'cr-p1@test.dev',    '{"gender":"male","first_name":"Pat","surname":"Purge"}');
insert into public.clubs (id, name, join_code) overriding system value values (9951, 'Retention Club', 'RETAIN');
insert into public.club_members (club_id, user_id, role) values
  (9951, '00000000-0000-0000-0000-000000000ca1', 'admin'),
  (9951, '00000000-0000-0000-0000-000000000cb1', 'member');
insert into public.squads (id, club_id, name, ranking, captain_id) overriding system value values
  (9951, 9951, 'Firsts', 1, '00000000-0000-0000-0000-000000000ca1');

-- Fixed "now" (12:00 UK time on 20 June 2026) so the boundaries are exact.
-- 9961: 5 days before (cleared). 9962: 4 days before (kept). 9963: next week (kept).
insert into public.fixtures (id, club_id, squad_id, opponent_name, fixture_date, start_time, location, is_home)
overriding system value values
  (9961, 9951, 9951, 'Five Days Ago', date '2026-06-15', '19:00', 'X', true),
  (9962, 9951, 9951, 'Four Days Ago', date '2026-06-16', '19:00', 'X', true),
  (9963, 9951, 9951, 'Next Week',     date '2026-06-27', '19:00', 'X', false);

insert into public.chat_messages (id, club_id, fixture_id, user_id, body, is_notice, poll, created_at)
overriding system value values
  -- fixture chats
  (99701, 9951, 9961, '00000000-0000-0000-0000-000000000cb1', 'old fixture chat',  false, null, '2026-06-14 10:00+00'),
  (99702, 9951, 9961, '00000000-0000-0000-0000-000000000ca1', 'old fixture poll',  true,  '{"options":["a","b"]}', '2026-06-14 10:00+00'),
  (99703, 9951, 9962, '00000000-0000-0000-0000-000000000cb1', 'recent fixture',    false, null, '2026-06-01 10:00+00'),
  (99704, 9951, 9963, '00000000-0000-0000-0000-000000000cb1', 'upcoming fixture',  false, null, '2026-05-01 10:00+00'),
  -- club chat
  (99711, 9951, null, '00000000-0000-0000-0000-000000000cb1', '31 days old',       false, null, '2026-05-20 11:00+00'),
  (99712, 9951, null, '00000000-0000-0000-0000-000000000ca1', '30 day old notice', true,  null, '2026-05-21 11:00+00'),
  (99713, 9951, null, '00000000-0000-0000-0000-000000000cb1', '29 days old',       false, null, '2026-05-22 11:00+00');
insert into public.chat_poll_votes (message_id, user_id, option) values (99702, '00000000-0000-0000-0000-000000000cb1', 0);

-- ------------------------------------------------------------------ tests
select is(public.purge_old_chat_messages('2026-06-20 11:00+00'), 4, 'four messages cleared');

select is((select count(*)::int from public.chat_messages where fixture_id = 9961), 0,
  'fixture chat cleared 5 days after the fixture');
select is((select count(*)::int from public.chat_poll_votes where message_id = 99702), 0,
  'poll votes go with their message');
select ok(exists (select 1 from public.chat_messages where id = 99703),
  'fixture chat kept 4 days after the fixture');
select ok(exists (select 1 from public.chat_messages where id = 99704),
  'upcoming fixture chat kept, however old the messages');
select ok(not exists (select 1 from public.chat_messages where id in (99711, 99712)),
  'club chat messages 30 days old or more are cleared, notices too');
select ok(exists (select 1 from public.chat_messages where id = 99713),
  'club chat messages under 30 days old are kept');

select ok(exists (select 1 from cron.job where jobname = 'chat-retention'), 'nightly job is scheduled');
select ok(not has_function_privilege('authenticated', 'public.purge_old_chat_messages(timestamptz)', 'execute'),
  'the app cannot run the clean-up itself');

select * from finish();
rollback;

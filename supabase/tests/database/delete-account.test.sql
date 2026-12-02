-- pgTAP tests for account deletion (delete_my_account), including
-- 20261202000001_delete_account_invites.sql: the player's club invites go too.
-- Everything runs in a transaction and is rolled back.
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

-- ------------------------------------------------------------------ test data
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000da1', 'da-admin@test.dev', '{"gender":"male","first_name":"Ada","surname":"Admin"}'),
  ('00000000-0000-0000-0000-000000000db1', 'Dee.Leaver@Test.dev', '{"gender":"female","first_name":"Dee","surname":"Leaver"}'),
  ('00000000-0000-0000-0000-000000000dc1', 'da-stay@test.dev', '{"gender":"male","first_name":"Stan","surname":"Stays"}');
insert into public.clubs (id, name, join_code) overriding system value values
  (9981, 'Deletion Club', 'DELETE'),
  (9982, 'Other Club', 'OTHERC');
insert into public.club_members (club_id, user_id, role) values
  (9981, '00000000-0000-0000-0000-000000000da1', 'admin'),
  (9981, '00000000-0000-0000-0000-000000000db1', 'member'),
  (9981, '00000000-0000-0000-0000-000000000dc1', 'member');

insert into public.club_invites (id, club_id, email, first_name, surname, invited_by, accepted_at, accepted_by)
overriding system value values
  -- accepted invite, stored with different case
  (99801, 9981, 'dee.leaver@test.dev', 'Dee', 'Leaver', '00000000-0000-0000-0000-000000000da1', now(), '00000000-0000-0000-0000-000000000db1'),
  -- pending invite to the same email in another club
  (99802, 9982, 'DEE.LEAVER@TEST.DEV', 'Dee', 'Leaver', null, null, null),
  -- accepted under an email she has since changed
  (99803, 9982, 'old-dee@test.dev', 'Dee', 'Leaver', null, now(), '00000000-0000-0000-0000-000000000db1'),
  -- someone else's invites stay
  (99804, 9981, 'da-stay@test.dev', 'Stan', 'Stays', '00000000-0000-0000-0000-000000000da1', now(), '00000000-0000-0000-0000-000000000dc1'),
  (99805, 9981, 'new-player@test.dev', 'New', 'Player', '00000000-0000-0000-0000-000000000db1', null, null);

insert into public.injuries (user_id, description, expected_end_date)
values ('00000000-0000-0000-0000-000000000db1', 'Sore wrist', current_date + 7);

create schema tests;
create function tests.login(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
$$;
grant usage on schema tests to authenticated;
grant execute on function tests.login(uuid) to authenticated;

-- ------------------------------------------------------------------ privileges
select ok(not has_function_privilege('anon', 'public.delete_my_account()', 'execute'),
  'signed-out visitors can''t call delete_my_account');
select ok(has_function_privilege('authenticated', 'public.delete_my_account()', 'execute'),
  'signed-in players can delete their own account');

-- ------------------------------------------------------------------ delete Dee
set local role authenticated;
select tests.login('00000000-0000-0000-0000-000000000db1');
select lives_ok($$ select public.delete_my_account() $$, 'Dee deletes her account');
reset role;

select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-000000000db1'), 0,
  'her sign-in account is gone');
select is((select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-000000000db1'), 0,
  'her profile is gone');
select is((select count(*)::int from public.injuries where user_id = '00000000-0000-0000-0000-000000000db1'), 0,
  'her injury details are gone');
select is((select count(*)::int from public.club_invites where id in (99801, 99802)), 0,
  'invites to her email are gone, in every club and whatever the case');
select is((select count(*)::int from public.club_invites where id = 99803), 0,
  'an invite she accepted under an old email is gone');
select is((select array_agg(id order by id) from public.club_invites where id between 99801 and 99805),
  array[99804, 99805]::bigint[], 'other players'' invites stay (including ones she sent)');

-- ------------------------------------------------------------------ signed out
select tests.login(null);
select throws_ok($$ select public.delete_my_account() $$, 'P0001', 'Not signed in',
  'it refuses when nobody is signed in');

select * from finish();
rollback;

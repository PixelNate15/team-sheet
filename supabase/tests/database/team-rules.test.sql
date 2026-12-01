-- pgTAP tests for per-team league rules (20261201000002_team_play_up_limit.sql):
-- each team's captain sets how many times a player can play up for it.
-- Rolled back at the end.
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

-- ------------------------------------------------------------------ test data
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000da1', 'tr-cap1@test.dev',  '{"gender":"male","first_name":"Cleo","surname":"First"}'),
  ('00000000-0000-0000-0000-000000000db1', 'tr-cap2@test.dev',  '{"gender":"male","first_name":"Bea","surname":"Below"}'),
  ('00000000-0000-0000-0000-000000000db2', 'tr-p2@test.dev',    '{"gender":"male","first_name":"Bo","surname":"Below"}'),
  ('00000000-0000-0000-0000-000000000dc1', 'tr-admin@test.dev', '{"gender":"male","first_name":"Ada","surname":"Admin"}');
insert into public.clubs (id, name, join_code) overriding system value values (9971, 'Rules Club', 'RULES1');
insert into public.club_members (club_id, user_id, role) values
  (9971, '00000000-0000-0000-0000-000000000da1', 'member'),
  (9971, '00000000-0000-0000-0000-000000000db1', 'member'),
  (9971, '00000000-0000-0000-0000-000000000db2', 'member'),
  (9971, '00000000-0000-0000-0000-000000000dc1', 'admin');
insert into public.seasons (id, club_id, name, is_current) overriding system value values (9971, 9971, 'Now', true);
insert into public.squads (id, club_id, name, ranking, captain_id) overriding system value values
  (9971, 9971, 'Firsts', 1, '00000000-0000-0000-0000-000000000da1'),
  (9972, 9971, 'Seconds', 2, '00000000-0000-0000-0000-000000000db1');
insert into public.squad_players (user_id, squad_id) values
  ('00000000-0000-0000-0000-000000000da1', 9971),
  ('00000000-0000-0000-0000-000000000db1', 9972), ('00000000-0000-0000-0000-000000000db2', 9972);
insert into public.fixtures (id, club_id, squad_id, season_id, opponent_name, fixture_date, start_time, location, is_home)
overriding system value values
  (9981, 9971, 9971, 9971, 'Opp 1', current_date + 2,  '14:00', 'X', true),
  (9982, 9971, 9971, 9971, 'Opp 2', current_date + 9,  '14:00', 'X', true),
  (9983, 9971, 9971, 9971, 'Opp 3', current_date + 16, '14:00', 'X', true);

create schema tests;
create function tests.login(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
$$;
grant usage on schema tests to authenticated;
grant execute on function tests.login(uuid) to authenticated;

-- ------------------------------------------------------------------ tests
select is((select play_up_limit from public.squads where id = 9971), 2, 'teams start with the league''s limit of 2');

set local role authenticated;
select tests.login('00000000-0000-0000-0000-000000000da1');
select lives_ok($$ select public.set_play_up_limit(9971, 1) $$, 'a captain can change their team''s limit');
select is((select play_up_limit from public.squads where id = 9971), 1, 'the new limit is saved');
select throws_ok($$ select public.set_play_up_limit(9971, 11) $$, 'P0001',
  'The play-up limit must be between 0 and 10', 'limits above 10 are refused');
select throws_ok($$ select public.set_play_up_limit(9972, 5) $$, 'P0001',
  'Only the team''s captain or a club admin can change its rules', 'a captain cannot change another team''s limit');

select lives_ok($$ select public.borrow_player(9981, '00000000-0000-0000-0000-000000000db2') $$, 'borrowing within the limit works');
select throws_ok($$ select public.borrow_player(9982, '00000000-0000-0000-0000-000000000db2') $$, 'P0001',
  'Bo Below has already played up once this season', 'the team''s own limit (1) is enforced');
select is((select array[play_up_limit::text, limit_reached::text] from public.borrowable_players(9982)
            where user_id = '00000000-0000-0000-0000-000000000db2'), array['1', 'true'],
  'the borrow list shows the team''s limit and that it is reached');

select lives_ok($$ select public.set_play_up_limit(9971, 3) $$, 'the captain raises the limit');
select lives_ok($$ select public.borrow_player(9982, '00000000-0000-0000-0000-000000000db2') $$, 'the player can now play up again');

select lives_ok($$ select public.set_play_up_limit(9971, 0) $$, 'a limit of 0 is allowed');
select throws_ok($$ select public.borrow_player(9983, '00000000-0000-0000-0000-000000000db1') $$, 'P0001',
  'Your team''s rules don''t allow borrowing players (play-up limit 0)', 'a limit of 0 stops all borrowing');

select tests.login('00000000-0000-0000-0000-000000000dc1');
select lives_ok($$ select public.set_play_up_limit(9972, 4) $$, 'a club admin can change any team''s limit');

select * from finish();
rollback;

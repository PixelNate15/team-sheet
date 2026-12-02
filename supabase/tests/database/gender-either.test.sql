-- pgTAP tests for "Playing for: either" (20261202000002_gender_either.sql):
-- Either players suit men's, ladies' and mixed teams, and can partner anyone
-- in mixed; only two men's or two ladies' players together is refused.
-- Everything runs in a transaction and is rolled back.
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

-- ------------------------------------------------------------------ test data
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000e1a01', 'ge-admin@test.dev', '{"gender":"male","first_name":"Ada","surname":"Admin"}'),
  ('00000000-0000-0000-0000-0000000e1a02', 'ge-max@test.dev',   '{"gender":"male","first_name":"Max","surname":"Mens"}'),
  ('00000000-0000-0000-0000-0000000e1a03', 'ge-mo@test.dev',    '{"gender":"male","first_name":"Mo","surname":"Mens"}'),
  ('00000000-0000-0000-0000-0000000e1a04', 'ge-eve@test.dev',   '{"gender":"either","first_name":"Eve","surname":"Either"}'),
  ('00000000-0000-0000-0000-0000000e1a05', 'ge-ed@test.dev',    '{"gender":"either","first_name":"Ed","surname":"Either"}'),
  ('00000000-0000-0000-0000-0000000e1a06', 'ge-mia@test.dev',   '{"gender":"female","first_name":"Mia","surname":"Ladies"}'),
  ('00000000-0000-0000-0000-0000000e1a07', 'ge-mal@test.dev',   '{"gender":"male","first_name":"Mal","surname":"Mens"}');
insert into public.clubs (id, name, join_code) overriding system value values (9971, 'Either Club', 'EITHER');
insert into public.club_members (club_id, user_id, role)
select 9971, u, case when u = '00000000-0000-0000-0000-0000000e1a01' then 'admin' else 'member' end
  from unnest(array['00000000-0000-0000-0000-0000000e1a01', '00000000-0000-0000-0000-0000000e1a02',
    '00000000-0000-0000-0000-0000000e1a03', '00000000-0000-0000-0000-0000000e1a04', '00000000-0000-0000-0000-0000000e1a05',
    '00000000-0000-0000-0000-0000000e1a06', '00000000-0000-0000-0000-0000000e1a07']::uuid[]) u;
insert into public.seasons (id, club_id, name, is_current) overriding system value values (9971, 9971, 'Now', true);
insert into public.squads (id, club_id, name, ranking, team_type, captain_id) overriding system value values
  (9971, 9971, 'Men''s 1st', 1, 'mens',   null),
  (9972, 9971, 'Ladies 1st', 1, 'ladies', null),
  (9973, 9971, 'Mixed 1st',  1, 'mixed',  null);

create schema tests;
create function tests.login(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
$$;
grant usage on schema tests to authenticated;
grant execute on function tests.login(uuid) to authenticated;

-- ------------------------------------------------------------------ sign-up and teams
select is((select gender from public.profiles where id = '00000000-0000-0000-0000-0000000e1a04'), 'either',
  'sign-up can choose "either"');
select lives_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-0000000e1a04', 9971) $$,
  'an Either player can join a men''s team');
select lives_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-0000000e1a05', 9972) $$,
  'an Either player can join a ladies'' team');
select throws_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-0000000e1a04', 9972) $$,
  '23505', null, 'but still only one men''s or ladies'' team');
select lives_ok($$ insert into public.squad_players (user_id, squad_id) values
  ('00000000-0000-0000-0000-0000000e1a02', 9973), ('00000000-0000-0000-0000-0000000e1a03', 9973),
  ('00000000-0000-0000-0000-0000000e1a04', 9973), ('00000000-0000-0000-0000-0000000e1a05', 9973),
  ('00000000-0000-0000-0000-0000000e1a07', 9973), ('00000000-0000-0000-0000-0000000e1a02', 9971) $$,
  'Either players can be in a mixed team too');

-- ------------------------------------------------------------------ changing it
set local role authenticated;
select tests.login('00000000-0000-0000-0000-0000000e1a02');
select lives_ok($$ update public.profiles set gender = 'either' where id = auth.uid() $$,
  'a men''s player can switch to "either" (it still suits their teams)');
select tests.login('00000000-0000-0000-0000-0000000e1a04');
select throws_ok($$ update public.profiles set gender = 'female' where id = auth.uid() $$, 'P0001',
  'That doesn''t match the teams you''re in. Ask your captain to move you first.',
  'an Either player in a men''s team can''t switch to ladies''');
reset role;
update public.profiles set gender = 'male' where id = '00000000-0000-0000-0000-0000000e1a02';

-- ------------------------------------------------------------------ mixed pairs
-- A played mixed fixture, so everyone has form: Max + Eve won, Mo + Ed lost.
insert into public.fixtures (id, club_id, squad_id, season_id, opponent_name, fixture_date, start_time, location, is_home)
overriding system value values
  (99701, 9971, 9973, 9971, 'Past Opp', current_date - 7,  '14:00', 'X', true),
  (99702, 9971, 9973, 9971, 'Next Opp', current_date + 7,  '14:00', 'X', true);
insert into public.matches (id, fixture_id, rubber_number, pair_number, opponent_pair_number, match_date, did_win,
                            sets_won, sets_lost, games_won, games_lost, set_1_won, set_1_lost, set_2_won, set_2_lost)
overriding system value values
  (99711, 99701, 1, 1, 1, current_date - 7, true,  2, 0, 12, 4, 6, 2, 6, 2),
  (99712, 99701, 2, 2, 2, current_date - 7, false, 0, 2, 5, 12, 2, 6, 3, 6);
select lives_ok($$ insert into public.match_players (match_id, user_id, partner_user_id) values
  (99711, '00000000-0000-0000-0000-0000000e1a02', '00000000-0000-0000-0000-0000000e1a04'),
  (99711, '00000000-0000-0000-0000-0000000e1a04', '00000000-0000-0000-0000-0000000e1a02'),
  (99712, '00000000-0000-0000-0000-0000000e1a03', '00000000-0000-0000-0000-0000000e1a05'),
  (99712, '00000000-0000-0000-0000-0000000e1a05', '00000000-0000-0000-0000-0000000e1a03') $$,
  'a mixed result with a men''s player and an Either player is accepted');

set local role authenticated;
select tests.login('00000000-0000-0000-0000-0000000e1a01');
select lives_ok(
  $$ select public.save_fixture(99702, 9973, 'Next Opp', current_date + 7, '14:00', 'X', true, null, '',
       '[{"user_id":"00000000-0000-0000-0000-0000000e1a04","pair_number":1,"selection_order":1},
         {"user_id":"00000000-0000-0000-0000-0000000e1a05","pair_number":1,"selection_order":2}]'::jsonb) $$,
  'two Either players can be a mixed pair');
select throws_ok(
  $$ select public.save_fixture(99702, 9973, 'Next Opp', current_date + 7, '14:00', 'X', true, null, '',
       '[{"user_id":"00000000-0000-0000-0000-0000000e1a02","pair_number":1,"selection_order":1},
         {"user_id":"00000000-0000-0000-0000-0000000e1a03","pair_number":1,"selection_order":2}]'::jsonb) $$,
  'P0001', 'Pair 1: a mixed pair can''t be two men''s players or two ladies'' players', 'two men''s players still can''t');
select lives_ok($$ select public.save_fixture(99702, 9973, 'Next Opp', current_date + 7, '14:00', 'X', true, null, '', '[]'::jsonb) $$,
  'the team can be cleared again');

-- ------------------------------------------------------------------ recommended team and suggestions
reset role;
insert into public.availability (fixture_id, user_id, is_available)
select 99702, u, true from unnest(array['00000000-0000-0000-0000-0000000e1a02', '00000000-0000-0000-0000-0000000e1a03',
  '00000000-0000-0000-0000-0000000e1a04', '00000000-0000-0000-0000-0000000e1a05']::uuid[]) u;
set local role authenticated;
select tests.login('00000000-0000-0000-0000-0000000e1a01');
-- Two men's players and two Either players, no ladies: only (men's + Either) x 2 works.
select is((select count(*)::int from public.recommended_team(99702)), 4,
  'a mixed team is recommended with Either players and no ladies');
select is((select count(*)::int from (
            select r.pair_number from public.recommended_team(99702) r join public.profiles p on p.id = r.user_id
             group by r.pair_number having bool_and(p.gender = 'male')) x), 0,
  'no recommended pair is two men''s players (the two Either players aren''t paired together)');
reset role;

-- Mal (men's, available) and Ed (Either) are free; Max's partner pulled out. Mal can't partner Max.
insert into public.availability (fixture_id, user_id, is_available)
values (99702, '00000000-0000-0000-0000-0000000e1a07', true);
select isnt((select p.gender from public.suggest_replacement_raw(99702, true, 'male') s join public.profiles p on p.id = s.user_id),
  'male', 'in mixed, the suggested replacement for a men''s player''s partner isn''t another men''s player');

select * from finish();
rollback;

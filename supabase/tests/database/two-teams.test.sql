-- pgTAP tests for players in two teams (20261201000003_two_teams.sql): team
-- types with their own rankings, one level + one mixed team per player,
-- gender rules, captain rights per team, same-day clashes, mixed pairs and
-- playing up within a type. Rolled back at the end.
begin;
create extension if not exists pgtap with schema extensions;
select plan(26);

-- ------------------------------------------------------------------ test data
-- Max captains Men's 1st and plays in Mixed 1st (captained by Wendy).
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000e01', 'tt-max@test.dev',  '{"gender":"male","first_name":"Max","surname":"Main"}'),
  ('00000000-0000-0000-0000-000000000e02', 'tt-mo@test.dev',   '{"gender":"male","first_name":"Mo","surname":"Mens"}'),
  ('00000000-0000-0000-0000-000000000e03', 'tt-mike@test.dev', '{"gender":"male","first_name":"Mike","surname":"Second"}'),
  ('00000000-0000-0000-0000-000000000e04', 'tt-matt@test.dev', '{"gender":"male","first_name":"Matt","surname":"Mixed"}'),
  ('00000000-0000-0000-0000-000000000e11', 'tt-wendy@test.dev','{"gender":"female","first_name":"Wendy","surname":"Captain"}'),
  ('00000000-0000-0000-0000-000000000e12', 'tt-wren@test.dev', '{"gender":"female","first_name":"Wren","surname":"Ladies"}'),
  ('00000000-0000-0000-0000-000000000e13', 'tt-willa@test.dev','{"gender":"female","first_name":"Willa","surname":"Second"}'),
  ('00000000-0000-0000-0000-000000000e21', 'tt-nobody@test.dev','{"first_name":"Nat","surname":"Unknown"}'),
  ('00000000-0000-0000-0000-000000000e31', 'tt-admin@test.dev','{"gender":"male","first_name":"Ada","surname":"Admin"}');
insert into public.clubs (id, name, join_code) overriding system value values (9991, 'Two Team Club', 'TWOTEA');
insert into public.club_members (club_id, user_id, role)
select 9991, u, case when u = '00000000-0000-0000-0000-000000000e31' then 'admin' else 'member' end
  from unnest(array['00000000-0000-0000-0000-000000000e01', '00000000-0000-0000-0000-000000000e02',
    '00000000-0000-0000-0000-000000000e03', '00000000-0000-0000-0000-000000000e04', '00000000-0000-0000-0000-000000000e11',
    '00000000-0000-0000-0000-000000000e12', '00000000-0000-0000-0000-000000000e13', '00000000-0000-0000-0000-000000000e21',
    '00000000-0000-0000-0000-000000000e31']::uuid[]) u;
insert into public.seasons (id, club_id, name, is_current) overriding system value values (9991, 9991, 'Now', true);
insert into public.squads (id, club_id, name, ranking, team_type, captain_id) overriding system value values
  (9991, 9991, 'Men''s 1st', 1, 'mens',   '00000000-0000-0000-0000-000000000e01'),
  (9992, 9991, 'Men''s 2nd', 2, 'mens',   null),
  (9993, 9991, 'Ladies 1st', 1, 'ladies', null),
  (9994, 9991, 'Mixed 1st',  1, 'mixed',  '00000000-0000-0000-0000-000000000e11'),
  (9995, 9991, 'Mixed 2nd',  2, 'mixed',  null);
insert into public.squad_players (user_id, squad_id) values
  ('00000000-0000-0000-0000-000000000e01', 9991), ('00000000-0000-0000-0000-000000000e01', 9994),
  ('00000000-0000-0000-0000-000000000e02', 9991),
  ('00000000-0000-0000-0000-000000000e03', 9992), ('00000000-0000-0000-0000-000000000e03', 9995),
  ('00000000-0000-0000-0000-000000000e04', 9994),
  ('00000000-0000-0000-0000-000000000e11', 9993), ('00000000-0000-0000-0000-000000000e11', 9994),
  ('00000000-0000-0000-0000-000000000e12', 9993), ('00000000-0000-0000-0000-000000000e12', 9994),
  ('00000000-0000-0000-0000-000000000e13', 9995);

-- 9901 Men's 1st and 9902 Mixed 1st on the same day; 9903 Mixed 1st later; 9904 played (mixed).
insert into public.fixtures (id, club_id, squad_id, season_id, opponent_name, fixture_date, start_time, location, is_home)
overriding system value values
  (99901, 9991, 9991, 9991, 'Mens Opp',  current_date + 7,  '10:00', 'X', true),
  (99902, 9991, 9994, 9991, 'Mixed Opp', current_date + 7,  '14:00', 'X', true),
  (99903, 9991, 9994, 9991, 'Later Opp', current_date + 14, '14:00', 'X', true),
  (99904, 9991, 9994, 9991, 'Past Opp',  current_date - 7,  '14:00', 'X', true);
-- A played mixed fixture, so everyone in Mixed 1st has form.
insert into public.matches (id, fixture_id, rubber_number, pair_number, opponent_pair_number, match_date, did_win,
                            sets_won, sets_lost, games_won, games_lost, set_1_won, set_1_lost, set_2_won, set_2_lost)
overriding system value values
  (99911, 99904, 1, 1, 1, current_date - 7, true,  2, 0, 12, 4, 6, 2, 6, 2),
  (99912, 99904, 2, 2, 2, current_date - 7, false, 0, 2, 5, 12, 2, 6, 3, 6);
insert into public.match_players (match_id, user_id, partner_user_id) values
  (99911, '00000000-0000-0000-0000-000000000e01', '00000000-0000-0000-0000-000000000e11'),
  (99911, '00000000-0000-0000-0000-000000000e11', '00000000-0000-0000-0000-000000000e01'),
  (99912, '00000000-0000-0000-0000-000000000e04', '00000000-0000-0000-0000-000000000e12'),
  (99912, '00000000-0000-0000-0000-000000000e12', '00000000-0000-0000-0000-000000000e04');
-- Mixed 1st all available for the later fixture.
insert into public.availability (fixture_id, user_id, is_available)
select 99903, u, true from unnest(array['00000000-0000-0000-0000-000000000e01', '00000000-0000-0000-0000-000000000e04',
  '00000000-0000-0000-0000-000000000e11', '00000000-0000-0000-0000-000000000e12']::uuid[]) u;

create schema tests;
create function tests.login(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
$$;
grant usage on schema tests to authenticated;
grant execute on function tests.login(uuid) to authenticated;

-- ------------------------------------------------------------------ membership rules
select is((select count(*)::int from public.squads where club_id = 9991 and ranking = 1), 3,
  'each team type has its own ranking (three teams ranked 1st)');
select is((select array_agg(slot order by slot) from public.squad_players where user_id = '00000000-0000-0000-0000-000000000e01'),
  array['level', 'mixed'], 'a player can be in a men''s team and a mixed team');
select throws_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-000000000e02', 9992) $$,
  '23505', null, 'but not in two men''s teams');
select throws_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-000000000e13', 9991) $$,
  'P0001', 'Willa Second can''t join Men''s 1st (a men''s team)', 'a woman can''t join a men''s team');
select throws_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-000000000e02', 9993) $$,
  'P0001', 'Mo Mens can''t join Ladies 1st (a ladies'' team)', 'a man can''t join a ladies'' team');
select throws_ok($$ insert into public.squad_players (user_id, squad_id) values ('00000000-0000-0000-0000-000000000e21', 9995) $$,
  'P0001', 'Nat Unknown hasn''t said whether they''re a man or a woman yet, so can''t join a team',
  'a player with no gender can''t join a team');
select throws_ok($$ update public.squads set team_type = 'ladies' where id = 9992 $$, 'P0001', null,
  'a team''s type can''t change to one that doesn''t suit its players');

-- ------------------------------------------------------------------ captain rights per team
set local role authenticated;
select tests.login('00000000-0000-0000-0000-000000000e01');
select ok(public.can_manage_squad(9991) and not public.can_manage_squad(9994),
  'Max captains Men''s 1st but not Mixed 1st');
select is((select count(distinct squad_id)::int from public.my_fixtures()), 2, 'Max sees both teams'' fixtures');
select throws_ok($$ update public.profiles set gender = 'female' where id = auth.uid() $$, 'P0001',
  'That doesn''t match the teams you''re in. Ask your captain to move you first.', 'gender can''t change to one that doesn''t suit your teams');
select is(public.add_players_to_squad(9991, array['00000000-0000-0000-0000-000000000e13']::uuid[]), 0,
  'adding a woman to a men''s team is skipped');
select is(public.move_player_down('00000000-0000-0000-0000-000000000e02', 9991), 'Men''s 2nd',
  'moving down goes to the next team of the same type');
select throws_ok($$ select public.move_player_down('00000000-0000-0000-0000-000000000e04', 9994) $$, 'P0001',
  'Only the squad captain can move players', 'Max can''t move players in Mixed 1st, where he isn''t captain');

-- Mixed 1st picks Max for the same day first; then Max can't pick himself for Men's 1st.
select tests.login('00000000-0000-0000-0000-000000000e11');
select throws_ok(
  $$ select public.save_fixture(99902, 9994, 'Mixed Opp', current_date + 7, '14:00', 'X', true, null, '',
       '[{"user_id":"00000000-0000-0000-0000-000000000e01","pair_number":1,"selection_order":1},
         {"user_id":"00000000-0000-0000-0000-000000000e04","pair_number":1,"selection_order":2}]'::jsonb) $$,
  'P0001', 'Pair 1: a mixed pair can''t be two men''s players or two ladies'' players', 'a mixed pair of two men is refused');
select lives_ok(
  $$ select public.save_fixture(99902, 9994, 'Mixed Opp', current_date + 7, '14:00', 'X', true, null, '',
       '[{"user_id":"00000000-0000-0000-0000-000000000e01","pair_number":1,"selection_order":1},
         {"user_id":"00000000-0000-0000-0000-000000000e11","pair_number":1,"selection_order":2},
         {"user_id":"00000000-0000-0000-0000-000000000e04","pair_number":2,"selection_order":1},
         {"user_id":"00000000-0000-0000-0000-000000000e12","pair_number":2,"selection_order":2}]'::jsonb) $$,
  'man-and-woman mixed pairs are accepted');

select tests.login('00000000-0000-0000-0000-000000000e01');
select throws_ok(
  $$ select public.save_fixture(99901, 9991, 'Mens Opp', current_date + 7, '10:00', 'X', true, null, '',
       '[{"user_id":"00000000-0000-0000-0000-000000000e01","pair_number":1,"selection_order":1}]'::jsonb) $$,
  'P0001', 'Max Main is already playing for Mixed 1st that day', 'a player can''t be picked for two teams on one day');
select is((select team_type from public.my_fixtures() where id = 99902), 'mixed',
  'each fixture in the player''s list says which type of team it''s for');

-- ------------------------------------------------------------------ recommended mixed team
select tests.login('00000000-0000-0000-0000-000000000e11');
select is((select count(*)::int from public.recommended_team(99903)), 4, 'a mixed team is recommended');
select is((select count(*)::int from (
            select r.pair_number from public.recommended_team(99903) r join public.profiles p on p.id = r.user_id
             group by r.pair_number having count(distinct p.gender) = 2) x), 2,
  'every recommended mixed pair is a man and a woman');

-- ------------------------------------------------------------------ playing up within a type
select is((select array_agg(squad_name order by squad_name)::text from public.borrowable_players(99903)),
  '{"Mixed 2nd","Mixed 2nd"}', 'a mixed team can only borrow from lower mixed teams');
reset role;
update public.availability set is_available = false where fixture_id = 99903 and user_id = '00000000-0000-0000-0000-000000000e12';
set local role authenticated;
select tests.login('00000000-0000-0000-0000-000000000e11');
select lives_ok($$ select public.borrow_player(99903, '00000000-0000-0000-0000-000000000e03') $$,
  'Mike (Men''s 2nd and Mixed 2nd) can play up for Mixed 1st');
reset role;
select is(array[public.times_played_up('00000000-0000-0000-0000-000000000e03', 9991, 'mixed'),
                public.times_played_up('00000000-0000-0000-0000-000000000e03', 9991, 'mens')], array[1, 0],
  'playing up is counted separately per team type');

-- ------------------------------------------------------------------ results and views
select throws_ok($$ insert into public.match_players (match_id, user_id, partner_user_id) values
  (99911, '00000000-0000-0000-0000-000000000e04', '00000000-0000-0000-0000-000000000e01') $$,
  'P0001', 'Rubber 1: a mixed pair can''t be two men''s players or two ladies'' players', 'a mixed result with two men is refused');

set local role authenticated;
select tests.login('00000000-0000-0000-0000-000000000e31');
select is((select squad_name from public.club_players() where user_id = '00000000-0000-0000-0000-000000000e01'),
  'Men''s 1st · Mixed 1st', 'the players list shows both teams');
select is((select count(*)::int from public.partner_stats('00000000-0000-0000-0000-000000000e01', 'mens')), 0,
  'partner stats can be filtered to one team type');
select is((select count(*)::int from public.partner_stats('00000000-0000-0000-0000-000000000e01')), 1,
  'and show everything without a filter');

select * from finish();
rollback;

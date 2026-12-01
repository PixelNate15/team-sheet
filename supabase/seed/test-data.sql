-- Sample data for trying the app: `npm run db:seed`. Remove it with `npm run db:unseed`.
--
-- Builds a club where players are in two teams (a men's or ladies' team plus a
-- mixed team), around the first club's admin (you, played as a man):
--   * 22 made-up players, 12 men and 10 women (emails @teamsheet.test; they can't sign in)
--   * 5 teams: Men's 1st (yours, you captain) and Men's 2nd; Ladies' 1st; Mixed 1st
--     and Mixed 2nd. You also play in Mixed 1st, captained by Grace, who also
--     captains Ladies' 1st.
--   * played fixtures with full results for every team, entered through
--     save_fixture_result so form and records are calculated as in the app
--   * partner feedback (two ratings still waiting for you)
--   * upcoming fixtures: Men's 1st and Mixed 1st play on the same day (you're
--     picked for Men's 1st, so Mixed 1st left you out), a Mixed 1st fixture you're
--     picked for, fixtures waiting for replies, and players playing up
--   * match fees, fixture and club chat, a poll, lifts, venues, an injury, away
--     dates, a result sent by a player, invites and a league table
--
-- Everything runs in one transaction: if any step fails, nothing is saved.
begin;

do $$
declare
  v_club      bigint;
  v_club_name text;
  v_admin     uuid;
  v_season    bigint;
  v_tag       constant text := 'Sample fixture (test data)';
  -- Teams and divisions
  v_mens1 bigint; v_mens2 bigint; v_ladies1 bigint; v_mixed1 bigint; v_mixed2 bigint;
  v_dm1 bigint; v_dm2 bigint; v_dl1 bigint; v_dx1 bigint; v_dx2 bigint;
  -- Players: m[1..12] men, w[1..10] women
  v_men_first   text[] := array['James','Oliver','Harry','Tom','Sam','Ben','Will','Jack','Dan','Luke','Chris','Rob'];
  v_men_last    text[] := array['Carter','Hughes','Patel','Reid','Okafor','Morgan','Fletcher','Shaw','Bennett','Doyle','Kerr','Grant'];
  v_women_first text[] := array['Grace','Emily','Sophie','Hannah','Amelia','Chloe','Lucy','Megan','Priya','Zara'];
  v_women_last  text[] := array['Wilson','Taylor','Evans','Clarke','Wright','Hall','Turner','Price','Shah','Ahmed'];
  m uuid[] := '{}';
  w uuid[] := '{}';
  v_id   uuid;
  v_fx   bigint;
  v_mine bigint[] := '{}';   -- played fixtures you were in
  v_all  bigint[] := '{}';   -- all played fixtures
  v_poll bigint;
  v_next bigint;
  r      record;
  i      int;
begin
  if exists (select 1 from auth.users where email like '%@teamsheet.test') then
    raise exception 'Test data is already loaded. Run "npm run db:unseed" first.';
  end if;

  select m2.club_id, m2.user_id, c.name into v_club, v_admin, v_club_name
    from public.club_members m2 join public.clubs c on c.id = m2.club_id
   where m2.role = 'admin' order by m2.joined_at limit 1;
  if v_club is null then
    raise exception 'No club yet: create one in the app first.';
  end if;
  if (select gender from public.profiles where id = v_admin) is distinct from 'male' then
    raise exception 'The sample puts you in men''s and mixed teams: set yourself as a man under Me first.';
  end if;

  -- Act as the admin for the app's own functions (auth.uid()).
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  select id into v_season from public.seasons where club_id = v_club and is_current limit 1;
  if v_season is null then
    insert into public.seasons (club_id, name, is_current) values (v_club, 'Current season', true) returning id into v_season;
  end if;

  -- ---------------------------------------------------------------- teams
  -- Your original team becomes Men's 1st (kept when the sample is removed).
  select id, division_id into v_mens1, v_dm1 from public.squads where club_id = v_club order by id limit 1;
  if v_mens1 is null then
    insert into public.squads (club_id, name, ranking, captain_id, team_type)
    values (v_club, 'Men’s 1st Team', 1, v_admin, 'mens') returning id into v_mens1;
  end if;
  if v_dm1 is null then
    insert into public.divisions (club_id, name, team_count) values (v_club, 'Men’s Division 1', 8) returning id into v_dm1;
  end if;
  update public.squads set team_type = 'mens', ranking = 1, captain_id = v_admin, division_id = v_dm1 where id = v_mens1;
  insert into public.squad_players (user_id, squad_id) values (v_admin, v_mens1) on conflict do nothing;

  insert into public.divisions (club_id, name, team_count) values (v_club, 'Men’s Division 2', 8) returning id into v_dm2;
  insert into public.divisions (club_id, name, team_count) values (v_club, 'Ladies’ Division 1', 6) returning id into v_dl1;
  insert into public.divisions (club_id, name, team_count) values (v_club, 'Mixed Division 1', 8) returning id into v_dx1;
  insert into public.divisions (club_id, name, team_count) values (v_club, 'Mixed Division 2', 8) returning id into v_dx2;

  -- ---------------------------------------------------------------- players
  for i in 1 .. 22 loop
    v_id := gen_random_uuid();
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change)
    select '00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
           lower(fn || '.' || ln) || '@teamsheet.test', '', now(),
           '{"provider":"email","providers":["email"]}',
           jsonb_build_object('first_name', fn, 'surname', ln, 'gender', g),
           now(), now(), '', '', '', ''
      from (select case when i <= 12 then v_men_first[i] else v_women_first[i - 12] end as fn,
                   case when i <= 12 then v_men_last[i] else v_women_last[i - 12] end as ln,
                   case when i <= 12 then 'male' else 'female' end as g) x;
    insert into public.club_members (club_id, user_id, role) values (v_club, v_id, 'member');
    if i <= 12 then m := m || v_id; else w := w || v_id; end if;
  end loop;

  insert into public.squads (club_id, name, ranking, division_id, captain_id, team_type)
  values (v_club, 'Men’s 2nd Team', 2, v_dm2, m[8], 'mens') returning id into v_mens2;
  insert into public.squads (club_id, name, ranking, division_id, captain_id, team_type)
  values (v_club, 'Ladies’ 1st Team', 1, v_dl1, w[1], 'ladies') returning id into v_ladies1;
  insert into public.squads (club_id, name, ranking, division_id, captain_id, team_type)
  values (v_club, 'Mixed 1st Team', 1, v_dx1, w[1], 'mixed') returning id into v_mixed1;
  insert into public.squads (club_id, name, ranking, division_id, captain_id, team_type)
  values (v_club, 'Mixed 2nd Team', 2, v_dx2, m[8], 'mixed') returning id into v_mixed2;

  -- Men's 1st: you + James..Will. Men's 2nd: Jack..Rob. Ladies' 1st: Grace..Chloe.
  -- Mixed 1st: you, James, Oliver, Harry + Grace, Emily, Sophie, Hannah.
  -- Mixed 2nd: Jack, Dan, Luke + Lucy, Megan, Priya, Zara.
  insert into public.squad_players (user_id, squad_id)
  select unnest(m[1:7]), v_mens1 union all
  select unnest(m[8:12]), v_mens2 union all
  select unnest(w[1:6]), v_ladies1 union all
  select unnest(array[v_admin, m[1], m[2], m[3], w[1], w[2], w[3], w[4]]), v_mixed1 union all
  select unnest(array[m[8], m[9], m[10], w[7], w[8], w[9], w[10]]), v_mixed2;

  -- Men's Division 1 league table (updated_by null marks these rows as sample data).
  insert into public.league_table_rows (division_id, season_id, position, team_name, played, points, is_own_team) values
    (v_dm1, v_season, 1, 'Riverside LTC A', 7, 52, false),
    (v_dm1, v_season, 2, 'Oakwood TC', 7, 47, false),
    (v_dm1, v_season, 3, v_club_name, 6, 41, true),
    (v_dm1, v_season, 4, 'Hillside Park A', 7, 38, false),
    (v_dm1, v_season, 5, 'St Mary''s LTC', 6, 30, false),
    (v_dm1, v_season, 6, 'Meadowbank TC', 7, 27, false),
    (v_dm1, v_season, 7, 'Castle Green LTC', 7, 19, false),
    (v_dm1, v_season, 8, 'Northfield B', 7, 12, false);

  -- ---------------------------------------------------------------- played fixtures
  -- team, division, days ago, opponent, home?, pair 1 (a, b), pair 2 (c, d), squad for replies, sets per rubber.
  -- Rubbers 1 and 3 are pair 1; 2 and 4 are pair 2. Mixed pairs are a man and a woman.
  for r in
    select * from (values
      (v_mens1, v_dm1, 42, 'Oakwood TC', false, v_admin, m[1], m[2], m[3],
       '[[6,4,6,3,null],[3,6,6,4,"W"],[4,6,6,7,null],[6,2,6,4,null]]'::jsonb),
      (v_mens1, v_dm1, 28, 'Meadowbank TC', true, m[1], m[3], v_admin, m[5],
       '[[6,2,6,2,null],[6,3,6,4,null],[6,4,3,6,"W"],[6,4,6,4,null]]'::jsonb),
      (v_mens1, v_dm1, 14, 'Riverside LTC A', false, v_admin, m[3], m[2], m[7],
       '[[6,4,7,6,null],[2,6,3,6,null],[6,3,4,6,"W"],[4,6,6,7,null]]'::jsonb),
      (v_mens1, v_dm1, 7, 'Castle Green LTC', true, m[1], m[2], m[4], m[6],
       '[[6,1,6,2,null],[6,3,6,3,null],[6,2,6,4,null],[7,5,6,3,null]]'::jsonb),
      (v_mixed1, v_dx1, 35, 'Hillside Park Mixed', true, v_admin, w[2], m[1], w[1],
       '[[6,3,6,2,null],[6,4,4,6,"L"],[7,5,6,4,null],[6,1,6,3,null]]'::jsonb),
      (v_mixed1, v_dx1, 21, 'St Mary''s Mixed', false, v_admin, w[1], m[2], w[3],
       '[[4,6,3,6,null],[6,4,6,3,null],[6,7,6,4,"L"],[2,6,4,6,null]]'::jsonb),
      (v_mixed1, v_dx1, 10, 'Oakwood Mixed', true, m[3], w[4], v_admin, w[2],
       '[[6,2,6,3,null],[6,4,6,4,null],[3,6,6,3,"W"],[6,3,6,2,null]]'::jsonb),
      (v_ladies1, v_dl1, 30, 'Riverside Ladies', true, w[1], w[2], w[3], w[4],
       '[[6,3,6,4,null],[4,6,6,3,"W"],[6,2,6,1,null],[3,6,4,6,null]]'::jsonb),
      (v_ladies1, v_dl1, 16, 'Castle Green Ladies', false, w[1], w[5], w[2], w[6],
       '[[6,4,6,4,null],[6,2,6,3,null],[4,6,6,4,"L"],[6,3,7,5,null]]'::jsonb),
      (v_mens2, v_dm2, 12, 'Oakwood TC B', true, m[8], m[9], m[10], m[11],
       '[[6,3,6,4,null],[4,6,3,6,null],[6,4,4,6,"W"],[6,2,6,3,null]]'::jsonb),
      (v_mixed2, v_dx2, 9, 'Northfield Mixed B', false, m[8], w[7], m[9], w[8],
       '[[6,4,6,4,null],[3,6,2,6,null],[6,3,3,6,"L"],[6,4,6,3,null]]'::jsonb)
    ) as t(squad, division, days_ago, opponent, is_home, a, b, c, d, rubbers)
  loop
    insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name,
                                 fixture_date, start_time, location, is_home, team_selected_at, notes)
    values (v_club, r.squad, v_season, r.division, v_admin, r.opponent,
            current_date - r.days_ago, case when r.is_home then '10:00'::time else '14:00'::time end,
            case when r.is_home then v_club_name || ' courts' else r.opponent || ' courts' end,
            r.is_home, now() - make_interval(days => r.days_ago + 3), v_tag)
    returning id into v_fx;
    v_all := v_all || v_fx;
    if v_admin in (r.a, r.b, r.c, r.d) then v_mine := v_mine || v_fx; end if;

    -- Everyone in the team replied; the four picked said yes.
    insert into public.availability (fixture_id, user_id, is_available, reason, submitted_at)
    select v_fx, sp.user_id, sp.user_id in (r.a, r.b, r.c, r.d),
           case when sp.user_id in (r.a, r.b, r.c, r.d) then null else 'Away that weekend' end,
           now() - make_interval(days => r.days_ago + 5)
      from public.squad_players sp where sp.squad_id = r.squad;

    insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order) values
      (v_fx, r.a, 1, 1), (v_fx, r.b, 1, 2), (v_fx, r.c, 2, 1), (v_fx, r.d, 2, 2);

    perform public.save_fixture_result(v_fx, (
      select jsonb_agg(jsonb_build_object(
               'rubber_number', k,
               'player_1', case when k in (1, 3) then r.a else r.c end,
               'player_2', case when k in (1, 3) then r.b else r.d end,
               'set_1_won', (x ->> 0)::int, 'set_1_lost', (x ->> 1)::int,
               'set_2_won', (x ->> 2)::int, 'set_2_lost', (x ->> 3)::int,
               'champ_tie', x ->> 4))
        from jsonb_array_elements(r.rubbers) with ordinality as t(x, k)));
  end loop;

  -- Partner feedback: everyone rates their partner once per fixture, except you
  -- on your last two fixtures (so your Feedback tab has something to do).
  insert into public.partner_feedback (match_id, reviewer_id, reviewed_id, overall_rating,
                                       key_moments_rating, communication_rating, comments, created_at)
  select distinct on (mt.fixture_id, mp.user_id, mp.partner_user_id)
         mp.match_id, mp.user_id, mp.partner_user_id,
         5 + (abs(hashtext(mp.match_id::text || mp.user_id::text)) % 5),
         4 + (abs(hashtext(mp.user_id::text || mp.match_id::text)) % 6),
         5 + (abs(hashtext(mp.partner_user_id::text || mp.match_id::text)) % 5),
         (array['Great serving today', 'Strong at the net', 'Kept us calm in the tie-break', null, null])
           [1 + abs(hashtext(mp.match_id::text)) % 5],
         mt.match_date + 1
    from public.match_players mp
    join public.matches mt on mt.id = mp.match_id
   where mt.fixture_id = any (v_all)
     and not (mp.user_id = v_admin and mt.fixture_id in (
           select f.id from public.fixtures f where f.id = any (v_mine) order by f.fixture_date desc limit 2))
   order by mt.fixture_id, mp.user_id, mp.partner_user_id, mt.rubber_number;

  -- Match fees for Men's 1st (you still owe for the last one).
  update public.fixtures set match_fee_pence = 500 where squad_id = v_mens1 and notes like v_tag || '%';
  insert into public.fixture_fee_payments (fixture_id, user_id, marked_by, paid_at)
  select t.fixture_id, t.user_id, v_admin, f.fixture_date + 1
    from public.team_selection_players t join public.fixtures f on f.id = t.fixture_id
   where f.id = any (v_all) and f.squad_id = v_mens1
     and not (t.user_id = v_admin and f.fixture_date >= current_date - 8);

  -- ---------------------------------------------------------------- yesterday: a result sent by a player
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, team_selected_at, notes)
  values (v_club, v_mens1, v_season, v_dm1, v_admin, 'St Mary''s LTC', current_date - 1, '14:00',
          'St Mary''s LTC courts', false, now() - interval '4 days', v_tag)
  returning id into v_fx;
  insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order) values
    (v_fx, v_admin, 1, 1), (v_fx, m[1], 1, 2), (v_fx, m[3], 2, 1), (v_fx, m[5], 2, 2);
  insert into public.result_submissions (fixture_id, submitted_by, matches) values (v_fx, m[1],
    jsonb_build_array(
      jsonb_build_object('rubber_number', 1, 'player_1', v_admin, 'player_2', m[1], 'set_1_won', 6, 'set_1_lost', 3, 'set_2_won', 6, 'set_2_lost', 4, 'champ_tie', null),
      jsonb_build_object('rubber_number', 2, 'player_1', m[3], 'player_2', m[5], 'set_1_won', 4, 'set_1_lost', 6, 'set_2_won', 6, 'set_2_lost', 2, 'champ_tie', 'W'),
      jsonb_build_object('rubber_number', 3, 'player_1', v_admin, 'player_2', m[1], 'set_1_won', 7, 'set_1_lost', 5, 'set_2_won', 6, 'set_2_lost', 3, 'champ_tie', null),
      jsonb_build_object('rubber_number', 4, 'player_1', m[3], 'player_2', m[5], 'set_1_won', 3, 'set_1_lost', 6, 'set_2_won', 4, 'set_2_lost', 6, 'champ_tie', null)));

  -- ---------------------------------------------------------------- upcoming fixtures
  -- In 3 days, Men's 1st: team picked, you're in pair 1. Fees, chat and lifts.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, opponent_league_position, team_selected_at, match_fee_pence, notes)
  values (v_club, v_mens1, v_season, v_dm1, v_admin, 'Northfield B', current_date + 3, '10:00',
          'Northfield Tennis Centre, Court Lane', false, 8, now(), 500, v_tag || '. Meet at 09:15.')
  returning id into v_next;
  insert into public.availability (fixture_id, user_id, is_available, reason) values
    (v_next, v_admin, true, null), (v_next, m[1], true, null), (v_next, m[2], true, null), (v_next, m[4], true, null),
    (v_next, m[5], true, null), (v_next, m[6], false, 'Injured ankle'), (v_next, m[3], false, 'Playing for Mixed 1st that day');
  insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order) values
    (v_next, v_admin, 1, 1), (v_next, m[4], 1, 2), (v_next, m[1], 2, 1), (v_next, m[2], 2, 2);
  insert into public.chat_messages (club_id, fixture_id, user_id, body, is_notice, created_at) values
    (v_club, v_next, v_admin, 'Meet in the club car park at 09:15. Bring two new tubes of balls, please.', true, now() - interval '5 hours'),
    (v_club, v_next, m[2], 'I can take three. Leaving at 09:00 sharp.', false, now() - interval '4 hours'),
    (v_club, v_next, m[4], 'Thanks Oliver, put me down.', false, now() - interval '3 hours');
  insert into public.fixture_lifts (fixture_id, user_id, kind, seats, note, driver_id) values
    (v_next, m[2], 'offer', 3, 'Leaving the club at 09:00', null),
    (v_next, m[4], 'need', null, null, m[2]);

  -- Same day, Mixed 1st: you and James are playing for Men's 1st, so Grace picked the others.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, team_selected_at, notes)
  values (v_club, v_mixed1, v_season, v_dx1, w[1], 'Riverside Mixed', current_date + 3, '14:00',
          v_club_name || ' courts', true, now(), v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available, reason) values
    (v_fx, v_admin, false, 'Playing for Men’s 1st'), (v_fx, m[1], false, 'Playing for Men’s 1st'),
    (v_fx, m[2], true, null), (v_fx, m[3], true, null),
    (v_fx, w[1], true, null), (v_fx, w[2], true, null), (v_fx, w[3], true, null), (v_fx, w[4], true, null);
  insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order) values
    (v_fx, m[2], 1, 1), (v_fx, w[1], 1, 2), (v_fx, m[3], 2, 1), (v_fx, w[3], 2, 2);

  -- In 6 days, Mixed 1st: you're picked with Emily.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, team_selected_at, notes)
  values (v_club, v_mixed1, v_season, v_dx1, w[1], 'Hillside Park Mixed', current_date + 6, '19:00',
          'Hillside Park, Park Road', false, now(), v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available) values
    (v_fx, v_admin, true), (v_fx, m[1], true), (v_fx, m[2], true), (v_fx, w[1], true), (v_fx, w[2], true), (v_fx, w[4], true);
  insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order) values
    (v_fx, v_admin, 1, 1), (v_fx, w[2], 1, 2), (v_fx, m[1], 2, 1), (v_fx, w[1], 2, 2);
  insert into public.chat_messages (club_id, fixture_id, user_id, body, is_notice, created_at) values
    (v_club, v_fx, w[1], 'Evening match: courts are floodlit, start 19:00 prompt.', true, now() - interval '2 hours');

  -- In 10 days, Men's 1st: waiting for your reply.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, opponent_league_position, notes)
  values (v_club, v_mens1, v_season, v_dm1, v_admin, 'Oakwood TC', current_date + 10, '10:00',
          v_club_name || ' courts', true, 2, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available, reason) values
    (v_fx, m[1], true, null), (v_fx, m[2], true, null), (v_fx, m[3], true, null), (v_fx, m[4], false, 'Family wedding');

  -- In 13 days, Mixed 1st: waiting for your reply; Lucy plays up from Mixed 2nd.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, notes)
  values (v_club, v_mixed1, v_season, v_dx1, w[1], 'Castle Green Mixed', current_date + 13, '14:00',
          v_club_name || ' courts', true, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available, reason) values
    (v_fx, w[1], true, null), (v_fx, w[2], false, 'On holiday'), (v_fx, w[3], false, 'Working'), (v_fx, m[2], true, null);
  insert into public.fixture_borrowed_players (fixture_id, user_id, from_squad_id, borrowed_by) values (v_fx, w[7], v_mixed2, w[1]);
  insert into public.availability (fixture_id, user_id, is_available) values (v_fx, w[7], true);

  -- In 17 days, Men's 1st: Dan plays up from Men's 2nd.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, opponent_league_position, notes)
  values (v_club, v_mens1, v_season, v_dm1, v_admin, 'Hillside Park A', current_date + 17, '14:00',
          'Hillside Park, Park Road', false, 4, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available) values (v_fx, m[7], true);
  insert into public.fixture_borrowed_players (fixture_id, user_id, from_squad_id, borrowed_by) values (v_fx, m[9], v_mens2, v_admin);
  insert into public.availability (fixture_id, user_id, is_available) values (v_fx, m[9], true);

  -- The other teams' next fixtures.
  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, notes)
  values (v_club, v_ladies1, v_season, v_dl1, w[1], 'Meadowbank Ladies', current_date + 5, '10:00',
          v_club_name || ' courts', true, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available) values
    (v_fx, w[1], true), (v_fx, w[2], true), (v_fx, w[5], true), (v_fx, w[6], false);

  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, notes)
  values (v_club, v_mens2, v_season, v_dm2, m[8], 'Hillside Park B', current_date + 5, '14:00',
          'Hillside Park, Park Road', false, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available, reason) values
    (v_fx, m[8], true, null), (v_fx, m[10], true, null), (v_fx, m[12], false, 'Working');

  insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name, fixture_date,
                               start_time, location, is_home, notes)
  values (v_club, v_mixed2, v_season, v_dx2, m[8], 'St Mary''s Mixed B', current_date + 8, '19:00',
          v_club_name || ' courts', true, v_tag)
  returning id into v_fx;
  insert into public.availability (fixture_id, user_id, is_available) values (v_fx, m[8], true), (v_fx, w[8], true);

  -- ---------------------------------------------------------------- the rest
  -- Club chat with an admin notice and a poll.
  insert into public.chat_messages (club_id, user_id, body, is_notice, created_at) values
    (v_club, v_admin, 'Club AGM on Wednesday 10 December, 7pm in the clubhouse. All welcome.', true, now() - interval '2 days'),
    (v_club, m[5], 'Courts 3 and 4 have been resurfaced. They look great!', false, now() - interval '30 hours'),
    (v_club, w[5], 'Anyone up for a mixed hit on Sunday morning?', false, now() - interval '20 hours');
  insert into public.chat_messages (club_id, user_id, body, poll, created_at)
  values (v_club, m[2], 'Christmas social: which night works?',
          '{"options": ["Friday 12 December", "Saturday 13 December", "Friday 19 December"]}', now() - interval '6 hours')
  returning id into v_poll;
  insert into public.chat_poll_votes (message_id, user_id, option) values
    (v_poll, m[2], 1), (v_poll, m[1], 1), (v_poll, w[1], 0), (v_poll, w[2], 1), (v_poll, m[9], 2);

  insert into public.venues (club_id, name, address, notes) values
    (v_club, 'Northfield', 'Northfield Tennis Centre, Court Lane',
     'Free parking on Court Lane. Hard courts: bring non-marking shoes.'),
    (v_club, 'Hillside Park', 'Hillside Park, Park Road',
     'Pay-and-display car park. Clubhouse code 2468. Courts 5 and 6 are by the river.');

  -- Injuries: Ben now, Will earlier. Away dates: Sam, over the 17-day fixture.
  insert into public.injuries (user_id, description, start_date, expected_end_date, is_current, can_play, notes)
  values (m[6], 'Sprained ankle', current_date - 5, current_date + 12, true, false, 'Physio says two more weeks');
  insert into public.injuries (user_id, description, start_date, expected_end_date, is_current, can_play, ended_on)
  values (m[7], 'Tennis elbow', current_date - 40, current_date - 20, false, false, current_date - 22);
  insert into public.away_periods (user_id, starts_on, ends_on, note)
  values (m[5], current_date + 15, current_date + 20, 'Skiing');
  perform public.apply_away(m[5], current_date + 15, current_date + 20, 'Skiing');

  insert into public.club_invites (club_id, email, first_name, surname, squad_id, invited_by) values
    (v_club, 'alex.morgan@teamsheet.test', 'Alex', 'Morgan', v_mens2, v_admin),
    (v_club, 'nina.patel@teamsheet.test', 'Nina', 'Patel', v_mixed2, v_admin);

  raise notice 'Loaded test data into "%": 22 players, 5 teams, % fixtures.', v_club_name,
    (select count(*) from public.fixtures where club_id = v_club and notes like v_tag || '%');
end;
$$;

commit;

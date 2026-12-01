-- Removes everything `npm run db:seed` added: `npm run db:unseed`.
-- Your own account, club, season and original team are left alone, as are
-- any teams that have real fixtures or real players.
begin;

do $$
declare
  v_players uuid[] := array(select id from auth.users where email like '%@teamsheet.test');
  v_club    bigint;
  v_admin   uuid;
  v_first   bigint;
  v_tag     constant text := 'Sample fixture (test data)';
  v_teams   int;
begin
  select m.club_id, m.user_id into v_club, v_admin
    from public.club_members m where m.role = 'admin' order by m.joined_at limit 1;
  select id into v_first from public.squads where club_id = v_club order by id limit 1;

  -- Sample fixtures (and, through them, their results, availability, selections, chat and lifts).
  delete from public.fixtures where notes like v_tag || '%';

  -- Sample chat: the admin's club notice (the rest goes with the test players).
  delete from public.chat_messages
   where fixture_id is null and body = 'Club AGM on Wednesday 10 December, 7pm in the clubhouse. All welcome.';
  delete from public.venues where updated_by is null and name in ('Northfield', 'Hillside Park');
  delete from public.club_invites where email like '%@teamsheet.test';
  -- Sample league table rows (rows saved in the app always record who saved them).
  delete from public.league_table_rows where updated_by is null;

  -- The test players; their profiles, memberships, injuries, away dates and feedback go with them.
  delete from auth.users where id = any (v_players);

  -- Sample teams: any team other than your original one with no fixtures left
  -- and nobody in it but you.
  delete from public.squads s
   where s.club_id = v_club and s.id <> v_first
     and not exists (select 1 from public.fixtures f where f.squad_id = s.id)
     and not exists (select 1 from public.squad_players sp where sp.squad_id = s.id and sp.user_id <> v_admin);
  get diagnostics v_teams = row_count;
  delete from public.divisions d
   where d.club_id = v_club
     and not exists (select 1 from public.squads s where s.division_id = d.id)
     and not exists (select 1 from public.fixtures f where f.division_id = d.id);

  raise notice 'Removed % test players, % sample teams and their sample data.',
    coalesce(array_length(v_players, 1), 0), v_teams;
end;
$$;

commit;
